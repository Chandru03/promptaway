package com.promptaway.android

import android.media.MediaCodec
import android.media.MediaFormat
import android.util.Log
import android.view.Surface
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import java.io.BufferedInputStream
import java.io.DataInputStream
import java.io.IOException
import java.net.InetSocketAddress
import java.net.Socket
import kotlin.coroutines.cancellation.CancellationException
import kotlin.math.abs
import kotlin.math.hypot
import kotlin.math.max
import kotlin.math.min
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.NonCancellable
import kotlinx.coroutines.channels.Channel
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import org.json.JSONArray
import org.json.JSONObject

/** One thing to do on the Mac. The format is described in InputControl.swift. */
data class Input(val t: String, val x: Double = 0.0, val y: Double = 0.0, val b: Int = 0, val n: Int = 1, val k: Int = 0, val m: List<String> = emptyList(), val s: String = "", val c: Long = 0) {
    fun json(): String = JSONObject().put("t", t).apply {
        when (t) {
            "move", "to", "scroll" -> put("x", x).put("y", y)
            "down", "up" -> put("b", b)
            "click" -> put("b", b).put("n", n)
            "key" -> put("k", k).put("m", JSONArray(m))
            "text" -> put("s", s)
            "media" -> put("k", s)
            "ack", "got" -> put("c", c)
            "audio" -> put("on", b == 1)
            "show" -> put("window", c).put("w", x).put("h", y).put("px", k)
        }
    }.toString()

    companion object {
        fun key(code: Int, vararg mods: String) = Input("key", k = code, m = mods.toList())
        fun click(right: Boolean = false, count: Int = 1) = Input("click", b = if (right) 1 else 0, n = count)
    }
}

/** What the screen view says about the picture. */
data class ScreenStats(val fps: Int = 0, val delay: Long = 0, val kbps: Int = 0, val width: Int = 0, val height: Int = 0)

/**
 * One connection to the Mac's screen: video frames come down it, and taps and keys go up it, so input never waits
 * behind another request. A plain socket, because the platform's HTTP client can't send after it has started reading.
 */
class ScreenLink(private val host: String, private val port: Int, private val token: String, private val width: Int) {
    private val inputs = Channel<Input>(Channel.UNLIMITED)
    private var player: SoundPlayer? = null

    /** The Mac's sound. Switching it off also stops the Mac sending it. */
    @Volatile var sound = true
        set(on) { field = on; send(Input("audio", b = if (on) 1 else 0)); if (!on) { player?.close(); player = null } }

    /** Never blocks. Moves and scrolls that pile up are added together, so a slow link doesn't fall behind. */
    fun send(input: Input) { inputs.trySend(input) }

