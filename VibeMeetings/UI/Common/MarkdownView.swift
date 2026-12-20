import SwiftUI
import VMCore

/// Renders Markdown as native views: headings, nested lists, tickable task items, quotes,
/// code and tables. Selection works across the whole document, not one paragraph at a time.
struct MarkdownView: View {
    let markdown: String
    /// Called with the zero-based source line of a task item the user ticks. Nil makes tasks read-only.
    var onToggleCheckbox: ((Int) -> Void)?

    var body: some View {
        VStack(alignment: .leading, spacing: Tokens.Space.m) {
            let blocks = MarkdownBlocks.parse(markdown)
            ForEach(blocks.indices, id: \.self) { index in
                MarkdownBlockView(block: blocks[index], onToggleCheckbox: onToggleCheckbox)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .textSelection(.enabled)
    }

    /// Bold, italic, code and links within a line.
    static func inline(_ text: String) -> AttributedString {
        (try? AttributedString(markdown: text, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)))
            ?? AttributedString(text)
    }
}

private struct MarkdownBlockView: View {
    let block: MarkdownBlock
    let onToggleCheckbox: ((Int) -> Void)?

    var body: some View {
        switch block {
        case .heading(let level, let text):
            Text(MarkdownView.inline(text))
                .font(Self.headingFont(level))
                .padding(.top, level == 1 ? Tokens.Space.m : level == 2 ? Tokens.Space.l : Tokens.Space.xs)
                .accessibilityAddTraits(.isHeader)

        case .paragraph(let text):
            Text(MarkdownView.inline(text)).lineSpacing(3)

        case .list(let list):
            MarkdownListView(list: list, depth: 0, onToggleCheckbox: onToggleCheckbox)

        case .quote(let blocks):
            HStack(alignment: .top, spacing: Tokens.Space.m) {
                RoundedRectangle(cornerRadius: 1.5).fill(Color.accentColor.opacity(0.5)).frame(width: 3)
                VStack(alignment: .leading, spacing: Tokens.Space.s) {
                    ForEach(blocks.indices, id: \.self) { MarkdownBlockView(block: blocks[$0], onToggleCheckbox: onToggleCheckbox) }
                }
                .foregroundStyle(.secondary)
            }

        case .code(_, let text):
            ScrollView(.horizontal, showsIndicators: false) {
                Text(text)
                    .font(.system(.callout, design: .monospaced))
                    .padding(Tokens.Space.m)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .background(Tokens.raised, in: RoundedRectangle(cornerRadius: Tokens.Radius.row, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: Tokens.Radius.row, style: .continuous).strokeBorder(Tokens.stroke))

        case .table(let table):
            MarkdownTableView(table: table)

        case .rule:
            Divider().padding(.vertical, Tokens.Space.xs)
        }
    }

    /// Serif for the big headings, in keeping with the page titles.
    private static func headingFont(_ level: Int) -> Font {
        switch level {
        case 1: .system(.title2, design: .serif).weight(.semibold)
        case 2: .system(.title3).weight(.semibold)
        case 3: .headline
        default: .subheadline.bold()
        }
    }
}

private struct MarkdownListView: View {
    let list: MarkdownList
    let depth: Int
    let onToggleCheckbox: ((Int) -> Void)?

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            ForEach(list.items.indices, id: \.self) { index in
                let item = list.items[index]
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    marker(for: item, number: list.start + index)
                    VStack(alignment: .leading, spacing: 4) {
                        if !item.text.isEmpty {
                            Text(MarkdownView.inline(item.text))
                                .lineSpacing(2)
                                .strikethrough(item.checkbox == true, color: .secondary)
                                .foregroundStyle(item.checkbox == true ? .secondary : .primary)
                        }
                        ForEach(item.children.indices, id: \.self) { child in
                            MarkdownListView(list: item.children[child], depth: depth + 1, onToggleCheckbox: onToggleCheckbox)
                        }
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func marker(for item: MarkdownListItem, number: Int) -> some View {
        if let done = item.checkbox {
            let icon = Image(systemName: done ? "checkmark.square.fill" : "square")
                .foregroundStyle(done ? Color.accentColor : .secondary)
            if let onToggleCheckbox, item.line >= 0 {
                Button { onToggleCheckbox(item.line) } label: { icon }
                    .buttonStyle(.plain)
                    .help(done ? "Mark as not done" : "Mark as done")
                    .accessibilityLabel(done ? "Done" : "Not done")
            } else {
                icon.accessibilityLabel(done ? "Done" : "Not done")
            }
        } else if list.ordered {
            Text("\(number).")
                .monospacedDigit()
                .foregroundStyle(.secondary)
                .frame(minWidth: 18, alignment: .trailing)
        } else {
            Text(depth == 0 ? "\u{2022}" : "\u{2013}")
                .foregroundStyle(.secondary)
                .frame(minWidth: 10)
        }
    }
}

private struct MarkdownTableView: View {
    let table: MarkdownTable

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            Grid(alignment: .leading, horizontalSpacing: Tokens.Space.l, verticalSpacing: Tokens.Space.s) {
                GridRow {
                    ForEach(table.header.indices, id: \.self) { column in
                        cell(table.header[column], column: column).font(.subheadline.weight(.semibold))
                    }
                }
                Divider().gridCellUnsizedAxes(.horizontal)
                ForEach(table.rows.indices, id: \.self) { row in
                    GridRow {
                        ForEach(table.rows[row].indices, id: \.self) { column in
                            cell(table.rows[row][column], column: column)
                        }
                    }
                }
            }
            .padding(Tokens.Space.m)
        }
        .background(Tokens.raised, in: RoundedRectangle(cornerRadius: Tokens.Radius.row, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: Tokens.Radius.row, style: .continuous).strokeBorder(Tokens.stroke))
    }

    private func cell(_ text: String, column: Int) -> some View {
        let alignment: Alignment = switch table.alignments.indices.contains(column) ? table.alignments[column] : .leading {
        case .leading: .leading
        case .center: .center
        case .trailing: .trailing
        }
        return Text(MarkdownView.inline(text))
            .frame(maxWidth: 320, alignment: alignment)
            .fixedSize(horizontal: false, vertical: true)
    }
}
