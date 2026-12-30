import AppKit
import SwiftUI

@MainActor
internal struct DashboardStargateView: View {
    @ObservedObject var store: StargateStore

    @AppStorage(AppDefaults.Keys.stargateEnabled) private var stargateEnabled = true
    @AppStorage(AppDefaults.Keys.stargateVisionEnabled) private var visionEnabled = true
    @AppStorage(AppDefaults.Keys.stargateMemoryEnabled) private var memoryEnabled = true
    @AppStorage(AppDefaults.Keys.stargateCrossAppMemory) private var crossAppMemory = false
    @AppStorage(AppDefaults.Keys.stargateMode) private var stargateModeRaw = StargateInvocationMode.ambientAuto.rawValue
    @AppStorage(AppDefaults.Keys.stargateBaseURL) private var baseURL = AppDefaults.defaultStargateBaseURL
    @AppStorage(AppDefaults.Keys.stargateSelectedModel) private var selectedModel = AppDefaults.defaultStargateModel
    @AppStorage(AppDefaults.Keys.stargateIncludeFieldDraft) private var includeFieldDraft = true
    @AppStorage(AppDefaults.Keys.stargateWindowMinutes) private var windowMinutes = AppDefaults.defaultStargateWindowMinutes
    @AppStorage(AppDefaults.Keys.stargateHistoryTurns) private var historyTurns = AppDefaults.defaultStargateHistoryTurns
    @AppStorage(AppDefaults.Keys.stargateAmbientMinWords) private var ambientMinWords = 5
    @AppStorage(AppDefaults.Keys.stargateCustomGuidance) private var customGuidance = ""

    @State private var showTuningSheet = false
    @State private var apiKeyDraft = ""
    @State private var hasKeychainKey = StargateKeychain.hasStoredAPIKey()
    @State private var inspectorTab: InspectorTab = .comparison
    @State private var showSystemPrompt = false
    @State private var copiedBanner: String?

    enum InspectorTab: String, CaseIterable, Identifiable {
        case comparison = "Refined vs. Raw"
        case prompt = "Prompt & Context Sent"
        case reasoning = "Chain of Thought"
        var id: String { rawValue }
    }

    init(store: StargateStore? = nil) {
        self.store = store ?? .shared
    }

    private var selectedMode: Binding<StargateInvocationMode> {
        Binding(
            get: { StargateInvocationMode(rawValue: stargateModeRaw) ?? .ambientAuto },
            set: { stargateModeRaw = $0.rawValue }
        )
    }

    private var selectedEntry: StargateFlightLogEntry? {
        if let id = store.selectedFlightLogID,
           let match = store.flightLog.first(where: { $0.id == id }) {
            return match
        }
        return store.flightLog.first
    }

    var body: some View {
        VStack(spacing: 0) {
            controlHeader
            if !store.modelScorecards.isEmpty {
                Divider()
                scorecardStrip
            }
            Divider()
            if store.flightLog.isEmpty {
                emptyFlightLog
            } else {
                flightLogSplitView
            }
        }
        .task {
            if store.availableModels.isEmpty {
                await store.refreshModels()
            }
        }
        .sheet(isPresented: $showTuningSheet) {
            tuningSheet
        }
    }

    // MARK: - Top Control Header