    /** Runs until the surface goes away or the connection drops. Returns a message for the person if it ended with a problem. */
    suspend fun run(surface: Surface, onSize: (Int, Int) -> Unit, onStats: (ScreenStats) -> Unit, onWords: (JSONObject) -> Unit): String? = coroutineScope {
        val socket = Socket()
        var result: String? = null
        val reader = launch(Dispatchers.IO) {
            var codec: MediaCodec? = null
            try {
                socket.tcpNoDelay = true
                socket.soTimeout = 15_000
                socket.connect(InetSocketAddress(host, port), 8_000)
                socket.getOutputStream().apply {
                    write("GET /api/screen?width=$width&acks=2&audio=${if (sound) 1 else 0}&windows=1 HTTP/1.1\r\nHost: $host:$port\r\nAuthorization: Bearer $token\r\n\r\n".toByteArray()); flush()
                }
                val stream = BufferedInputStream(socket.getInputStream(), 1 shl 16)
                val head = readHead(stream)
                val status = head.lineSequence().first().split(" ").getOrNull(1)?.toIntOrNull() ?: 0
                if (status != 200) {
                    val length = Regex("(?i)content-length: *(\\d+)").find(head)?.groupValues?.get(1)?.toInt() ?: 0
                    val body = ByteArray(min(length, 65_536)).also { DataInputStream(stream).readFully(it) }
                    result = runCatching { JSONObject(String(body)).optString("error") }.getOrNull()?.ifEmpty { null } ?: "Your Mac refused ($status)."
                    return@launch
                }
                launch { write(socket) }
                val input = DataInputStream(stream)
                var size = 0 to 0
                var flexible = false
                var most = 0 to 0
                // Free input slots, filled as the decoder hands them over.
                val slots = java.util.concurrent.LinkedBlockingQueue<Int>()
                val shown = java.util.concurrent.atomic.AtomicInteger()
                var frames = 0; var bytes = 0L; var delays = 0L; var since = System.currentTimeMillis()
                while (true) {
                    val length = input.readInt()
                    if (length < 13 || length > 16 shl 20) throw IOException("Bad frame")
                    val flags = input.readByte().toInt()
                    val captured = input.readLong()
                    val w = input.readUnsignedShort(); val h = input.readUnsignedShort()
                    val data = ByteArray(length - 13).also { input.readFully(it) }
                    if (flags == 4) {
                        if (sound) (player ?: SoundPlayer().also { player = it }).play(data, captured)
                        continue
                    }
                    if (flags == 2) {
                        runCatching { JSONObject(String(data)) }.getOrNull()?.let { withContext(Dispatchers.Main) { onWords(it) } }
                        continue
                    }
                    // It arrived. The Mac paces itself by this, not by when the decoder shows it, which can be a frame later.
                    send(Input("got", c = captured))
                    val key = flags == 1
                    if (codec != null && size != (w to h) && key && flexible && w <= most.first && h <= most.second) {
                        // The Mac sends smaller frames while a lot moves. This decoder takes the new size from the key frame, without a restart.
                        size = w to h
                        withContext(Dispatchers.Main) { onSize(w, h) }
                    }
                    if (codec == null || size != (w to h)) {
                        if (!key) continue
                        codec?.let { it.stop(); it.release() }
                        slots.clear()
                        size = w to h
                        withContext(Dispatchers.Main) { onSize(w, h) }
                        codec = decoder().apply {
                            // Each frame goes on screen the moment it's decoded, and the Mac hears that it arrived.
                            setCallback(object : MediaCodec.Callback() {
                                override fun onInputBufferAvailable(codec: MediaCodec, index: Int) { slots.offer(index) }
                                override fun onOutputBufferAvailable(codec: MediaCodec, index: Int, info: MediaCodec.BufferInfo) {
                                    runCatching { codec.releaseOutputBuffer(index, true) }
                                    shown.incrementAndGet()
                                    send(Input("ack", c = info.presentationTimeUs / 1000))
                                }
                                override fun onError(codec: MediaCodec, e: MediaCodec.CodecException) { Log.w("Screen", "Decoder", e) }
                                override fun onOutputFormatChanged(codec: MediaCodec, format: MediaFormat) {}
                            }, callbacks)
                            flexible = codecInfo.getCapabilitiesForType(MediaFormat.MIMETYPE_VIDEO_AVC).isFeatureSupported(android.media.MediaCodecInfo.CodecCapabilities.FEATURE_AdaptivePlayback)
                            // Also tall enough for a single window that fills the whole picture, so switching needs no restart.
                            most = maxOf(w, width) to maxOf(h, maxOf(w, width) * 4 / 5)
                            Log.i("Screen", "Decoder changes size by itself: $flexible, up to $most")
                            configure(MediaFormat.createVideoFormat(MediaFormat.MIMETYPE_VIDEO_AVC, w, h).apply {
                                if (flexible) { setInteger(MediaFormat.KEY_MAX_WIDTH, most.first); setInteger(MediaFormat.KEY_MAX_HEIGHT, most.second) }
                                setInteger(MediaFormat.KEY_LOW_LATENCY, 1)
                                setInteger(MediaFormat.KEY_PRIORITY, 0)
                                setInteger(MediaFormat.KEY_OPERATING_RATE, Short.MAX_VALUE.toInt())
                            }, surface, null, 0)
                            start()
                        }
                    }
                    val decoder = codec!!
                    // Never skip one: every frame builds on the one before, so the picture would stay broken until the next key frame.
                    val slot = slots.poll(2, java.util.concurrent.TimeUnit.SECONDS) ?: throw IllegalStateException("The decoder stopped")
                    decoder.getInputBuffer(slot)!!.apply { clear(); put(data) }
                    decoder.queueInputBuffer(slot, 0, data.size, captured * 1000, if (key) MediaCodec.BUFFER_FLAG_KEY_FRAME else 0)
                    frames++; bytes += length + 4; delays += System.currentTimeMillis() - captured
                    val now = System.currentTimeMillis()
                    if (now - since >= 1000) {
                        val stats = ScreenStats((shown.getAndSet(0) * 1000 / (now - since)).toInt(), delays / frames, (bytes * 8 / (now - since)).toInt(), w, h)
                        Log.i("Screen", stats.toString())
                        withContext(Dispatchers.Main) { onStats(stats) }
                        frames = 0; bytes = 0; delays = 0; since = now
                    }
                }
            } catch (e: CancellationException) {
                throw e
            } catch (e: IOException) {
                if (result == null) result = "The connection to your Mac’s screen dropped."
            } catch (e: IllegalStateException) {
                result = "The picture couldn’t be shown."
                Log.w("Screen", "Decoder", e)
            } finally {
                runCatching { codec?.stop() }; runCatching { codec?.release() }
                inputs.close()
                callbacks.looper.quitSafely()
                player?.close(); player = null
            }
        }
        try { reader.join() } finally { withContext(NonCancellable + Dispatchers.IO) { runCatching { socket.close() } } }
        result
    }

