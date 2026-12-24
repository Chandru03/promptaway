package com.promptaway.android

import androidx.compose.animation.AnimatedContent
import androidx.compose.animation.AnimatedVisibility
import androidx.compose.animation.animateContentSize
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.animation.slideInVertically
import androidx.compose.animation.togetherWith
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ExperimentalLayoutApi
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.isImeVisible
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.lazy.LazyListState
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.foundation.text.KeyboardActions
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.text.selection.SelectionContainer
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.Checkbox
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.IconToggleButton
import androidx.compose.material3.LocalContentColor
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.RadioButton
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.SideEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateMapOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.clipToBounds
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.platform.LocalSoftwareKeyboardController
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.hapticfeedback.HapticFeedbackType
import androidx.compose.ui.input.key.Key
import androidx.compose.ui.input.key.KeyEventType
import androidx.compose.ui.input.key.isCtrlPressed
import androidx.compose.ui.input.key.key
import androidx.compose.ui.input.key.onPreviewKeyEvent
import androidx.compose.ui.input.key.type
import androidx.compose.ui.layout.onGloballyPositioned
import androidx.compose.ui.layout.positionInWindow
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalHapticFeedback
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.AnnotatedString
import androidx.compose.ui.text.LinkAnnotation
import androidx.compose.ui.text.SpanStyle
import androidx.compose.ui.text.TextLinkStyles
import androidx.compose.ui.text.buildAnnotatedString
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.TextRange
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.input.TextFieldValue
import androidx.compose.ui.text.input.KeyboardCapitalization
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextDecoration
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.text.withLink
import androidx.compose.ui.text.withStyle
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp

/** [hinge] is the hinge's position in the window when the phone stands half open on a table. */
@OptIn(ExperimentalLayoutApi::class)
@Composable
fun Chat(model: AppModel, id: String, onBack: (() -> Unit)?, modifier: Modifier = Modifier, hinge: Int? = null) {
    val session = model.mac?.sessions?.firstOrNull { it.id == id }
    val approval = model.mac?.approvals?.firstOrNull { it.sessionId == id }
    var top by remember { mutableStateOf(0) }
    Column(modifier.widthIn(max = 760.dp).fillMaxSize().onGloballyPositioned { top = it.positionInWindow().y.toInt() }) {
        val upper = if (hinge != null) Modifier.height(with(LocalDensity.current) { (hinge - top).coerceAtLeast(0).toDp() }) else Modifier.weight(1f)
        Column(upper) {
            Row(Modifier.fillMaxWidth().padding(if (onBack != null) 4.dp else 20.dp, 6.dp, 16.dp, 6.dp), verticalAlignment = Alignment.CenterVertically) {
                if (onBack != null) IconButton(onBack) { Icon(painterResource(R.drawable.back), "All sessions") }
                Column(Modifier.weight(1f)) {
                    Text(session?.title ?: if (id == AppModel.NEW) "New session" else "Session closed", maxLines = 1, overflow = TextOverflow.Ellipsis, style = MaterialTheme.typography.titleMedium)
                    if (session != null) Text(session.path, color = palette.soft, maxLines = 1, overflow = TextOverflow.StartEllipsis, style = MaterialTheme.typography.bodySmall)
                }
                if (session?.mode == PromptMode.Direct) {
                    val on = id in model.bells
                    IconToggleButton(on, { model.ring(session, it) }, Modifier.offset(x = 8.dp)) {
                        Icon(painterResource(if (on) R.drawable.bell_on else R.drawable.bell), "Tell me when it’s done", tint = if (on) palette.dusk else palette.soft)
                    }
                }
            }
            Log(model, id, session, Modifier.weight(1f))
        }
        Column(if (hinge != null) Modifier.weight(1f) else Modifier, Arrangement.Bottom) {
            AnimatedContent(approval, if (hinge != null) Modifier.weight(1f) else Modifier, label = "ask", contentKey = { it?.id }, contentAlignment = Alignment.BottomCenter,
                transitionSpec = { (slideInVertically(bouncy()) { it / 3 } + fadeIn()) togetherWith fadeOut() }) {
                if (it != null) AskCard(model, it, Modifier.padding(horizontal = 12.dp, vertical = 4.dp)) else Spacer(Modifier.fillMaxWidth())
            }
            val recap = model.recap
            AnimatedVisibility(recap != null && approval == null && session?.isRunning != true && !WindowInsets.isImeVisible) {
                if (recap != null) RecapCard(recap, Modifier.padding(horizontal = 12.dp, vertical = 4.dp)) { model.recap = null }
            }
            // A question has its own field. Two at once is confusing, and the keyboard leaves little room.
            if (approval?.questions == null) Composer(model, id, session)
        }
    }
}

