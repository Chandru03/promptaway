package com.promptaway.android

import androidx.compose.runtime.Immutable

@Immutable data class Span(val text: String, val bold: Boolean = false, val code: Boolean = false, val link: String? = null)

@Immutable sealed interface Block {
    data class Paragraph(val spans: List<Span>) : Block
    data class Heading(val spans: List<Span>) : Block
    data class Code(val text: String) : Block
    data class Point(val marker: String, val depth: Int, val spans: List<Span>) : Block
    data class Table(val rows: List<List<List<Span>>>) : Block
}

/** The Markdown Claude writes most. Follows web/app.js, so both phones show the same thing. */
object Markdown {
    private val inline = Regex("""(`+)([\s\S]+?)\1|\*\*([\s\S]+?)\*\*|\[([^]]+)]\((https?://[^\s)]+)\)|(https?://[^\s<>)\]]+)""")
    private val fence = Regex("""^\s*(```+|~~~+)""")
    private val heading = Regex("""^#{1,6}\s+(.*)""")
    private val point = Regex("""^(\s*)([-*+]|\d+[.)])\s+(.*)""")
    private val divider = Regex("""^\s*\|?[\s:-]*-[\s|:-]*$""")

    fun spans(text: String, bold: Boolean = false): List<Span> = buildList {
        var last = 0
        for (m in inline.findAll(text)) {
            if (m.range.first > last) add(Span(text.substring(last, m.range.first), bold))
            val (_, code, strong, label, target, bare) = m.destructured
            when {
                code.isNotEmpty() -> add(Span(code, bold, code = true))
                strong.isNotEmpty() -> addAll(spans(strong, bold = true))
                else -> add(Span(label.ifEmpty { bare }, bold, link = target.ifEmpty { bare }))
            }
            last = m.range.last + 1
        }
        if (last < text.length) add(Span(text.substring(last), bold))
    }

    private fun cells(line: String) = line.trim().removePrefix("|").removeSuffix("|").split("|").map { spans(it.trim()) }

    fun parse(source: String): List<Block> = buildList {
        val lines = source.lines()
        var i = 0
        while (i < lines.size) {
            val line = lines[i]
            val opening = fence.find(line)
            if (opening != null) {
                val body = mutableListOf<String>()
                i++
                while (i < lines.size && !lines[i].trim().startsWith(opening.groupValues[1])) body += lines[i++]
                i++
                add(Block.Code(body.joinToString("\n")))
                continue
            }
            if (line.isBlank()) { i++; continue }
            val title = heading.find(line)
            if (title != null) { add(Block.Heading(spans(title.groupValues[1]))); i++; continue }
            if ('|' in line && i + 1 < lines.size && divider.matches(lines[i + 1])) {
                val rows = mutableListOf(cells(line))
                i += 2
                while (i < lines.size && '|' in lines[i]) rows += cells(lines[i++])
                add(Block.Table(rows))
                continue
            }
            val bullet = point.find(line)
            if (bullet != null) {
                val (indent, marker, first) = bullet.destructured
                var text = first
                i++
                while (i < lines.size && lines[i].isNotBlank() && lines[i].startsWith(" ") && !point.containsMatchIn(lines[i]) && !fence.containsMatchIn(lines[i])) text += " " + lines[i++].trim()
                add(Block.Point(if (marker[0].isDigit()) marker else "•", (indent.length / 2).coerceAtMost(4), spans(text)))
                continue
            }
            val body = mutableListOf(line)
            i++
            while (i < lines.size && lines[i].isNotBlank() && !fence.containsMatchIn(lines[i]) && !heading.containsMatchIn(lines[i]) && !point.containsMatchIn(lines[i])) body += lines[i++]
            add(Block.Paragraph(spans(body.joinToString("\n"))))
        }
    }
}