    private val callbacks = android.os.Handler(android.os.HandlerThread("screen").apply { start() }.looper)

    /** The phone's low-latency decoder when it has one, which hands each frame back as soon as it's ready. */
    private fun decoder(): MediaCodec {
        val name = android.media.MediaCodecList(android.media.MediaCodecList.REGULAR_CODECS).codecInfos
            .filter { !it.isEncoder && it.supportedTypes.any { t -> t.equals(MediaFormat.MIMETYPE_VIDEO_AVC, true) } && it.isHardwareAccelerated }
            .let { all -> all.firstOrNull { "low_latency" in it.name } ?: all.firstOrNull { it.getCapabilitiesForType(MediaFormat.MIMETYPE_VIDEO_AVC).isFeatureSupported(android.media.MediaCodecInfo.CodecCapabilities.FEATURE_LowLatency) } }
            ?.name
        Log.i("Screen", "Decoder ${name ?: "default"}")
        return if (name != null) MediaCodec.createByCodecName(name) else MediaCodec.createDecoderByType(MediaFormat.MIMETYPE_VIDEO_AVC)
    }

    private suspend fun write(socket: Socket) = withContext(Dispatchers.IO) {
        val out = socket.getOutputStream()
        try {
            for (first in inputs) out.apply { write(batch(first).toByteArray()); flush() }
        } catch (_: IOException) { }
    }

    private fun batch(first: Input): String {
        val text = StringBuilder()
        var current = first
        while (true) {
            val next = inputs.tryReceive().getOrNull() ?: break
            if (next.t == current.t && (next.t == "move" || next.t == "scroll")) current = current.copy(x = current.x + next.x, y = current.y + next.y)
            else { text.append(current.json()).append('\n'); current = next }
        }
        return text.append(current.json()).append('\n').toString()
    }

    private fun readHead(stream: BufferedInputStream): String {
        val bytes = java.io.ByteArrayOutputStream()
        var tail = 0
        while (true) {
            val b = stream.read()
            if (b < 0) throw IOException("Closed")
            bytes.write(b)
            tail = (tail shl 8) or b
            if (tail == 0x0D0A0D0A) return bytes.toString(Charsets.UTF_8.name())
            if (bytes.size() > 16_384) throw IOException("Bad response")
        }
    }
}

/**
 * Keeps the Mac's sound smooth over a jumpy network, the way music apps do: decoded sound waits here a little before it's played,
 * so a piece that arrives late still arrives in time. If the network is jumpier than that, the wait grows by itself, and it shrinks
 * again slowly while all is well, so sound stays close to the picture. Running dry fades out instead of clicking.
 * Pure logic: [now] is in milliseconds, and pieces are 16-bit stereo at 48 kHz.
 */
class SoundBuffer(var target: Int = 100) {
    private val pieces = ArrayDeque<ByteArray>()
    private var bytes = 0
    private var waiting = true
    private var calmSince = 0L
    var gaps = 0
        private set
    var dropped = 0
        private set

    val queuedMs: Int get() = bytes / BYTES_PER_MS

