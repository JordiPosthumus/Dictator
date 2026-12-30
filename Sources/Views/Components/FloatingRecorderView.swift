import SwiftUI

/// Retrofuturistic HAL-9000-inspired Dictator HUD:
/// - Live 60-FPS HAL 9000 optical camera lens reacting to 3-band voice physics, camera-shutter blinks on `VISION` snapshots,
///   and rotating optical reticle rings driven by live LLM token throughput (`tok/s`).
/// - Flickable side-rail cockpit switches (`VISION` · `MEMORY` · `AUTO`) with instant visual telemetry.
/// - Roomy `860 pt` scrollable Co-Author canvas with live auto-scrolling Chain-of-Thought box, inline `[▸ Thought Process]`
///   disclosure, and zero-surprise `[✓ Raw Armed · ⌘V]` vs `[✦ Select Refined]` clipboard selection.
internal struct FloatingRecorderView: View {
    let status: AppStatus
    let audioLevel: Float
    let recordingStartedAt: Date?
    var waveformSamples: [Float] = []
    var meterState: AudioMeterState? = nil
    var modelDisplayName: String = ParakeetModel.v2English.displayName
    var lastDuration: TimeInterval? = nil
    var dictionaryHitCount: Int = 0
    var stableText = ""
    var draftText = ""
    var streaming = false
    var preparingPreview = false
    var previewProblem: String?
    var finalText: String?
    var isEditing = false
    var editableText: Binding<String>? = nil
    var dictionarySuggestion: DictionarySuggestion? = nil
    var dictionarySavedBanner: String? = nil
    var dismissStartedAt: Date? = nil
    var dismissTotalDuration: TimeInterval = 0
    var dismissRemainingDuration: TimeInterval = 0
    var isHovered = false
    var availableSize = TranscriptPresentation.defaultAvailableSize
    var stargatePhase: StargateHUDPhase? = nil
    var rawReferenceText: String? = nil

    // Cockpit switches & telemetry
    var visionEnabled = true
    var visionPermissionGranted = true
    var visionMutedForTarget = false
    var memoryEnabled = true
    var autoModeEnabled = true
    var visionShutterCounter: Int = 0
    var isReasoningExpanded = false
    var selectedBrainModel: String = AppDefaults.defaultStargateModel
    var availableBrainModels: [StargateRemoteModel] = []

    let onPrimaryAction: () -> Void
    let onDismiss: () -> Void
    var onBeginEdit: (() -> Void)? = nil
    var onBeginEditSpecific: ((String) -> Void)? = nil
    var onCommitEdit: (() -> Void)? = nil
    var onCancelEdit: (() -> Void)? = nil
    var onAcceptDictionarySuggestion: (() -> Void)? = nil
    var onRecopy: (() -> Void)? = nil
    var onHoverChanged: ((Bool) -> Void)? = nil
    var onSummonStargate: (() -> Void)? = nil
    var onToggleStargateChoice: (() -> Void)? = nil
    var onSelectStargateChoice: ((StargateActiveChoice) -> Void)? = nil
    var onCancelStargate: (() -> Void)? = nil
    var onInspectStargatePrompt: ((UUID?) -> Void)? = nil
    var onToggleVision: (() -> Void)? = nil
    var onToggleMemory: (() -> Void)? = nil
    var onToggleAutoMode: (() -> Void)? = nil
    var onSelectBrainModel: ((String) -> Void)? = nil
    var onToggleReasoningExpanded: (() -> Void)? = nil

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ObservedObject private var bareTapCoordinator = BareTapCoordinator.shared
    @FocusState private var editorFocused: Bool
    @State private var completionGlow = false
    @State private var copiedFeedback = false
    @State private var cachedLayout = TranscriptPresentation.layout(text: "", live: true)
    @State private var transcriptWordCount = 0
    @State private var liveTranscript = ""

    // Cool sapphire-blue & emerald glass HUD chassis (keeping ruby strictly inside the HAL 9000 eye)
    private let chassisTop = Color(red: 0.036, green: 0.088, blue: 0.138)
    private let chassisBottom = Color(red: 0.016, green: 0.048, blue: 0.076)
    private let halRuby = Color(red: 1.0, green: 0.13, blue: 0.17)
    private let oceanCyan = Color(red: 0.22, green: 0.80, blue: 0.98)
    private let hotAmber = Color(red: 1.0, green: 0.68, blue: 0.24)
    private let warmDraft = Color(red: 0.99, green: 0.80, blue: 0.58)
    private let emerald = Color(red: 0.16, green: 0.90, blue: 0.50)
    private let calmModestBlue = Color(red: 0.24, green: 0.78, blue: 1.0)
    private let spiceRed = Color(red: 1.0, green: 0.26, blue: 0.22)
    private let stargateCyan = Color(red: 0.30, green: 0.92, blue: 1.0)

    private var recording: Bool { if case .recording = status { return true }; return false }
    private var processing: Bool { if case .processing = status { return true }; return false }
    private var isComplete: Bool { finalText != nil && !isEditing }
    private var stargateRunning: Bool { isComplete && (stargatePhase?.isRunning == true) }
    private var stargateUpgradedActive: Bool { isComplete && (stargatePhase?.isUpgradedSelected == true) }
    private var transcript: String {
        if isEditing, let editableText { return editableText.wrappedValue }
        return finalText ?? liveTranscript
    }
    private var layout: TranscriptPresentation.Layout { cachedLayout }
    private var size: CGSize { layout.size }
    private var sideWidth: CGFloat { StargateHUDLayoutHelper.sideColumnWidth }
    private var rightColumnWidth: CGFloat { max(220, size.width - sideWidth - 60) }
    private var hasLiveWords: Bool { !liveTranscript.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    private var currentEditSpiciness: StargateEditSpiciness? {
        guard isComplete else { return nil }
        let rawCandidate = (rawReferenceText?.isEmpty == false) ? rawReferenceText : finalText
        return stargatePhase?.editSpiciness(rawReferenceText: rawCandidate)
    }

    private func colorForSpiciness(_ spiciness: StargateEditSpiciness) -> Color {
        switch spiciness {
        case .noEdits: return emerald
        case .modest: return calmModestBlue
        case .spicy: return spiceRed
        }
    }

    private var activeAccent: Color {
        if isEditing { return hotAmber }
        if stargateRunning { return stargateCyan }
        if stargateUpgradedActive, let spice = currentEditSpiciness {
            return colorForSpiciness(spice)
        }
        if stargateUpgradedActive { return stargateCyan }
        if isComplete { return emerald }
        if processing { return oceanCyan }
        return emerald
    }

    private var fallbackLevels: [Double] {
        if reduceMotion { return Array(repeating: AudioLevelDisplay.clamped(audioLevel), count: 48) }
        return waveformSamples.isEmpty ? Array(repeating: 0, count: 48) : waveformSamples.map(AudioLevelDisplay.clamped)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
                .padding(.horizontal, 18)
                .padding(.top, 13)

            HStack(alignment: .top, spacing: 18) {
                HAL9000CockpitPanel(
                    meterState: meterState,
                    fallbackLevels: fallbackLevels,
                    active: recording,
                    processing: processing,
                    complete: isComplete,
                    editing: isEditing,
                    stargateRunning: stargateRunning,
                    stargateUpgraded: stargateUpgradedActive,
                    editSpiciness: currentEditSpiciness,
                    tokensPerSecond: stargatePhase?.liveTokensPerSecond ?? 0,
                    shutterCounter: visionShutterCounter,
                    recordingStartedAt: recordingStartedAt,
                    lastDuration: lastDuration,
                    wordCount: transcriptWordCount,
                    visionEnabled: visionEnabled,
                    visionPermissionGranted: visionPermissionGranted,
                    visionMuted: visionMutedForTarget,
                    memoryEnabled: memoryEnabled,
                    autoModeEnabled: autoModeEnabled,
                    onToggleVision: onToggleVision,
                    onToggleMemory: onToggleMemory,
                    onToggleAutoMode: onToggleAutoMode
                )
                .frame(width: sideWidth)

                transcriptBody
                    .frame(width: rightColumnWidth, alignment: .topLeading)
            }
            .frame(maxHeight: .infinity, alignment: .top)
            .padding(.horizontal, 20)
            .padding(.top, 11)

            bottomHairline
                .padding(.horizontal, 20)
                .padding(.top, 8)
                .padding(.bottom, 11)
        }
        .frame(width: size.width, height: size.height, alignment: .top)
        .background { chassisBackground }
        .overlay { chassisBezel }
        .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
        .environment(\.colorScheme, .dark)
        .onContinuousHover { phase in
            switch phase {
            case .active: onHoverChanged?(true)
            case .ended: onHoverChanged?(false)
            }
        }
        .onChange(of: finalText) { _, text in
            refreshLayout()
            animateCompletion(text != nil)
        }
        .onChange(of: isEditing) { _, editing in
            refreshLayout()
            if editing { DispatchQueue.main.async { editorFocused = true } }
        }
        .onChange(of: transcript) { _, _ in refreshLayout() }
        .onChange(of: rawReferenceText) { _, _ in refreshLayout() }
        .onChange(of: availableSize) { _, _ in refreshLayout() }
        .onChange(of: stargatePhase) { _, _ in refreshLayout() }
        .onChange(of: isReasoningExpanded) { _, _ in refreshLayout() }
        .onChange(of: stableText) { _, _ in liveTranscript = stableText + draftText }
        .onChange(of: draftText) { _, _ in liveTranscript = stableText + draftText }
        .onAppear {
            liveTranscript = stableText + draftText
            refreshLayout()
            if finalText != nil { animateCompletion(true) }
            if isEditing { editorFocused = true }
        }
    }

    // MARK: - Chassis Chrome

    private var chassisBackground: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .fill(LinearGradient(colors: [chassisTop, chassisBottom], startPoint: .topLeading, endPoint: .bottomTrailing))

            RadialGradient(
                colors: [emerald.opacity(recording || isComplete ? 0.17 : 0.10), .clear],
                center: UnitPoint(x: 0.18, y: 0.38),
                startRadius: 12,
                endRadius: 330
            )

            RadialGradient(
                colors: [oceanCyan.opacity(stargateRunning || recording ? 0.16 : 0.11), .clear],
                center: UnitPoint(x: 0.84, y: 0.18),
                startRadius: 16,
                endRadius: 360
            )