@Composable
private fun Log(model: AppModel, id: String, session: Session?, modifier: Modifier) {
    val talk = model.talk
    // For a moment a prompt can be both on its way and waiting on the Mac. Show it once.
    val waiting = model.unsent.filter { (it.session == id || (it.session == null && id == AppModel.NEW)) && session?.queue.orEmpty().none { q -> q.id == it.id } }
    // Newest first and laid out from the bottom, so the end stays in view without any scrolling code.
    val rows = remember(talk) { talk.rows.asReversed() }
    val list = remember(id) { LazyListState() }
    // Lists hold their place when something is added, which would leave a new message just out of view.
    // So follow the end, unless the person has scrolled up to read. Their own prompt always shows.
    val newest = Triple(waiting.size + session?.queue.orEmpty().size, rows.firstOrNull()?.key, session?.status)
    val before = remember(id) { arrayOf(newest) }
    SideEffect {
        if (before[0] != newest) {
            val sent = newest.first > before[0].first
            before[0] = newest
            if (sent || (list.firstVisibleItemIndex <= 1 && !list.isScrollInProgress)) list.requestScrollToItem(0)
        }
    }
    LazyColumn(modifier.fillMaxWidth(), list, PaddingValues(18.dp, 12.dp), reverseLayout = true, verticalArrangement = Arrangement.spacedBy(12.dp, Alignment.Bottom)) {
        if (session?.status == Status.Working && !talk.isWriting) item("working") {
            Row(horizontalArrangement = Arrangement.spacedBy(10.dp), verticalAlignment = Alignment.CenterVertically) {
                StatusMark(Status.Working)
                Text("Claude is working", color = palette.soft, style = MaterialTheme.typography.bodyMedium)
            }
        }
        session?.error?.let { item("error") { Text(it, Modifier.fillMaxWidth().clip(RoundedCornerShape(14.dp)).background(palette.badTint).padding(14.dp, 10.dp), color = palette.bad) } }
        items(waiting.asReversed(), { "unsent-${it.id}" }) { UnsentBubble(model, it) }
        items(session?.queue.orEmpty().asReversed(), { "queued-${it.id}" }) { QueuedBubble(model, id, it) }
        items(rows, { it.key }, { it::class }) { row ->
            when (row) {
                is Line.Me -> Bubble { SelectionContainer { Text(row.text, color = palette.onTint) } }
                is Line.Claude -> SelectionContainer { Blocks(row.blocks) }
                is Line.Step -> Step(row)
                is Line.Note -> Text(row.text, Modifier.fillMaxWidth(), color = palette.soft, textAlign = TextAlign.Center, style = MaterialTheme.typography.bodyMedium)
            }
        }
        if (rows.isEmpty() && waiting.isEmpty()) item("empty") {
            Text(if (model.loading) "Loading messages" else "Messages will appear here.", Modifier.fillMaxWidth(), color = palette.soft, textAlign = TextAlign.Center)
        }
    }
}