    fun put(pcm: ByteArray, now: Long) {
        if (pcm.isEmpty()) return
        pieces.addLast(pcm); bytes += pcm.size
        // Far behind, after the network stalled and then caught up all at once: skip ahead so sound doesn't trail the picture.
        if (queuedMs > target + CATCH_UP) {
            while (queuedMs > target + 40 && pieces.size > 1) { bytes -= pieces.removeFirst().size; dropped++ }
            pieces.first().let { fade(it, up = true) }
        }
    }

    /**
     * The next piece to play, or null to wait a moment. [ahead] is how many milliseconds the speaker still has to play.
     * The last piece is held back while the speaker has enough, because one more may arrive to follow it.
     */
    fun take(now: Long, ahead: Int): ByteArray? {
        if (waiting) {
            if (queuedMs + ahead < target) return null
            waiting = false
            calmSince = now
            return pop().also { fade(it, up = true) }
        }
        if (pieces.isEmpty()) {
            if (ahead < 5) waiting = true     // ran dry without warning, which only a stall in this phone causes
            return null
        }
        if (pieces.size == 1 && ahead >= HOLD) return null
        if (now - calmSince > CALM && target > MIN) { target = max(MIN, target - 10); calmSince = now }
        val piece = pop()
        if (pieces.isEmpty()) {
            // The speaker is about to run dry: fade this one out, wait longer from now on, and refill before playing on.
            fade(piece, up = false)
            gaps++
            target = min(MAX, target + 40)
            waiting = true
        }
        return piece
    }

    private fun pop(): ByteArray = pieces.removeFirst().also { bytes -= it.size }

    companion object {
        const val BYTES_PER_MS = 48 * 4
        const val MIN = 80
        const val MAX = 400
        const val CALM = 15_000L
        const val CATCH_UP = 250
        const val HOLD = 15

        /** Ramps a piece in place, so starting or stopping is a soft edge rather than a click. */
        fun fade(pcm: ByteArray, up: Boolean) {
            val frames = pcm.size / 4
            if (frames == 0) return
            for (f in 0 until frames) {
                val gain = if (up) f.toFloat() / frames else 1f - f.toFloat() / frames
                for (c in 0..1) {
                    val i = f * 4 + c * 2
                    val v = ((pcm[i].toInt() and 0xFF) or (pcm[i + 1].toInt() shl 8)).toShort()
                    val out = (v * gain).toInt()
                    pcm[i] = (out and 0xFF).toByte(); pcm[i + 1] = ((out shr 8) and 0xFF).toByte()
                }
            }
        }
    }
}

/**
 * Plays the Mac's sound: Opus decoded by the phone, held briefly in a [SoundBuffer], then written to the speaker by its own thread.
 * No piece is dropped on the way in. Packets wait for a free decoder slot instead.
 */