            LinearGradient(
                colors: [oceanCyan.opacity(0.07), .clear, .clear],
                startPoint: .top,
                endPoint: .center
            )
        }
    }

    private var chassisBezel: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .stroke(
                    LinearGradient(
                        colors: [
                            .white.opacity(0.20),
                            activeAccent.opacity(completionGlow && isComplete ? 0.58 : 0.30),
                            .white.opacity(0.07)
                        ],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    ),
                    lineWidth: 1
                )
            RoundedRectangle(cornerRadius: 21, style: .continuous)
                .inset(by: 1)
                .stroke(.black.opacity(0.55), lineWidth: 0.75)
        }
    }

    private var bottomHairline: some View {
        Group {
            if isComplete && !stargateRunning && !isReasoningExpanded {
                CountdownHairline(
                    startedAt: dismissStartedAt,
                    totalDuration: dismissTotalDuration,
                    remainingDuration: dismissRemainingDuration,
                    paused: isHovered,
                    glowActive: completionGlow,
                    reduceMotion: reduceMotion,
                    emerald: activeAccent,
                    amber: hotAmber
                )
            } else {
                Rectangle()
                    .fill(
                        LinearGradient(
                            colors: [
                                activeAccent.opacity(recording || processing || stargateRunning ? 0.52 : 0.18),
                                .white.opacity(0.06),
                                .clear
                            ],
                            startPoint: .leading,
                            endPoint: .trailing
                        )
                    )
                    .frame(height: 1)
            }
        }
        .frame(height: 2)
    }

    // MARK: - Header

    private var headerTitle: String {
        if isEditing { return "Quick Edit" }
        if isComplete {
            switch stargatePhase {
            case .running:
                return "Refining…"
            case .ready(_, _, _, _, _, _, _, _, _, _, let choice, _):
                if choice == .upgraded, let spice = currentEditSpiciness {
                    return spice.headerTitleWhenArmed
                }
                return choice == .upgraded ? "Processed" : "Raw Selected"
            case .noChange:
                return StargateEditSpiciness.noEdits.headerTitleWhenArmed
            default:
                return "Ready"
            }
        }
        if recording { return "Dictator Listening" }
        if processing { return "Finalizing Speech" }
        return "Dictator"
    }

    private var headerSubtitle: String {
        if isEditing { return "⌘↩ Copy & Done · Esc Cancel" }
        if isComplete {
            switch stargatePhase {
            case .running(_, _, let model, _, _, _, let tps, _):
                let speed = tps > 1 ? " · \(Int(tps.rounded())) tok/s" : ""
                return "\(shortModelLabel(model))\(speed)"
            case .ready(let model, _, let latency, _, _, _, _, _, _, _, _, _):
                return "\(shortModelLabel(model)) · \(Self.formatLatency(latency))"
            case .idleCanSummon:
                return modelDisplayName
            case .noChange(let model, let latency, _):
                return "\(shortModelLabel(model)) · \(Self.formatLatency(latency))"
            case .failed(let msg):
                return msg
            case .none:
                return modelDisplayName
            }
        }
        if processing { return "\(modelDisplayName) · Native Metal" }
        if recording { return streaming ? "\(modelDisplayName) · Live stream" : "\(modelDisplayName) · Local Metal" }
        return "\(modelDisplayName) · Local Metal"
    }

    private static func formatLatency(_ seconds: TimeInterval) -> String {
        seconds.formatted(.number.precision(.fractionLength(1))) + "s"
    }

    private var header: some View {
        HStack(spacing: 10) {
            Button(action: onPrimaryAction) {
                ZStack {
                    Circle()
                        .fill(activeAccent.opacity(0.16))
                    Circle()
                        .stroke(activeAccent.opacity(0.45), lineWidth: 1)
                    Image(systemName: headerIconName)
                        .font(.system(size: isComplete ? 11.5 : 10, weight: .bold))
                        .foregroundStyle(activeAccent)
                }
                .frame(width: 28, height: 28)
            }
            .buttonStyle(.plain)
            .disabled(processing || isComplete || isEditing)

            VStack(alignment: .leading, spacing: 2) {
                Text(headerTitle)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.95))
                Text(headerSubtitle)
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(.white.opacity(0.50))
                    .lineLimit(1)
            }

            Spacer(minLength: 8)

            // Quick 1-click Brain Switcher right on the HUD header!
            if onSelectBrainModel != nil && !recording {
                brainPickerMenu
            }

            if isComplete {
                HStack(spacing: 6) {
                    if stargateRunning, let onCancelStargate {
                        headerPillButton(title: "Stop · R⌘", icon: "stop.fill", accent: hotAmber, action: onCancelStargate)
                    } else if case .idleCanSummon = stargatePhase, let onSummonStargate {
                        headerPillButton(title: "Refine · R⌘", icon: "sparkles", accent: stargateCyan, action: onSummonStargate)
                    } else if case .failed = stargatePhase, let onSummonStargate {
                        headerPillButton(title: "Retry ✦", icon: "arrow.clockwise", accent: stargateCyan, action: onSummonStargate)
                    }

                    if !stargateRunning, let onBeginEdit {
                        headerPillButton(title: "Edit", icon: "pencil", accent: hotAmber, action: onBeginEdit)
                    }
                    if !stargateRunning, let onRecopy {
                        headerPillButton(
                            title: copiedFeedback ? "Copied" : "Copy",
                            icon: copiedFeedback ? "checkmark" : "doc.on.doc",
                            accent: stargateUpgradedActive ? stargateCyan : emerald
                        ) {
                            onRecopy()
                            copiedFeedback = true
                            Task { @MainActor in
                                try? await Task.sleep(for: .seconds(1.2))
                                copiedFeedback = false
                            }
                        }
                    }
                }
            } else if processing {
                ProgressView().controlSize(.small).tint(hotAmber)
            }

            Button(action: onDismiss) {
                Image(systemName: "xmark")
                    .font(.system(size: 9.5, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.40))
                    .frame(width: 22, height: 22)
                    .background(.white.opacity(0.05), in: Circle())
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Dismiss Dictator")
        }
    }

    private var brainPickerMenu: some View {
        Menu {
            Button {
                onSelectBrainModel?(AppDefaults.rotateHeavyModelsID)
            } label: {
                if selectedBrainModel == AppDefaults.rotateHeavyModelsID {
                    Label("✦ Rotate Heavy Brains", systemImage: "checkmark")
                } else {
                    Text("✦ Rotate Heavy Brains")
                }
            }
            Divider()
            let modelsToShow: [String] = availableBrainModels.isEmpty
                ? ["deepseek-v4.1-flash", "deepseek-v4.1-flash-ultra", "NemoChonkFlash", "PoolModel"]
                : availableBrainModels.map(\.id)
            ForEach(modelsToShow, id: \.self) { id in
                Button {
                    onSelectBrainModel?(id)
                } label: {
                    if selectedBrainModel == id {
                        Label(id, systemImage: "checkmark")
                    } else {
                        Text(id)
                    }
                }
            }
        } label: {
            HStack(spacing: 4) {
                Image(systemName: "cpu")
                    .font(.system(size: 9.5, weight: .semibold))
                    .foregroundStyle(stargateCyan)
                Text(selectedBrainModel == AppDefaults.rotateHeavyModelsID ? "Rotate" : shortModelLabel(selectedBrainModel))
                    .font(.system(size: 10, weight: .semibold, design: .monospaced))
                    .foregroundStyle(.white.opacity(0.86))
                Image(systemName: "chevron.down")
                    .font(.system(size: 7.5, weight: .bold))
                    .foregroundStyle(.white.opacity(0.45))
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(.white.opacity(0.05), in: Capsule())
            .overlay(Capsule().stroke(stargateCyan.opacity(0.26), lineWidth: 0.7))
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
        .help("Switch Stargate Brain on the fly")
    }

    private func shortModelLabel(_ id: String) -> String {
        if id == "deepseek-v4.1-flash" { return "ds-v4.1-flash" }
        if id == "deepseek-v4.1-flash-ultra" { return "ds-v4.1-ultra" }
        if id == "deepseek-v4.1-flash-lite" { return "ds-v4.1-lite" }
        if id.count > 16 { return String(id.prefix(15)) + "…" }
        return id
    }

    private var headerIconName: String {
        if isEditing { return "pencil" }
        if stargateRunning { return "sparkles" }
        if stargateUpgradedActive { return "sparkles" }
        if isComplete { return "checkmark" }
        if recording { return "stop.fill" }
        return "circle.circle.fill"
    }

    private func headerPillButton(title: String, icon: String, accent: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 4) {
                Image(systemName: icon)
                    .font(.system(size: 9.5, weight: .semibold))
                Text(title)
                    .font(.system(size: 10.5, weight: .semibold))
            }
            .foregroundStyle(.white.opacity(0.88))
            .padding(.horizontal, 9)
            .padding(.vertical, 4)
            .background(.white.opacity(0.06), in: Capsule())
            .overlay(Capsule().stroke(accent.opacity(0.36), lineWidth: 0.75))
        }
        .buttonStyle(.plain)
    }

    // MARK: - Main Right Column: Live Speech, CoT Viewport, & Scrollable Output

    private var transcriptBody: some View {
        VStack(alignment: .leading, spacing: 8) {
            if isEditing, let editableText {
                inlineEditor(binding: editableText)
            } else if isComplete, let stargatePhase, shouldRenderDedicatedCoAuthorView(stargatePhase) {
                coAuthorWorkspaceView(phase: stargatePhase)
            } else if !layout.text.isEmpty {
                ScrollView(.vertical, showsIndicators: true) {
                    transcriptText
                        .font(.system(size: 15, weight: .regular))
                        .lineSpacing(4)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(Rectangle())
                        .onTapGesture {
                            if isComplete { onBeginEdit?() }
                        }
                }
                .frame(maxHeight: size.height - TranscriptPresentation.chromeHeight - 36)
            } else {
                Text(emptyPlaceholder)
                    .font(.system(size: 15))
                    .lineSpacing(4)
                    .foregroundStyle(.white.opacity(0.40))
                    .fixedSize(horizontal: false, vertical: true)
            }

            if !isEditing {
                footerStatusRow
            }
        }
    }

    private func shouldRenderDedicatedCoAuthorView(_ phase: StargateHUDPhase) -> Bool {
        switch phase {
        case .running, .ready, .noChange: return true
        case .idleCanSummon, .failed: return false
        }
    }

    @ViewBuilder
    private func coAuthorWorkspaceView(phase: StargateHUDPhase) -> some View {
        let rawTextToShow = (rawReferenceText?.isEmpty == false) ? rawReferenceText! : (finalText ?? "")
        let cardHeight = max(160, size.height - (isReasoningExpanded ? 296 : 154))

        switch phase {
        case .running(_, let streamPhase, _, _, let partialText, let reasoningTrace, let tps, _):
            VStack(alignment: .leading, spacing: 8) {
                // Silent 22pt breathing reserve matching the `.ready` top bar — zero distracting text above RAW while thinking!
                Color.clear.frame(height: 22)

                // True Side-by-Side Split with Center Spiciness Thermometer Column
                HStack(alignment: .top, spacing: 10) {
                    sideBySideTextCard(
                        label: "RAW",
                        statusPill: "✓ ARMED (⌘V)",
                        text: rawTextToShow,
                        isArmed: true,
                        accent: emerald,
                        maxHeight: cardHeight,
                        onSelect: {},
                        onEdit: { onBeginEditSpecific?(rawTextToShow) }
                    )

                    CenterSpicinessThermometerView(
                        spiciness: nil,
                        color: stargateCyan,
                        cardHeight: cardHeight
                    )
                    .frame(width: StargateHUDLayoutHelper.centerThermometerWidth)

                    liveProcessingRightCard(
                        streamPhase: streamPhase,
                        partialText: partialText,
                        reasoningTrace: reasoningTrace,
                        tokensPerSecond: tps,
                        maxHeight: cardHeight
                    )
                }
            }

        case .ready(
            let model,
            _,
            let latency,
            let tps,
            let promptTok,
            let cachedTok,
            let snapKB,
            let note,
            let upgradedText,
            let reasoningTrace,
            let choice,
            let logID
        ):
            VStack(alignment: .leading, spacing: 8) {
                let spiciness = currentEditSpiciness ?? .modest
                let processedAccent = colorForSpiciness(spiciness)
                let isNoEdits = (spiciness == .noEdits)
                thoughtProcessDisclosureBar(
                    model: model,
                    latency: latency,
                    tps: tps,
                    promptTokens: promptTok,
                    cachedTokens: cachedTok,
                    snapKB: snapKB,
                    note: note,
                    showSwapButton: !isNoEdits,
                    reasoningTrace: reasoningTrace,
                    flightLogID: logID
                )

                if isReasoningExpanded && !reasoningTrace.isEmpty {
                    ScrollView(.vertical, showsIndicators: true) {
                        Text(reasoningTrace)
                            .font(.system(size: 11.5, design: .monospaced))
                            .lineSpacing(2.5)
                            .foregroundStyle(.white.opacity(0.78))
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(8)
                    }
                    .frame(height: 126)
                    .background(Color.black.opacity(0.42), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .stroke(hotAmber.opacity(0.28), lineWidth: 0.75)
                    )
                }

                // True Side-by-Side Split with Unmistakable Center Green / Amber / Red Spiciness Thermometer!
                HStack(alignment: .top, spacing: 10) {
                    sideBySideTextCard(
                        label: "RAW",
                        statusPill: isNoEdits ? "IDENTICAL" : (choice == .raw ? "✓ WILL PASTE (⌘V)" : "⌘⌘ to switch"),
                        text: rawTextToShow,
                        isArmed: !isNoEdits && choice == .raw,
                        accent: emerald,
                        maxHeight: cardHeight,
                        onSelect: {
                            if !isNoEdits && choice != .raw { selectChoice(.raw) }
                        },
                        onEdit: { onBeginEditSpecific?(rawTextToShow) }
                    )

                    CenterSpicinessThermometerView(
                        spiciness: spiciness,
                        color: processedAccent,
                        cardHeight: cardHeight
                    )
                    .frame(width: StargateHUDLayoutHelper.centerThermometerWidth)

                    sideBySideTextCard(
                        label: "✦ PROCESSED",
                        statusPill: (isNoEdits || choice == .upgraded) ? "✓ WILL PASTE (⌘V)" : "⌘⌘ to switch",
                        text: upgradedText,
                        isArmed: isNoEdits || choice == .upgraded,
                        accent: processedAccent,
                        spiciness: spiciness,
                        maxHeight: cardHeight,
                        onSelect: {
                            if !isNoEdits && choice != .upgraded { selectChoice(.upgraded) }
                        },
                        onEdit: { onBeginEditSpecific?(upgradedText) }
                    )
                }
                .animation(.spring(response: 0.22, dampingFraction: 0.82), value: choice)
            }

        case .noChange(let model, let latency, let logID):
            VStack(alignment: .leading, spacing: 8) {
                thoughtProcessDisclosureBar(
                    model: model,
                    latency: latency,
                    tps: 0,
                    promptTokens: 0,
                    cachedTokens: 0,
                    snapKB: nil,
                    note: "No edits needed — exact spoken words",
                    showSwapButton: false,
                    reasoningTrace: "",
                    flightLogID: logID
                )

                HStack(alignment: .top, spacing: 10) {
                    sideBySideTextCard(
                        label: "RAW",
                        statusPill: "IDENTICAL",
                        text: rawTextToShow,
                        isArmed: false,
                        accent: emerald,
                        maxHeight: cardHeight,
                        onSelect: {},
                        onEdit: { onBeginEditSpecific?(rawTextToShow) }
                    )

                    CenterSpicinessThermometerView(
                        spiciness: .noEdits,
                        color: emerald,
                        cardHeight: cardHeight
                    )
                    .frame(width: StargateHUDLayoutHelper.centerThermometerWidth)

                    sideBySideTextCard(
                        label: "✦ PROCESSED",
                        statusPill: "✓ WILL PASTE (⌘V)",
                        text: rawTextToShow,
                        isArmed: true,
                        accent: emerald,
                        spiciness: .noEdits,
                        maxHeight: cardHeight,
                        onSelect: {},
                        onEdit: { onBeginEditSpecific?(rawTextToShow) }
                    )
                }
            }

        default:
            EmptyView()
        }
    }

    private func sideBySideTextCard(
        label: String,
        statusPill: String,
        text: String,
        isArmed: Bool,
        accent: Color,
        spiciness: StargateEditSpiciness? = nil,
        maxHeight: CGFloat,
        onSelect: @escaping () -> Void,
        onEdit: (() -> Void)? = nil
    ) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 6) {
                Text(label)
                    .font(.system(size: 10, weight: .heavy, design: .monospaced))
                    .foregroundStyle(isArmed ? accent : .white.opacity(0.42))
                    .lineLimit(1)

                if let onEdit {
                    Button(action: onEdit) {
                        Image(systemName: "pencil")
                            .font(.system(size: 9.5, weight: .bold))
                            .foregroundStyle(isArmed ? .white.opacity(0.75) : .white.opacity(0.35))
                            .padding(3)
                            .background(.white.opacity(0.06), in: Circle())
                    }
                    .buttonStyle(.plain)
                    .help("Fix a word & teach Dictionary")
                }

                if let spiciness {
                    spicinessThermometerPill(spiciness, prominent: isArmed)
                }

                Spacer(minLength: 4)

                Text(statusPill)
                    .font(.system(size: 9.5, weight: isArmed ? .heavy : .semibold, design: .monospaced))
                    .foregroundStyle(isArmed ? .black.opacity(0.92) : .white.opacity(0.42))
                    .lineLimit(1)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(isArmed ? accent : .white.opacity(0.06), in: Capsule())
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .background(isArmed ? accent.opacity(0.15) : .white.opacity(0.02))

            Divider()
                .overlay(isArmed ? accent.opacity(0.45) : .white.opacity(0.06))

            ScrollView(.vertical, showsIndicators: true) {
                Text(text)
                    .font(.system(size: 13.5, weight: isArmed ? .medium : .regular))
                    .lineSpacing(3.5)
                    .foregroundStyle(.white.opacity(isArmed ? 0.98 : 0.48))
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(10)
            }
            .frame(minHeight: 112, maxHeight: maxHeight)
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(isArmed ? accent.opacity(0.10) : Color.black.opacity(0.26))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .stroke(
                    isArmed ? accent.opacity(0.95) : .white.opacity(0.10),
                    lineWidth: isArmed ? 2.2 : 0.8
                )
        )
        .shadow(color: isArmed ? accent.opacity(0.42) : .clear, radius: isArmed ? 10 : 0, x: 0, y: 0)
        .padding(3)
        .contentShape(Rectangle())
        .onTapGesture(perform: onSelect)
    }

    private func liveProcessingRightCard(
        streamPhase: StargateStreamPhase,
        partialText: String,
        reasoningTrace: String,
        tokensPerSecond: Double,
        maxHeight: CGFloat
    ) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 6) {
                Text("✦ PROCESSED")
                    .font(.system(size: 10, weight: .heavy, design: .monospaced))
                    .foregroundStyle(stargateCyan.opacity(0.85))
                Spacer(minLength: 4)
                Text(streamPhase == .thinking ? "THINKING…" : "REFINING…")
                    .font(.system(size: 9.5, weight: .bold, design: .monospaced))
                    .foregroundStyle(stargateCyan)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(stargateCyan.opacity(0.14), in: Capsule())
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .background(stargateCyan.opacity(0.06))

            Divider().overlay(stargateCyan.opacity(0.20))

            ZStack {
                // Softly veiled background stream: gives peripheral motion without pulling your focus to read 100 tok/s text!
                ScrollViewReader { proxy in
                    ScrollView(.vertical, showsIndicators: false) {
                        VStack(alignment: .leading, spacing: 6) {
                            if !partialText.isEmpty {
                                Text(partialText)
                                    .font(.system(size: 13, weight: .regular))
                                    .lineSpacing(3.5)
                                    .foregroundStyle(.white.opacity(0.50))
                                    .blur(radius: 0.25)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                            } else if !reasoningTrace.isEmpty {
                                Text(reasoningTrace)
                                    .font(.system(size: 10.5, design: .monospaced))
                                    .lineSpacing(2.5)
                                    .foregroundStyle(.white.opacity(0.42))
                                    .blur(radius: 0.30)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                            } else {
                                Color.clear.frame(height: 80)
                            }
                            Color.clear.frame(height: 1).id("right-stream-bottom")
                        }
                        .padding(10)
                    }
                    .onChange(of: partialText.count + reasoningTrace.count) { _, _ in
                        proxy.scrollTo("right-stream-bottom", anchor: .bottom)
                    }
                }

                // Hovering Visual-Intelligence Brain field covering the card interior while staying strictly inside its bounds!
                HoveringCrunchingBrainOverlay(
                    streamPhase: streamPhase,
                    tokenCount: partialText.count + reasoningTrace.count,
                    tokensPerSecond: tokensPerSecond,
                    cyan: stargateCyan,
                    emerald: emerald,
                    reduceMotion: reduceMotion
                )
                .allowsHitTesting(false)
            }
            .frame(minHeight: 132, maxHeight: maxHeight)
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            .clipped()
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Color.black.opacity(0.26))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .stroke(stargateCyan.opacity(0.32), lineWidth: 1.0)
        )
        .padding(3)
    }

    private func selectChoice(_ target: StargateActiveChoice) {
        if let onSelectStargateChoice {
            onSelectStargateChoice(target)
        } else {
            onToggleStargateChoice?()
        }
    }

    private func keycapPill(_ symbol: String, lit: Bool) -> some View {
        Text(symbol)
            .font(.system(size: 9, weight: .heavy, design: .monospaced))
            .foregroundStyle(lit ? .black.opacity(0.92) : .white.opacity(0.85))
            .padding(.horizontal, 4)
            .padding(.vertical, 1)
            .background(lit ? stargateCyan : .white.opacity(0.14), in: RoundedRectangle(cornerRadius: 3.5, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 3.5, style: .continuous)
                    .stroke(lit ? stargateCyan : .white.opacity(0.26), lineWidth: 0.6)
            )
    }

    private func spicinessThermometerPill(_ spiciness: StargateEditSpiciness, prominent: Bool) -> some View {
        let color = colorForSpiciness(spiciness)
        let fgColor: Color = (spiciness == .spicy) ? .white : .black.opacity(0.92)
        return HStack(spacing: 4) {
            Image(systemName: spiciness == .spicy ? "flame.fill" : (spiciness == .modest ? "thermometer.medium" : "checkmark.circle.fill"))
                .font(.system(size: 9, weight: .black))
                .foregroundStyle(prominent ? fgColor : color)

            Text(spiciness.badgeLabel)
                .font(.system(size: 9.5, weight: .black, design: .monospaced))
                .foregroundStyle(prominent ? fgColor : color)
                .lineLimit(1)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 3)
        .background(prominent ? color : color.opacity(0.16), in: Capsule())
        .overlay(
            Capsule()
                .stroke(color.opacity(prominent ? 0.95 : 0.45), lineWidth: 0.9)
        )
        .shadow(color: prominent ? color.opacity(0.45) : .clear, radius: 4)
        .fixedSize(horizontal: true, vertical: false)
    }

    private func thoughtProcessDisclosureBar(
        model: String,
        latency: TimeInterval,
        tps: Double,
        promptTokens: Int,
        cachedTokens: Int,
        snapKB: Int?,
        note: String,
        showSwapButton: Bool = true,
        reasoningTrace: String,
        flightLogID: UUID?
    ) -> some View {
        HStack(spacing: 6) {
            if !reasoningTrace.isEmpty {
                Button {
                    onToggleReasoningExpanded?()
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: isReasoningExpanded ? "chevron.down" : "chevron.right")
                            .font(.system(size: 8.5, weight: .bold))
                        Text("Thought Process")
                            .font(.system(size: 10, weight: .bold))
                    }
                    .foregroundStyle(hotAmber)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(hotAmber.opacity(0.12), in: Capsule())
                    .overlay(Capsule().stroke(hotAmber.opacity(0.32), lineWidth: 0.65))
                }
                .buttonStyle(.plain)
            }

            Text(shortModelLabel(model))
                .font(.system(size: 10, weight: .bold, design: .monospaced))
                .foregroundStyle(stargateCyan)

            Text(Self.formatLatency(latency))
                .font(.system(size: 9.5, weight: .medium, design: .monospaced))
                .foregroundStyle(.white.opacity(0.55))

            if promptTokens > 0 {
                let pct = Int((Double(cachedTokens) / Double(promptTokens) * 100.0).rounded())
                Text("KV \(pct)%")
                    .font(.system(size: 9.5, weight: .semibold, design: .monospaced))
                    .foregroundStyle(pct > 0 ? emerald : .white.opacity(0.45))
                    .help("Stargate KV Prefix Cache: \(cachedTokens)/\(promptTokens) prompt tokens reused")
            }

            if let kb = snapKB {
                Text("📷 \(kb)KB")
                    .font(.system(size: 9.5, weight: .medium, design: .monospaced))
                    .foregroundStyle(.white.opacity(0.58))
            }

            if !note.isEmpty {
                Text("· \(note)")
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(.white.opacity(0.72))
                    .lineLimit(1)
                    .truncationMode(.tail)
            }

            Spacer(minLength: 4)

            if showSwapButton {
                Button {
                    onToggleStargateChoice?()
                } label: {
                    HStack(spacing: 4) {
                        keycapPill("⌘", lit: bareTapCoordinator.firstTapPending)
                        keycapPill("⌘", lit: false)
                        Text("Swap")
                            .font(.system(size: 9.5, weight: .bold))
                            .foregroundStyle(.white.opacity(0.92))
                    }
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2.5)
                    .background(bareTapCoordinator.firstTapPending ? stargateCyan.opacity(0.16) : .white.opacity(0.07), in: Capsule())
                    .overlay(Capsule().stroke(bareTapCoordinator.firstTapPending ? stargateCyan.opacity(0.65) : .white.opacity(0.22), lineWidth: 0.75))
                }
                .buttonStyle(.plain)
                .help("Double-tap Command (⌘⌘) or click to swap between Raw and Processed")
            }

            if let onInspectStargatePrompt {
                Button {
                    onInspectStargatePrompt(flightLogID)
                } label: {
                    HStack(spacing: 3) {
                        Text("Prompt")
                            .font(.system(size: 9.5, weight: .semibold))
                        Image(systemName: "arrow.up.right")
                            .font(.system(size: 8, weight: .bold))
                    }
                    .foregroundStyle(stargateCyan.opacity(0.92))
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2.5)
                    .background(stargateCyan.opacity(0.10), in: Capsule())
                    .overlay(Capsule().stroke(stargateCyan.opacity(0.28), lineWidth: 0.65))
                }
                .buttonStyle(.plain)
            }
        }
    }

    private func rawComparisonStrip(title: String, text: String, highlighted: Bool) -> some View {
        let accent = highlighted ? emerald : Color.white
        return HStack(alignment: .firstTextBaseline, spacing: 6) {
            Text(title)
                .font(.system(size: 8.5, weight: .heavy, design: .monospaced))
                .foregroundStyle(highlighted ? emerald : .white.opacity(0.42))
            Text(text.replacingOccurrences(of: "\n", with: " "))
                .font(.system(size: 11.5, weight: .regular))
                .foregroundStyle(highlighted ? .white.opacity(0.92) : .white.opacity(0.50))
                .lineLimit(1)
                .truncationMode(.tail)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .background(accent.opacity(highlighted ? 0.10 : 0.04), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .stroke(accent.opacity(highlighted ? 0.36 : 0.10), lineWidth: 0.7)
        )
    }

    @ViewBuilder
    private var footerStatusRow: some View {
        if previewProblem != nil, hasLiveWords, finalText == nil {
            Text("Live preview paused · final transcription continues")
                .font(.system(size: 11))
                .foregroundStyle(.white.opacity(0.46))
        } else if isComplete {
            switch stargatePhase {
            case .failed(let message):
                HStack(spacing: 5) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.system(size: 9.5))
                        .foregroundStyle(hotAmber.opacity(0.85))
                    Text(message)
                        .font(.system(size: 11))
                        .foregroundStyle(.white.opacity(0.52))
                        .lineLimit(1)
                }
            case .idleCanSummon:
                HStack(spacing: 8) {
                    Image(systemName: "sparkles")
                        .font(.system(size: 9.5))
                        .foregroundStyle(stargateCyan.opacity(0.85))
                    Text("Tap Right ⌘ to refine with Dictator (or flick AUTO on the left)")
                        .font(.system(size: 11))
                        .foregroundStyle(.white.opacity(0.48))
                }
            case .running, .ready, .noChange, .none:
                EmptyView()
            }
        }
    }

    private func inlineEditor(binding: Binding<String>) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            TextEditor(text: binding)
                .font(.system(size: 15))
                .lineSpacing(3.5)
                .foregroundStyle(.white.opacity(0.95))
                .scrollContentBackground(.hidden)
                .focused($editorFocused)
                .padding(.horizontal, 10)
                .padding(.vertical, 8)
                .frame(maxWidth: .infinity, minHeight: 118, maxHeight: max(118, layout.bodyHeight - 76))
                .background(Color.black.opacity(0.42), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .stroke(hotAmber.opacity(0.42), lineWidth: 1)
                )

            if let suggestion = dictionarySuggestion {
                HStack(spacing: 7) {
                    Image(systemName: "sparkles")
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(hotAmber)
                    Text("“\(suggestion.heardAs)” → “\(suggestion.replaceWith)”")
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(.white.opacity(0.90))
                        .lineLimit(1)
                    Spacer(minLength: 6)
                    Button {
                        onAcceptDictionarySuggestion?()
                    } label: {
                        HStack(spacing: 3) {
                            Image(systemName: "plus").font(.system(size: 9, weight: .bold))
                            Text("Remember").font(.system(size: 10.5, weight: .semibold))
                        }
                        .foregroundStyle(.black.opacity(0.92))
                        .padding(.horizontal, 9)
                        .padding(.vertical, 3.5)
                        .background(hotAmber, in: Capsule())
                    }
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(hotAmber.opacity(0.11), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            } else if let saved = dictionarySavedBanner {
                HStack(spacing: 6) {
                    Image(systemName: "checkmark.circle.fill").font(.system(size: 11)).foregroundStyle(emerald)
                    Text(saved).font(.system(size: 11, weight: .medium)).foregroundStyle(emerald.opacity(0.92))
                }
            }

            HStack(spacing: 8) {
                Button("Cancel") { onCancelEdit?() }
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(.white.opacity(0.68))
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(.white.opacity(0.06), in: Capsule())
                    .buttonStyle(.plain)
                    .keyboardShortcut(.escape, modifiers: [])
                Spacer()
                Button {
                    onCommitEdit?()
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "doc.on.doc.fill").font(.system(size: 10))
                        Text("Copy & Done").font(.system(size: 11.5, weight: .semibold))
                        Text("⌘↩").font(.system(size: 10, weight: .medium, design: .monospaced)).opacity(0.75)
                    }
                    .foregroundStyle(.black.opacity(0.92))
                    .padding(.horizontal, 12)
                    .padding(.vertical, 5)
                    .background(emerald, in: Capsule())
                }
                .buttonStyle(.plain)
                .keyboardShortcut(.return, modifiers: .command)
            }
        }
    }

    private var emptyPlaceholder: String {
        if let previewProblem { return previewProblem }
        if preparingPreview { return "Warming neural audio stream…" }
        if processing { return "Finalizing speech on Metal…" }
        if streaming { return "Speak — your decree appears live here." }
        return "Speak naturally. Your words appear when you release."
    }

    private var transcriptText: Text {
        guard finalText == nil else {
            return Text(layout.text).foregroundColor(.white.opacity(0.95))
        }
        guard !layout.isTruncated else {
            return Text(layout.text).foregroundColor(warmDraft.opacity(0.88))
        }
        let trimmedStable = stableText.drop(while: { $0.isWhitespace })
        let rawBoundary = min(trimmedStable.count, layout.text.count)
        let boundary = Self.wordSafeBoundary(in: layout.text, proposedOffset: rawBoundary)
        let splitIdx = layout.text.index(layout.text.startIndex, offsetBy: boundary)
        let settledPart = String(layout.text[..<splitIdx])
        let draftPart = String(layout.text[splitIdx...])
        return Text(settledPart).foregroundColor(.white.opacity(0.94))
            + Text(draftPart).foregroundColor(warmDraft.opacity(0.82))
    }

    internal static func wordSafeBoundary(in text: String, proposedOffset: Int) -> Int {
        guard proposedOffset > 0, proposedOffset < text.count else {
            return max(0, min(proposedOffset, text.count))
        }
        let idx = text.index(text.startIndex, offsetBy: proposedOffset)
        let prevIdx = text.index(before: idx)
        if text[idx].isWhitespace || text[prevIdx].isWhitespace {
            return proposedOffset
        }
        var cursor = prevIdx
        var steps = proposedOffset - 1
        while steps > 0 && !text[cursor].isWhitespace {
            cursor = text.index(before: cursor)
            steps -= 1
        }
        return text[cursor].isWhitespace ? steps + 1 : 0
    }

    private func refreshLayout() {
        cachedLayout = StargateHUDLayoutHelper.computeLayout(
            transcript: transcript,
            rawReferenceText: rawReferenceText,
            finalTextIsNil: finalText == nil,
            isEditing: isEditing,
            stargatePhase: stargatePhase,
            isReasoningExpanded: isReasoningExpanded,
            available: availableSize
        )
        transcriptWordCount = cachedLayout.text.split(whereSeparator: { $0.isWhitespace }).count
    }

    private func animateCompletion(_ complete: Bool) {
        completionGlow = false
        guard complete else { return }
        if reduceMotion {
            completionGlow = true
        } else {
            withAnimation(.easeOut(duration: 0.35)) { completionGlow = true }
        }
    }
}

