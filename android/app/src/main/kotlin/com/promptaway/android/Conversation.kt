package com.promptaway.android

import androidx.compose.runtime.Immutable

@Immutable sealed interface Line {
    val key: String
    data class Me(override val key: String, val text: String) : Line
    data class Claude(override val key: String, val blocks: List<Block>) : Line
    data class Step(override val key: String, val tool: String, val text: String, val result: String?, val failed: Boolean) : Line
    data class Note(override val key: String, val text: String) : Line
}

/** One open conversation. Pure, so the ordering rules in docs/API.md are easy to test. */
class Conversation private constructor(private val items: List<Item>, private val draft: String, private val draftOpen: Boolean, val rows: List<Line>) {
    constructor() : this(emptyList(), "", false, emptyList())

    /** Messages just loaded, plus any that arrived live in the meantime. */
    fun loaded(recent: List<Item>): Conversation = with(recent + items.filter { live -> recent.none { it.id == live.id } }, draft, draftOpen)

    fun added(more: List<Item>): Conversation {
        val known = items.mapTo(HashSet()) { it.id }
        val finished = more.any { it.kind == "assistant" }
        return with((items + more.filter { it.id !in known }).takeLast(400), if (finished) "" else draft, draftOpen && !finished)
    }

    fun drafted(reset: Boolean, text: String): Conversation = when {
        reset -> with(items, text, true)
        draftOpen -> with(items, draft + text, true)
        else -> this    // trailing text for a message that's already saved
    }

    private fun with(items: List<Item>, draft: String, open: Boolean): Conversation {
        val old = rows.associateBy { it.key }
        val results = items.filter { it.kind == "result" }.associateBy { it.toolId }
        val rows = items.mapNotNull { item ->
            when (item.kind) {
                "user" -> old[item.id] ?: Line.Me(item.id, item.text)
                "assistant" -> old[item.id] ?: Line.Claude(item.id, Markdown.parse(item.text))
                "note" -> old[item.id] ?: Line.Note(item.id, item.text)
                "tool" -> results[item.toolId].let { Line.Step(item.id, item.tool ?: "Tool", item.text, it?.text, it?.failed == true) }
                else -> null
            }
        }
        // The saved message can arrive just before the last of the live text. Don't show both.
        val saved = items.lastOrNull { it.kind == "assistant" }?.text.orEmpty()
        val live = draft.trim().takeIf { it.isNotEmpty() && !saved.startsWith(it) }
        return Conversation(items, draft, open, if (live == null) rows else rows + Line.Claude("draft", Markdown.parse(closed(live))))
    }

    /** Closes bold text that's still being written, so its asterisks don't flash on screen. */
    private fun closed(text: String): String {
        val line = text.substringAfterLast('\n')
        val trimmed = if (line.endsWith("**") && line.split("**").size % 2 == 0) return text.dropLast(2) else line
        return if (trimmed.split("**").size % 2 == 0) text.trimEnd('*') + "**" else text
    }

    val isWriting get() = rows.lastOrNull()?.key == "draft"
}