class SoundPlayer {
    private val thread = android.os.HandlerThread("sound").apply { start() }
    private val lock = Object()
    private val free = ArrayDeque<Int>()
    private val incoming = ArrayDeque<Pair<ByteArray, Long>>()
    private val buffer = SoundBuffer()
    @Volatile private var running = true
    private var played = 0
    private val track = android.media.AudioTrack.Builder()
        .setAudioAttributes(android.media.AudioAttributes.Builder().setUsage(android.media.AudioAttributes.USAGE_MEDIA).setContentType(android.media.AudioAttributes.CONTENT_TYPE_MUSIC).build())
        .setAudioFormat(android.media.AudioFormat.Builder().setSampleRate(48_000).setChannelMask(android.media.AudioFormat.CHANNEL_OUT_STEREO).setEncoding(android.media.AudioFormat.ENCODING_PCM_16BIT).build())
        .setBufferSizeInBytes(maxOf(2 * android.media.AudioTrack.getMinBufferSize(48_000, android.media.AudioFormat.CHANNEL_OUT_STEREO, android.media.AudioFormat.ENCODING_PCM_16BIT), 40 * SoundBuffer.BYTES_PER_MS))
        .setTransferMode(android.media.AudioTrack.MODE_STREAM).build()
    private val codec: MediaCodec = MediaCodec.createDecoderByType(MediaFormat.MIMETYPE_AUDIO_OPUS).apply {
        setCallback(object : MediaCodec.Callback() {
            override fun onInputBufferAvailable(codec: MediaCodec, index: Int) {
                val next = synchronized(lock) { incoming.removeFirstOrNull() ?: run { free.addLast(index); null } }
                if (next != null) feed(index, next.first, next.second)
            }
            override fun onOutputBufferAvailable(codec: MediaCodec, index: Int, info: MediaCodec.BufferInfo) {
                runCatching {
                    val pcm = ByteArray(info.size)
                    codec.getOutputBuffer(index)?.let { it.position(info.offset); it.get(pcm) }
                    codec.releaseOutputBuffer(index, false)
                    synchronized(lock) { buffer.put(pcm, android.os.SystemClock.uptimeMillis()); lock.notifyAll() }
                }
            }
            override fun onError(codec: MediaCodec, e: MediaCodec.CodecException) { Log.w("Screen", "Sound", e) }
            override fun onOutputFormatChanged(codec: MediaCodec, format: MediaFormat) {}
        }, android.os.Handler(thread.looper))
        // Opus needs its header and two timings before the first packet. The Mac's encoder uses the standard 312 samples of delay.
        fun le(bytes: Int, value: Long) = java.nio.ByteBuffer.allocate(bytes).order(java.nio.ByteOrder.LITTLE_ENDIAN).apply { if (bytes == 8) putLong(value) else putShort(value.toShort()) }.array()
        val head = "OpusHead".toByteArray() + byteArrayOf(1, 2) + le(2, 312) + java.nio.ByteBuffer.allocate(4).order(java.nio.ByteOrder.LITTLE_ENDIAN).putInt(48_000).array() + le(2, 0) + byteArrayOf(0)
        configure(MediaFormat.createAudioFormat(MediaFormat.MIMETYPE_AUDIO_OPUS, 48_000, 2).apply {
            setByteBuffer("csd-0", java.nio.ByteBuffer.wrap(head))
            setByteBuffer("csd-1", java.nio.ByteBuffer.wrap(le(8, 312L * 1_000_000_000 / 48_000)))
            setByteBuffer("csd-2", java.nio.ByteBuffer.wrap(le(8, 80_000_000)))
        }, null, null, 0)
        start()
    }

    private val speaker = Thread({
        android.os.Process.setThreadPriority(android.os.Process.THREAD_PRIORITY_URGENT_AUDIO)
        track.play()
        var written = 0L
        while (running) {
            val ahead = ((written - (track.playbackHeadPosition.toLong() and 0xFFFFFFFFL)) / 48).toInt().coerceAtLeast(0)
            val piece = synchronized(lock) {
                buffer.take(android.os.SystemClock.uptimeMillis(), ahead) ?: run { runCatching { lock.wait(4) }; null }
            } ?: continue
            if (track.write(piece, 0, piece.size, android.media.AudioTrack.WRITE_BLOCKING) < 0) break
            written += piece.size / 4
            if (++played % 500 == 0) synchronized(lock) {
                Log.i("Screen", "Sound: $played pieces played, ${buffer.gaps} gaps, ${buffer.dropped} skipped, waits ${buffer.target} ms")
            }
        }
    }, "speaker").apply { start() }

    private fun feed(slot: Int, opus: ByteArray, captured: Long) {
        runCatching {
            codec.getInputBuffer(slot)!!.apply { clear(); put(opus) }
            codec.queueInputBuffer(slot, 0, opus.size, captured * 1000, 0)
        }
    }

    fun play(opus: ByteArray, captured: Long) {
        val slot = synchronized(lock) {
            free.removeFirstOrNull() ?: run {
                incoming.addLast(opus to captured)
                if (incoming.size > 50) incoming.removeFirst()     // a decoder that stopped: don't hold more than a second
                null
            }
        }
        if (slot != null) feed(slot, opus, captured)
    }

    fun close() {
        running = false
        synchronized(lock) { lock.notifyAll() }
        runCatching { track.pause(); track.flush() }
        speaker.join(200)
        runCatching { codec.stop() }; runCatching { codec.release() }
        runCatching { track.stop() }; runCatching { track.release() }
        thread.quitSafely()
    }
}