// MARK: - Countdown Hairline

private struct CountdownHairline: View {
    let startedAt: Date?
    let totalDuration: TimeInterval
    let remainingDuration: TimeInterval
    let paused: Bool
    let glowActive: Bool
    let reduceMotion: Bool
    let emerald: Color
    let amber: Color

    var body: some View {
        let shouldTick = !paused && !reduceMotion && startedAt != nil && totalDuration > 0
        TimelineView(.animation(minimumInterval: 1.0 / 30.0, paused: !shouldTick)) { context in
            let fraction = progress(at: context.date)
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(.white.opacity(0.07))
                    Capsule()
                        .fill(
                            LinearGradient(
                                colors: [emerald.opacity(0.35), emerald, paused ? amber : emerald.opacity(0.85)],
                                startPoint: .leading,
                                endPoint: .trailing
                            )
                        )
                        .frame(width: max(0, geo.size.width * fraction))
                }
            }
        }
    }

    private func progress(at now: Date) -> CGFloat {
        guard totalDuration > 0 else { return glowActive ? 1 : 0 }
        guard let startedAt, !paused else {
            return CGFloat(min(1, max(0, remainingDuration / totalDuration)))
        }
        let elapsed = now.timeIntervalSince(startedAt)
        let left = max(0, remainingDuration - elapsed)
        return CGFloat(min(1, max(0, left / totalDuration)))
    }
}

