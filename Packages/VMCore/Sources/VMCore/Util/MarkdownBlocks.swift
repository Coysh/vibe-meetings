import Foundation

public struct MarkdownListItem: Equatable, Sendable {
    public var text: String
    /// nil: an ordinary item; false / true: an unticked / ticked task (`- [ ]` / `- [x]`).
    public var checkbox: Bool?
    /// Zero-based line in the source text, so a tick can be written back. -1 if unknown.
    public var line: Int
    public var children: [MarkdownList]

    public init(text: String, checkbox: Bool? = nil, line: Int = -1, children: [MarkdownList] = []) {
        self.text = text
        self.checkbox = checkbox
        self.line = line
        self.children = children
    }
}

public struct MarkdownList: Equatable, Sendable {
    public var ordered: Bool
    public var start: Int
    public var items: [MarkdownListItem]

    public init(ordered: Bool, start: Int = 1, items: [MarkdownListItem]) {
        self.ordered = ordered
        self.start = start
        self.items = items
    }
}

public struct MarkdownTable: Equatable, Sendable {
    public enum Alignment: Sendable { case leading, center, trailing }
    public var header: [String]
    public var alignments: [Alignment]
    public var rows: [[String]]
}

public enum MarkdownBlock: Equatable, Sendable {
    case heading(level: Int, text: String)
    case paragraph(String)
    case list(MarkdownList)
    case quote([MarkdownBlock])
    case code(language: String?, text: String)
    case table(MarkdownTable)
    case rule
}

/// A small Markdown block parser for what models write: headings, paragraphs, nested bullet,
/// numbered and task lists, quotes, fenced code, tables and rules. Inline styling (bold, links)
/// is left to the renderer.
public enum MarkdownBlocks {
    private struct Line {
        let number: Int
        let text: String
        var trimmed: String { text.trimmingCharacters(in: .whitespaces) }
    }

    public static func parse(_ text: String) -> [MarkdownBlock] {
        var lines = text.components(separatedBy: "\n").enumerated().map { Line(number: $0.offset, text: $0.element) }
        lines = skippingFrontMatter(lines)
        return blocks(from: lines)
    }