@Composable
private fun Bubble(faded: Boolean = false, content: @Composable () -> Unit) = Box(Modifier.fillMaxWidth().padding(start = 48.dp), Alignment.CenterEnd) {
    Column(Modifier.clip(RoundedCornerShape(20.dp, 20.dp, 6.dp, 20.dp)).background(palette.duskTint.copy(alpha = if (faded) 0.6f else 1f)).padding(16.dp, 10.dp)) { content() }
}

@Composable
private fun UnsentBubble(model: AppModel, entry: Unsent) = Bubble(faded = true) {
    Text(entry.text, color = palette.onTint)
    Text(when { entry.failed != null -> "Not sent. ${entry.failed}"; model.online -> "Sending"; else -> "Will send when your Mac is back" },
        color = palette.onTint.copy(alpha = 0.8f), style = MaterialTheme.typography.bodySmall)
    if (entry.failed != null) Row(Modifier.padding(top = 8.dp), Arrangement.spacedBy(8.dp)) {
        Pill("Try again", tone = Tone.Plain) { model.retry(entry.id) }
        Pill("Remove", tone = Tone.Plain) { model.discard(entry.id) }
    }
}

/** Waits on the Mac, so it goes out even if this phone is off. */
@Composable
private fun QueuedBubble(model: AppModel, id: String, prompt: Queued) = Bubble(faded = true) {
    Text(prompt.text, color = palette.onTint)
    Text(prompt.held ?: "Waiting for Claude to finish", color = palette.onTint.copy(alpha = 0.8f), style = MaterialTheme.typography.bodySmall)
    Row(Modifier.padding(top = 8.dp), Arrangement.spacedBy(8.dp)) {
        Pill("Send now", tone = Tone.Plain) { model.sendNow(id, prompt.id) }
        Pill("Remove", tone = Tone.Plain) { model.unqueue(id, prompt.id) }
    }
}

@Composable
private fun Step(row: Line.Step) {
    var open by rememberSaveable(row.key) { mutableStateOf(false) }
    Column(Modifier.fillMaxWidth().clip(RoundedCornerShape(12.dp)).clickable(onClickLabel = if (open) "Hide details" else "Show details") { open = !open }.animateContentSize(bouncy()).padding(vertical = 5.dp)) {
        Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            Text(if (row.failed) "${row.tool} failed" else row.tool, color = if (row.failed) palette.bad else palette.ink, fontWeight = FontWeight.SemiBold, style = MaterialTheme.typography.bodyMedium)
            Text(row.text, color = palette.soft, maxLines = 1, overflow = TextOverflow.Ellipsis, style = MaterialTheme.typography.bodyMedium)
        }
        if (open) SelectionContainer {
            Text(row.text + if (row.result.isNullOrEmpty()) "" else "\n\n${row.result}",
                Modifier.padding(top = 6.dp).fillMaxWidth().clip(RoundedCornerShape(14.dp)).background(palette.low).padding(14.dp, 10.dp), style = Mono)
        }
    }
}

// Markdown

@Composable
private fun styled(spans: List<Span>): AnnotatedString {
    val p = palette
    return remember(spans, p) {
        buildAnnotatedString {
            for (span in spans) {
                val style = SpanStyle(fontWeight = if (span.bold) FontWeight.Bold else null, fontFamily = if (span.code) FontFamily.Monospace else null,
                    fontSize = if (span.code) 14.sp else androidx.compose.ui.unit.TextUnit.Unspecified, background = if (span.code) p.low else Color.Unspecified)
                if (span.link != null) withLink(LinkAnnotation.Url(span.link, TextLinkStyles(SpanStyle(color = p.dusk, textDecoration = TextDecoration.Underline)))) { append(span.text) }
                else withStyle(style) { append(span.text) }
            }
        }
    }
}