    private var controlHeader: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 14) {
                Toggle("Stargate Brain", isOn: $stargateEnabled)
                    .font(.system(size: 13, weight: .semibold))

                Divider().frame(height: 16)

                Toggle("VISION", isOn: $visionEnabled)
                    .toggleStyle(.button)
                    .controlSize(.small)
                    .disabled(!stargateEnabled)
                    .onChange(of: visionEnabled) { _, on in
                        if on && !ActiveWindowSnapshotter.hasPermission() {
                            _ = ActiveWindowSnapshotter.requestPermission()
                        }
                    }

                Toggle("MEMORY", isOn: $memoryEnabled)
                    .toggleStyle(.button)
                    .controlSize(.small)
                    .disabled(!stargateEnabled)

                Picker("Trigger", selection: selectedMode) {
                    ForEach(StargateInvocationMode.allCases) { mode in
                        Text(mode.shortLabel).tag(mode)
                    }
                }
                .pickerStyle(.segmented)
                .frame(width: 150)
                .disabled(!stargateEnabled)

                Spacer()

                connectionBadge

                Button {
                    Task { await store.refreshModels() }
                } label: {
                    Image(systemName: "arrow.clockwise")
                }
                .buttonStyle(.borderless)
                .help("Refresh live models from Stargate")

                Button {
                    showTuningSheet = true
                } label: {
                    Label("Tuning", systemImage: "slider.horizontal.3")
                        .font(.caption)
                }
                .controlSize(.small)
            }

            HStack(spacing: 10) {
                Text("Brain:")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)

                Picker("Model", selection: $selectedModel) {
                    Text("✦ Rotate Heavy Models (Learn Which Wins)")
                        .tag(AppDefaults.rotateHeavyModelsID)

                    if !store.availableModels.isEmpty {
                        Divider()
                        ForEach(store.availableModels) { model in
                            Text(model.pickerLabel).tag(model.id)
                        }
                    }

                    if selectedModel != AppDefaults.rotateHeavyModelsID,
                       !store.availableModels.contains(where: { $0.id == selectedModel }) {
                        Divider()
                        Text(selectedModel).tag(selectedModel)
                    }
                }
                .labelsHidden()
                .frame(maxWidth: 320)
                .disabled(!stargateEnabled)

                Text("Processed auto-arms on finish · Double-tap ⌘⌘ anytime to swap Raw ↔ Processed · ⌘V pastes & hides.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)

                Spacer()
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
    }

    @ViewBuilder
    private var connectionBadge: some View {
        switch store.connectionState {
        case .idle:
            EmptyView()
        case .checking:
            HStack(spacing: 5) {
                ProgressView().controlSize(.mini)
                Text("Checking…").font(.caption2).foregroundStyle(.secondary)
            }
        case .online(let count):
            HStack(spacing: 5) {
                Circle().fill(Color.green).frame(width: 7, height: 7)
                Text("Stargate · \(count) models").font(.caption2.weight(.medium)).foregroundStyle(.secondary)
            }
        case .offline:
            HStack(spacing: 5) {
                Circle().fill(Color.orange).frame(width: 7, height: 7)
                Text("Offline").font(.caption2.weight(.medium)).foregroundStyle(.orange)
            }
        }
    }

    // MARK: - Empirical Model Value Scorecard

    private var scorecardStrip: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                Text("Model Value:")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.secondary)

                ForEach(store.modelScorecards) { card in
                    let pct = Int((card.acceptanceRate * 100).rounded())
                    let avgSec = card.averageLatencySeconds.formatted(.number.precision(.fractionLength(1)))
                    HStack(spacing: 5) {
                        Text(card.modelID)
                            .font(.system(size: 11, weight: .semibold, design: .monospaced))
                        Text("\(pct)% selected (\(card.acceptedCount)/\(card.suggestedCount))")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                        Text("· \(avgSec)s")
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(.tertiary)
                    }
                    .padding(.horizontal, 9)
                    .padding(.vertical, 4)
                    .background(Color.accentColor.opacity(0.08), in: Capsule())
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 7)
        }
    }

    // MARK: - Split Flight Log & X-Ray Inspector

    private var flightLogSplitView: some View {
        HStack(spacing: 0) {
            VStack(spacing: 0) {
                List(selection: $store.selectedFlightLogID) {
                    ForEach(store.flightLog) { entry in
                        FlightLogRow(entry: entry)
                            .tag(entry.id)
                    }
                }
                .listStyle(.sidebar)

                Divider()
                HStack {
                    Text("\(store.flightLog.count) runs")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button("Purge Log & Context") {
                        store.clearFlightLog()
                    }
                    .buttonStyle(.borderless)
                    .font(.caption2)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
            }
            .frame(width: 255)

            Divider()

            if let entry = selectedEntry {
                inspectorDetail(for: entry)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ContentUnavailableView("Select a Run", systemImage: "sparkles")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
    }

    private func inspectorDetail(for entry: StargateFlightLogEntry) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 8) {
                    outcomeBadge(entry.outcome)
                    Text(entry.respondedModel)
                        .font(.system(size: 12, weight: .bold, design: .monospaced))
                    if let node = entry.nodeHeader, !node.isEmpty {
                        Text(node)
                            .font(.system(size: 10, weight: .medium, design: .monospaced))
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(.quaternary, in: Capsule())
                    }
                    Text(entry.latencySeconds.formatted(.number.precision(.fractionLength(2))) + "s")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                    if entry.tokensPerSecond > 1 {
                        Text("\(Int(entry.tokensPerSecond.rounded())) tok/s")
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                    if let hitPct = entry.cacheHitPercentage {
                        Text("KV \(hitPct)% (\(entry.cachedPromptTokens)/\(entry.promptTokens))")
                            .font(.system(size: 10, weight: .semibold, design: .monospaced))
                            .foregroundStyle(hitPct > 0 ? .green : .secondary)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background((hitPct > 0 ? Color.green : Color.secondary).opacity(0.12), in: Capsule())
                    }
                    if entry.hadVisionSnapshot {
                        Text("📷 \(entry.visionSnapshotKB) KB (RAM)")
                            .font(.system(size: 10, weight: .medium, design: .monospaced))
                            .foregroundStyle(.cyan)
                    }
                    Spacer()
                    if let copiedBanner {
                        Text(copiedBanner)
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(.green)
                    }
                }

                HStack(spacing: 6) {
                    Image(systemName: "macwindow")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                    Text(entry.targetBreadcrumb)
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                    Spacer()
                    Text(entry.wasSummoned ? "Manual R⌘" : "Auto")
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                }

                Picker("View", selection: $inspectorTab) {
                    ForEach(InspectorTab.allCases) { tab in
                        Text(tab.rawValue).tag(tab)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .padding(.top, 4)
            }
            .padding(14)

            Divider()

            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    switch inspectorTab {
                    case .comparison:
                        comparisonSection(for: entry)
                    case .prompt:
                        promptSection(for: entry)
                    case .reasoning:
                        reasoningSection(for: entry)
                    }
                }
                .padding(14)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    @ViewBuilder
    private func comparisonSection(for entry: StargateFlightLogEntry) -> some View {
        if let err = entry.errorMessage, !err.isEmpty {
            GroupBox("Error") {
                Text(err)
                    .font(.system(size: 12, design: .monospaced))
                    .foregroundStyle(.red)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(4)
            }
        }

        if !entry.note.isEmpty {
            HStack(spacing: 6) {
                Image(systemName: "sparkles").foregroundStyle(.cyan)
                Text(entry.note).font(.subheadline.weight(.semibold))
            }
        }

        inspectorCodeBox(
            title: "✦ Dictator Refined Output",
            content: entry.upgradedText.isEmpty ? "(No upgrade text)" : entry.upgradedText,
            monospaced: false,
            copyLabel: "Copy Refined"
        )

        inspectorCodeBox(
            title: "Original Raw Transcript",
            content: entry.rawDictation,
            monospaced: false,
            copyLabel: "Copy Raw"
        )
    }

    @ViewBuilder
    private func promptSection(for entry: StargateFlightLogEntry) -> some View {
        Text("Prefix-cache layout: static system prompt + immutable `[HH:mm:ss]` workspace groups in the prefix (reusing 256-token KV blocks across turns), with volatile per-turn context and RAM-only window snapshots placed at the end.")
            .font(.caption)
            .foregroundStyle(.secondary)

        inspectorCodeBox(
            title: "Exact User & Workspace Context Sent",
            content: entry.userPrompt,
            monospaced: true,
            copyLabel: "Copy Prompt"
        )

        DisclosureGroup("Static System Prompt Sent", isExpanded: $showSystemPrompt) {
            Text(entry.systemPrompt)
                .font(.system(size: 11.5, design: .monospaced))
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(8)
                .background(.quaternary.opacity(0.35), in: RoundedRectangle(cornerRadius: 8))
                .padding(.top, 6)
        }
        .font(.caption.weight(.semibold))
    }

    @ViewBuilder
    private func reasoningSection(for entry: StargateFlightLogEntry) -> some View {
        if entry.reasoningTrace.isEmpty {
            ContentUnavailableView(
                "No Separate Reasoning Trace",
                systemImage: "brain",
                description: Text("\(entry.respondedModel) answered directly without separate thinking tokens on this run.")
            )
            .frame(minHeight: 200)
        } else {
            inspectorCodeBox(
                title: "Chain of Thought (\(entry.respondedModel))",
                content: entry.reasoningTrace,
                monospaced: true,
                copyLabel: "Copy Trace"
            )
        }
    }

    private func inspectorCodeBox(
        title: String,
        content: String,
        monospaced: Bool,
        copyLabel: String
    ) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(title)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                Spacer()
                Button(copyLabel) {
                    _ = TranscriptClipboard.copy(content)
                    copiedBanner = "Copied!"
                    Task { @MainActor in
                        try? await Task.sleep(for: .seconds(1.3))
                        copiedBanner = nil
                    }
                }
                .buttonStyle(.borderless)
                .font(.caption2.weight(.semibold))
            }

            Text(content)
                .font(monospaced ? .system(size: 11.5, design: .monospaced) : .system(size: 13))
                .lineSpacing(3)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(10)
                .background(.quaternary.opacity(0.35), in: RoundedRectangle(cornerRadius: 8))
        }
    }

    private func outcomeBadge(_ outcome: StargateOutcome) -> some View {
        let color: Color = {
            switch outcome {
            case .accepted: return .cyan
            case .keptRaw: return .orange
            case .noChange: return .green
            case .cancelled: return .secondary
            case .failed: return .red
            }
        }()
        return Text(outcome.badgeTitle)
            .font(.system(size: 9.5, weight: .heavy, design: .monospaced))
            .foregroundStyle(color)
            .padding(.horizontal, 7)
            .padding(.vertical, 2.5)
            .background(color.opacity(0.14), in: Capsule())
    }

    private var emptyFlightLog: some View {
        ContentUnavailableView(
            "No Dictator Runs Yet",
            systemImage: "record.circle.fill",
            description: Text("Hold Right ⌘ to dictate. Your Raw words copy immediately for ⌘V, while Dictator streams its Chain of Thought and Refined option alongside it.")
        )
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var tuningSheet: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Dictator Context & Endpoint Tuning")
                .font(.headline)

            Form {
                HStack(spacing: 8) {
                    TextField("OpenAI-Compatible URL:", text: $baseURL)
                        .textFieldStyle(.roundedBorder)
                    Menu("Presets") {
                        ForEach(StargateEndpointPreset.allCases) { preset in
                            Button(preset.label) {
                                baseURL = preset.rawValue
                            }
                        }
                    }
                    .fixedSize()
                }

                HStack(spacing: 8) {
                    SecureField(
                        hasKeychainKey ? "API Key stored in Keychain (type to replace)" : "API Key (Optional — stored in macOS Keychain)",
                        text: $apiKeyDraft
                    )
                    .textFieldStyle(.roundedBorder)

                    if hasKeychainKey {
                        Button("Clear Key") {
                            StargateKeychain.deleteAPIKey()
                            apiKeyDraft = ""
                            hasKeychainKey = false
                        }
                        .controlSize(.small)
                    }
                }
                Text("Local endpoints (Stargate, Ollama, LM Studio, mlx_lm) need no key. Remote endpoints require HTTPS.")
                    .font(.caption2)
                    .foregroundStyle(.secondary)

                Picker("Workspace Memory Window:", selection: $windowMinutes) {
                    ForEach(AppDefaults.stargateWindowMinuteOptions, id: \.self) { minutes in
                        Text(memoryWindowLabel(minutes)).tag(minutes)
                    }
                }

                Picker("Workspace History Turns:", selection: $historyTurns) {
                    ForEach(AppDefaults.stargateHistoryTurnOptions, id: \.self) { turns in
                        Text(historyTurnsLabel(turns)).tag(turns)
                    }
                }

                Text("Defaults: 45 minutes and 12 turns. Higher values send more prior context to your model; the history word budget rises with the turn limit.")
                    .font(.caption2)
                    .foregroundStyle(.secondary)

                Picker("Auto-Refine Minimum Length:", selection: $ambientMinWords) {
                    Text("3+ words").tag(3)
                    Text("5+ words (Recommended)").tag(5)
                    Text("12+ words").tag(12)
                    Text("20+ words").tag(20)
                }

                Toggle("Share memory across different apps (off = Current App Only)", isOn: $crossAppMemory)
                Toggle("Include text before cursor in focused box (when MEMORY is on)", isOn: $includeFieldDraft)
                Text("Automatically scrubbed for secrets and muted on password fields, credential vaults, `.env` tabs, unverified browser tabs, and personal chats.")
                    .font(.caption2)
                    .foregroundStyle(.secondary)

                VStack(alignment: .leading, spacing: 4) {
                    Text("Custom Co-Author Steering (Optional):")
                        .font(.caption.weight(.semibold))
                    TextEditor(text: $customGuidance)
                        .font(.system(size: 12))
                        .frame(height: 70)
                        .overlay(
                            RoundedRectangle(cornerRadius: 6)
                                .stroke(Color.secondary.opacity(0.25), lineWidth: 1)
                        )
                }
            }

            HStack {
                Button("Reset Defaults") {
                    baseURL = AppDefaults.defaultStargateBaseURL
                    windowMinutes = AppDefaults.defaultStargateWindowMinutes
                    historyTurns = AppDefaults.defaultStargateHistoryTurns
                    ambientMinWords = 5
                    crossAppMemory = false
                    includeFieldDraft = true
                    customGuidance = ""
                }
                Spacer()
                Button("Done") {
                    let trimmedKey = apiKeyDraft.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !trimmedKey.isEmpty {
                        StargateKeychain.saveAPIKey(trimmedKey)
                        apiKeyDraft = ""
                    }
                    hasKeychainKey = StargateKeychain.hasStoredAPIKey()
                    showTuningSheet = false
                    Task { await store.refreshModels() }
                }
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 530)
        .onAppear {
            hasKeychainKey = StargateKeychain.hasStoredAPIKey()
        }
    }

    private func memoryWindowLabel(_ minutes: Int) -> String {
        if minutes == AppDefaults.defaultStargateWindowMinutes { return "\(minutes) minutes (Recommended)" }
        if minutes == 180 { return "3 hours" }
        if minutes == 360 { return "6 hours" }
        return "\(minutes) minutes"
    }

    private func historyTurnsLabel(_ turns: Int) -> String {
        if turns == AppDefaults.defaultStargateHistoryTurns { return "\(turns) turns (Default)" }
        if turns == AppDefaults.stargateHistoryTurnOptions.last { return "\(turns) turns (Max)" }
        return "\(turns) turns"
    }
}

