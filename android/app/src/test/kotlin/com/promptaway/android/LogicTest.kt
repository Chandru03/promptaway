package com.promptaway.android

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

    @Test fun staysConnectedOnlyWhileAnAgentIsBusy() {
        fun busy(session: String) = Wire.state(JSONObject("""{"sessions":[$session]}""")).isBusy
        assertEquals(false, busy("""{"id":"a","status":"idle","promptMode":"direct"}"""))
        assertEquals(true, busy("""{"id":"a","status":"working","promptMode":"direct"}"""))
        assertEquals(true, busy("""{"id":"a","status":"idle","promptMode":"direct","queue":[{"id":"q"}]}"""))
        assertEquals(false, busy("""{"id":"a","status":"idle","promptMode":"direct","queue":[{"id":"q","held":"Stopped"}]}"""))
        // Can't be answered from here, so there's nothing to wait for.
        assertEquals(false, busy("""{"id":"a","status":"working","promptMode":"blocked"}"""))
    }
}