@Composable
private fun Blocks(blocks: List<Block>) = Column(Modifier.fillMaxWidth(), Arrangement.spacedBy(9.dp)) {
    blocks.forEach { block ->
        when (block) {
            is Block.Paragraph -> Text(styled(block.spans))
            is Block.Heading -> Text(styled(block.spans), Modifier.padding(top = 6.dp), style = MaterialTheme.typography.titleMedium)
            is Block.Code -> Box(Modifier.fillMaxWidth().clip(RoundedCornerShape(14.dp)).background(palette.low).horizontalScroll(rememberScrollState()).padding(16.dp, 12.dp)) { Text(block.text, softWrap = false, style = Mono) }
            is Block.Point -> Row(Modifier.padding(start = (block.depth * 18).dp)) {
                Text(block.marker, Modifier.widthIn(min = 22.dp).padding(end = 6.dp), color = palette.soft)
                Text(styled(block.spans))
            }
            is Block.Table -> Grid(block)
        }
    }
}

@Composable
private fun Grid(table: Block.Table) = Column(Modifier.horizontalScroll(rememberScrollState())) {
    // Column widths follow the longest cell, within reason.
    val columns = table.rows.maxOf { it.size }
    val widths = remember(table) { List(columns) { c -> (table.rows.maxOf { row -> row.getOrNull(c)?.sumOf { it.text.length } ?: 0 } * 8 + 20).coerceIn(64, 240) } }
    table.rows.forEachIndexed { index, row ->
        Row(Modifier.padding(vertical = 5.dp)) {
            row.forEachIndexed { c, cell -> Text(styled(cell), Modifier.width(widths[c].dp).padding(end = 12.dp), fontWeight = if (index == 0) FontWeight.Bold else null, style = MaterialTheme.typography.bodyMedium) }
        }
        Box(Modifier.width(widths.sum().dp).height(1.dp).background(palette.line))
    }
}

/** For someone who comes back to a finished session: what changed, how the tests went, and whether Claude asks something. */
@Composable
private fun RecapCard(recap: Recap, modifier: Modifier, onClose: () -> Unit) {
    val p = palette
    var open by rememberSaveable(recap) { mutableStateOf(false) }
    Column(modifier.fillMaxWidth().clip(RoundedCornerShape(24.dp)).background(p.low).heightIn(max = 340.dp).verticalScroll(rememberScrollState()).padding(start = 18.dp, bottom = 16.dp)) {
        Row(verticalAlignment = Alignment.CenterVertically) {
            Text(recap.title, Modifier.weight(1f), color = if (recap.outcome == "failed") p.bad else p.ink, style = MaterialTheme.typography.titleMedium)
            IconButton(onClose) { Icon(painterResource(R.drawable.close), "Close recap", Modifier.size(20.dp), tint = p.soft) }
        }
        Column(Modifier.padding(end = 18.dp), Arrangement.spacedBy(6.dp)) {
            recap.question?.let { Text(it, Modifier.fillMaxWidth().clip(RoundedCornerShape(14.dp)).background(p.lampTint).padding(14.dp, 10.dp), color = p.onLamp) }
            recap.tests?.let { tests ->
                val text = recap.tested!!.replaceFirstChar { it.uppercase() } + if (tests.editsAfter) ". Files were changed after that" else ""
                Text(text, color = if (tests.result == "failed") p.bad else p.ink, style = MaterialTheme.typography.bodyMedium)
                Text(tests.command, color = p.soft, maxLines = 1, overflow = TextOverflow.Ellipsis, style = Mono)
            }
            if (recap.files.isEmpty()) Text("No files changed with Claude’s editing tools", color = p.soft, style = MaterialTheme.typography.bodyMedium)
            else {
                val short = if (open || recap.files.size <= 4) recap.files else recap.files.take(3)
                Text(recap.changed!!, Modifier.padding(top = 6.dp), style = MaterialTheme.typography.bodyMedium)
                short.forEach { Text(it, color = p.soft, maxLines = 1, overflow = TextOverflow.StartEllipsis, style = Mono) }
                if (short.size < recap.files.size) Text("Show ${recap.files.size - short.size} more", Modifier.clip(RoundedCornerShape(8.dp)).clickable { open = true }.padding(vertical = 6.dp), color = p.dusk, style = MaterialTheme.typography.labelLarge)
            }
            if (recap.agents > 0) Text(if (recap.agents == 1) "It also used an agent. Files that agent changed aren’t listed here." else "It also used ${recap.agents} agents. Files they changed aren’t listed here.", color = p.soft, style = MaterialTheme.typography.bodySmall)
        }
    }
}

