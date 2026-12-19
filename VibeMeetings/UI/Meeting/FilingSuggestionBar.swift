import SwiftUI
import VMCore

/// "Suggested: file in Clients/Acme" with the reason, and what else the engine proposed. Each
/// part can be ticked off before applying; "Not now" makes automatic filing leave the meeting alone.
struct FilingSuggestionBar: View {
    @Environment(AppEnvironment.self) private var env
    let meetingID: UUID
    let suggestion: FilingSuggestion

    @State private var moveFolder = true
    @State private var setTitle = true
    @State private var addLabels = true
    @State private var isWorking = false

    private var hasFolder: Bool { suggestion.folderPath != nil || suggestion.newFolderPath != nil }
    private var anythingTicked: Bool {
        (hasFolder && moveFolder) || (suggestion.title != nil && setTitle) || (!suggestion.labels.isEmpty && addLabels)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Tokens.Space.s) {
            HStack(spacing: Tokens.Space.s) {
                Image(systemName: suggestion.isRules ? "folder.badge.questionmark" : "sparkles")
                    .foregroundStyle(Color.accentColor)
                Text(headline).font(.headline)
                Spacer(minLength: 0)
                Text(confidenceText)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            if !suggestion.reason.isEmpty {
                Text(suggestion.reason)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            VStack(alignment: .leading, spacing: 4) {
                if let path = suggestion.folderPath {
                    Toggle(isOn: $moveFolder) { Label("File in **\(path)**", systemImage: "folder") }
                } else if let path = suggestion.newFolderPath {
                    Toggle(isOn: $moveFolder) { Label("Create **\(path)** and file it there", systemImage: "folder.badge.plus") }
                }
                if let title = suggestion.title {
                    Toggle(isOn: $setTitle) { Label("Call it **\(title)**", systemImage: "textformat") }
                }
                if !suggestion.labels.isEmpty {
                    Toggle(isOn: $addLabels) {
                        Label("Add labels " + suggestion.labels.map { "#\($0)" }.joined(separator: " "), systemImage: "tag")
                    }
                }
            }
            .toggleStyle(.checkbox)
            .font(.callout)

            HStack(spacing: Tokens.Space.s) {
                Button("Apply") { run { await env.analysisService.accept(
                    suggestion, meetingID: meetingID, moveFolder: moveFolder, setTitle: setTitle, addLabels: addLabels
                ) } }
                .buttonStyle(.capsule(.primary))
                .disabled(!anythingTicked || isWorking)

                Button("Not now") { run { await env.analysisService.dismiss(meetingID: meetingID) } }
                    .buttonStyle(.capsule(.secondary))
                    .disabled(isWorking)

                if isWorking { ProgressView().controlSize(.small) }
            }
        }
        .card()
        .accessibilityElement(children: .contain)
    }

    private var headline: String {
        if suggestion.folderPath != nil || suggestion.newFolderPath != nil { return "Suggested filing" }
        return "Suggestions for this meeting"
    }

    private var confidenceText: String {
        if suggestion.isRules { return "From the library — not asked the engine" }
        let c = suggestion.analysis.analysis.confidence
        return c >= FilingPolicy.confidentThreshold ? "Confident" : (c >= 0.5 ? "Fairly sure" : "A guess")
    }

    private func run(_ work: @escaping () async -> Void) {
        isWorking = true
        Task {
            await work()
            isWorking = false
        }
    }
}

/// "Filed by AI" on a meeting the app placed itself; click for why, and to undo.
struct FiledByAIChip: View {
    @Environment(AppEnvironment.self) private var env
    let meetingID: UUID
    let filing: FilingRecord
    @State private var showing = false

    var body: some View {
        Button { showing.toggle() } label: {
            Chip(text: "Filed by AI", systemImage: "sparkles", tint: .accentColor)
        }
        .buttonStyle(.plain)
        .help(filing.reason ?? "Filed automatically")
        .popover(isPresented: $showing, arrowEdge: .bottom) {
            VStack(alignment: .leading, spacing: Tokens.Space.s) {
                Text("Organised automatically").font(.headline)
                if let reason = filing.reason, !reason.isEmpty {
                    Text(reason).font(.callout).fixedSize(horizontal: false, vertical: true)
                }
                if let confidence = filing.confidence {
                    Text("Confidence \(Int((confidence * 100).rounded()))%")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Text(changes).font(.caption).foregroundStyle(.secondary)
                Button("Undo") {
                    showing = false
                    Task { await env.analysisService.undo(meetingID: meetingID) }
                }
                .buttonStyle(.capsule(.secondary))
            }
            .padding()
            .frame(width: 300)
        }
    }

    private var changes: String {
        var parts: [String] = []
        if let folder = filing.previousFolder { parts.append("moved from \(folder.isEmpty ? "the Inbox" : folder)") }
        if let title = filing.previousTitle { parts.append("was titled “\(title)”") }
        if filing.previousLabels != nil { parts.append("labels added") }
        return parts.isEmpty ? "" : "Changed: " + parts.joined(separator: ", ") + "."
    }
}

/// The "Filed … — Undo" message, bottom of the window, for a few seconds.
struct FilingToastHost: View {
    @Environment(AppEnvironment.self) private var env

    var body: some View {
        Group {
            if let notice = env.analysisService.notice {
                HStack(spacing: Tokens.Space.m) {
                    Image(systemName: "sparkles").foregroundStyle(Color.accentColor)
                    VStack(alignment: .leading, spacing: 0) {
                        Text(notice.summary).font(.callout.weight(.medium))
                        Text(notice.meetingTitle).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    }
                    Button("Undo") { Task { await env.analysisService.undo(meetingID: notice.meetingID) } }
                        .buttonStyle(.capsule(.secondary))
                    Button {
                        env.analysisService.notice = nil
                    } label: {
                        Image(systemName: "xmark").font(.caption.weight(.semibold))
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(.secondary)
                    .accessibilityLabel("Dismiss")
                }
                .padding(.horizontal, Tokens.Space.l)
                .padding(.vertical, Tokens.Space.m)
                .background(.regularMaterial, in: Capsule())
                .overlay(Capsule().strokeBorder(Tokens.stroke))
                .shadow(color: .black.opacity(0.2), radius: 12, y: 4)
                .padding(.bottom, Tokens.Space.xl)
                .transition(.move(edge: .bottom).combined(with: .opacity))
                .task(id: notice.id) {
                    try? await Task.sleep(for: .seconds(12))
                    if env.analysisService.notice?.id == notice.id { env.analysisService.notice = nil }
                }
            }
        }
        .animation(.easeOut(duration: 0.2), value: env.analysisService.notice)
    }
}