// MARK: - Audio Level Helpers (Retained for test compatibility)

internal enum AudioLevelDisplay {
    static func clamped(_ value: Float) -> Double {
        guard value.isFinite else { return 0 }
        return Double(min(1, max(0, value)))
    }
    static func isLit(index: Int, count: Int, level: Double) -> Bool {
        level > Double(index) / Double(count)
    }
}

// MARK: - HAL 9000 Optical Eye & Flickable Cockpit Switch Bay

private struct HAL9000CockpitPanel: View {
    let meterState: AudioMeterState?
    let fallbackLevels: [Double]
    let active: Bool
    let processing: Bool
    let complete: Bool
    let editing: Bool
    let stargateRunning: Bool
    let stargateUpgraded: Bool
    var editSpiciness: StargateEditSpiciness? = nil
    let tokensPerSecond: Double
    let shutterCounter: Int
    let recordingStartedAt: Date?
    let lastDuration: TimeInterval?
    let wordCount: Int
    let visionEnabled: Bool
    let visionPermissionGranted: Bool
    let visionMuted: Bool
    let memoryEnabled: Bool
    let autoModeEnabled: Bool
    let onToggleVision: (() -> Void)?
    let onToggleMemory: (() -> Void)?
    let onToggleAutoMode: (() -> Void)?