// Answering Claude

@Composable
fun AskCard(model: AppModel, approval: Approval, modifier: Modifier = Modifier, showSession: Boolean = false) {
    val p = palette
    val haptics = LocalHapticFeedback.current
    var busy by remember(approval.id) { mutableStateOf(false) }
    val answers = remember(approval.id) { mutableStateMapOf<Int, String>() }
    fun reply(allow: Boolean, given: Map<String, String>? = null) {
        busy = true
        haptics.performHapticFeedback(if (allow) HapticFeedbackType.Confirm else HapticFeedbackType.Reject)
        model.answer(approval, allow, given) { busy = false }
    }
    val ready = approval.questions?.indices?.all { !answers[it].isNullOrBlank() } == true
    fun sendAnswers() { if (ready && !busy) reply(true, approval.questions!!.withIndex().associate { (i, q) -> q.text to answers.getValue(i) }) }
    Column(modifier.fillMaxWidth().clip(RoundedCornerShape(24.dp)).background(p.lampTint).padding(18.dp), Arrangement.spacedBy(10.dp)) {
        androidx.compose.runtime.CompositionLocalProvider(LocalContentColor provides p.onLamp) {
            Text(when {
                approval.questions != null -> "Claude has a question"
                approval.tool == "ExitPlanMode" -> "Claude has a plan ready"
                approval.tool == "Bash" -> "Run this command on your Mac?"
                else -> "Allow ${approval.tool}?"
            }, style = MaterialTheme.typography.titleMedium)
            if (showSession) Text("${approval.sessionTitle}, ${approval.project}", Modifier.clickable { model.open(approval.sessionId) }, style = MaterialTheme.typography.bodyMedium)
            Column(Modifier.weight(1f, fill = false).heightIn(max = 300.dp).clipToBounds().verticalScroll(rememberScrollState()), Arrangement.spacedBy(8.dp)) {
                if (approval.questions == null) SelectionContainer {
                    Text(approval.detail, Modifier.fillMaxWidth().clip(RoundedCornerShape(14.dp)).background(p.surface).padding(14.dp, 12.dp), color = p.ink, style = Mono)
                } else approval.questions.forEachIndexed { index, question -> QuestionFields(question, last = index == approval.questions.lastIndex, ::sendAnswers) { answers[index] = it } }
            }
            Row(horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                val questions = approval.questions
                Pill(if (questions != null) "Skip" else "Deny", Modifier.weight(1f), Tone.Plain, !busy) { reply(false) }
                if (questions != null) Pill("Send answer", Modifier.weight(1f), Tone.Lamp, !busy && ready, ::sendAnswers)
                else Pill("Allow once", Modifier.weight(1f), Tone.Lamp, !busy) { reply(true) }
            }
        }
    }
}