private struct FlightLogRow: View {
    let entry: StargateFlightLogEntry

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 5) {
                Circle().fill(dotColor).frame(width: 6, height: 6)
                Text(entry.respondedModel)
                    .font(.system(size: 11, weight: .semibold, design: .monospaced))
                    .lineLimit(1)
                if entry.hadVisionSnapshot {
                    Image(systemName: "camera.aperture")
                        .font(.system(size: 9))
                        .foregroundStyle(.cyan)
                }
                Spacer()
                if let hit = entry.cacheHitPercentage, hit > 0 {
                    Text("KV \(hit)%")
                        .font(.system(size: 9, weight: .semibold, design: .monospaced))
                        .foregroundStyle(.green)
                }
                Text(entry.latencySeconds.formatted(.number.precision(.fractionLength(1))) + "s")
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.tertiary)
            }
            Text(entry.targetBreadcrumb)
                .font(.caption2.weight(.medium))
                .foregroundStyle(.secondary)
                .lineLimit(1)
            Text(entry.note.isEmpty ? entry.rawDictation : entry.note)
                .font(.caption2)
                .foregroundStyle(.tertiary)
                .lineLimit(1)
        }
        .padding(.vertical, 3)
    }

    private var dotColor: Color {
        switch entry.outcome {
        case .accepted: return .cyan
        case .keptRaw: return .orange
        case .noChange: return .green
        case .cancelled: return .gray
        case .failed: return .red
        }
    }
}
