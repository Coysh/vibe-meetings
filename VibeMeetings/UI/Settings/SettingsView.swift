import ServiceManagement
import SwiftUI
import UserNotifications
import VMCalendar
import VMCore
import VMRecording
import VMSummarization
import VMTranscription

struct SettingsView: View {
    @Environment(AppEnvironment.self) private var env

    var body: some View {
        TabView {
            GeneralSettingsView().tabItem { Label("General", systemImage: "gear") }
            RecordingSettingsView().tabItem { Label("Recording", systemImage: "waveform") }
            EngineSettingsView().tabItem { Label("Engines", systemImage: "cpu") }
            OrganisingSettingsView().tabItem { Label("Organising", systemImage: "folder.badge.gearshape") }
            CalendarSettingsView().tabItem { Label("Calendar", systemImage: "calendar") }
            NotificationSettingsView().tabItem { Label("Notifications", systemImage: "bell") }
            PromptSettingsView().tabItem { Label("Prompts", systemImage: "text.quote") }
            ConnectionsSettingsView().tabItem { Label("Claude", systemImage: "link") }
        }
        // Resizable (see `.windowResizability` on the Settings scene); every
        // tab scrolls, so long lists like calendars are never cut off.
        .frame(minWidth: 560, idealWidth: 600, minHeight: 480, idealHeight: 640)
    }
}

private struct GeneralSettingsView: View {
    @Environment(AppEnvironment.self) private var env
    @State private var launchAtLogin: Bool = SMAppService.mainApp.status == .enabled
    @State private var newOrgName: String = ""
    @State private var launchError: String?