@Composable
private fun QuestionFields(question: Question, last: Boolean, onSend: () -> Unit, onAnswer: (String) -> Unit) {
    val picked = remember(question) { mutableStateMapOf<String, Boolean>() }
    var own by remember(question) { mutableStateOf("") }
    fun report() = onAnswer(own.trim().ifEmpty { question.choices.map { it.label }.filter { picked[it] == true }.joinToString(", ") })
    Text(question.text, fontWeight = FontWeight.SemiBold)
    question.choices.forEach { choice ->
        val on = picked[choice.label] == true
        Row(Modifier.fillMaxWidth().clip(RoundedCornerShape(14.dp)).background(palette.surface).clickable {
            if (!question.many) picked.clear()
            picked[choice.label] = if (question.many) !on else true
            own = ""
            report()
        }.heightIn(min = 52.dp).padding(14.dp, 8.dp), Arrangement.spacedBy(12.dp), Alignment.CenterVertically) {
            if (question.many) Checkbox(on, null) else RadioButton(on, null)
            Column {
                Text(choice.label, color = palette.ink)
                choice.description?.let { Text(it, color = palette.soft, style = MaterialTheme.typography.bodySmall) }
            }
        }
    }
    // The box is part of the field, so the whole of it is scrolled into view when the keyboard opens, and all of it can be tapped.
    BasicTextField(own, { own = it; if (it.isNotBlank()) picked.clear(); report() }, Modifier.fillMaxWidth().semantics { contentDescription = "Your own answer" },
            textStyle = MaterialTheme.typography.bodyLarge.copy(color = palette.ink), cursorBrush = SolidColor(palette.dusk), maxLines = 5,
            keyboardOptions = KeyboardOptions(KeyboardCapitalization.Sentences, imeAction = if (last) ImeAction.Send else ImeAction.Next), keyboardActions = KeyboardActions(onSend = { onSend() })) { field ->
        Box(Modifier.fillMaxWidth().clip(RoundedCornerShape(14.dp)).background(palette.surface).padding(14.dp, 15.dp)) {
            if (own.isEmpty()) Text("Something else", color = palette.soft)
            field()
        }
    }
}

