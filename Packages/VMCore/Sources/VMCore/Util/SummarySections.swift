import Foundation

/// The parts of a written summary worth showing at a glance: the TL;DR, decisions, action
/// items (with who owns them) and open questions. Found by heading, so a custom prompt that
/// doesn't produce them simply yields nothing.
public struct SummarySections: Equatable, Sendable {
    public struct ActionItem: Equatable, Sendable {
        /// The name in bold at the start ("**Priya** — send the deck"), if there is one.
        public var assignee: String?
        /// What's to do, with any inline Markdown intact.
        public var text: String
        public var checked: Bool
        /// Zero-based line in the summary, to write a tick back.
        public var line: Int
        public var isMine: Bool
    }

    public var tldr: String?
    public var decisions: [String]
    public var actions: [ActionItem]
    public var questions: [String]

    public var hasContent: Bool { tldr != nil || !decisions.isEmpty || !actions.isEmpty || !questions.isEmpty }
    public var myActions: [ActionItem] { actions.filter(\.isMine) }

    private enum Section { case none, tldr, decisions, actions, questions }

    public static func parse(_ markdown: String) -> SummarySections {
        var result = SummarySections(tldr: nil, decisions: [], actions: [], questions: [])
        var section = Section.none
        var tldrParts: [String] = []

        for block in MarkdownBlocks.parse(markdown) {
            switch block {
            case .heading(_, let text):
                section = sectionKind(for: text)
            case .paragraph(let text):
                if section == .tldr { tldrParts.append(text) }
            case .list(let list):
                for item in list.items {
                    let text = item.text.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !isPlaceholder(text) else { continue }
                    switch section {
                    case .tldr: tldrParts.append(text)
                    case .decisions: result.decisions.append(text)
                    case .questions: result.questions.append(text)
                    case .actions: result.actions.append(action(from: item, text: text))
                    case .none: break
                    }
                }
            default:
                break
            }
        }
        let tldr = tldrParts.joined(separator: " ").trimmingCharacters(in: .whitespacesAndNewlines)
        result.tldr = tldr.isEmpty || isPlaceholder(tldr) ? nil : tldr
        return result
    }

    private static func sectionKind(for heading: String) -> Section {
        let h = heading.lowercased()
        if h.contains("tl;dr") || h.contains("tldr") || h.hasPrefix("summary") { return .tldr }
        if h.contains("decision") { return .decisions }
        if h.contains("action") { return .actions }
        if h.contains("question") { return .questions }
        return .none
    }

    /// "unspecified", "none", "n/a": the prompt's way of saying a section is empty.
    private static func isPlaceholder(_ text: String) -> Bool {
        let t = text.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: " .*_-—–"))
        return t.isEmpty || ["unspecified", "none", "n/a", "na", "nothing", "no decisions", "no action items", "no open questions"].contains(t)
    }

    private static func action(from item: MarkdownListItem, text: String) -> ActionItem {
        var assignee: String?
        var rest = text
        if let m = text.wholeMatch(of: /^\*\*(.+?)\*\*\s*[—–:\-]*\s*(.*)$/) {
            assignee = String(m.1).trimmingCharacters(in: .whitespaces)
            rest = String(m.2)
        }
        let who = assignee?.lowercased() ?? ""
        let mine = who == "you" || who.hasPrefix("you ") || who.hasPrefix("you(") || who.hasPrefix("you/") || who.hasPrefix("you,")
        return ActionItem(assignee: assignee, text: rest, checked: item.checkbox == true, line: item.line, isMine: mine)
    }
}
