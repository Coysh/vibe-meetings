import SwiftUI
import VMCore

/// A written-up meeting: the Markdown, with (for the main summary) an "At a glance" card on top.
struct SummaryView: View {
    let markdown: String
    /// Show the TL;DR / decisions / your actions card. Off for template write-ups, which have their own shape.
    var showsGlance = false
    /// Called with a task's source line when it's ticked. Nil keeps tasks read-only.
    var onToggleCheckbox: ((Int) -> Void)?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Tokens.Space.l) {
                if markdown.isEmpty {
                    Text("No summary yet — stop the recording or click Generate Summary.")
                        .foregroundStyle(.secondary)
                } else {
                    if showsGlance {
                        let sections = SummarySections.parse(markdown)
                        if sections.hasContent {
                            AtAGlanceCard(sections: sections, onToggleCheckbox: onToggleCheckbox)
                        }
                    }
                    MarkdownView(markdown: markdown, onToggleCheckbox: onToggleCheckbox)
                }
            }
            .padding(.vertical, Tokens.Space.l)
            .readableWidth()
            .padding(.horizontal, Tokens.Space.xl)
        }
    }
}

/// The TL;DR, how many decisions and actions there were, and the actions that are yours to tick off.
private struct AtAGlanceCard: View {
    let sections: SummarySections
    let onToggleCheckbox: ((Int) -> Void)?

    var body: some View {
        VStack(alignment: .leading, spacing: Tokens.Space.m) {
            Label("At a glance", systemImage: "sparkles")
                .font(.caption.weight(.semibold))
                .foregroundStyle(Color.accentColor)
                .textCase(.uppercase)

            if let tldr = sections.tldr {
                Text(MarkdownView.inline(tldr))
                    .font(.system(.title3, design: .serif))
                    .lineSpacing(3)
                    .fixedSize(horizontal: false, vertical: true)
            }

            if let counts = countsLine {
                Text(counts).font(.callout).foregroundStyle(.secondary)
            }

            let mine = sections.myActions
            if !mine.isEmpty {
                Divider()
                VStack(alignment: .leading, spacing: 6) {
                    Text("Yours to do").font(.subheadline.weight(.semibold))
                    ForEach(mine.indices, id: \.self) { index in
                        action(mine[index])
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .card()
        .textSelection(.enabled)
    }

    @ViewBuilder
    private func action(_ item: SummarySections.ActionItem) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            let icon = Image(systemName: item.checked ? "checkmark.square.fill" : "square")
                .foregroundStyle(item.checked ? Color.accentColor : .secondary)
            if let onToggleCheckbox, item.line >= 0 {
                Button { onToggleCheckbox(item.line) } label: { icon }
                    .buttonStyle(.plain)
                    .help(item.checked ? "Mark as not done" : "Mark as done")
                    .accessibilityLabel(item.checked ? "Done" : "Not done")
            } else {
                icon
            }
            Text(MarkdownView.inline(item.text))
                .strikethrough(item.checked, color: .secondary)
                .foregroundStyle(item.checked ? .secondary : .primary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    /// "3 decisions · 4 actions (2 yours) · 1 open question"
    private var countsLine: String? {
        var parts: [String] = []
        let d = sections.decisions.count
        if d > 0 { parts.append("\(d) decision\(d == 1 ? "" : "s")") }
        let a = sections.actions.count
        if a > 0 {
            let mine = sections.myActions.count
            parts.append("\(a) action\(a == 1 ? "" : "s")" + (mine > 0 ? " (\(mine) yours)" : ""))
        }
        let q = sections.questions.count
        if q > 0 { parts.append("\(q) open question\(q == 1 ? "" : "s")") }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }
}