@Composable
private fun Composer(model: AppModel, id: String, session: Session?) {
    val p = palette
    val text = model.typed[id].orEmpty()
    var usage by remember(id) { mutableStateOf(false) }
    if (usage) UsageSheet(model, id) { usage = false }
    // No text field where nothing can be sent.
    if (session != null && session.mode != PromptMode.Direct) return MoveHere(model, session)
    val focus = remember { FocusRequester() }
    val keyboard = LocalSoftwareKeyboardController.current
    fun showUsage() { keyboard?.hide(); usage = true }
    val setup = if (session == null) null else model.setup
    val skills = setup?.matches(text).orEmpty()
    val working = session?.status == Status.Working || session?.status == Status.NeedsYou
    val waiting = session?.queue.orEmpty()
    val hint = when {
        session == null -> if (id == AppModel.NEW) "Starting on your Mac" else if (model.mac == null) null else "This session was closed on your Mac."
        session.closed -> "This session is closed on your Mac. Your prompt opens it again, in the same conversation."
        session.move == Move.Pending -> "This session moves to your phone when Claude finishes this turn. Prompts wait until then. Stop moves it now."
        else -> null
    }
    // Sending again with nothing typed pushes the first waiting prompt through, as in Claude Code.
    val pushes = text.isBlank() && waiting.isNotEmpty()
    val canSend = session != null && (text.isNotBlank() || pushes)
    fun send() {
        if (!canSend) return
        if (pushes) return model.sendNow(id, waiting.first().id)
        model.typed.remove(id)
        if (Setup.isUsage(text)) return showUsage()
        model.send(id, null, text)
    }
    Column(Modifier.padding(12.dp, 4.dp, 12.dp, 10.dp), Arrangement.spacedBy(8.dp)) {
        if (skills.isNotEmpty()) Skills(skills) { name ->
            val isUsage = Setup.isUsage(name)
            model.typed[id] = Setup.replace(text, if (isUsage) "" else "$name ")
            if (isUsage) showUsage() else focus.requestFocus()
        } else if (hint != null) Text(hint, Modifier.padding(horizontal = 12.dp), color = p.soft, style = MaterialTheme.typography.bodySmall)
        AnimatedVisibility(session?.canBackground == true, enter = fadeIn(), exit = fadeOut()) {
            Pressable({ model.background(id) }, p.low, p.ink, Modifier.heightIn(min = 48.dp)) {
                Icon(painterResource(R.drawable.below), null, Modifier.padding(start = 14.dp).size(20.dp))
                Text("Run in background", Modifier.padding(start = 8.dp, end = 18.dp), style = MaterialTheme.typography.labelLarge)
            }
        }
        Column(Modifier.fillMaxWidth().clip(RoundedCornerShape(28.dp)).background(p.low).padding(4.dp).animateContentSize()) {
            Box(Modifier.fillMaxWidth().heightIn(min = 44.dp).padding(16.dp, 12.dp, 16.dp, 8.dp), Alignment.CenterStart) {
                if (text.isEmpty()) Text(if (working) "Queue a prompt" else if (session != null && setup?.commands?.isNotEmpty() == true) "Ask Claude, or type / for skills" else "Ask Claude", color = p.soft)
                // A skill or an agent chosen from a list changes the text from outside. Then the cursor goes to the end, ready to type on.
                var field by remember(id) { mutableStateOf(TextFieldValue(text, TextRange(text.length))) }
                if (field.text != text) field = TextFieldValue(text, TextRange(text.length))
                BasicTextField(field, { field = it; model.typed[id] = it.text }, Modifier.fillMaxWidth().focusRequester(focus).semantics { contentDescription = "Prompt" }.onPreviewKeyEvent {
                    if (it.key == Key.Enter && it.isCtrlPressed) { if (it.type == KeyEventType.KeyDown) send(); true } else false
                }, textStyle = MaterialTheme.typography.bodyLarge.copy(color = p.ink), cursorBrush = SolidColor(p.dusk), maxLines = 7)
            }
            Row(Modifier.fillMaxWidth(), Arrangement.spacedBy(6.dp), Alignment.CenterVertically) {
                SetupChips(setup, model.agents, Modifier.weight(1f), onAgent = { model.ask(it); focus.requestFocus() }) { model.change(it) }
                AnimatedVisibility(working, enter = fadeIn(), exit = fadeOut()) {
                    Pressable({ model.stop(id) }, p.high, p.ink, Modifier.size(48.dp)) { Icon(painterResource(R.drawable.stop), "Stop Claude", Modifier.size(22.dp)) }
                }
                Pressable(::send, p.dusk, p.onDusk, Modifier.size(48.dp), enabled = canSend) {
                    Icon(painterResource(R.drawable.send), if (pushes) "Send waiting prompt now" else if (working) "Queue prompt" else "Send prompt", Modifier.size(22.dp))
                }
            }
        }
    }
}

/** For a session that's open on the Mac outside Promptaway. Its messages arrive live, but to prompt it, it has to move here. */
@Composable
private fun MoveHere(model: AppModel, session: Session) {
    val p = palette
    var busy by remember(session.id, session.move) { mutableStateOf(false) }
    fun move(now: Boolean) { busy = true; model.move(session.id, now) { busy = false } }
    Column(Modifier.padding(12.dp, 4.dp, 12.dp, 10.dp).fillMaxWidth().clip(RoundedCornerShape(24.dp)).background(p.low).padding(18.dp, 16.dp), Arrangement.spacedBy(12.dp)) {
        Text(session.note ?: "This session can't be prompted from your phone right now.", color = p.soft, style = MaterialTheme.typography.bodyMedium)
        when (session.move) {
            Move.Ready -> Pill("Continue on this phone", Modifier.fillMaxWidth(), Tone.Main, !busy) { move(true) }
            Move.Busy -> {
                if (session.status != Status.WaitingAtMac) Pill("Continue here when Claude finishes", Modifier.fillMaxWidth(), Tone.Main, !busy) { move(false) }
                else Text("Claude is waiting for an answer on your Mac. Moving now drops that request.", color = p.soft, style = MaterialTheme.typography.bodyMedium)
                Pill("Stop Claude and continue now", Modifier.fillMaxWidth(), enabled = !busy) { move(true) }
            }
            else -> Unit
        }
    }
}
