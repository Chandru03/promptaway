package com.promptaway.android

import java.io.File
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class LogicTest {
    private fun said(id: String, text: String) = Item(id, "assistant", text, null, null, false)

    @Test fun pairingLinks() {
        assertEquals(PairLink("100.101.1.2", 4587, "abcdefgh1"), PairLink.parse(" http://100.101.1.2:4587/pair#pair=abcdefgh1 "))
        assertEquals("192.168.1.5", PairLink.parse("promptaway://pair?link=http%3A%2F%2F192.168.1.5%3A4587%2Fpair%23pair%3Dabcdefgh1")?.host)
        assertNull("internet addresses are refused", PairLink.parse("http://8.8.8.8:4587/pair#pair=abcdefgh1"))
        assertNull("lookalike names are refused", PairLink.parse("http://ts.net.evil.example/pair#pair=abcdefgh1"))
        assertNull(PairLink.parse("https://example.com"))
        assertNull(PairLink.parse("http://192.168.1.5:4587/pair"))
        assertNull(PairLink.parse(""))
    }

    @Test fun networks() {
        assertTrue(PairLink.isTailscale("100.64.0.1") && !PairLink.isTailscale("100.128.0.1") && !PairLink.isTailscale("100.63.0.1"))
        assertTrue(PairLink.isLocalNetwork("172.31.0.1") && !PairLink.isLocalNetwork("172.32.0.1"))
        assertFalse("Tailscale needs no local network permission", PairLink.isLocalNetwork("100.101.1.2"))
        assertFalse(PairLink.isPrivate("300.1.1.1") || PairLink.isPrivate("1.2.3") || PairLink.isPrivate("localhost.evil"))
    }

    @Test fun savedMessageReplacesLiveText() {
        var talk = Conversation().drafted(true, "").drafted(false, "Hello wor")
        assertTrue(talk.isWriting)
        talk = talk.added(listOf(said("1", "Hello world")))
        assertEquals(listOf("1"), talk.rows.map { it.key })
        talk = talk.drafted(false, "ld")
        assertEquals("late live text is dropped", listOf("1"), talk.rows.map { it.key })
        talk = talk.drafted(true, "").drafted(false, "Next")
        assertEquals(listOf("1", "draft"), talk.rows.map { it.key })
    }

    @Test fun lateDraftOfSavedMessageIsHidden() {
        val talk = Conversation().added(listOf(said("1", "Hello world"))).drafted(true, "Hello world")
        assertFalse(talk.isWriting)
    }

    @Test fun loadingKeepsLiveMessagesOnceAndInOrder() {
        val talk = Conversation().added(listOf(said("2", "b"), said("3", "c"))).loaded(listOf(said("1", "a"), said("2", "b")))
        assertEquals(listOf("1", "2", "3"), talk.rows.map { it.key })
        assertEquals(3, talk.added(listOf(said("3", "c"))).rows.size)
    }

    @Test fun resultsJoinTheirTool() {
        val tool = Item("t", "tool", "ls", "Bash", "x", false)
        val before = Conversation().added(listOf(tool))
        assertNull((before.rows.single() as Line.Step).result)
        val step = before.added(listOf(Item("r", "result", "nope", null, "x", true))).rows.single() as Line.Step
        assertTrue(step.failed && step.result == "nope")
    }

    @Test fun halfWrittenBoldLooksRight() {
        fun live(text: String) = ((Conversation().drafted(true, text).rows.single() as Line.Claude).blocks.single() as Block.Paragraph).spans
        assertEquals(listOf(Span("a "), Span("Barcod", bold = true)), live("a **Barcod"))
        assertEquals("a", live("a **").joinToString("") { it.text }.trim())
        assertEquals(listOf(Span("a "), Span("b", bold = true), Span(" c")), live("a **b** c"))
    }

    @Test fun readsThePairingCodeFromACameraFrame() {
        val link = "http://100.101.1.2:4587/pair#pair=abcdefghijklmnopqrstuvwxyz0123456789_-ABCDE"
        val code = com.google.zxing.qrcode.QRCodeWriter().encode(link, com.google.zxing.BarcodeFormat.QR_CODE, 300, 300)
        val stride = 704
        val frame = ByteArray(stride * 480) { 120 }
        // On its side, off centre and dim, with padding after each row, as cameras deliver it.
        for (x in 0 until 300) for (y in 0 until 300) frame[(100 + x) * stride + 250 + (299 - y)] = if (code[x, y]) 40 else 190.toByte()
        assertEquals("100.101.1.2", PairLink.parse(decodeQr(frame, stride, 640, 480)!!)?.host)
        assertNull(decodeQr(ByteArray(stride * 480), stride, 640, 480))
    }

    @Test fun closedSessionsAreMarked() {
        val state = Wire.state(org.json.JSONObject("""{"editorConnected":true,"sessions":[{"id":"a","promptMode":"direct","closed":true},{"id":"b","promptMode":"direct"}]}"""))
        assertEquals(listOf(true, false), state.sessions.map { it.closed })
        assertEquals(true, state.editorConnected)
    }

    @Test fun markdown() {
        val blocks = Markdown.parse("# Title\nOne **bold** and `code`\nmore\n\n- a\n  still a\n- b\n1. c\n\n| A | B |\n|---|---|\n| 1 | 2 |\n\n```swift\nlet x = 1\n\n- not a list\n```\nend https://x.dev/a")
        assertEquals(listOf("Heading", "Paragraph", "Point", "Point", "Point", "Table", "Code", "Paragraph"), blocks.map { it::class.simpleName })
        val spans = (blocks[1] as Block.Paragraph).spans
        assertTrue(spans[1].bold && spans[1].text == "bold" && spans[3].code)
        assertEquals("a still a", (blocks[2] as Block.Point).spans.joinToString("") { it.text })
        assertEquals("let x = 1\n\n- not a list", (blocks[6] as Block.Code).text)
        assertEquals("https://x.dev/a", (blocks[7] as Block.Paragraph).spans.last().link)
        assertEquals("an unfinished code block still shows", listOf(Block.Code("half")), Markdown.parse("```\nhalf"))
    }

    @Test fun wire() {
        val state = Wire.state(JSONObject("""{"macName":"M","readiness":{"awake":true},"sessions":[{"id":"1","title":"t","status":"brandNew","promptMode":"brandNew"}],
            "approvals":[{"id":"1:a","sessionId":"1","tool":"AskUserQuestion","detail":"","questions":[{"question":"Tea?","multiSelect":false,"options":[{"label":"Yes","description":null}]}]}]}"""))
        assertTrue(state.readiness.awake && !state.readiness.power)
        fun condition(json: String) = Wire.state(JSONObject(json)).condition
        assertEquals("Lid closed. Battery 45%", condition("""{"readiness":{"awake":true},"battery":45,"lidClosed":true}"""))
        assertEquals("Lid closed. Battery 14%, sleeps soon", condition("""{"readiness":{"awake":true},"battery":14,"lidClosed":true}"""))
        assertEquals("Lid closed, still awake", condition("""{"readiness":{"awake":true,"power":true},"battery":80,"lidClosed":true}"""))
        assertEquals("On battery, 45%", condition("""{"readiness":{"awake":true},"battery":45}"""))
        assertEquals("Running on battery", condition("""{"readiness":{"awake":true}}"""))
        assertEquals("unknown modes can't be prompted", PromptMode.Blocked, state.sessions.single().mode)
        assertNull(state.sessions.single().error)
        assertNull(state.approvals.single().questions!!.single().choices.single().description)
        assertNull(Wire.event("""{"type":"future"}"""))
        assertEquals(Event.Ping, Wire.event("""{"type":"ping"}"""))
    }

    @Test fun waitingPromptsAndMoving() {
        val state = Wire.state(JSONObject("""{"sessions":[{"id":"a","promptMode":"direct","canBackground":true,"queue":[{"id":"q1","text":"first"},{"id":"q2","text":"second","held":"Stopped"}]},
            {"id":"b","promptMode":"copy","move":"ready","note":"Why"},{"id":"c","promptMode":"blocked","move":"brandNew"}]}"""))
        val (a, b, c) = state.sessions
        assertEquals(listOf(Queued("q1", "first", null), Queued("q2", "second", "Stopped")), a.queue)
        assertTrue(a.canBackground && a.move == null && b.move == Move.Ready && b.note == "Why" && b.queue.isEmpty())
        assertNull("an unknown kind of move offers nothing", c.move)
    }

    @Test fun repeatedIdsNeverReachALazyList() {
        val twice = Wire.state(JSONObject("""{"sessions":[{"id":"a","title":"one","queue":[{"id":"q","text":"x"},{"id":"q","text":"x"}]},{"id":"a","title":"two"}],
            "approvals":[{"id":"p","sessionId":"a"},{"id":"p","sessionId":"a"}]}"""))
        assertEquals(listOf("one"), twice.sessions.map { it.title })
        assertEquals(1, twice.sessions.single().queue.size)
        assertEquals(1, twice.approvals.size)
        assertEquals(1, Wire.items(org.json.JSONArray("""[{"id":"i","kind":"user","text":"x"},{"id":"i","kind":"user","text":"x"}]""")).size)
        val talk = Conversation().added(listOf(said("1", "Hello"))).loaded(listOf(said("1", "Hello"), said("2", "Again")))
        assertEquals(listOf("1", "2"), talk.rows.map { it.key })
    }

    private fun asks(id: String, session: String, tool: String = "AskUserQuestion", question: Boolean = true) =
        Approval(id, session, "Title of $session", "p", tool, "secret command", if (question) emptyList() else null)

    @Test fun notificationsSayWhoWaitsAndNeverWhatTheyAsk() {
        assertEquals(null, Alert.of(emptyList()))
        assertEquals(Alert("Title of a", "This agent is waiting for your answer", "An agent is waiting for your answer", "a"), Alert.of(listOf(asks("1", "a"))))
        assertEquals("This agent needs your permission to go on", Alert.of(listOf(asks("1", "a", "Bash", false)))!!.text)
        val several = Alert.of(listOf(asks("1", "a"), asks("2", "b"), asks("3", "b")))!!
        assertEquals("3 questions are waiting", several.title)
        assertEquals("Title of a, Title of b", several.text)
        assertEquals(null, several.session)
        assertEquals("b", Alert.of(listOf(asks("2", "b"), asks("3", "b")))!!.session)
        val mixed = Alert.of(listOf(asks("1", "a"), asks("2", "b", "Bash", false)))!!
        assertEquals("2 requests are waiting", mixed.title)
        assertEquals(false, mixed.toString().contains("secret"))
    }

    private fun runs(id: String, status: String, more: String = "") = """{"id":"$id","title":"Title of $id","status":"$status","promptMode":"direct"$more}"""
    private fun live(vararg sessions: String) = Live.of(Wire.state(JSONObject("""{"sessions":[${sessions.joinToString()}]}""")).sessions)

    @Test fun oneAgentAtAGlance() {
        assertNull(live())
        val one = live(runs("a", "working", ""","workingSince":100.5,"agents":2"""))!!
        assertEquals("Title of a", one.title); assertEquals("Working with 2 agents", one.text)
        assertEquals("the status bar shows the time instead", null, one.chip); assertEquals(100.5, one.since!!, 0.0)
        assertEquals("An agent is working", one.hidden); assertEquals("a", one.session)
        val asking = live(runs("a", "needsYou", ""","workingSince":100"""))!!
        assertEquals("Needs you", asking.chip); assertEquals("Needs you", asking.text)
        assertEquals("a pause between two prompts isn't the end", "Working", live(runs("a", "idle", ""","workingSince":100"""))!!.text)
        val done = live(runs("a", "idle", ""","finishedAt":130,"outcome":"done""""))!!
        assertEquals("Done", done.chip); assertNull(done.since)
        assertEquals("Error", live(runs("a", "idle", ""","finishedAt":130,"outcome":"failed""""))!!.chip)
    }

    @Test fun severalAgentsAtAGlance() {
        val all = live(runs("a", "idle", ""","finishedAt":9,"outcome":"done""""), runs("b", "working", ""","workingSince":50"""), runs("c", "needsYou", ""","workingSince":40"""), runs("d", "working", ""","workingSince":60"""))!!
        assertEquals("1 needs you, 2 working", all.title)
        assertEquals("Needs you: Title of c\nWorking: Title of b, Title of d", all.text)
        assertEquals(listOf(Live.Part.NeedsYou, Live.Part.Working, Live.Part.Working, Live.Part.Done), all.parts)
        assertEquals("tapping opens the one that waits", "c", all.session); assertEquals(40.0, all.since!!, 0.0)
        assertFalse("the locked screen names no session", all.hidden.contains("Title"))
        val busy = live(runs("a", "working"), runs("b", "idle"))!!
        assertEquals("Working: Title of a\nFinished: Title of b", busy.text)
        assertEquals("Working: Title of a\nEnded: Title of b (error)", live(runs("a", "working"), runs("b", "idle", ""","outcome":"failed""""))!!.text)
        assertEquals("An agent stopped with an error", live(runs("a", "idle", ""","outcome":"failed""""))!!.hidden)
        assertEquals("Title of a (error), Title of b", live(runs("b", "idle", ""","outcome":"done""""), runs("a", "idle", ""","outcome":"failed""""))!!.text)
        assertEquals("1 working, 1 finished", busy.title); assertEquals("1 working", busy.chip); assertNull(busy.session)
        assertEquals("Both agents have finished", live(runs("a", "idle"), runs("b", "idle"))!!.title)
        assertEquals("the title already says they work", "Title of a, Title of b", live(runs("a", "working"), runs("b", "working"))!!.text)
    }

    /** The names in values/bots.xml, which scripts/make-bots.py writes. */
    private val pictures = Regex("<array name=\"bots_moving\">(.*?)</array>", RegexOption.DOT_MATCHES_ALL).find(File("src/main/res/values/bots.xml").readText())!!.groupValues[1]
        .let { Regex("<item>(?:@drawable/)?(.*?)</item>").findAll(it).map { m -> m.groupValues[1] }.toList() }

    @Test fun botsShowWhatTheAgentsDo() {
        fun bots(vararg sessions: String) = live(*sessions)!!.let { pictures[Bots.scene(it.parts, it.helpers)] }
        var next = 0
        fun works() = runs("w${next++}", "working")
        fun over(outcome: String) = runs("o${next++}", "idle", ""","outcome":"$outcome"""")
        val asks = runs("b", "needsYou")
        for (n in 1..5) assertEquals("bots_$n", bots(*Array(n) { works() }))
        assertEquals("the title has the number", "bots_5", bots(*Array(9) { works() })); assertEquals("9 agents working", live(*Array(9) { works() })!!.title)
        assertEquals("helpers play along", "bots_3", bots(runs("a", "working", ""","agents":2""")))
        assertEquals("2 agents helping", live(runs("a", "working", ""","agents":2"""))!!.brief); assertEquals("1 agent helping", live(runs("a", "working", ""","agents":1"""))!!.brief)
        assertEquals("but aren't mixed up with sessions", "bots_2", bots(runs("a", "working", ""","agents":2"""), works()))
        assertEquals("bots_need", bots(asks)); assertEquals("bots_need_2_nap", bots(works(), asks, works(), over("done"))); assertEquals("bots_need_error", bots(over("failed"), asks))
        assertEquals("bots_1_nap", bots(works(), over("stopped"))); assertEquals("an error isn't hidden by those that are done", "bots_2_error", bots(works(), works(), over("done"), over("failed")))
        assertEquals("bots_done_1", bots(over("done"))); assertEquals("bots_done_2", bots(over("done"), over("done"))); assertEquals("bots_done_3", bots(*Array(7) { over("done") }))
        assertEquals("bots_error", bots(over("failed"))); assertEquals("bots_errors", bots(over("done"), over("failed"))); assertEquals("bots_stopped", bots(over("stopped")))
        val mixed = live(over("done"), over("failed"))!!
        assertEquals("1 with an error, 1 finished", mixed.title); assertEquals("1 error", mixed.chip); assertEquals("an error isn't called done", "1 error", mixed.brief)
        assertEquals("Error", live(over("failed"))!!.brief); assertEquals("Stopped", live(over("stopped"))!!.brief); assertEquals("2 agents stopped with an error", live(over("failed"), over("failed"))!!.title)
        fun chip(vararg sessions: String) = pictures[Bots.chip(live(*sessions)!!.parts)]
        assertEquals("bots_chip_need", chip(works(), asks)); assertEquals("bots_chip_work", chip(works(), over("failed"))); assertEquals("bots_chip_error", chip(over("failed"), over("done"))); assertEquals("bots_chip_done", chip(over("done"), over("stopped"))); assertEquals("bots_chip_stopped", chip(over("stopped")))
        assertEquals("1 working, 1 with an error", live(works(), over("failed"))!!.title); assertEquals("2 need you", live(asks, runs("c", "needsYou"))!!.chip)
        assertEquals("1 needs you", live(works(), asks)!!.brief); assertEquals("Needs you", live(asks)!!.brief); assertEquals("2 working", live(works(), works())!!.brief)
        assertEquals("Working", live(works())!!.brief); assertEquals("All done", live(over("done"), over("done"))!!.brief); assertEquals("Done", live(over("done"))!!.brief)
    }

    /** One UI's pill gives the row 471 by 125 pixels on a Z Fold 8, and 25 of them stay empty below the bots. Pictures are drawn at 7 pixels for each of theirs, 25 high. */
    @Test fun botsFitSamsungsPill() {
        val parts = Live.Part.entries
        val every = (1..6).flatMap { n -> parts.flatMap { a -> parts.flatMap { b -> parts.map { c -> List(n) { a } + b + c } } } } + parts.map { listOf(it) }
        for (mix in every) for (name in listOf(pictures[Bots.scene(mix)], pictures[Bots.chip(mix)])) assertTrue("$mix has a picture", File("src/main/res/drawable-nodpi/${name}_film.webp").exists())
        for (name in pictures.filter { it.startsWith("bots_") && "chip" !in it }) {
            val head = File("src/main/res/drawable-nodpi/${name}_film.webp").readBytes()
            fun size(at: Int) = (0..2).sumOf { (head[at + it].toInt() and 255) shl (8 * it) } + 1
            assertEquals(name, 25 * 7, size(27))
            val each = minOf(100f / 25, 471f / (size(24) / 7))
            if (name != "bots_need_4_error" && name != "bots_need_5_error") assertEquals("$name is sharp", 4f, each, 0f)
            assertTrue("$name is at least 3.4 pixels for each", each >= 3.4f)
            assertTrue("the time fits beside those at work", !Regex("bots_\\d").matches(name) || 471 - size(24) / 7 * 4 >= 131)
        }
    }

    @Test fun recapsCountButNeverName() {
        val recap = Wire.recap(JSONObject("""{"seconds":372,"outcome":"done","files":["src/secret.ts","b.ts"],"agents":1,"tests":{"command":"npm test","result":"passed","editsAfter":false},"question":"Push it?"}"""))
        assertEquals("Done in 6 min. 2 files changed, tests passed, it has a question for you", recap.line)
        assertEquals("Done in 6 min. 2 files changed, tests passed before its last edits, it has a question for you", recap.copy(tests = recap.tests!!.copy(editsAfter = true)).line)
        assertEquals("Done in 45 s", Wire.recap(JSONObject("""{"seconds":45,"outcome":"done","files":[]}""")).line)
        assertEquals("Stopped with an error after 1 h 5 min. Tests ran, result unclear", Recap(3900.0, "failed", tests = Recap.Tests("x", "unclear", false)).line)
        assertEquals("1 min", Recap.duration(60.0)); assertEquals("2 h", Recap.duration(7200.0))
    }

    @Test fun olderMacAppsSayNothingAboutEndings() {
        val session = Wire.state(JSONObject("""{"sessions":[${runs("a", "working")}]}""")).sessions.single()
        assertTrue(session.isRunning && session.workingSince == null && session.finishedAt == null && session.outcome == null)
    }

    @Test fun staysConnectedOnlyWhileAnAgentIsBusy() {
        fun busy(session: String) = Wire.state(JSONObject("""{"sessions":[$session]}""")).isBusy
        assertEquals(false, busy("""{"id":"a","status":"idle","promptMode":"direct"}"""))
        assertEquals(true, busy("""{"id":"a","status":"working","promptMode":"direct"}"""))
        assertEquals(true, busy("""{"id":"a","status":"idle","promptMode":"direct","queue":[{"id":"q"}]}"""))
        assertEquals(false, busy("""{"id":"a","status":"idle","promptMode":"direct","queue":[{"id":"q","held":"Stopped"}]}"""))
        // Can't be answered from here, so there's nothing to wait for.
        assertEquals(false, busy("""{"id":"a","status":"working","promptMode":"blocked"}"""))
    }

    private fun pad(): Pair<Trackpad, MutableList<Input>> { val out = mutableListOf<Input>(); return Trackpad(1f) { out += it } to out }

    @Test fun trackpadTapsClickAndQuickTapsDoubleClick() {
        val (t, out) = pad()
        t.down(1, 0f, 0f, 0); t.up(1, 80)
        t.down(1, 2f, 1f, 200); t.up(1, 260)
        assertEquals(listOf(Input.click(count = 1), Input.click(count = 2)), out)
        t.down(1, 0f, 0f, 2000); t.up(1, 2050)
        assertEquals(Input.click(count = 1), out.last())
    }

    @Test fun trackpadMovesFasterWhenTheFingerIsFaster() {
        val (t, out) = pad()
        t.down(1, 0f, 0f, 0); t.move(1, 10f, 0f, 100); t.move(1, 20f, 0f, 200)
        val slow = out.last().x
        t.move(1, 60f, 0f, 210)
        assertEquals(true, out.last().x / 40 > slow / 10 * 1.5)
        t.up(1, 300)
        assertEquals(true, out.none { it.t == "click" })
    }

    @Test fun twoFingersScrollAndTapToRightClick() {
        val (t, out) = pad()
        t.down(1, 0f, 0f, 0); t.down(2, 50f, 0f, 5); t.up(1, 90); t.up(2, 95)
        assertEquals(listOf(Input.click(right = true)), out)
        out.clear()
        t.down(1, 0f, 0f, 1000); t.down(2, 50f, 0f, 1000)
        for (i in 1..5) { t.move(1, 0f, i * 10f, 1000L + i * 16); t.move(2, 50f, i * 10f, 1000L + i * 16) }
        t.up(1, 1200); t.up(2, 1200)
        assertEquals(true, out.isNotEmpty() && out.all { it.t == "scroll" && it.y > 0 })
    }

    @Test fun threeFingersSwipeUpOpensMissionControlOnce() {
        val (t, out) = pad()
        for (id in 1L..3L) t.down(id, id * 30f, 100f, 0)
        for (step in 1..10) for (id in 1L..3L) t.move(id, id * 30f, 100f - step * 10f, step * 10L)
        for (id in 1L..3L) t.up(id, 200)
        assertEquals(listOf(Input.key(126, "ctrl")), out)
    }

    @Test fun aLongPressHoldsUntilTheNextTap() {
        val (t, out) = pad()
        t.down(1, 0f, 0f, 0); t.tick(500)
        assertEquals(true, t.locked)
        t.move(1, 30f, 0f, 600); t.up(1, 700)
        assertEquals(listOf("down", "move"), out.map { it.t })
        t.down(1, 0f, 0f, 1000); t.move(1, 30f, 0f, 1100); t.up(1, 1200)       // lift and slide again: still held
        assertEquals(true, t.locked)
        t.down(1, 0f, 0f, 2000); t.up(1, 2050)
        assertEquals("up", out.last().t)
        assertEquals(false, t.locked)
    }

    @Test fun modifiersLatchLockAndChord() {
        val out = mutableListOf<Input>()
        val keys = Keys { out += it }
        val c = KeyDef("c", 8); val v = KeyDef("v", 9)
        keys.modDown("cmd"); keys.modUp("cmd", 0)              // tap: next key only
        keys.press(c); keys.press(v)
        assertEquals(listOf(Input.key(8, "cmd"), Input.key(9)), out)
        out.clear()
        keys.modDown("cmd"); keys.press(c); keys.modUp("cmd", 1000)   // held: a chord, and not latched afterwards
        keys.press(v)
        assertEquals(listOf(Input.key(8, "cmd"), Input.key(9)), out)
        out.clear()
        keys.modDown("shift"); keys.modUp("shift", 2000); keys.modDown("shift"); keys.modUp("shift", 2200)   // double tap: locked
        keys.press(c); keys.press(v)
        assertEquals(listOf(Input.key(8, "shift"), Input.key(9, "shift")), out)
        keys.modDown("shift"); keys.modUp("shift", 5000)
        assertEquals(false, keys.isOn("shift"))
    }

    @Test fun inputIsOneLineOfJson() {
        val key = JSONObject(Input.key(8, "cmd").json())
        assertEquals(listOf("key", 8, "cmd"), listOf(key.getString("t"), key.getInt("k"), key.getJSONArray("m").getString(0)))
        val text = Input("text", s = "வணக்கம்\nok").json()
        assertEquals(false, text.contains("\n"))
        assertEquals("வணக்கம்\nok", JSONObject(text).getString("s"))
    }

    /** Plays [arrivals] (milliseconds at which each 20 ms piece reaches the phone) through a [SoundBuffer] into a pretend speaker. */
    private class Speaker(val buffer: SoundBuffer = SoundBuffer()) {
        var ahead = 0; var dry = 0; var playing = false; var softly = false; var played = 0; var latest = 0
        fun run(arrivals: List<Int>, until: Int) {
            var next = 0
            for (t in 0..until) {
                while (next < arrivals.size && arrivals[next] <= t) { buffer.put(ByteArray(20 * SoundBuffer.BYTES_PER_MS) { 1 }, t.toLong()); next++ }
                while (ahead < 40) {
                    val gaps = buffer.gaps
                    val piece = buffer.take(t.toLong(), ahead) ?: break
                    ahead += piece.size / SoundBuffer.BYTES_PER_MS; playing = true; played++
                    softly = buffer.gaps > gaps
                }
                if (ahead > 0) ahead-- else if (playing) { if (!softly) dry++; playing = false }   // silence without a fade: a click
                latest = maxOf(latest, buffer.queuedMs + ahead)
            }
        }
    }

    @Test fun soundIsSmoothOnASteadyLink() {
        val speaker = Speaker()
        speaker.run(List(500) { it * 20 + 30 }, 10_000)
        assertEquals(0, speaker.buffer.gaps)
        assertEquals(0, speaker.dry)
        assertTrue("everything played", speaker.played >= 495)
    }

    @Test fun soundRidesOutLatePieces() {
        val random = java.util.Random(7)
        var last = 0
        // Up to 90 ms late, in order, as TCP delivers them. Late pieces bunch up behind each other.
        val arrivals = List(1500) { i -> maxOf(last, i * 20 + random.nextInt(90)).also { last = it } }
        val speaker = Speaker()
        speaker.run(arrivals, 31_000)
        assertEquals("never stops without a fade", 0, speaker.dry)
        assertTrue("at most a gap or two while it learns: ${speaker.buffer.gaps}", speaker.buffer.gaps <= 2)
    }

    @Test fun soundFadesThroughAStallThenCatchesUp() {
        val arrivals = (0 until 100).map { it * 20 } + (100 until 300).map { maxOf(it * 20, 2_600) } + (300 until 400).map { it * 20 }
        val speaker = Speaker()
        speaker.run(arrivals, 8_500)
        assertEquals("the stall fades out, never clicks", 0, speaker.dry)
        assertTrue(speaker.buffer.gaps >= 1)
        assertTrue("waits longer after a gap", speaker.buffer.target > 100)
        assertTrue("skips ahead after the burst: ${speaker.buffer.dropped}", speaker.buffer.dropped > 0)
        assertTrue("never far behind the picture: ${speaker.latest} ms", speaker.latest <= SoundBuffer.MAX + SoundBuffer.CATCH_UP + 60)
    }

    @Test fun soundWaitShrinksWhenCalm() {
        val buffer = SoundBuffer(target = 300)
        val speaker = Speaker(buffer)
        speaker.run(List(4000) { it * 20 }, 80_000)
        assertTrue("shrank to ${buffer.target}", buffer.target < 300)
        assertTrue(buffer.target >= SoundBuffer.MIN)
    }

    @Test fun fadesAreSoftEdges() {
        val piece = ByteArray(960 * 4)
        for (f in 0 until 960) for (c in 0..1) { piece[f * 4 + c * 2] = (1000 and 0xFF).toByte(); piece[f * 4 + c * 2 + 1] = (1000 shr 8).toByte() }
        val up = piece.copyOf().also { SoundBuffer.fade(it, up = true) }
        val down = piece.copyOf().also { SoundBuffer.fade(it, up = false) }
        fun sample(p: ByteArray, f: Int) = ((p[f * 4].toInt() and 0xFF) or (p[f * 4 + 1].toInt() shl 8)).toShort().toInt()
        assertEquals(0, sample(up, 0)); assertTrue(sample(up, 959) > 990)
        assertEquals(1000, sample(down, 0)); assertTrue(sample(down, 959) < 10)
        val negative = ByteArray(4) { if (it % 2 == 0) 0x18 else 0xFC.toByte() }     // -1000
        SoundBuffer.fade(negative, up = false)
        assertEquals(-1000, sample(negative, 0))
    }

    // The same checks as ios-app/Checks/main.swift, so both phones behave alike.

    private fun at(n: Int) = Item("$n", "assistant", "m$n", time = "2026-01-01T00:%02d:00.000Z".format(n))
    private fun ids(talk: Conversation) = talk.rows.map { it.key }

    @Test fun comingBackKeepsOlderMessagesAbove() {
        assertEquals((1..8).map { "$it" }, ids(Conversation().loaded((1..5).map(::at)).loaded((4..8).map(::at))))
    }

    @Test fun liveMessagesStayBelow() {
        assertEquals((1..9).map { "$it" }, ids(Conversation().loaded((1..5).map(::at)).added(listOf(at(9))).loaded((4..8).map(::at))))
    }

    @Test fun afterALongTimeAwayNoGapAndNoOldMessagesAtTheEnd() {
        assertEquals((20..30).map { "$it" }, ids(Conversation().loaded((1..3).map(::at)).added(listOf(at(30))).loaded((20..29).map(::at))))
    }

    private val offered = Wire.setup(JSONObject("""
        {"models":[{"id":"big","name":"Big 2","detail":"d","efforts":["low","high"],"auto":true,"older":false},{"id":"small","name":"Small 1","efforts":[]}],
        "efforts":[{"id":"low","name":"Low"},{"id":"high","name":"High"},{"id":"max","name":"Max"}],"modes":[{"id":"default","name":"Manual"},{"id":"auto","name":"Auto"}],
        "agents":[{"id":"Explore","name":"Explore","detail":"Searches"}],"model":"big","effort":"low","mode":"auto"}"""))

    @Test fun settingsAreNamed() {
        assertEquals("Big 2", offered.modelName); assertEquals("Low", offered.effortName); assertEquals("Auto", offered.modeName)
        assertEquals(listOf("Explore"), offered.agents.map { it.id })
    }

    @Test fun onlyWhatTheModelCanDoIsOffered() {
        assertEquals(listOf("low", "high"), offered.usableEfforts.map { it.id })
        assertTrue(offered.with(Picks(model = "small")).usableEfforts.isEmpty())
    }

    @Test fun changingTheModelFixesWhatNoLongerFits() {
        assertEquals("default", offered.with(Picks(model = "small")).mode)
        assertNull(offered.with(Picks(model = "small")).effort)
        assertEquals("auto", offered.with(Picks(effort = "high")).mode)
    }

    @Test fun picksAddUpAndLeaveTheRestOut() {
        assertEquals(Picks(model = "a", mode = "plan"), Picks(model = "a").adding(Picks(mode = "plan")))
        assertEquals(1, Picks(mode = "plan").json().length())
    }

    private fun command(name: String, aliases: List<String> = emptyList()) = Setup.Command(name, aliases = aliases)
    private val skilled = Setup(commands = listOf(command("store-prep"), command("kit:raise-pr", listOf("raise-pr")), command("price-feed"), command("raise")))
    private fun found(text: String) = skilled.matches(text).map { it.name }

    @Test fun aSlashListsEverySkill() {
        assertEquals(4, found("/").size); assertTrue(found("").isEmpty()); assertTrue(found("a/ra").isEmpty())
    }

    @Test fun skillsAreRankedAndCanFollowOtherWords() {
        assertEquals(listOf("kit:raise-pr", "raise"), found("please /ra"))
        assertEquals(listOf("price-feed", "store-prep", "kit:raise-pr"), found("/pr"))
        assertEquals("please /raise ", Setup.replace("please /ra", "/raise "))
        assertEquals("", Setup.replace("/", ""))
    }

    @Test fun usageOpensAWindow() {
        assertTrue(Setup.isUsage(" /Usage ")); assertTrue(Setup.isUsage("/cost"))
        assertFalse(Setup.isUsage("/usage now")); assertFalse(Setup.isUsage("/usage-credits"))
    }

    @Test fun usageIsRead() {
        val used = Wire.usage(JSONObject("""{"limits":[{"name":"Session","percent":28,"resetsAt":5.0,"level":"normal"},{"name":"Weekly","percent":91.5,"level":"full"}],"week":{"tips":[{"name":"t","percent":3}],"groups":[]}}"""))
        assertEquals(listOf(false, true), used.limits.map { it.high })
        assertEquals(28.0, used.limits[0].percent, 0.0); assertEquals(5.0, used.limits[0].resetsAt); assertNull(used.limits[1].resetsAt)
        assertNull(used.day); assertEquals(1, used.week?.tips?.size)
        assertTrue(Wire.usage(JSONObject()).limits.isEmpty())
    }

    @Test fun skillsAreRead() {
        val setup = Wire.setup(JSONObject("""{"commands":[{"name":"a","detail":"d","hint":"[x]","aliases":["b"]},{"detail":"no name"}]}"""))
        assertEquals(listOf(Setup.Command("a", "d", "[x]", listOf("b"))), setup.commands)
    }

    @Test fun missingSettingsDontBreakIt() {
        assertEquals("Mode", Wire.setup(JSONObject()).modeName)
        assertEquals("raw-name", Wire.setup(JSONObject("""{"model":"raw-name"}""")).modelName)
    }

    @Test fun agentsAreRead() {
        val event = Wire.event("""{"type":"agents","session":"s","agents":[{"id":"1","name":"Explore","task":"Look","steps":2,"state":"working"},{"id":"2","state":"new"}]}""") as Event.Agents
        assertEquals("s", event.session)
        assertEquals(listOf(Agent.State.Working, Agent.State.Done), event.agents.map { it.state })
        assertEquals(2, event.agents[0].steps)
        val setup = Wire.event("""{"type":"setup","session":"s","setup":{"model":"big"}}""") as Event.SetupChanged
        assertEquals("big", setup.setup.model)
    }

    @Test fun sessionsCountTheirAgents() {
        val state = Wire.state(JSONObject("""{"sessions":[{"id":"a","agents":2},{"id":"b"}]}"""))
        assertEquals(listOf(2, 0), state.sessions.map { it.agents })
    }

    @Test fun framesAreConfirmedWithTheirTime() {
        for (kind in listOf("got", "ack")) {
            val line = Input(kind, c = 1_798_100_000_123).json()
            assertEquals(kind, JSONObject(line).getString("t")); assertEquals(1_798_100_000_123, JSONObject(line).getLong("c"))
            assertTrue("short enough for the Mac to read it as a confirmation", line.length < 64)
        }
    }

    // One window of the Mac

    private val windowsRow = """{"apps":[{"id":"code","name":"VS Code","windows":[{"id":11,"title":"weather-app","detail":"forecast.ts"},{"id":13,"title":"recipes","detail":"","state":"Minimised"}]},
        {"id":"chrome","name":"Chrome","windows":[{"id":21,"title":"News","detail":""}]}],"view":{"window":0}}"""
    private fun picker(sent: MutableList<Input>) = WindowPicker().apply { send = { sent += it }; resized(PictureArea(932, 352, 2184)); connecting() }

    @Test fun oneWindowOpensAtOnceAndSeveralAreListed() {
        val sent = mutableListOf<Input>(); val p = picker(sent)
        assertNull(p.apps)
        p.heard(JSONObject(windowsRow))
        p.tap("chrome"); assertEquals("windows", sent.last().t)
        p.heard(JSONObject(windowsRow))
        JSONObject(sent.last().json()).let { assertEquals("show", it.getString("t")); assertEquals(listOf(21, 932, 352, 2184), listOf("window", "w", "h", "px").map(it::getInt)) }
        assertNull(p.list)
        p.heard(JSONObject("""{"view":{"window":21,"app":"chrome","title":"News","detail":""}}"""))
        assertEquals("News", p.view.title); assertNull(p.opening)
        p.tap("code"); p.heard(JSONObject(windowsRow.replace("\"window\":0", "\"window\":21")))
        assertEquals(listOf("weather-app", "recipes"), p.list?.windows?.map { it.title }); assertEquals("Minimised", p.list?.windows?.last()?.state)
        p.choose(p.list!!.windows[0]); assertNull(p.list); assertEquals(11L, sent.last().c)
        p.whole(); assertEquals(0L, sent.last().c)
    }

    @Test fun theChosenWindowComesBackAfterADroppedConnection() {
        val sent = mutableListOf<Input>(); val p = picker(sent)
        p.heard(JSONObject(windowsRow)); p.choose(MacWindow(11, "weather-app")); p.heard(JSONObject("""{"view":{"window":11,"app":"code","title":"weather-app"}}"""))
        p.connecting(); sent.clear()
        p.heard(JSONObject(windowsRow)); assertEquals(listOf(11L), sent.map { it.c })
        // Folding while it's shown gives it a new shape. The same shape again asks for nothing.
        p.heard(JSONObject("""{"view":{"window":11,"app":"code","title":"weather-app"}}""")); sent.clear()
        p.resized(PictureArea(475, 375, 1080)); p.resized(PictureArea(475, 375, 1080)); assertEquals(1, sent.size)
        p.forget(); p.heard(JSONObject(windowsRow)); assertEquals(1, sent.size)
    }

    @Test fun theMacsReasonsAreShown() {
        val sent = mutableListOf<Input>(); val p = picker(sent)
        p.heard(JSONObject(windowsRow)); p.tap("chrome")
        p.heard(JSONObject("""{"apps":[{"id":"chrome","name":"Chrome","windows":[],"note":"Chrome isn’t open on your Mac."}]}"""))
        assertEquals("Chrome isn’t open on your Mac.", p.note); assertNull(p.list)
        p.heard(JSONObject("""{"view":{"window":11,"app":"code","title":"a","problem":"That window was closed on your Mac.","again":false}}"""))
        assertEquals("That window was closed on your Mac.", p.view.problem); assertFalse(p.view.again)
        sent.clear(); p.resized(PictureArea(475, 375, 1080)); assertTrue(sent.isEmpty())
        // An older Mac app says nothing about windows, so nothing is offered and nothing is sent.
        val old = picker(sent); old.resized(PictureArea(100, 100, 400)); assertNull(old.apps); assertTrue(sent.isEmpty())
    }
}