    private let ruby = Color(red: 1.0, green: 0.13, blue: 0.18)
    private let amber = Color(red: 1.0, green: 0.68, blue: 0.24)
    private let emerald = Color(red: 0.24, green: 0.88, blue: 0.56)
    private let electricCyan = Color(red: 0.30, green: 0.92, blue: 1.0)

    var body: some View {
        VStack(spacing: 8) {
            HStack(spacing: 8) {
                opticalEyeView
                    .frame(width: 108, height: 108)

                VStack(alignment: .leading, spacing: 6) {
                    timerBadge
                    telemetryChip(text: "\(wordCount) W", color: amber, lit: wordCount > 0)
                    if stargateRunning && tokensPerSecond > 1 {
                        telemetryChip(text: "\(Int(tokensPerSecond.rounded())) T/S", color: electricCyan, lit: true)
                    } else if stargateUpgraded, let spice = editSpiciness {
                        let chipColor: Color = {
                            switch spice {
                            case .noEdits: return emerald
                            case .modest: return electricCyan
                            case .spicy: return ruby
                            }
                        }()
                        telemetryChip(text: spice.cockpitChipLabel, color: chipColor, lit: true)
                    } else {
                        telemetryChip(
                            text: stargateUpgraded ? "PROCESSED" : complete ? "RAW ⌘V" : active ? "LIVE" : "READY",
                            color: stargateUpgraded ? electricCyan : emerald,
                            lit: active || complete
                        )
                    }
                }
            }

            // Three Real Flickable Cockpit Side Switches (VISION honestly reflects Screen Recording permission!)
            HStack(spacing: 5) {
                let visionNeedsPerm = visionEnabled && !visionPermissionGranted
                let visionActuallyActive = visionEnabled && visionPermissionGranted
                cockpitSwitch(
                    label: (visionActuallyActive && visionMuted) ? "MUTE" : "VISION",
                    icon: visionNeedsPerm ? "exclamationmark.triangle.fill" : (visionActuallyActive && visionMuted ? "eye.slash.fill" : "camera.aperture"),
                    isOn: visionActuallyActive,
                    warningLit: visionNeedsPerm,
                    accent: (visionNeedsPerm || visionMuted) ? amber : electricCyan,
                    helpText: visionNeedsPerm
                        ? "VISION is off until Screen Recording is allowed — click to open Screen Recording Settings"
                        : (visionMuted
                            ? "Vision auto-muted for sensitive/chat window"
                            : "VISION: Snap active window in RAM for visual context"),
                    action: onToggleVision
                )

                cockpitSwitch(
                    label: "MEMORY",
                    icon: "brain.head.profile",
                    isOn: memoryEnabled,
                    accent: emerald,
                    helpText: "MEMORY: Include target-grouped recent workspace history & cursor text",
                    action: onToggleMemory
                )

                cockpitSwitch(
                    label: "AUTO",
                    icon: "bolt.fill",
                    isOn: autoModeEnabled,
                    accent: amber,
                    helpText: "AUTO: Automatically stream Refined option while keeping Raw on clipboard",
                    action: onToggleAutoMode
                )
            }
        }
        .padding(9)
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(
                    LinearGradient(
                        colors: [Color(red: 0.020, green: 0.054, blue: 0.084), Color(red: 0.010, green: 0.030, blue: 0.048)],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                )
        )
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .stroke(electricCyan.opacity(0.16), lineWidth: 0.85)
        )
    }

    @ViewBuilder
    private var opticalEyeView: some View {
        if let meterState {
            ObservedHAL9000Eye(
                meterState: meterState,
                active: active,
                processing: processing,
                stargateRunning: stargateRunning,
                stargateUpgraded: stargateUpgraded,
                complete: complete,
                tokensPerSecond: tokensPerSecond,
                shutterCounter: shutterCounter
            )
        } else {
            HAL9000OpticalEye(
                lowBand: active ? (fallbackLevels.suffix(2).reduce(0, +) / Double(max(1, fallbackLevels.suffix(2).count))) : 0,
                midBand: active ? (fallbackLevels.last ?? 0) : 0,
                highBand: active ? (fallbackLevels.suffix(4).reduce(0, +) / Double(max(1, fallbackLevels.suffix(4).count))) : 0,
                waveform: [],
                active: active,
                processing: processing,
                stargateRunning: stargateRunning,
                stargateUpgraded: stargateUpgraded,
                complete: complete,
                tokensPerSecond: tokensPerSecond,
                shutterCounter: shutterCounter
            )
        }
    }

    private var timerBadge: some View {
        let showLive = active && recordingStartedAt != nil
        let formattedFrozen = lastDuration.map(Self.formatDuration)
        let lit = showLive || formattedFrozen != nil
        return Group {
            if showLive, let started = recordingStartedAt {
                Text(started, style: .timer).monospacedDigit()
            } else if let formattedFrozen {
                Text(formattedFrozen).monospacedDigit()
            } else {
                Text("0:00").monospacedDigit()
            }
        }
        .font(.system(size: 9, weight: .bold, design: .monospaced))
        .foregroundStyle(lit ? amber.opacity(0.96) : amber.opacity(0.28))
        .frame(maxWidth: .infinity)
        .frame(height: 22)
        .background(amber.opacity(lit ? 0.14 : 0.035), in: RoundedRectangle(cornerRadius: 5, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 5, style: .continuous)
                .stroke(amber.opacity(lit ? 0.42 : 0.08), lineWidth: 0.7)
        )
    }

    private func telemetryChip(text: String, color: Color, lit: Bool) -> some View {
        Text(text)
            .font(.system(size: 8, weight: .heavy, design: .monospaced))
            .lineLimit(1)
            .minimumScaleFactor(0.75)
            .foregroundStyle(lit ? color.opacity(0.95) : color.opacity(0.28))
            .frame(maxWidth: .infinity)
            .frame(height: 21)
            .background(color.opacity(lit ? 0.12 : 0.03), in: RoundedRectangle(cornerRadius: 5, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 5, style: .continuous)
                    .stroke(color.opacity(lit ? 0.38 : 0.08), lineWidth: 0.7)
            )
    }

    private func cockpitSwitch(
        label: String,
        icon: String,
        isOn: Bool,
        warningLit: Bool = false,
        accent: Color,
        helpText: String,
        action: (() -> Void)?
    ) -> some View {
        Button {
            action?()
        } label: {
            VStack(spacing: 3) {
                HStack(spacing: 3.5) {
                    Circle()
                        .fill(isOn ? accent : (warningLit ? accent.opacity(0.65) : .white.opacity(0.16)))
                        .frame(width: 4.5, height: 4.5)
                        .shadow(color: isOn ? accent.opacity(0.85) : .clear, radius: 3)
                    Image(systemName: icon)
                        .font(.system(size: 8.5, weight: .bold))
                        .foregroundStyle((isOn || warningLit) ? accent : .white.opacity(0.32))
                }
                Text(label)
                    .font(.system(size: 7.5, weight: .heavy, design: .monospaced))
                    .foregroundStyle(isOn ? .white.opacity(0.92) : (warningLit ? accent.opacity(0.95) : .white.opacity(0.34)))
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 5)
            .background(isOn ? accent.opacity(0.13) : (warningLit ? accent.opacity(0.08) : .white.opacity(0.025)), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .stroke(
                        isOn ? accent.opacity(0.48) : (warningLit ? accent.opacity(0.45) : .white.opacity(0.08)),
                        style: StrokeStyle(lineWidth: 0.75, dash: warningLit ? [2.5, 2.0] : [])
                    )
            )
        }
        .buttonStyle(.plain)
        .help(helpText)
    }

    private static func formatDuration(_ seconds: TimeInterval) -> String {
        let clamped = max(0, Int(seconds.rounded()))
        return String(format: "%d:%02d", clamped / 60, clamped % 60)
    }
}