    var body: some View {
        Form {
            Picker("Appearance", selection: Bindable(env).appearance) {
                ForEach(AppearanceMode.allCases) { mode in
                    Text(mode.title).tag(mode)
                }
            }

            Toggle("Launch at login", isOn: $launchAtLogin)
                .onChange(of: launchAtLogin) { _, enabled in
                    do {
                        if enabled {
                            try SMAppService.mainApp.register()
                        } else {
                            try SMAppService.mainApp.unregister()
                        }
                    } catch {
                        // Revert the toggle and say why (it used to flip back silently).
                        launchAtLogin = SMAppService.mainApp.status == .enabled
                        launchError = error.localizedDescription
                    }
                }

            LabeledContent("Meetings folder") {
                HStack {
                    Text(env.rootURL.path).truncationMode(.middle)
                    Button("Choose…") {
                        let panel = NSOpenPanel()
                        panel.canChooseDirectories = true
                        panel.canChooseFiles = false
                        panel.allowsMultipleSelection = false
                        if panel.runModal() == .OK, let url = panel.url {
                            try? env.setRoot(url)
                        }
                    }
                }
            }

            Section("Setup") {
                Button("Run setup again…") {
                    env.hasCompletedOnboarding = false
                    env.presenter.show()
                }
                Text("Walks through permissions, the transcription model and calendar access again.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section("Organizations") {
                ForEach(env.configuredOrgs, id: \.self) { org in
                    HStack {
                        Text(org)
                        Spacer()
                        Button {
                            var orgs = env.configuredOrgs
                            orgs.removeAll { $0 == org }
                            env.setConfiguredOrgs(orgs)
                        } label: {
                            Image(systemName: "minus.circle.fill")
                                .foregroundStyle(.red)
                        }
                        .buttonStyle(.borderless)
                        .help("Remove \(org)")
                        .accessibilityLabel("Remove organization \(org)")
                    }
                }

                HStack {
                    TextField("New organization", text: $newOrgName)
                        .textFieldStyle(.roundedBorder)
                    Button {
                        let name = newOrgName.trimmingCharacters(in: .whitespacesAndNewlines)
                        guard !name.isEmpty else { return }
                        var orgs = env.configuredOrgs
                        if !orgs.contains(where: { $0.caseInsensitiveCompare(name) == .orderedSame }) {
                            orgs.append(name)
                            env.setConfiguredOrgs(orgs)
                        }
                        newOrgName = ""
                    } label: {
                        Image(systemName: "plus.circle.fill")
                            .foregroundStyle(.green)
                    }
                    .buttonStyle(.borderless)
                    .help("Add organization")
                    .accessibilityLabel("Add organization")
                    .disabled(newOrgName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }

                Text("Organizations offered when you edit a meeting's details. A meeting only gets one if you choose it.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section("Updates") {
                HStack {
                    Button("Check for Updates") {
                        env.sparkleUpdater.checkForUpdates()
                    }
                    .disabled(!env.sparkleUpdater.canCheckForUpdates)
                }

                Toggle("Automatically check for updates", isOn: Binding(
                    get: { env.sparkleUpdater.automaticallyChecksForUpdates },
                    set: { env.sparkleUpdater.automaticallyChecksForUpdates = $0 }
                ))

                Text("Updates are delivered via Sparkle and checked securely against the appcast feed.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .alert("Couldn't change launch at login", isPresented: Binding(
            get: { launchError != nil }, set: { if !$0 { launchError = nil } }
        )) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(launchError ?? "")
        }
    }
}

/// Everything about capturing audio: which microphone, echo, and how a
/// recording ends. (These were spread across General and Notifications.)
private struct RecordingSettingsView: View {
    @Environment(AppEnvironment.self) private var env
    @AppStorage(AppEnvironment.menuBarEnabledKey) private var showMenuBar = true
    @State private var inputDevices: [AudioInputDevice] = AudioDeviceEnumerator.inputDevices()

    /// Binding that maps `nil` (system default) ↔ empty string for the Picker.
    private var micSelection: Binding<String> {
        Binding(
            get: { env.selectedMicDeviceUID ?? "" },
            set: { env.setMicDevice(uid: $0.isEmpty ? nil : $0) }
        )
    }

    var body: some View {
        @Bindable var env = env
        Form {
            Section("Microphone") {
                Picker("Input", selection: micSelection) {
                    Text("System Default").tag("")
                    ForEach(inputDevices) { device in
                        Text(device.name + (device.isDefault ? " (Default)" : ""))
                            .tag(device.uid)
                    }
                }

                if let uid = env.selectedMicDeviceUID,
                   !inputDevices.contains(where: { $0.uid == uid }) {
                    Label("Selected microphone is not currently connected.", systemImage: "exclamationmark.triangle")
                        .font(.caption)
                        .foregroundStyle(.orange)
                }

                Text("Changing this during a recording switches straight away.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section("Speaker echo") {
                Toggle("Remove speaker echo from my transcript", isOn: Bindable(env).echoCancellationEnabled)
                Text("Using speakers instead of headphones? Your microphone hears the other people through the room, which garbles your side of the transcript. This cancels that echo using the call audio as a reference. Headphones are detected automatically and left untouched; they remain the surest fix. Your saved recording is never altered.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Section("Speakers") {
                Toggle("Identify individual speakers after each meeting", isOn: $env.speakerDetectionEnabled)
                Text("On group calls, splits “Others” into Speaker 1, Speaker 2 … so you can see who said what and rename them. Runs on this Mac after the recording stops; the speaker models (about 20 MB) download once from Hugging Face. 1:1 calls are left as they are. For past meetings, use Detect speakers… under a transcript.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Section("Ending a recording") {
                Toggle("Suggest stopping when a meeting seems to have ended", isOn: Binding(
                    get: { env.meetingEndDetector.autoEndEnabled },
                    set: { env.meetingEndDetector.autoEndEnabled = $0 }
                ))

                if env.meetingEndDetector.autoEndEnabled {
                    LabeledContent("Silence threshold") {
                        Picker("", selection: Binding(
                            get: { env.meetingEndDetector.silenceThresholdSeconds },
                            set: { env.meetingEndDetector.silenceThresholdSeconds = $0 }
                        )) {
                            Text("1 minute").tag(TimeInterval(60))
                            Text("2 minutes").tag(TimeInterval(120))
                            Text("3 minutes").tag(TimeInterval(180))
                            Text("5 minutes").tag(TimeInterval(300))
                        }
                        .frame(width: 150)
                    }

                    Toggle("Watch the meeting app (Teams, Zoom…) for the call ending", isOn: Binding(
                        get: { env.meetingEndDetector.appMonitoringEnabled },
                        set: { env.meetingEndDetector.appMonitoringEnabled = $0 }
                    ))

                    Text("Asks whether to stop when the scheduled end time has passed, everything has gone quiet, or the meeting app has quit. It never stops a recording by itself. Choosing “Keep recording” only quiets that one reason, for a while.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                Toggle("Notify if microphone picks up no audio", isOn: Binding(
                    get: { env.meetingEndDetector.micSilenceNotificationEnabled },
                    set: { env.meetingEndDetector.micSilenceNotificationEnabled = $0 }
                ))

                Text("Sends a system notification if your mic appears dead (muted, wrong device, permission issue) even while the rest of the call is still audible.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }


            Section {
                Toggle("Show floating indicator", isOn: $env.showRecordingOverlay)
                if env.showRecordingOverlay {
                    Picker("Indicator size", selection: $env.recordingOverlaySize) {
                        ForEach(OverlaySizeMode.allCases) { mode in
                            Text(mode.title).tag(mode)
                        }
                    }
                    Button("Reset Indicator Position") {
                        env.resetRecordingOverlayPosition()
                    }
                }
                Text("A small pill that floats above other apps: “Not recording · Record” during a call, and a timer with Stop while recording. Drag it from anywhere — it snaps to screen edges. Compact is just the timer and Stop; Expanded is a resizable card with the scrolling live transcript, level meters and echo status. Right-click it to change its size or text size.")
                    .font(.caption)
                    .foregroundStyle(.secondary)

                Toggle("Show in menu bar", isOn: $showMenuBar)
            } header: {
                Text("Recording indicator")
            }

        }
        .formStyle(.grouped)
        // Plugging in a headset while this window is open should show up.
        .task {
            while !Task.isCancelled {
                inputDevices = AudioDeviceEnumerator.inputDevices()
                try? await Task.sleep(for: .seconds(2))
            }
        }
    }
}

private struct EngineSettingsView: View {
    @Environment(AppEnvironment.self) private var env
    @State private var engineKind: String = "whisperkit"
    @State private var models: [TranscriptionModelInfo] = []
    @State private var downloadingID: String? = nil
    @State private var downloadError: String? = nil
    @State private var ollamaURLString: String = ""
    @State private var ollamaTestResult: OllamaTestResult = .untested
    @State private var ollamaTesting: Bool = false
    @State private var openAIKey: String = ""
    @State private var openAIModel: String = ""
    @State private var openAIModels: [SummarizationModelInfo] = []
    @State private var openAITestResult: String? = nil
    @State private var openAITesting: Bool = false
    @State private var ollamaModels: [SummarizationModelInfo] = []
    @State private var ollamaModelsLoading: Bool = false
    @State private var downloadProgress: Double = 0
    @State private var modelsError: String?
    @State private var needsOpenAIKeyHint = false
    @State private var claudeStatus: ClaudeCodeCLI.Status?
    @State private var confirmImproveAll = false

    enum OllamaTestResult: Equatable {
        case untested
        case ok(version: String)
        case failure(String)
    }

    var body: some View {
        Form {
            Section {
                Picker("Write summaries with", selection: Binding(
                    get: { env.activeSummarizationKind },
                    set: { kind in
                        if kind == ClaudeCodeEngine.kind {
                            needsOpenAIKeyHint = false
                            env.setClaudeCode()
                            Task { claudeStatus = await ClaudeCodeCLI.status() }
                        } else if kind == "openai" {
                            if openAIKey.isEmpty {
                                // Previously this silently snapped back to Ollama.
                                needsOpenAIKeyHint = true
                            } else {
                                needsOpenAIKeyHint = false
                                env.setOpenAI(apiKey: openAIKey, modelId: openAIModel.isEmpty ? "gpt-4o-mini" : openAIModel)
                            }
                        } else {
                            needsOpenAIKeyHint = false
                            env.setOllamaAsSummarizer()
                        }
                    }
                )) {
                    Text("Ollama (on this Mac or your network)").tag("ollama")
                    Text("OpenAI (cloud)").tag("openai")
                    Text("Claude Code (cloud, your Claude account)").tag(ClaudeCodeEngine.kind)
                }
                if needsOpenAIKeyHint {
                    Label("Add an OpenAI API key in the OpenAI section below, press Test & Save, then choose OpenAI again.", systemImage: "info.circle")
                        .font(.caption)
                        .foregroundStyle(.orange)
                }
                Text(summarizerPrivacyNote)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } header: {
                Text("Summaries")
            }

            Section("Transcription") {
                Picker("Engine", selection: $engineKind) {
                    ForEach(env.transcriptionEngines, id: \.displayName) { engine in
                        Text(engine.displayName).tag(type(of: engine).kind)
                    }
                }
                .onChange(of: engineKind) { _, kind in
                    if let match = env.transcriptionEngines.first(where: { type(of: $0).kind == kind }) {
                        env.activeTranscriptionEngine = match
                    }
                    models = []
                    Task { await loadModels() }
                }

                if let modelsError {
                    Label("Couldn't list the models: \(modelsError)", systemImage: "exclamationmark.triangle.fill")
                        .font(.caption)
                        .foregroundStyle(.orange)
                    Button("Try again") { Task { await loadModels() } }
                } else if models.isEmpty {
                    HStack { Spacer(); ProgressView().controlSize(.small); Spacer() }
                } else {
                    ForEach(models) { m in modelRow(m) }
                }

                if let err = downloadError {
                    Text(err).font(.caption).foregroundStyle(.red)
                }
            }

            transcriptAccuracySection

            Section {
                TextField("Endpoint", text: $ollamaURLString, prompt: Text("http://127.0.0.1:11434"))
                    .textFieldStyle(.roundedBorder)
                    .autocorrectionDisabled()

                hostHint

                HStack {
                    Button("Test connection") { Task { await test() } }
                        .disabled(ollamaTesting || URL(string: ollamaURLString)?.host == nil)
                    Button("Save") { save() }
                        .buttonStyle(.borderedProminent)
                        .disabled(URL(string: ollamaURLString)?.host == nil
                                  || ollamaURLString == env.ollamaBaseURL.absoluteString)
                    if ollamaTesting { ProgressView().controlSize(.small) }
                    Spacer()
                }

                testResultRow

                if ollamaModelsLoading {
                    HStack {
                        Text("Default model")
                        Spacer()
                        ProgressView().controlSize(.small)
                    }
                } else if !ollamaModels.isEmpty {
                    Picker("Default model", selection: Binding(
                        get: { env.selectedOllamaModelId },
                        set: {
                            env.selectedOllamaModelId = $0
                            UserDefaults.standard.set($0, forKey: "VibeMeetings.SelectedOllamaModelId")
                        }
                    )) {
                        ForEach(ollamaModels) { m in
                            Text(m.displayName).tag(m.id)
                        }
                    }
                    .help("Used for both summaries and chat")
                } else {
                    TextField("Default model", text: Binding(
                        get: { env.selectedOllamaModelId },
                        set: {
                            env.selectedOllamaModelId = $0
                            UserDefaults.standard.set($0, forKey: "VibeMeetings.SelectedOllamaModelId")
                        }
                    ))
                    .textFieldStyle(.roundedBorder)
                    .help("Enter model name (e.g. llama3.1:8b-instruct-q4_K_M)")
                }
            } header: {
                Text("Ollama" + (env.activeSummarizationKind == "ollama" ? " · in use" : ""))
            } footer: {
                Text("Default is `http://127.0.0.1:11434`. Point this at a self-hosted Ollama on your LAN (e.g. `http://192.168.1.50:11434`) if you'd rather not run Ollama on this Mac. The configured host is the only non-loopback destination this app is allowed to reach.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            claudeCodeSection

            Section {
                SecureField("API Key", text: $openAIKey, prompt: Text("sk-..."))
                    .textFieldStyle(.roundedBorder)

                HStack {
                    Button("Test & Save") {
                        Task { await testAndSaveOpenAI() }
                    }
                    .disabled(openAITesting || openAIKey.isEmpty)
                    .buttonStyle(.borderedProminent)

                    if openAITesting { ProgressView().controlSize(.small) }
                    Spacer()
                }

                if let result = openAITestResult {
                    Label(result, systemImage: result.contains("OK") ? "checkmark.circle.fill" : "xmark.circle.fill")
                        .font(.caption)
                        .foregroundStyle(result.contains("OK") ? .green : .red)
                }

                if !openAIModels.isEmpty {
                    Picker("Model", selection: $openAIModel) {
                        ForEach(openAIModels) { m in
                            Text(m.displayName).tag(m.id)
                        }
                    }
                    .onChange(of: openAIModel) { _, newModel in
                        if env.activeSummarizationKind == "openai" && !openAIKey.isEmpty {
                            env.setOpenAI(apiKey: openAIKey, modelId: newModel)
                        }
                    }
                } else if env.activeSummarizationKind == "openai" {
                    TextField("Model", text: $openAIModel, prompt: Text("gpt-4o-mini"))
                        .textFieldStyle(.roundedBorder)
                }
            } header: {
                Text("OpenAI" + (env.activeSummarizationKind == "openai" ? " · in use" : ""))
            } footer: {
                Text("Your API key is stored locally. Transcripts are sent to OpenAI's API for summarization when this engine is active.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .task {
            engineKind = type(of: env.activeTranscriptionEngine).kind
            ollamaURLString = env.ollamaBaseURL.absoluteString
            openAIKey = env.openAIApiKey
            openAIModel = env.selectedOpenAIModelId
            await loadModels()
            await loadOllamaModels()
            if !openAIKey.isEmpty { await loadOpenAIModels() }
            claudeStatus = await ClaudeCodeCLI.status()
        }
    }

    // MARK: - Transcript accuracy

    private static let languages: [(code: String, name: String)] = [
        ("en", "English"), ("auto", "Detect automatically"),
        ("es", "Spanish"), ("fr", "French"), ("de", "German"), ("it", "Italian"),
        ("pt", "Portuguese"), ("nl", "Dutch"), ("pl", "Polish"), ("sv", "Swedish"),
    ]

    private var transcriptAccuracySection: some View {
        Section {
            Picker("Language", selection: Bindable(env).transcriptionLanguage) {
                ForEach(Self.languages, id: \.code) { Text($0.name).tag($0.code) }
            }

            VStack(alignment: .leading, spacing: 4) {
                Text("Names and terms")
                TextEditor(text: Bindable(env).customVocabulary)
                    .font(.body)
                    .scrollContentBackground(.hidden)
                    .padding(6)
                    .frame(height: 64)
                    .background(.fill.quaternary, in: RoundedRectangle(cornerRadius: 6))
                Text("People, clients and jargon, one per line or separated by commas. If the transcript spells one slightly differently (“Teresa” for “Theresa”), it's corrected. Your organisations, and each meeting's attendees and title, are included automatically.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Toggle("Improve each transcript after the recording ends", isOn: Bindable(env).refineAfterRecording)
            if env.refineAfterRecording {
                Picker("Model for improving", selection: Bindable(env).refinementModelId) {
                    ForEach(ModelCatalog.entries(for: "whisperkit"), id: \.id) { entry in
                        Text(modelLabel(entry)).tag(entry.id)
                    }
                }
            }

            improveAllRow
        } header: {
            Text("Transcript accuracy")
        } footer: {
            Text("The live transcript is made while you talk, so it has to keep up with real time and misses words. When the recording ends, the saved audio is transcribed again with a larger model and no time pressure, which usually finds a lot more. It runs in the background, speaker detection and the summary wait for it, and the live transcript is kept so you can restore it. It never runs while you're recording. A meeting can also be improved on demand from its ⋯ menu, and several at once by selecting them in the meeting list and right-clicking.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    @ViewBuilder
    private var improveAllRow: some View {
        let service = env.refinementService
        if let progress = service.bulk {
            VStack(alignment: .leading, spacing: 4) {
                ProgressView(value: Double(progress.done), total: Double(max(progress.total, 1)))
                HStack {
                    Text("Improving past meetings: \(progress.done) of \(progress.total) — \(progress.current)")
                        .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    Spacer()
                    Button("Stop") { service.cancelBulk() }.controlSize(.small)
                }
            }
        } else {
            let count = TranscriptRefinementService.improvableMeetings(in: env.folderTree).count
            if let summary = service.bulkSummary {
                HStack {
                    Text(summary).font(.caption).foregroundStyle(.secondary)
                    Spacer()
                    Button("Dismiss") { service.dismissBulkSummary() }.controlSize(.small)
                }
            }
            Button("Improve past meetings…") { confirmImproveAll = true }
                .disabled(count == 0)
                .help(count == 0 ? "Every past meeting with a saved recording has already been improved." : "Re-transcribe \(count) past meetings from their recordings")
                .confirmationDialog(
                    "Improve \(count) past transcript\(count == 1 ? "" : "s")?",
                    isPresented: $confirmImproveAll,
                    titleVisibility: .visible
                ) {
                    Button("Improve \(count) meeting\(count == 1 ? "" : "s")") { service.improveAllPastMeetings(env: env) }
                    Button("Cancel", role: .cancel) {}
                } message: {
                    Text("Each meeting is transcribed again from its recording and the transcript replaced; the original is kept so you can restore it.\(env.speakerDetectionEnabled ? " Speakers are identified too." : "") It takes a few minutes per hour of meeting, runs in the background, and pauses while you're recording. Summaries aren't changed — update them from a meeting if you want.")
                }
        }
    }

    private func modelLabel(_ entry: ModelCatalog.Entry) -> String {
        let size = ByteCountFormatter.string(fromByteCount: entry.sizeBytes, countStyle: .file)
        return "\(entry.displayName) · \(size)" + (ModelCatalog.isDownloaded(entry) ? "" : " · downloads when first used")
    }

    // MARK: - Claude Code

    private var summarizerPrivacyNote: String {
        switch env.activeSummarizationKind {
        case ClaudeCodeEngine.kind:
            "Transcripts are sent to Anthropic, through the Claude Code app on this Mac and the account it's signed in with, to write summaries and answer chat questions."
        case "openai":
            "Transcripts are sent to OpenAI to write summaries and answer chat questions."
        default:
            "Summaries and chat run on your Ollama server; nothing is sent to a cloud service."
        }
    }

    private var claudeCodeSection: some View {
        Section {
            claudeStatusRow

            Picker("Model", selection: Bindable(env).selectedClaudeModelId) {
                ForEach(ClaudeCodeEngine.models) { model in
                    Text(model.displayName).tag(model.id)
                }
            }

            Toggle("Let Claude search my meetings to answer chat questions", isOn: Bindable(env).claudeSearchesLibrary)
        } header: {
            Text("Claude Code" + (env.activeSummarizationKind == ClaudeCodeEngine.kind ? " · in use" : ""))
        } footer: {
            Text("Uses the `claude` command-line tool you already have, signed in with your Claude account, so Vibe Meetings never sees a key. With the switch on, chat lets Claude search and read your meeting files itself, so it can answer across all your meetings. It can only read, and only inside your meetings folder: it can't change files, run commands or browse the web. Those files are sent to Anthropic as it reads them.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    @ViewBuilder
    private var claudeStatusRow: some View {
        switch claudeStatus {
        case nil:
            HStack(spacing: 8) { ProgressView().controlSize(.small); Text("Checking Claude Code…").foregroundStyle(.secondary) }
        case .ready(let path, let version, let account)?:
            VStack(alignment: .leading, spacing: 2) {
                Label("Signed in with \(account) · Claude Code \(version)", systemImage: "checkmark.circle.fill")
                    .foregroundStyle(.green)
                Text(path).font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
            }
            claudeRecheckButton
        case .notInstalled?:
            Label("Claude Code isn't installed on this Mac.", systemImage: "xmark.circle.fill")
                .foregroundStyle(.red)
            HStack {
                Link("Get Claude Code", destination: URL(string: "https://claude.com/claude-code")!)
                claudeRecheckButton
            }
        case .notSignedIn(let path)?:
            VStack(alignment: .leading, spacing: 2) {
                Label("Claude Code is installed but not signed in.", systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(.orange)
                Text("In Terminal, run `claude auth login`, then check again. (\(path))")
                    .font(.caption).foregroundStyle(.secondary)
            }
            claudeRecheckButton
        case .failed(let message)?:
            Label(message, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange)
            claudeRecheckButton
        }
    }

    private var claudeRecheckButton: some View {
        Button("Check again") {
            claudeStatus = nil
            ClaudeCodeCLI.forgetLocation()
            Task { claudeStatus = await ClaudeCodeCLI.status() }
        }
    }

    // MARK: - Model picker

    @ViewBuilder
    private func modelRow(_ m: TranscriptionModelInfo) -> some View {
        HStack(spacing: 10) {
            Image(systemName: env.selectedModelId == m.id ? "checkmark.circle.fill" : "circle")
                .foregroundStyle(env.selectedModelId == m.id ? Color.accentColor : .secondary)

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(m.displayName)
                    if m.recommended {
                        Text("recommended")
                            .font(.caption2)
                            .padding(.horizontal, 5).padding(.vertical, 2)
                            .background(.blue.opacity(0.12))
                            .foregroundStyle(.blue)
                            .clipShape(.capsule)
                    }
                }
                Text(ByteCountFormatter.string(fromByteCount: m.sizeBytes, countStyle: .file))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Spacer()

            if downloadingID == m.id {
                ProgressView(value: downloadProgress)
                    .frame(width: 90)
                Text("\(Int(downloadProgress * 100))%")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
            } else if m.isDownloaded {
                if env.selectedModelId == m.id {
                    Text("Active")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else {
                    Button("Use") { selectModel(m.id) }
                        .buttonStyle(.borderless)
                }
            } else {
                Button("Download") { Task { await downloadModel(m.id) } }
                    .disabled(downloadingID != nil)
            }
        }
        .contentShape(Rectangle())
        .onTapGesture { if m.isDownloaded { selectModel(m.id) } }
    }

    private func selectModel(_ id: String) {
        env.selectTranscriptionModel(id)
    }

    private func loadModels() async {
        do {
            models = try await env.activeTranscriptionEngine.availableModels()
            modelsError = nil
        } catch {
            models = []
            modelsError = error.localizedDescription
        }
    }

    private func loadOllamaModels() async {
        ollamaModelsLoading = true
        defer { ollamaModelsLoading = false }
        let engine = OllamaEngine(baseURL: env.ollamaBaseURL, promptBundle: .main)
        ollamaModels = (try? await engine.availableModels()) ?? []
    }

    private func downloadModel(_ id: String) async {
        downloadingID = id
        downloadProgress = 0
        downloadError = nil
        defer { downloadingID = nil }
        do {
            try await env.activeTranscriptionEngine.loadModel(id: id) { p in
                Task { @MainActor in downloadProgress = p }
            }
            await loadModels()
            // Auto-select if the user doesn't have a working model yet.
            let downloaded = models.filter(\.isDownloaded)
            if !downloaded.contains(where: { $0.id == env.selectedModelId }) {
                selectModel(id)
            }
        } catch {
            downloadError = error.localizedDescription
        }
    }

    @ViewBuilder
    private var hostHint: some View {
        if let host = URL(string: ollamaURLString)?.host {
            if LocalhostOnlySession.isLoopback(host) {
                Label("Loopback — runs on this Mac", systemImage: "checkmark.shield.fill")
                    .font(.caption).foregroundStyle(.green)
            } else if LocalhostOnlySession.isLikelyLAN(host) {
                Label("LAN host (\(host)) — appears to be on your local network",
                      systemImage: "wifi.circle.fill")
                    .font(.caption).foregroundStyle(.blue)
            } else {
                Label("\(host) does not look like a private LAN address — your meeting transcripts will be sent there. Use only if you trust this server.",
                      systemImage: "exclamationmark.triangle.fill")
                    .font(.caption).foregroundStyle(.orange)
            }
        }
    }

    @ViewBuilder
    private var testResultRow: some View {
        switch ollamaTestResult {
        case .untested:
            EmptyView()
        case .ok(let v):
            Label("Reachable — Ollama \(v)", systemImage: "checkmark.circle.fill")
                .font(.caption).foregroundStyle(.green)
        case .failure(let reason):
            Label(reason, systemImage: "xmark.circle.fill")
                .font(.caption).foregroundStyle(.red)
        }
    }

    private func test() async {
        guard let url = URL(string: ollamaURLString) else { return }
        ollamaTesting = true
        defer { ollamaTesting = false }
        // Apply the allowlist for the test, then restore the saved one.
        let savedHost = env.ollamaBaseURL.host
        if let host = url.host?.lowercased(), !LocalhostOnlySession.isLoopback(host) {
            LocalhostOnlySession.setAllowedExtraHost(host)
        }
        let probe = OllamaEngine(baseURL: url, promptBundle: .main)
        let health = await probe.isAvailable()
        switch health {
        case .ok(let v): ollamaTestResult = .ok(version: v)
        case .notRunning: ollamaTestResult = .failure("Ollama is not responding at \(url.absoluteString)")
        case .unreachable(let r): ollamaTestResult = .failure("Unreachable: \(r)")
        case .modelMissing(let id): ollamaTestResult = .failure("Model missing: \(id)")
        }
        // Restore host allowlist for the actually-saved URL.
        if let savedHost, !LocalhostOnlySession.isLoopback(savedHost) {
            LocalhostOnlySession.setAllowedExtraHost(savedHost.lowercased())
        } else {
            LocalhostOnlySession.setAllowedExtraHost(nil)
        }
    }

    private func save() {
        guard let url = URL(string: ollamaURLString), url.host != nil else { return }
        env.setOllamaBaseURL(url)
        ollamaTestResult = .untested
        Task { await loadOllamaModels() }
    }

    // MARK: - OpenAI

    private func testAndSaveOpenAI() async {
        openAITesting = true
        openAITestResult = nil
        defer { openAITesting = false }

        let engine = OpenAIEngine(apiKey: openAIKey, promptBundle: .main)
        let health = await engine.isAvailable()
        switch health {
        case .ok:
            openAITestResult = "OK — connected to OpenAI"
            env.setOpenAI(apiKey: openAIKey, modelId: openAIModel.isEmpty ? "gpt-4o-mini" : openAIModel)
            await loadOpenAIModels()
        case .unreachable(let reason):
            openAITestResult = reason
        default:
            openAITestResult = "Connection failed"
        }
    }

    private func loadOpenAIModels() async {
        let engine = OpenAIEngine(apiKey: openAIKey, promptBundle: .main)
        openAIModels = (try? await engine.availableModels()) ?? []
        if !openAIModels.isEmpty && openAIModel.isEmpty {
            openAIModel = openAIModels.first(where: { $0.id.contains("gpt-4o-mini") })?.id
                          ?? openAIModels.first?.id ?? "gpt-4o-mini"
        }
    }
}

private struct NotificationSettingsView: View {
    @Environment(AppEnvironment.self) private var env
    @State private var authorizationStatus: UNAuthorizationStatus = .notDetermined
    @State private var alertStyle: UNAlertStyle = .alert
    private var calendarRemindersEnabled: Bool { CalendarPreferences.shared.bannerEnabled }

    var body: some View {
        @Bindable var env = env
        Form {
            Section {
                if authorizationStatus == .denied {
                    Label("Notifications are disabled in System Settings. Enable them to receive alerts from Vibe Meetings.", systemImage: "exclamationmark.triangle.fill")
                        .font(.caption)
                        .foregroundStyle(.orange)

                    Button("Open Notification Settings") {
                        NotificationManager.openSystemNotificationSettings()
                    }
                } else if authorizationStatus == .notDetermined {
                    Button("Enable Notifications") {
                        Task {
                            await env.notifications.ensureAuthorized()
                            await refreshAuthStatus()
                        }
                    }
                    .buttonStyle(.borderedProminent)

                    Text("Grant notification permission so Vibe Meetings can alert you about meetings and completed summaries.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else {
                    Label("Notifications are enabled", systemImage: "checkmark.circle.fill")
                        .font(.caption)
                        .foregroundStyle(.green)

                    if alertStyle != .alert {
                        Label("Reminders disappear after a few seconds. In System Settings → Notifications → Vibe Meetings, set the alert style to **Persistent** (Alerts) so a \"not recording\" reminder stays on screen until you act on it.", systemImage: "exclamationmark.triangle.fill")
                            .font(.caption)
                            .foregroundStyle(.orange)
                        Button("Open Notification Settings") {
                            NotificationManager.openSystemNotificationSettings()
                        }
                    }
                }
                Text("If you use a Focus mode during meetings, add Vibe Meetings to its allowed apps so reminders get through.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } header: {
                Text("Permission")
            }

            Section {
                Toggle("Remind me when I'm in a call that isn't being recorded", isOn: $env.notifyMeetingDetected)
                if env.notifyMeetingDetected {
                    Toggle("Keep reminding until I record or dismiss", isOn: $env.notifyEscalatingReminders)
                    Text(env.notifyEscalatingReminders
                         ? "Reminds you straight away, again after 2 and 5 minutes, then every 5 minutes. Use Snooze or “Not a meeting” on the notification to quiet it."
                         : "Sends a single reminder per call.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Toggle("Detect calls in web browsers (Google Meet, Teams on the web…)", isOn: $env.detectBrowserCalls)
                Text("Calls are detected from whichever app is using a microphone, on any input device. The notification’s **Record** button starts recording immediately.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } header: {
                Text("Unrecorded Call Reminders")
            }

            Section {
                if !calendarRemindersEnabled {
                    Label("Calendar reminders are switched off in the Calendar tab (“Show meeting banner and calendar reminders”), so the options below have no effect.", systemImage: "info.circle")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Toggle("Pre-meeting reminder", isOn: $env.notifyPreMeetingReminder)

                if env.notifyPreMeetingReminder {
                    Picker("Remind me", selection: $env.notifyReminderMinutes) {
                        Text("1 minute before").tag(1)
                        Text("3 minutes before").tag(3)
                        Text("5 minutes before").tag(5)
                        Text("10 minutes before").tag(10)
                    }
                }

                Toggle("Also remind me when online meetings start", isOn: $env.notifyAtEventStart)

                Text("Calendar reminders offer **Record** and, for Teams, Zoom, Meet and Webex links, **Join & Record**. They follow the event if it moves and are skipped once you're recording.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } header: {
                Text("Calendar Reminders")
            }

            Section {
                Toggle("Summary ready", isOn: $env.notifySummaryReady)
                Text("Alert when an AI summary finishes generating.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } header: {
                Text("Other")
            }

            Section {
                HStack {
                    Button("Send Test Notification") {
                        Task { await env.notifications.postTestNotification() }
                    }
                    Button("Send Test Call Reminder") {
                        Task { await env.notifications.postTestCallReminder() }
                    }
                }
                .disabled(authorizationStatus != .authorized && authorizationStatus != .provisional)

                Text("The test call reminder has the real Record / Snooze / Not a meeting buttons — pressing Record starts a real recording.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } header: {
                Text("Test")
            }
        }
        .formStyle(.grouped)
        .task { await refreshAuthStatus() }
        // The user often comes back from System Settings after changing the style.
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            Task { await refreshAuthStatus() }
        }
    }

    private func refreshAuthStatus() async {
        let settings = await env.notifications.notificationSettings()
        authorizationStatus = settings.authorizationStatus
        alertStyle = settings.alertStyle
    }
}

private struct PromptSettingsView: View {
    @Environment(AppEnvironment.self) private var env
    @State private var chatPromptText: String = ""
    @State private var showingDefault = false
    @State private var selectedTab = 0

    private static let defaultChatPrompt: String = {
        if let url = Bundle.main.url(forResource: "chat.system", withExtension: "md", subdirectory: "Prompts"),
           let content = try? String(contentsOf: url, encoding: .utf8) {
            return content
        }
        return "You are a meeting assistant. Answer the user's question based ONLY on the meeting context provided. Reference which meeting(s) your answer comes from by name. Use Markdown formatting."
    }()

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Picker("", selection: $selectedTab) {
                Text("Summary Prompt").tag(0)
                Text("Chat Prompt").tag(1)
            }
            .pickerStyle(.segmented)

            if selectedTab == 0 {
                summaryPromptEditor
            } else {
                chatPromptEditor
            }
        }
        .padding()
        .onAppear {
            chatPromptText = UserDefaults.standard.string(forKey: "VibeMeetings.ChatCustomPrompt") ?? ""
        }
    }

    @ViewBuilder
    private var summaryPromptEditor: some View {
        Text("The instructions sent to the LLM when writing summaries. The same prompt is on the Templates page, under Summary.")
            .font(.caption)
            .foregroundStyle(.secondary)

        SummaryPromptEditor()
    }

    @ViewBuilder
    private var chatPromptEditor: some View {
        Text("Override the system prompt used in the Chat to Meetings panel. Leave blank to use the built-in prompt.")
            .font(.caption)
            .foregroundStyle(.secondary)

        TextEditor(text: $chatPromptText)
            .font(.system(.body, design: .monospaced))
            .scrollContentBackground(.hidden)
            .padding(8)
            .background(Color(nsColor: .textBackgroundColor))
            .clipShape(RoundedRectangle(cornerRadius: 6))
            .frame(minHeight: 200)

        HStack {
            Button("Reset to Default") {
                chatPromptText = ""
                saveChatPrompt()
            }
            .disabled(chatPromptText.isEmpty)

            Button(showingDefault ? "Hide Default" : "Show Default") {
                showingDefault.toggle()
            }

            Spacer()

            Button("Save") { saveChatPrompt() }
                .buttonStyle(.borderedProminent)
                .disabled(chatPromptText == (UserDefaults.standard.string(forKey: "VibeMeetings.ChatCustomPrompt") ?? ""))
        }

        if showingDefault {
            GroupBox("Built-in chat prompt") {
                ScrollView {
                    Text(Self.defaultChatPrompt)
                        .font(.system(.caption, design: .monospaced))
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(maxHeight: 120)
            }
        }
    }

    private func saveChatPrompt() {
        let trimmed = chatPromptText.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            UserDefaults.standard.removeObject(forKey: "VibeMeetings.ChatCustomPrompt")
        } else {
            UserDefaults.standard.set(chatPromptText, forKey: "VibeMeetings.ChatCustomPrompt")
        }
    }
}