/**
 * A Mac trackpad on glass. Positions are in pixels, times in milliseconds, and [dp] is pixels per dp.
 * One finger moves the pointer, faster when you move faster. Tap clicks, and quick taps double and triple click.
 * Two fingers scroll, and a two-finger tap is a right click. Three fingers swipe between spaces, or up to Mission Control.
 * Rest one finger to pick something up: it stays held until the next tap, so you can lift and slide again.
 */
class Trackpad(private val dp: Float, private val emit: (Input) -> Unit) {
    var locked = false
        private set
    /** Set when a gesture ends in a quick two-finger scroll, so the page can glide on. Pixels per millisecond. */
    var onFling: (Double, Double) -> Unit = { _, _ -> }
    var onFeel: (Feel) -> Unit = {}

    enum class Feel { Tap, Hold, Swipe }

    private class Finger(var x: Float, var y: Float, var t: Long)
    private val fingers = mutableMapOf<Long, Finger>()
    private var start = 0L
    private var most = 0
    private var travel = 0f
    private var held = false
    private var lockedNow = false
    private var swiped = false
    private var swipeX = 0f
    private var swipeY = 0f
    private var scrolled = false
    private var vx = 0.0
    private var vy = 0.0
    private var lastTap = -10_000L
    private var taps = 0
    private var fromTap = false

    private val slop = 7f
    private val holdAfter = 450L

    fun down(id: Long, x: Float, y: Float, t: Long) {
        if (fingers.isEmpty()) {
            start = t; most = 0; travel = 0f; swiped = false; swipeX = 0f; swipeY = 0f; scrolled = false; vx = 0.0; vy = 0.0; lockedNow = false
            fromTap = !locked && taps == 1 && t - lastTap < 280
        }
        fingers[id] = Finger(x, y, t)
        most = max(most, fingers.size)
    }

    fun move(id: Long, x: Float, y: Float, t: Long) {
        val finger = fingers[id] ?: return
        val dx = (x - finger.x) / dp
        val dy = (y - finger.y) / dp
        val dt = max(1L, t - finger.t)
        finger.x = x; finger.y = y; finger.t = t
        travel += hypot(dx, dy) / fingers.size
        when {
            fingers.size == 1 && most == 1 -> {
                if (travel < slop && !held && !locked) return
                if (fromTap && !held) { emit(Input("down")); held = true; fromTap = false }
                val speed = hypot(dx, dy) / dt
                val gain = 1.25 * (1.0 + 1.8 * min(speed / 1.0, 1.6))
                emit(Input("move", dx * gain, dy * gain))
            }
            fingers.size == 2 && !swiped -> {
                if (travel < slop && !scrolled) return
                scrolled = true
                val sx = dx * 2.2 / 2
                val sy = dy * 2.2 / 2
                emit(Input("scroll", sx, sy))
                vx = 0.7 * vx + 0.3 * (sx * 2 / dt); vy = 0.7 * vy + 0.3 * (sy * 2 / dt)
            }
            fingers.size >= 3 -> {
                swipeX += dx / fingers.size; swipeY += dy / fingers.size
                if (!swiped && hypot(swipeX, swipeY) > 40) {
                    swiped = true
                    emit(when {
                        abs(swipeY) > abs(swipeX) && swipeY < 0 -> Input.key(126, "ctrl")     // Mission Control
                        abs(swipeY) > abs(swipeX) -> Input.key(125, "ctrl")                    // windows of this app
                        swipeX < 0 -> Input.key(124, "ctrl")                                   // the space to the right
                        else -> Input.key(123, "ctrl")
                    })
                    onFeel(Feel.Swipe)
                }
            }
        }
    }

    /** Call while one finger rests, so a long press can pick something up. */
    fun tick(t: Long) {
        if (fingers.size == 1 && most == 1 && !held && !locked && travel < slop && t - start >= holdAfter) {
            emit(Input("down")); held = true; locked = true; lockedNow = true
            onFeel(Feel.Hold)
        }
    }

    fun up(id: Long, t: Long) {
        if (fingers.remove(id) == null || fingers.isNotEmpty()) return
        val quick = travel < slop && t - start < 300
        when {
            locked && !lockedNow && quick && most == 1 -> { emit(Input("up")); held = false; locked = false; onFeel(Feel.Tap) }
            locked -> Unit                                     // still holding it: lift and slide again
            held -> { emit(Input("up")); held = false }        // tap, then drag
            quick && !swiped && most == 1 -> {
                taps = if (t - lastTap < 350) min(taps + 1, 3) else 1
                lastTap = t
                emit(Input.click(count = taps))
                onFeel(Feel.Tap)
            }
            quick && !swiped && most == 2 -> { taps = 0; emit(Input.click(right = true)); onFeel(Feel.Tap) }
            scrolled && hypot(vx, vy) > 0.25 -> onFling(vx, vy)
        }
    }