private struct ObservedHAL9000Eye: View {
    @ObservedObject var meterState: AudioMeterState
    let active: Bool
    let processing: Bool
    let stargateRunning: Bool
    let stargateUpgraded: Bool
    let complete: Bool
    let tokensPerSecond: Double
    let shutterCounter: Int

    var body: some View {
        HAL9000OpticalEye(
            lowBand: Double(meterState.lowBand),
            midBand: Double(meterState.midBand),
            highBand: Double(meterState.highBand),
            waveform: meterState.waveform,
            active: active,
            processing: processing,
            stargateRunning: stargateRunning,
            stargateUpgraded: stargateUpgraded,
            complete: complete,
            tokensPerSecond: tokensPerSecond,
            shutterCounter: shutterCounter
        )
    }
}

/// 60-FPS HAL 9000 Optical Lens Visualizer:
/// - Machined metallic bezel rings + smoked dome glass
/// - Voice-reactive ruby iris dilation & 360° circular acoustic waveform ripple
/// - 160 ms mechanical aperture shutter blink when `VISION` captures an active-window snapshot
/// - Live `tok/s`-driven rotating optical reticle arcs while Stargate thinks & streams
internal struct HAL9000OpticalEye: View {
    let lowBand: Double
    let midBand: Double
    let highBand: Double
    let waveform: [Float]
    let active: Bool
    let processing: Bool
    var stargateRunning: Bool = false
    var stargateUpgraded: Bool = false
    let complete: Bool
    var tokensPerSecond: Double = 0
    var shutterCounter: Int = 0

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var smoothEnergy: Double = 0
    @State private var smoothHigh: Double = 0
    @State private var reticleAngle: Double = 0
    @State private var lastTick: TimeInterval = 0
    @State private var shutterBlinkStart: TimeInterval? = nil

    private var shouldAnimate: Bool {
        !reduceMotion && (active || processing || stargateRunning || shutterBlinkStart != nil)
    }

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 60.0, paused: !shouldAnimate)) { timeline in
            let now = timeline.date.timeIntervalSinceReferenceDate
            Canvas { context, size in
                drawHALOpticalAssembly(in: &context, size: size, time: now)
            }
            .onChange(of: timeline.date) { _, newDate in
                stepPhysics(now: newDate.timeIntervalSinceReferenceDate)
            }
        }
        .onChange(of: shutterCounter) { _, _ in
            shutterBlinkStart = Date.timeIntervalSinceReferenceDate
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Dictator HAL 9000 optical eye")
    }

    private func stepPhysics(now: TimeInterval) {
        let dt = lastTick > 0 ? min(0.05, max(0, now - lastTick)) : (1.0 / 60.0)
        lastTick = now

        let targetEnergy = active ? min(1.0, max(0, lowBand * 0.35 + midBand * 0.45 + highBand * 0.25)) : 0
        let rate = targetEnergy > smoothEnergy ? 0.42 : 0.16
        smoothEnergy += (targetEnergy - smoothEnergy) * rate
        smoothHigh += ((active ? highBand : 0) - smoothHigh) * 0.35

        if stargateRunning || processing {
            // Spin speed scales smoothly with live token throughput (rad/s)
            let speed = 1.6 + min(8.0, max(0, tokensPerSecond) * 0.11)
            reticleAngle = (reticleAngle + dt * speed).truncatingRemainder(dividingBy: .pi * 2)
        }

        if let blinkStart = shutterBlinkStart, now - blinkStart > 0.22 {
            shutterBlinkStart = nil
        }
    }

    private func drawHALOpticalAssembly(in context: inout GraphicsContext, size: CGSize, time: TimeInterval) {
        let center = CGPoint(x: size.width * 0.5, y: size.height * 0.5)
        let outerR = min(size.width, size.height) * 0.48

        let halCrimson = Color(red: 1.0, green: 0.10, blue: 0.15)
        let deepRuby = Color(red: 0.52, green: 0.02, blue: 0.06)
        let halAmber = Color(red: 1.0, green: 0.72, blue: 0.22)
        let cyan = Color(red: 0.28, green: 0.93, blue: 1.0)
        let emerald = Color(red: 0.24, green: 0.88, blue: 0.56)
        let hotCore = Color(red: 1.0, green: 0.97, blue: 0.86)

        // 1. Machined dark-titanium outer bezel ring
        let bezelRect = CGRect(x: center.x - outerR, y: center.y - outerR, width: outerR * 2, height: outerR * 2)
        context.fill(
            Path(ellipseIn: bezelRect),
            with: .linearGradient(
                Gradient(colors: [
                    Color(red: 0.24, green: 0.26, blue: 0.31),
                    Color(red: 0.07, green: 0.08, blue: 0.10),
                    Color(red: 0.16, green: 0.18, blue: 0.22)
                ]),
                startPoint: CGPoint(x: bezelRect.minX, y: bezelRect.minY),
                endPoint: CGPoint(x: bezelRect.maxX, y: bezelRect.maxY)
            )
        )

        // Inner chamfer groove + subtle gold generalissimo braid trim ring matching DictatorIcon
        let braidR = outerR * 0.915
        let braidRect = CGRect(x: center.x - braidR, y: center.y - braidR, width: braidR * 2, height: braidR * 2)
        context.stroke(
            Path(ellipseIn: braidRect),
            with: .linearGradient(
                Gradient(colors: [
                    Color(red: 0.95, green: 0.78, blue: 0.36).opacity(0.75),
                    Color(red: 0.58, green: 0.42, blue: 0.14).opacity(0.55),
                    Color(red: 0.92, green: 0.73, blue: 0.32).opacity(0.72)
                ]),
                startPoint: CGPoint(x: braidRect.minX, y: braidRect.minY),
                endPoint: CGPoint(x: braidRect.maxX, y: braidRect.maxY)
            ),
            style: StrokeStyle(lineWidth: 2.0, dash: [3.2, 1.8])
        )

        let barrelR = outerR * 0.85
        let barrelRect = CGRect(x: center.x - barrelR, y: center.y - barrelR, width: barrelR * 2, height: barrelR * 2)
        context.fill(
            Path(ellipseIn: barrelRect),
            with: .radialGradient(
                Gradient(colors: [Color(red: 0.03, green: 0.01, blue: 0.02), Color.black]),
                center: center,
                startRadius: 2,
                endRadius: barrelR
            )
        )
        context.stroke(Path(ellipseIn: barrelRect), with: .color(.white.opacity(0.14)), lineWidth: 0.9)

        // 2. Primary HAL Optical Glow & Voice Dilation
        let primaryColor: Color = stargateUpgraded ? cyan : stargateRunning ? halAmber : (complete && !active) ? halCrimson : halCrimson
        let secondaryColor: Color = stargateUpgraded ? emerald : stargateRunning ? cyan : deepRuby
        let breath = active ? (0.06 * sin(time * 3.8)) : (stargateRunning ? 0.08 * sin(time * 6.0) : 0.02 * sin(time * 2.0))
        let irisScale = 0.50 + smoothEnergy * 0.24 + breath
        let irisR = barrelR * min(0.84, max(0.40, irisScale))

        let glowRect = CGRect(x: center.x - barrelR * 0.92, y: center.y - barrelR * 0.92, width: barrelR * 1.84, height: barrelR * 1.84)
        context.fill(
            Path(ellipseIn: glowRect),
            with: .radialGradient(
                Gradient(colors: [
                    primaryColor.opacity(0.55 + smoothEnergy * 0.38),
                    secondaryColor.opacity(0.28 + smoothEnergy * 0.22),
                    .clear
                ]),
                center: center,
                startRadius: 2,
                endRadius: barrelR * 0.92
            )
        )

        // 3. 360° Circular Acoustic Waveform Ring while speaking
        if active {
            var waveRing = Path()
            let samples = waveform.isEmpty ? Array(repeating: Float(0), count: 32) : waveform
            let points = 64
            let baseWaveR = barrelR * (0.64 + smoothEnergy * 0.10)
            for i in 0...points {
                let frac = Double(i % points) / Double(points)
                let theta = frac * .pi * 2
                let idx = min(samples.count - 1, Int(frac * Double(samples.count)))
                let pcm = Double(samples[idx])
                let harmonic = sin(theta * 6 - time * 8) * (0.04 + smoothHigh * 0.10)
                let r = baseWaveR + (pcm * 0.22 + harmonic) * barrelR
                let pt = CGPoint(x: center.x + cos(theta) * r, y: center.y + sin(theta) * r)
                if i == 0 { waveRing.move(to: pt) } else { waveRing.addLine(to: pt) }
            }
            waveRing.closeSubpath()
            context.stroke(waveRing, with: .color(halAmber.opacity(0.35 + smoothEnergy * 0.45)), lineWidth: 2.2)
            context.stroke(waveRing, with: .color(hotCore.opacity(0.75)), lineWidth: 0.95)
        }

        // 4. Spinning Precision Reticle Rings while Thinking / Streaming (`tok/s`-driven!)
        if stargateRunning || processing {
            let outerReticleR = barrelR * 0.76
            let innerReticleR = barrelR * 0.54
            for seg in 0..<3 {
                let base = reticleAngle + Double(seg) * (.pi * 2.0 / 3.0)
                var arc = Path()
                arc.addArc(center: center, radius: outerReticleR, startAngle: .radians(base), endAngle: .radians(base + 0.72), clockwise: false)
                context.stroke(arc, with: .color(cyan.opacity(0.78)), style: StrokeStyle(lineWidth: 1.8, lineCap: .round))

                let counterBase = -reticleAngle * 1.35 + Double(seg) * (.pi * 2.0 / 3.0)
                var innerArc = Path()
                innerArc.addArc(center: center, radius: innerReticleR, startAngle: .radians(counterBase), endAngle: .radians(counterBase + 0.55), clockwise: false)
                context.stroke(innerArc, with: .color(halAmber.opacity(0.82)), style: StrokeStyle(lineWidth: 1.4, lineCap: .round))
            }
        }

        // 5. Iconic HAL 9000 Golden-Amber Inner Iris Ring & Incandescent Pinpoint Pupil
        let irisRect = CGRect(x: center.x - irisR * 0.55, y: center.y - irisR * 0.55, width: irisR * 1.10, height: irisR * 1.10)
        context.stroke(Path(ellipseIn: irisRect), with: .color(halAmber.opacity(0.88)), lineWidth: 1.6)

        let pupilR = max(3.2, irisR * 0.22)
        let pupilRect = CGRect(x: center.x - pupilR, y: center.y - pupilR, width: pupilR * 2, height: pupilR * 2)
        context.fill(
            Path(ellipseIn: pupilRect),
            with: .radialGradient(
                Gradient(colors: [hotCore, halAmber, primaryColor.opacity(0.2)]),
                center: center,
                startRadius: 0.5,
                endRadius: pupilR * 1.4
            )
        )

        // 6. Camera-Shutter Blink Animation when `VISION` snaps active window!
        if let blinkStart = shutterBlinkStart {
            let elapsed = time - blinkStart
            let duration = 0.18
            if elapsed >= 0 && elapsed <= duration {
                // Triangle wave 0 -> 1 -> 0 across 180 ms
                let progress = elapsed / duration
                let closure = 1.0 - abs(progress * 2.0 - 1.0)
                let shutterHoleR = barrelR * (1.0 - closure * 0.92)
                var bladeMask = Path(ellipseIn: barrelRect)
                let openRect = CGRect(x: center.x - shutterHoleR, y: center.y - shutterHoleR, width: shutterHoleR * 2, height: shutterHoleR * 2)
                bladeMask.addPath(Path(ellipseIn: openRect))
                context.fill(bladeMask, with: .color(Color(red: 0.08, green: 0.09, blue: 0.12).opacity(0.95)), style: FillStyle(eoFill: true))
                context.stroke(Path(ellipseIn: openRect), with: .color(cyan.opacity(0.85)), lineWidth: 1.2)
            }
        }

        // 7. Curved Smoked-Glass Lens Specular Highlight
        let highlightR = barrelR * 0.80
        var highlight = Path()
        highlight.addArc(
            center: center,
            radius: highlightR,
            startAngle: .degrees(205),
            endAngle: .degrees(262),
            clockwise: false
        )
        context.stroke(
            highlight,
            with: .linearGradient(
                Gradient(colors: [.white.opacity(0.32), .white.opacity(0.04)]),
                startPoint: CGPoint(x: center.x - highlightR, y: center.y - highlightR),
                endPoint: center
            ),
            style: StrokeStyle(lineWidth: 3.2, lineCap: .round)
        )
    }
}