    /// Flips the `[ ]` / `[x]` on a zero-based `line`. Nil if that line isn't a task item.
    public static func toggleCheckbox(in text: String, line: Int) -> String? {
        var lines = text.components(separatedBy: "\n")
        guard lines.indices.contains(line),
              let match = lines[line].firstMatch(of: /^(\s*(?:[-*+]|\d{1,9}[.)])\s+\[)([ xX])(\].*)$/) else { return nil }
        lines[line] = String(match.1) + (match.2 == " " ? "x" : " ") + String(match.3)
        return lines.joined(separator: "\n")
    }

    // MARK: Blocks

    private static func skippingFrontMatter(_ lines: [Line]) -> [Line] {
        guard let first = lines.first, first.trimmed == "---",
              let close = lines.dropFirst().firstIndex(where: { $0.trimmed == "---" }) else { return lines }
        return Array(lines[(close + 1)...])
    }

    private static func blocks(from lines: [Line]) -> [MarkdownBlock] {
        var out: [MarkdownBlock] = []
        var i = 0
        while i < lines.count {
            let line = lines[i]
            let t = line.trimmed
            if t.isEmpty { i += 1; continue }

            if let fence = fenceMarker(t) {
                let language = String(t.dropFirst(fence.count)).trimmingCharacters(in: .whitespaces)
                var body: [String] = []
                i += 1
                while i < lines.count, !lines[i].trimmed.hasPrefix(fence) { body.append(lines[i].text); i += 1 }
                i += 1   // the closing fence
                out.append(.code(language: language.isEmpty ? nil : language, text: body.joined(separator: "\n")))
                continue
            }
            if let h = t.wholeMatch(of: /^(#{1,6})\s+(.+?)(?:\s+#+)?$/) {
                out.append(.heading(level: h.1.count, text: String(h.2)))
                i += 1; continue
            }
            if t.wholeMatch(of: /^(-{3,}|\*{3,}|_{3,})$/) != nil {
                out.append(.rule); i += 1; continue
            }
            if t.hasPrefix(">") {
                var inner: [Line] = []
                while i < lines.count, lines[i].trimmed.hasPrefix(">") {
                    var s = lines[i].trimmed.dropFirst()
                    if s.first == " " { s = s.dropFirst() }
                    inner.append(Line(number: lines[i].number, text: String(s)))
                    i += 1
                }
                out.append(.quote(blocks(from: inner)))
                continue
            }
            if t.contains("|"), i + 1 < lines.count, let alignments = separatorAlignments(lines[i + 1].trimmed) {
                let header = cells(of: t)
                var rows: [[String]] = []
                i += 2
                while i < lines.count, lines[i].trimmed.contains("|"), !lines[i].trimmed.isEmpty {
                    rows.append(cells(of: lines[i].trimmed)); i += 1
                }
                let width = header.count
                func fit(_ r: [String]) -> [String] { Array((r + Array(repeating: "", count: max(0, width - r.count))).prefix(width)) }
                out.append(.table(MarkdownTable(
                    header: header,
                    alignments: (alignments + Array(repeating: .leading, count: max(0, width - alignments.count))).prefix(width).map { $0 },
                    rows: rows.map(fit)
                )))
                continue
            }
            if itemMatch(line) != nil {
                let list = parseList(lines, &i, indent: itemMatch(line)!.indent)
                out.append(.list(list))
                continue
            }

            // A paragraph runs until a blank line or the start of another block.
            var para: [String] = []
            while i < lines.count {
                let l = lines[i], lt = l.trimmed
                if lt.isEmpty || fenceMarker(lt) != nil || lt.hasPrefix(">") || itemMatch(l) != nil
                    || lt.wholeMatch(of: /^#{1,6}\s+.+/) != nil || lt.wholeMatch(of: /^(-{3,}|\*{3,}|_{3,})$/) != nil { break }
                para.append(l.text.trimmingCharacters(in: .whitespaces))
                i += 1
            }
            if !para.isEmpty { out.append(.paragraph(para.joined(separator: "\n"))) }
        }
        return out
    }

    // MARK: Lists

    private struct ItemMatch {
        let indent: Int
        let ordered: Bool
        let number: Int
        let text: String
    }

    private static func itemMatch(_ line: Line) -> ItemMatch? {
        guard let m = line.text.wholeMatch(of: /^([ \t]*)([-*+]|\d{1,9}[.)])[ \t]+(.*)$/) else { return nil }
        // A rule ("- - -", "***") isn't a list.
        if line.trimmed.wholeMatch(of: /^(-{3,}|\*{3,})$/) != nil { return nil }
        let marker = String(m.2)
        let ordered = marker.first?.isNumber == true
        return ItemMatch(
            indent: width(of: String(m.1)), ordered: ordered,
            number: ordered ? Int(marker.dropLast()) ?? 1 : 0, text: String(m.3)
        )
    }

    private static func width(of whitespace: String) -> Int {
        whitespace.reduce(0) { $0 + ($1 == "\t" ? 4 : 1) }
    }

    private static func parseList(_ lines: [Line], _ i: inout Int, indent: Int) -> MarkdownList {
        let first = itemMatch(lines[i])!
        var list = MarkdownList(ordered: first.ordered, start: first.ordered ? first.number : 1, items: [])

        while i < lines.count {
            let line = lines[i]
            if line.trimmed.isEmpty {
                // A blank line only ends the list if no more of it follows.
                var j = i
                while j < lines.count, lines[j].trimmed.isEmpty { j += 1 }
                if j < lines.count, let next = itemMatch(lines[j]), next.indent >= indent,
                   next.indent > indent || next.ordered == list.ordered { i = j; continue }
                break
            }
            guard let m = itemMatch(line) else {
                // A wrapped line belonging to the previous item.
                if width(of: String(line.text.prefix(while: { $0 == " " || $0 == "\t" }))) > indent,
                   !list.items.isEmpty, fenceMarker(line.trimmed) == nil, !line.trimmed.hasPrefix(">") {
                    list.items[list.items.count - 1].text += "\n" + line.trimmed
                    i += 1; continue
                }
                break
            }
            if m.indent < indent { break }
            // A bullet list followed by a numbered one (or the reverse) is two lists.
            if m.indent == indent, m.ordered != list.ordered, !list.items.isEmpty { break }
            if m.indent > indent, !list.items.isEmpty {
                let child = parseList(lines, &i, indent: m.indent)
                list.items[list.items.count - 1].children.append(child)
                continue
            }

            var text = m.text
            var checkbox: Bool?
            if let box = text.wholeMatch(of: /^\[([ xX])\][ \t]+(.*)$/) {
                checkbox = box.1 != " "
                text = String(box.2)
            } else if let bare = text.wholeMatch(of: /^\[([ xX])\]$/) {
                checkbox = bare.1 != " "
                text = ""
            }
            list.items.append(MarkdownListItem(text: text, checkbox: checkbox, line: line.number))
            i += 1
        }
        return list
    }

    // MARK: Code and tables

    private static func fenceMarker(_ trimmed: String) -> String? {
        if trimmed.hasPrefix("```") { return "```" }
        if trimmed.hasPrefix("~~~") { return "~~~" }
        return nil
    }

    private static func cells(of row: String) -> [String] {
        var s = Substring(row)
        if s.hasPrefix("|") { s = s.dropFirst() }
        if s.hasSuffix("|") { s = s.dropLast() }
        return s.split(separator: "|", omittingEmptySubsequences: false).map { $0.trimmingCharacters(in: .whitespaces) }
    }

    private static func separatorAlignments(_ row: String) -> [MarkdownTable.Alignment]? {
        guard row.contains("-"), row.contains("|") || row.hasPrefix(":") || row.hasPrefix("-") else { return nil }
        let parts = cells(of: row)
        guard !parts.isEmpty, parts.allSatisfy({ $0.wholeMatch(of: /^:?-+:?$/) != nil }) else { return nil }
        return parts.map { part in
            switch (part.hasPrefix(":"), part.hasSuffix(":")) {
            case (true, true): .center
            case (false, true): .trailing
            default: .leading
            }
        }
    }
}