    fun cancel() { fingers.clear(); if (held && !locked) { emit(Input("up")); held = false } }
}

/** A key on the Mac keyboard. [code] is the Mac's key code, the same whatever the layout. */
data class KeyDef(
    val label: String, val code: Int = -1, val upper: String? = null, val width: Float = 1f,
    val mod: String? = null, val media: String? = null, val glyph: Glyph? = null, val mods: List<String> = emptyList(),
    val repeats: Boolean = false, val caps: Boolean = false, val small: Boolean = false,
    /** Drawn as a bare icon, like the top row of a MacBook keyboard. */
    val bare: Boolean = false,
    /** Switches the cover screen's keyboard between letters and symbols. */
    val layer: Boolean = false,
)

enum class Glyph { Mic, Return, More, Keyboard, Trackpad, Search, Mission, Apps, BrightDown, BrightUp, Previous, Play, Next, Mute, VolumeDown, VolumeUp, Hide, Show, Close, Fit, Lock }

/** The Mac's ANSI keyboard, every row 14.5 keys wide like the real one. */
object MacLayout {
    private fun row(text: String, codes: List<Int>, uppers: String? = null) = text.mapIndexed { i, c -> KeyDef(c.toString(), codes[i], uppers?.getOrNull(i)?.toString()) }

    val function = listOf(
        KeyDef("esc", 53, width = 1.5f, small = true, bare = true),
        KeyDef("", media = "brightnessDown", glyph = Glyph.BrightDown, width = 1.3f, bare = true), KeyDef("", media = "brightnessUp", glyph = Glyph.BrightUp, width = 1.3f, bare = true),
        KeyDef("", 126, glyph = Glyph.Mission, mods = listOf("ctrl"), width = 1.3f, bare = true), KeyDef("", 49, glyph = Glyph.Search, mods = listOf("cmd"), width = 1.3f, bare = true),
        KeyDef("", media = "previous", glyph = Glyph.Previous, width = 1.3f, bare = true), KeyDef("", media = "play", glyph = Glyph.Play, width = 1.3f, bare = true),
        KeyDef("", media = "next", glyph = Glyph.Next, width = 1.3f, bare = true), KeyDef("", media = "mute", glyph = Glyph.Mute, width = 1.3f, bare = true),
        KeyDef("", media = "volumeDown", glyph = Glyph.VolumeDown, width = 1.3f, bare = true), KeyDef("", media = "volumeUp", glyph = Glyph.VolumeUp, width = 1.3f, bare = true),
    )
    val rows = listOf(
        row("`1234567890-=", listOf(50, 18, 19, 20, 21, 23, 22, 26, 28, 25, 29, 27, 24), "~!@#$%^&*()_+") + KeyDef("delete", 51, width = 1.5f, repeats = true, small = true),
        listOf(KeyDef("tab", 48, width = 1.5f, small = true)) + row("qwertyuiop[]\\", listOf(12, 13, 14, 15, 17, 16, 32, 34, 31, 35, 33, 30, 42), "QWERTYUIOP{}|"),
        listOf(KeyDef("caps lock", width = 1.75f, caps = true, small = true)) + row("asdfghjkl;'", listOf(0, 1, 2, 3, 5, 4, 38, 40, 37, 41, 39), "ASDFGHJKL:\"") + KeyDef("return", 36, width = 1.75f, small = true),
        listOf(KeyDef("shift", width = 2.25f, mod = "shift", small = true)) + row("zxcvbnm,./", listOf(6, 7, 8, 9, 11, 45, 46, 43, 47, 44), "ZXCVBNM<>?") + KeyDef("shift", width = 2.25f, mod = "shift", small = true),
    )
    val bottom = listOf(
        KeyDef("⌃", mod = "ctrl"), KeyDef("⌥", mod = "opt"), KeyDef("⌘", mod = "cmd", width = 1.25f),
        KeyDef(" ", 49, width = 6f, repeats = true),
        KeyDef("⌘", mod = "cmd", width = 1.25f), KeyDef("⌥", mod = "opt"),
    )
    // The cover screen's keyboard: four rows, each 11 keys wide.
    private val bottomCompact = { toggle: String -> listOf(KeyDef(toggle, width = 1.5f, layer = true, small = true), KeyDef("⌃", mod = "ctrl"), KeyDef("⌥", mod = "opt"),
        KeyDef("⌘", mod = "cmd", width = 1.25f), KeyDef(" ", 49, width = 4f, repeats = true), KeyDef("return", 36, width = 2.25f, small = true)) }
    val compactLetters = listOf(
        listOf(KeyDef("⇥", 48)) + row("qwertyuiop", listOf(12, 13, 14, 15, 17, 16, 32, 34, 31, 35)),
        listOf(KeyDef("⇪", width = 2f, caps = true)) + row("asdfghjkl", listOf(0, 1, 2, 3, 5, 4, 38, 40, 37)),
        listOf(KeyDef("⇧", width = 1.5f, mod = "shift")) + row("zxcvbnm", listOf(6, 7, 8, 9, 11, 45, 46)) + KeyDef("⌫", 51, width = 2.5f, repeats = true),
        bottomCompact("123"),
    )
    val compactSymbols = listOf(
        listOf(KeyDef("⇥", 48)) + row("1234567890", listOf(18, 19, 20, 21, 23, 22, 26, 28, 25, 29), "!@#$%^&*()"),
        listOf(KeyDef("esc", 53, small = true)) + row("-=[]\\;'`,.", listOf(27, 24, 33, 30, 42, 41, 39, 50, 43, 47), "_+{}|:\"~<>"),
        listOf(KeyDef("⇧", width = 1.5f, mod = "shift"), KeyDef("/", 44, upper = "?"), KeyDef("←", 123, width = 1.4f, repeats = true), KeyDef("↓", 125, width = 1.4f, repeats = true),
            KeyDef("↑", 126, width = 1.4f, repeats = true), KeyDef("→", 124, width = 1.4f, repeats = true), KeyDef("⌫", 51, width = 2.9f, repeats = true)),
        bottomCompact("ABC"),
    )