/// Continuous C¹-smooth time & word-frequency integrator for `HoveringCrunchingBrainOverlay`
/// so SSE token bursts smoothly swell glow & velocity without ever causing phase jumps or dot leaps.
internal final class NeuralFlowIntegrator {
    struct Snapshot {
        let phase: Double
        let lobePhase: Double
        let pulse: Double
        let convergence: CGFloat
    }

    private var lastTime: TimeInterval?
    private var lastCharCount: Int = 0
    private var integratedPhase: Double = 0
    private var integratedLobePhase: Double = 0
    private var targetPulse: Double = 0.16
    private var smoothedPulse: Double = 0.16
    private var smoothedSpeed: Double = 0.34
    private var smoothedConvergence: CGFloat = 1.0

    func step(now: TimeInterval, charCount: Int, streamPhase: StargateStreamPhase) -> Snapshot {
        if charCount < lastCharCount {
            lastCharCount = charCount
        }
        let deltaChars = max(0, charCount - lastCharCount)
        lastCharCount = charCount
        if deltaChars > 0 {
            targetPulse = min(1.0, targetPulse + Double(min(deltaChars, 22)) * 0.042)
        }

        guard let prev = lastTime else {
            lastTime = now
            return Snapshot(
                phase: integratedPhase,
                lobePhase: integratedLobePhase,
                pulse: smoothedPulse,
                convergence: smoothedConvergence
            )
        }

        let rawDt = now - prev
        guard rawDt > 0.0002 else {
            return Snapshot(
                phase: integratedPhase,
                lobePhase: integratedLobePhase,
                pulse: smoothedPulse,
                convergence: smoothedConvergence
            )
        }

        lastTime = now
        let dt = min(0.05, rawDt)

        // Smoothly decay raw word energy and second-order low-pass filter into `smoothedPulse`
        targetPulse = max(0.10, targetPulse * exp(-dt * 2.9))
        smoothedPulse += (targetPulse - smoothedPulse) * (1.0 - exp(-dt * 7.5))

        // Smoothly modulate glide velocity (calm 0.28 at rest -> 0.56 during rapid token flow)
        let desiredSpeed = 0.28 + 0.28 * smoothedPulse
        smoothedSpeed += (desiredSpeed - smoothedSpeed) * (1.0 - exp(-dt * 4.5))

        // Integrate phase over dt (never `now * variableSpeed`, which teleports!)
        integratedPhase += dt * smoothedSpeed
        integratedLobePhase += dt * (0.52 + 0.26 * smoothedPulse)

        // Smoothly converge focus lobes when transitioning from `.thinking` to `.writing`
        let targetConv: CGFloat = (streamPhase == .writing) ? 0.48 : 1.0
        smoothedConvergence += (targetConv - smoothedConvergence) * CGFloat(1.0 - exp(-dt * 4.0))

        return Snapshot(
            phase: integratedPhase,
            lobePhase: integratedLobePhase,
            pulse: smoothedPulse,
            convergence: smoothedConvergence
        )
    }
}

/// Translucent, darker, box-bounded "Visual Intelligence" Neural Cortex overlay:
/// scales dynamically to cover the thinking box without ever crossing its boundaries,
/// illuminating individual cortical regions in a travelling Lissajous wave and gliding silky-smooth
/// synaptic impulses across hemispheres whose glow & pace swell continuously with word frequency.
private struct HoveringCrunchingBrainOverlay: View {
    let streamPhase: StargateStreamPhase
    let tokenCount: Int
    let tokensPerSecond: Double
    let cyan: Color
    let emerald: Color
    let reduceMotion: Bool

    @State private var flowIntegrator = NeuralFlowIntegrator()

    // 12 normalized cortical nodes across Left & Right hemispheres (strictly within [-0.35, 0.35])
    private static let corticalNodes: [(CGFloat, CGFloat)] = [
        (-0.33, -0.10), (-0.22, -0.25), (-0.13, -0.06), (-0.31, 0.14), (-0.18, 0.24), (-0.07, 0.09),
        ( 0.33, -0.10), ( 0.22, -0.25), ( 0.13, -0.06), ( 0.31, 0.14), ( 0.18, 0.24), ( 0.07, 0.09)
    ]

    // Intra-hemisphere & corpus-callosum synaptic pathways
    private static let axonEdges: [(Int, Int)] = [
        (0, 1), (1, 2), (0, 2), (0, 3), (3, 4), (4, 5), (2, 5),
        (6, 7), (7, 8), (6, 8), (6, 9), (9, 10), (10, 11), (8, 11),
        (2, 8), (5, 11), (1, 7)
    ]

    private let deepSlateTeal = Color(red: 0.10, green: 0.37, blue: 0.50)
    private let mutedSapphire = Color(red: 0.15, green: 0.52, blue: 0.68)
    private let mutedBioEmerald = Color(red: 0.11, green: 0.48, blue: 0.42)
    private let smokyBackdrop = Color(red: 0.014, green: 0.036, blue: 0.058)

