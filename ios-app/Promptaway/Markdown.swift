import Foundation

struct Span: Equatable { var text: String, bold = false, code = false, link: String? = nil }

enum Block: Equatable {
    case paragraph([Span]), heading([Span]), code(String), point(marker: String, depth: Int, [Span]), table([[[Span]]])
}

/// The Markdown Claude writes most. Follows web/app.js and the Android app, so every phone shows the same thing.
enum Markdown {
    private struct Pattern {
        let regex: NSRegularExpression
        init(_ pattern: String) { regex = try! NSRegularExpression(pattern: pattern) }
        /// The groups of the first match. A group that took no part is empty.
        func groups(_ text: String) -> [String]? {
            let whole = text as NSString
            return regex.firstMatch(in: text, range: NSRange(location: 0, length: whole.length)).map { Self.groups($0, whole) }
        }
        static func groups(_ match: NSTextCheckingResult, _ whole: NSString) -> [String] {
            (0..<match.numberOfRanges).map { match.range(at: $0).location == NSNotFound ? "" : whole.substring(with: match.range(at: $0)) }
        }
    }
    private static let inline = Pattern(#"(`+)([\s\S]+?)\1|\*\*([\s\S]+?)\*\*|\[([^\]]+)\]\((https?://[^\s)]+)\)|(https?://[^\s<>)\]]+)"#)
    private static let fence = Pattern(#"^\s*(```+|~~~+)"#)
    private static let heading = Pattern(#"^#{1,6}\s+(.*)"#)
    private static let point = Pattern(#"^(\s*)([-*+]|\d+[.)])\s+(.*)"#)
    private static let divider = Pattern(#"^\s*\|?[\s:-]*-[\s|:-]*$"#)

    static func spans(_ text: String, bold: Bool = false) -> [Span] {
        let whole = text as NSString
        var spans: [Span] = [], last = 0
        for match in inline.regex.matches(in: text, range: NSRange(location: 0, length: whole.length)) {
            if match.range.location > last { spans.append(Span(text: whole.substring(with: NSRange(location: last, length: match.range.location - last)), bold: bold)) }
            let g = Pattern.groups(match, whole)
            if !g[2].isEmpty { spans.append(Span(text: g[2], bold: bold, code: true)) }
            else if !g[3].isEmpty { spans += self.spans(g[3], bold: true) }
            else { spans.append(Span(text: g[4].isEmpty ? g[6] : g[4], bold: bold, link: g[5].isEmpty ? g[6] : g[5])) }
            last = NSMaxRange(match.range)
        }
        if last < whole.length { spans.append(Span(text: whole.substring(from: last), bold: bold)) }
        return spans
    }

    private static func cells(_ line: String) -> [[Span]] {
        var row = line.trimmingCharacters(in: .whitespaces)
        if row.hasPrefix("|") { row.removeFirst() }
        if row.hasSuffix("|") { row.removeLast() }
        return row.components(separatedBy: "|").map { spans($0.trimmingCharacters(in: .whitespaces)) }
    }

    static func parse(_ source: String) -> [Block] {
        let lines = source.split(omittingEmptySubsequences: false) { $0 == "\n" || $0 == "\r\n" || $0 == "\r" }.map(String.init)
        func blank(_ line: String) -> Bool { line.allSatisfy(\.isWhitespace) }
        var blocks: [Block] = [], i = 0
        while i < lines.count {
            let line = lines[i]
            if let opening = fence.groups(line) {
                var body: [String] = []
                i += 1
                while i < lines.count, !lines[i].trimmingCharacters(in: .whitespaces).hasPrefix(opening[1]) { body.append(lines[i]); i += 1 }
                i += 1
                blocks.append(.code(body.joined(separator: "\n")))
            } else if blank(line) {
                i += 1
            } else if let title = heading.groups(line) {
                blocks.append(.heading(spans(title[1]))); i += 1
            } else if line.contains("|"), i + 1 < lines.count, divider.groups(lines[i + 1]) != nil {
                var rows = [cells(line)]
                i += 2
                while i < lines.count, lines[i].contains("|") { rows.append(cells(lines[i])); i += 1 }
                blocks.append(.table(rows))
            } else if let bullet = point.groups(line) {
                var text = bullet[3]
                i += 1
                while i < lines.count, !blank(lines[i]), lines[i].hasPrefix(" "), point.groups(lines[i]) == nil, fence.groups(lines[i]) == nil {
                    text += " " + lines[i].trimmingCharacters(in: .whitespaces); i += 1
                }
                blocks.append(.point(marker: bullet[2].first!.isNumber ? bullet[2] : "•", depth: min(bullet[1].count / 2, 4), spans(text)))
            } else {
                var body = [line]
                i += 1
                while i < lines.count, !blank(lines[i]), fence.groups(lines[i]) == nil, heading.groups(lines[i]) == nil, point.groups(lines[i]) == nil { body.append(lines[i]); i += 1 }
                blocks.append(.paragraph(spans(body.joined(separator: "\n"))))
            }
        }
        return blocks
    }
}