    val left = KeyDef("←", 123, repeats = true)
    val up = KeyDef("↑", 126, repeats = true)
    val down = KeyDef("↓", 125, repeats = true)
    val right = KeyDef("→", 124, repeats = true)
}

/**
 * Modifiers work three ways, as on a phone: hold one while pressing a key, tap it once for the next key,
 * or tap it twice to keep it on until it's tapped again.
 */
class Keys(private val emit: (Input) -> Unit) {
    var latched by mutableStateOf(setOf<String>()); private set
    var locked by mutableStateOf(setOf<String>()); private set
    var held by mutableStateOf(setOf<String>()); private set
    var caps by mutableStateOf(false); private set
    private var chorded = setOf<String>()
    private val lastTap = mutableMapOf<String, Long>()

    fun isOn(mod: String) = mod in latched || mod in locked || mod in held
    val shifted get() = isOn("shift") != caps

    fun modDown(mod: String) { held = held + mod }

    fun modUp(mod: String, t: Long) {
        held = held - mod
        if (mod in chorded) { chorded = chorded - mod; return }
        when {
            mod in locked -> locked = locked - mod
            mod in latched && t - (lastTap[mod] ?: 0) < 400 -> { latched = latched - mod; locked = locked + mod }
            mod in latched -> latched = latched - mod
            else -> latched = latched + mod
        }
        lastTap[mod] = t
    }

    fun toggleCaps() { caps = !caps }

    fun press(key: KeyDef) {
        val on = latched + locked + held
        chorded = chorded + held
        when {
            key.media != null -> emit(Input("media", s = key.media))
            key.code >= 0 -> {
                val letter = key.label.length == 1 && key.label[0].isLetter()
                val mods = (key.mods + on + if (caps && letter && "shift" !in on) listOf("shift") else emptyList()).distinct()
                emit(Input.key(key.code, *mods.toTypedArray()))
            }
        }
        if (latched.isNotEmpty()) latched = emptySet()      // a new value would redraw every key
    }
}