    var body: some View {
        GeometryReader { geo in
            let w = max(80, geo.size.width)
            let h = max(80, geo.size.height)
            // Size brain up to fill most of the box while keeping a strict interior margin so nothing ever clips or escapes
            let maxBrainH = max(56, h - 22)
            let maxBrainW = max(68, (w - 32) / 1.18)
            let brainSize = min(192, min(maxBrainH * 0.88, maxBrainW))
            let rx = brainSize * 0.53
            let ry = brainSize * 0.43

            TimelineView(.animation(minimumInterval: 1.0 / 60.0, paused: reduceMotion)) { timeline in
                let t = timeline.date.timeIntervalSinceReferenceDate
                let snap = flowIntegrator.step(now: t, charCount: tokenCount, streamPhase: streamPhase)
                // Very subtle organic breathing (±2.2%) so the large brain stays 100% inside the card
                let subtleScale = reduceMotion ? 1.0 : (1.0 + 0.022 * sin(t * 1.45))
                let convergence = snap.convergence
                let lobeT = snap.lobePhase
                let pulse = snap.pulse

                // Lissajous dual-focus cortical thoughts drifting smoothly across hemispheres
                let focusAX = reduceMotion ? 0.0 : CGFloat(sin(lobeT * 1.25)) * rx * 0.60 * convergence
                let focusAY = reduceMotion ? 0.0 : CGFloat(sin(lobeT * 1.95)) * ry * 0.54 * convergence
                let focusBX = reduceMotion ? 0.0 : CGFloat(-cos(lobeT * 0.92)) * rx * 0.56 * convergence
                let focusBY = reduceMotion ? 0.0 : CGFloat(sin(lobeT * 1.48 + 1.1)) * ry * 0.50 * convergence

                ZStack {
                    // 1. Soft translucent dark-glass veil across the interior so the brain covers the text gently without blinding brightness
                    Ellipse()
                        .fill(
                            RadialGradient(
                                colors: [
                                    smokyBackdrop.opacity(0.62),
                                    smokyBackdrop.opacity(0.36),
                                    .clear
                                ],
                                center: .center,
                                startRadius: min(w, h) * 0.10,
                                endRadius: max(w, h) * 0.52
                            )
                        )
                        .frame(width: min(w - 6, rx * 2.45), height: min(h - 6, ry * 2.45))

                    // 2. Base darker, translucent Brain silhouette (thoughts shimmer faintly right through it)
                    Image(systemName: "brain")
                        .font(.system(size: brainSize, weight: .regular))
                        .foregroundStyle(
                            LinearGradient(
                                colors: [
                                    deepSlateTeal.opacity(0.28 + 0.06 * pulse),
                                    mutedBioEmerald.opacity(0.22 + 0.05 * pulse)
                                ],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                        )
                        .scaleEffect(subtleScale)

                    // 3. Regional Cortical Illumination — masked strictly INSIDE the brain folds so individual lobes light up as it thinks!
                    Image(systemName: "brain")
                        .font(.system(size: brainSize, weight: .regular))
                        .foregroundStyle(
                            LinearGradient(
                                colors: [
                                    mutedSapphire.opacity(0.40 + 0.12 * pulse),
                                    cyan.opacity(0.32 + 0.12 * pulse),
                                    mutedBioEmerald.opacity(0.36 + 0.10 * pulse)
                                ],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                        )
                        .mask(
                            ZStack {
                                Circle()
                                    .fill(
                                        RadialGradient(
                                            colors: [.white, .white.opacity(0.35), .clear],
                                            center: .center,
                                            startRadius: 4,
                                            endRadius: brainSize * 0.42
                                        )
                                    )
                                    .frame(width: brainSize * 0.84, height: brainSize * 0.84)
                                    .offset(x: focusAX, y: focusAY)

                                Circle()
                                    .fill(
                                        RadialGradient(
                                            colors: [.white.opacity(0.85), .white.opacity(0.25), .clear],
                                            center: .center,
                                            startRadius: 4,
                                            endRadius: brainSize * 0.36
                                        )
                                    )
                                    .frame(width: brainSize * 0.72, height: brainSize * 0.72)
                                    .offset(x: focusBX, y: focusBY)
                            }
                        )
                        .scaleEffect(subtleScale)

                    // 4. Silky-smooth Synaptic Constellation & Continuous Neural Impulses strictly inside the hemispheres
                    Canvas { context, size in
                        let center = CGPoint(x: size.width * 0.5, y: size.height * 0.5)
                        let pts: [CGPoint] = Self.corticalNodes.map { nx, ny in
                            CGPoint(
                                x: center.x + nx * brainSize * 1.12 * subtleScale,
                                y: center.y + ny * brainSize * 0.92 * subtleScale
                            )
                        }

                        var nodeActivation = Array(repeating: CGFloat(0.0), count: pts.count)

                        // Subtle curved axon filaments
                        for (idx, edge) in Self.axonEdges.enumerated() {
                            let p0 = pts[edge.0]
                            let p2 = pts[edge.1]
                            let mid = CGPoint(
                                x: (p0.x + p2.x) * 0.5 + CGFloat((idx % 2 == 0) ? 1 : -1) * 5.0,
                                y: (p0.y + p2.y) * 0.5 - 4.0
                            )
                            var path = Path()
                            path.move(to: p0)
                            path.addQuadCurve(to: p2, control: mid)
                            context.stroke(
                                path,
                                with: .color(mutedSapphire.opacity(0.13 + 0.04 * pulse)),
                                lineWidth: 0.85
                            )

                            // 6 staggered, continuously integrated synaptic packets gliding smoothly with soft fade-in/out envelopes
                            if !reduceMotion && idx % 3 != 1 {
                                let rate = 0.78 + Double(idx % 4) * 0.09
                                let rawProg = (snap.phase * rate + Double(idx) * 0.19)
                                    .truncatingRemainder(dividingBy: 1.0)
                                let linU = CGFloat(rawProg < 0 ? rawProg + 1.0 : rawProg)
                                // Gentle ease-in-out glide + sine fade envelope so endpoints never pop!
                                let smoothU = linU * linU * (3.0 - 2.0 * linU)
                                let u = 0.45 * linU + 0.55 * smoothU
                                let envelope = sin(.pi * Double(linU))

                                let oneMinusU = 1.0 - u
                                let sx = oneMinusU * oneMinusU * p0.x + 2 * oneMinusU * u * mid.x + u * u * p2.x
                                let sy = oneMinusU * oneMinusU * p0.y + 2 * oneMinusU * u * mid.y + u * u * p2.y

                                if linU < 0.24 {
                                    nodeActivation[edge.0] = max(nodeActivation[edge.0], (0.24 - linU) / 0.24 * CGFloat(0.6 + 0.4 * pulse))
                                } else if linU > 0.76 {
                                    nodeActivation[edge.1] = max(nodeActivation[edge.1], (linU - 0.76) / 0.24 * CGFloat(0.6 + 0.4 * pulse))
                                }

                                let coreR = CGFloat(1.7 + 0.75 * pulse)
                                let haloR = coreR * 2.5
                                let sparkAlpha = envelope * (0.28 + 0.22 * pulse)
                                let haloAlpha = envelope * (0.09 + 0.10 * pulse)

                                context.fill(
                                    Path(ellipseIn: CGRect(x: sx - haloR, y: sy - haloR, width: haloR * 2, height: haloR * 2)),
                                    with: .color(cyan.opacity(haloAlpha))
                                )
                                context.fill(
                                    Path(ellipseIn: CGRect(x: sx - coreR, y: sy - coreR, width: coreR * 2, height: coreR * 2)),
                                    with: .color(cyan.opacity(sparkAlpha))
                                )
                            }
                        }

                        // Cortical synapse nodes (gently breathe when a thought packet departs or arrives)
                        for (i, pt) in pts.enumerated() {
                            let act = nodeActivation[i]
                            let r: CGFloat = 1.7 + act * 1.4
                            let nodeRect = CGRect(x: pt.x - r, y: pt.y - r, width: r * 2, height: r * 2)
                            if act > 0.05 {
                                let glowR = r + 3.8
                                context.fill(
                                    Path(ellipseIn: CGRect(x: pt.x - glowR, y: pt.y - glowR, width: glowR * 2, height: glowR * 2)),
                                    with: .color(emerald.opacity(0.15 * Double(act)))
                                )
                            }
                            context.fill(
                                Path(ellipseIn: nodeRect),
                                with: .color(mutedSapphire.opacity(0.22 + 0.24 * Double(act)))
                            )
                        }
                    }
                    .allowsHitTesting(false)
                }
                .frame(width: w, height: h)
                .clipped()
            }
        }
        .clipped()
    }
}

/// Unmistakable center-bridge vertical Mercury / Spiciness Thermometer sitting directly
/// between the `RAW` card (left) and `✦ PROCESSED` card (right).
/// Signals edit gravity in 0.1s via Green (`NO EDITS`) · Amber (`MODEST`) · Spicy Red (`SPICY`).
private struct CenterSpicinessThermometerView: View {
    let spiciness: StargateEditSpiciness?
    let color: Color
    let cardHeight: CGFloat

    private var fillFraction: CGFloat {
        spiciness?.mercuryFillFraction ?? 0.12
    }

    private var isReady: Bool {
        spiciness != nil
    }

    var body: some View {
        let stemHeight = min(130, max(70, cardHeight - 102))
        let filledHeight = max(8, stemHeight * fillFraction)
        let topTag = spiciness?.thermometerTopTag ?? "WAIT"
        let bottomSub = spiciness?.thermometerBottomSublabel ?? "…"
        let tagTextColor: Color = (spiciness == .spicy) ? .white : .black.opacity(0.92)

        VStack(spacing: 6) {
            // Solid high-contrast top severity pill
            HStack(spacing: 2.5) {
                if spiciness == .spicy {
                    Image(systemName: "flame.fill")
                        .font(.system(size: 8, weight: .black))
                }
                Text(topTag)
                    .font(.system(size: 8.5, weight: .black, design: .monospaced))
                    .lineLimit(1)
            }
            .foregroundStyle(isReady ? tagTextColor : .white.opacity(0.45))
            .padding(.horizontal, 6)
            .padding(.vertical, 3)
            .frame(maxWidth: .infinity)
            .background(
                Capsule()
                    .fill(isReady ? color : Color.white.opacity(0.07))
            )
            .shadow(color: isReady ? color.opacity(0.55) : .clear, radius: 5)

            Spacer(minLength: 0)

            // Physical Glass Mercury Thermometer Stem + Graduated Tick Marks + Glowing Bulb
            VStack(spacing: -5) {
                HStack(spacing: 3) {
                    thermometerTicks(height: stemHeight, alignRight: true)

                    // Glass stem
                    ZStack(alignment: .bottom) {
                        Capsule()
                            .fill(Color.black.opacity(0.62))
                            .frame(width: 15, height: stemHeight)

                        // Glowing rising mercury column
                        Capsule()
                            .fill(
                                LinearGradient(
                                    colors: isReady
                                        ? [color.opacity(0.85), color, .white.opacity(0.35)]
                                        : [color.opacity(0.25), color.opacity(0.18)],
                                    startPoint: .bottom,
                                    endPoint: .top
                                )
                            )
                            .frame(width: 9, height: filledHeight)
                            .padding(.bottom, 3)
                            .shadow(color: isReady ? color.opacity(0.85) : .clear, radius: 6)

                        Capsule()
                            .stroke(.white.opacity(0.26), lineWidth: 1.0)
                            .frame(width: 15, height: stemHeight)
                    }

                    thermometerTicks(height: stemHeight, alignRight: false)
                }

                // Round glowing Mercury Bulb at base
                ZStack {
                    Circle()
                        .fill(Color.black.opacity(0.75))
                        .frame(width: 28, height: 28)

                    Circle()
                        .fill(
                            RadialGradient(
                                colors: isReady
                                    ? [.white.opacity(0.55), color, color.opacity(0.80)]
                                    : [color.opacity(0.35), color.opacity(0.15)],
                                center: UnitPoint(x: 0.35, y: 0.35),
                                startRadius: 1,
                                endRadius: 13
                            )
                        )
                        .frame(width: 22, height: 22)
                        .shadow(color: isReady ? color.opacity(0.90) : .clear, radius: 8)

                    Circle()
                        .stroke(isReady ? color.opacity(0.85) : .white.opacity(0.22), lineWidth: 1.1)
                        .frame(width: 28, height: 28)
                }
            }

            Spacer(minLength: 0)

            Text(bottomSub)
                .font(.system(size: 8.2, weight: .heavy, design: .monospaced))
                .foregroundStyle(isReady ? color : .white.opacity(0.35))
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
        .padding(.horizontal, 5)
        .padding(.vertical, 8)
        .frame(height: max(154, cardHeight + 34))
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(isReady ? color.opacity(0.08) : Color.black.opacity(0.22))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .stroke(isReady ? color.opacity(0.65) : .white.opacity(0.10), lineWidth: isReady ? 1.4 : 0.8)
        )
        .padding(.vertical, 3)
    }

    private func thermometerTicks(height: CGFloat, alignRight: Bool) -> some View {
        VStack(alignment: alignRight ? .trailing : .leading, spacing: 0) {
            ForEach(0..<4, id: \.self) { idx in
                let major = (idx == 0 || idx == 2)
                Rectangle()
                    .fill(.white.opacity(major ? 0.38 : 0.20))
                    .frame(width: major ? 5 : 3, height: 1)
                if idx < 3 {
                    Spacer(minLength: 0)
                }
            }
        }
        .frame(width: 5, height: max(40, height - 16))
    }
}

/// Backward-compatible wrapper retained for any existing tests referencing `VoiceRibbon`.
internal struct VoiceRibbon: View {
    let levels: [Double]
    let active: Bool

    var body: some View {
        HAL9000OpticalEye(
            lowBand: active ? (levels.suffix(2).reduce(0, +) / Double(max(1, levels.suffix(2).count))) * 0.8 : 0,
            midBand: active ? (levels.last ?? 0) : 0,
            highBand: active ? (levels.suffix(3).reduce(0, +) / Double(max(1, levels.suffix(3).count))) * 0.75 : 0,
            waveform: [],
            active: active,
            processing: false,
            complete: false
        )
    }
}
