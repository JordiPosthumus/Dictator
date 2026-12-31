import SwiftUI
import AVFoundation

internal struct ContentView: View {
    @ObservedObject var audioRecorder: AudioRecorder
    @ObservedObject var streamingPreview: StreamingPreviewCoordinator
    @ObservedObject private var stargateStore = StargateStore.shared
    @AppStorage(AppDefaults.Keys.immediateRecording) var immediateRecording = false
    @AppStorage(AppDefaults.Keys.stargateVisionEnabled) var stargateVisionEnabled = true
    @AppStorage(AppDefaults.Keys.stargateMemoryEnabled) var stargateMemoryEnabled = true
    @AppStorage(AppDefaults.Keys.stargateSuggestEnabled) var stargateSuggestEnabled = true
    @AppStorage(AppDefaults.Keys.stargateWindowMinutes) var stargateWindowMinutes = AppDefaults.defaultStargateWindowMinutes
    @AppStorage(AppDefaults.Keys.stargateHistoryTurns) var stargateHistoryTurns = AppDefaults.defaultStargateHistoryTurns
    @AppStorage(AppDefaults.Keys.stargateCrossAppMemory) var stargateCrossAppMemory = false
    @AppStorage(AppDefaults.Keys.stargateIncludeFieldDraft) var stargateIncludeFieldDraft = true
    @AppStorage(AppDefaults.Keys.stargateAmbientMinWords) var stargateAmbientMinWords = 5
    @AppStorage(AppDefaults.Keys.stargateMode) var stargateModeRaw = StargateInvocationMode.ambientAuto.rawValue
    @AppStorage(AppDefaults.Keys.stargateSelectedModel) var stargateSelectedModel = AppDefaults.defaultStargateModel

    @State var parakeetService: ParakeetService
    @State var statusViewModel = StatusViewModel()
    @State var permissionManager = PermissionManager()
    @StateObject var soundManager = SoundManager()
    @State var isProcessing = false
    @State var progressMessage = "Processing..."
    @State var transcriptionStartTime: Date?
    @State var showError = false
    @State var errorMessage = ""
    @State var showSuccess = false
    @State var finalText: String?
    @State var originalFinalText = ""
    @State var editableTranscript = ""
    @State var editingBaselineText = ""
    @State var isEditingTranscript = false
    @State var isCardHovered = false
    @State var copiedMouseAnchor: CGPoint?
    @State var dismissDuration: TimeInterval = 0
    @State var dismissStartedAt: Date?
    @State var remainingDismissDuration: TimeInterval = 0
    @State var lastSavedRecordID: UUID?
    @State var lastDictionaryHitCount = 0
    @State var dictionarySuggestion: DictionarySuggestion?
    @State var dictionarySavedBanner: String?
    @State var transcriptAvailableSize = TranscriptPresentation.defaultAvailableSize
    @State var transcriptPasteboardChangeCount: Int?
    @State var transcriptWasPasted = false
    @State var pasteShortcutObserver: NSObjectProtocol?
    @State var completionTask: Task<Void, Never>?
    @State var isHovered = false
    @State var isHandlingSpaceKey = false
    @State var processingTask: Task<Void, Never>?
    @State var transcriptionProgressObserver: NSObjectProtocol?
    @State var spaceKeyObserver: NSObjectProtocol?
    @State var stopRecordingObserver: NSObjectProtocol?
    @State var escapeKeyObserver: NSObjectProtocol?
    @State var recordingFailedObserver: NSObjectProtocol?
    @State var windowFocusObserver: NSObjectProtocol?
    @State var retryObserver: NSObjectProtocol?
    @State var showAudioFileObserver: NSObjectProtocol?
    @State var transcribeFileObserver: NSObjectProtocol?
    @State var stargateBareTapObserver: NSObjectProtocol?
    @State var lastAudioURL: URL?

    @State var activeTranscriptionID: UUID?
    @State var stargatePhase: StargateHUDPhase?
    @State var stargateRequestInspection: StargateRequestInspection?
    /// A "Dear Dictator" note (edit mode) or brief (draft mode) split off the current dictation.
    @State var dictatorDirective: DictatorDirective?
    @State var isDictatorInputOpen = false
    @State var stargateTask: Task<Void, Never>?
    @State var pendingStargateSummon = false
    @State var currentDictationContextID: UUID?
    @State var currentDictationTarget: DictationTarget?
    @State var visionShutterCounter: Int = 0
    @State var isReasoningExpanded = false
    @State var lastVisionMutedForTarget = false
    @State var visionPermissionGranted = ActiveWindowSnapshotter.hasPermission()
    @State var preselectedChoiceWhileRunning: StargateActiveChoice = .upgraded

    init(parakeetService: ParakeetService = ParakeetService(), audioRecorder: AudioRecorder) {
        self._parakeetService = State(initialValue: parakeetService)
        self.audioRecorder = audioRecorder
        self.streamingPreview = audioRecorder.streamingPreview
    }

    private func showErrorAlert() {
        ErrorPresenter.shared.showError(errorMessage)
        showError = false
    }

    var body: some View {
        FloatingRecorderView(
            status: statusViewModel.currentStatus,
            audioLevel: audioRecorder.audioLevel,
            waveformSamples: audioRecorder.audioLevelHistory,
            meterState: audioRecorder.meterState,
            modelDisplayName: parakeetService.selectedModel.displayName,
            dictionaryHitCount: lastDictionaryHitCount,
            stableText: streamingPreview.stableText,
            draftText: streamingPreview.draftText,
            streaming: streamingPreview.isEnabledForSession,
            preparingPreview: streamingPreview.isPreparing,
            previewProblem: streamingPreview.problem,
            finalText: finalText,
            isEditing: isEditingTranscript,
            editableText: Binding(
                get: { editableTranscript },
                set: { newValue in
                    editableTranscript = newValue
                    refreshDictionarySuggestion()
                    updateRecordingWindowSize()
                }
            ),
            dictionarySuggestion: dictionarySuggestion,
            dictionarySavedBanner: dictionarySavedBanner,
            dismissStartedAt: dismissStartedAt,
            dismissTotalDuration: dismissDuration,
            dismissRemainingDuration: remainingDismissDuration,
            isHovered: isCardHovered,
            availableSize: transcriptAvailableSize,
            stargatePhase: stargatePhase,
            rawReferenceText: originalFinalText,
            stargateInspection: stargateRequestInspection,
            visionEnabled: stargateVisionEnabled,
            visionPermissionGranted: visionPermissionGranted,
            visionMutedForTarget: lastVisionMutedForTarget,
            memoryEnabled: stargateMemoryEnabled,
            autoModeEnabled: (StargateInvocationMode(rawValue: stargateModeRaw) ?? .ambientAuto) == .ambientAuto,
            suggestEnabled: stargateSuggestEnabled,
            memoryWindowMinutes: AppDefaults.stargateWindowMinutes(),
            memoryHistoryTurns: AppDefaults.stargateHistoryTurns(),
            memoryIncludesCrossApp: stargateCrossAppMemory,
            memoryIncludesFieldDraft: stargateIncludeFieldDraft,
            autoMinimumWords: stargateAmbientMinWords,
            dictatorDirective: dictatorDirective,
            visionShutterCounter: visionShutterCounter,
            isReasoningExpanded: isReasoningExpanded,
            selectedBrainModel: stargateSelectedModel,
            availableBrainModels: stargateStore.availableModels,
            onPrimaryAction: {
                if audioRecorder.isRecording { stopAndProcess() }
                else if !isProcessing { startRecording() }
            },
            onDismiss: dismissRecorder,
            onBeginEdit: { beginInlineEdit() },
            onBeginEditSpecific: { textToEdit in beginInlineEdit(customText: textToEdit) },
            onCommitEdit: commitInlineEdit,
            onCancelEdit: cancelInlineEdit,
            onAcceptDictionarySuggestion: acceptDictionarySuggestion,
            onRecopy: recopyCurrentTranscript,
            onHoverChanged: handleHoverChanged,
            onSummonStargate: { summonStargate(explicit: true) },
            onToggleStargateChoice: { handleStargateBareTap() },
            onSelectStargateChoice: { choice in applyStargateChoice(choice) },
            onCancelStargate: cancelStargateRun,
            onInspectStargatePrompt: { logID in openStargatePromptInspector(flightLogID: logID) },
            onDictatorInputVisibilityChanged: handleDictatorInputVisibility,
            onToggleVision: toggleVisionSwitch,
            onToggleMemory: toggleMemorySwitch,
            onToggleAutoMode: toggleAutoSwitch,
            onToggleSuggest: { stargateSuggestEnabled.toggle() },
            onSelectBrainModel: { modelID in selectStargateModelFromHUD(modelID) },
            onToggleReasoningExpanded: toggleReasoningExpanded
        )
        .sheet(isPresented: $permissionManager.showEducationalModal) {
            PermissionEducationModal(
                onProceed: {
                    permissionManager.showEducationalModal = false
                    permissionManager.proceedWithPermissionRequest()
                },
                onCancel: { permissionManager.showEducationalModal = false }
            )
        }
        .sheet(isPresented: $permissionManager.showRecoveryModal) {
            PermissionRecoveryModal(
                onOpenSettings: {
                    permissionManager.showRecoveryModal = false
                    permissionManager.openSystemSettings()
                },
                onCancel: { permissionManager.showRecoveryModal = false }
            )
        }
        .focusable(false)
        .onAppear { handleOnAppear() }
        .onDisappear { handleOnDisappear() }
        .onChange(of: audioRecorder.isRecording) { _, isRecording in
            if isRecording { recordingSessionDidStart() }
            syncBareTapReadiness()
            updateStatus()
            updateRecordingWindowSize()
        }
        .onChange(of: isProcessing) { _, _ in
            syncBareTapReadiness()
            updateStatus()
        }
        .onChange(of: finalText) { _, _ in
            syncBareTapReadiness()
        }
        .onChange(of: isEditingTranscript) { _, _ in
            syncBareTapReadiness()
        }
        .onChange(of: progressMessage) { _, _ in
            updateStatus()
        }
        .onChange(of: audioRecorder.hasPermission) { _, _ in
            updateStatus()
        }
        .onChange(of: showSuccess) { _, _ in
            updateStatus()
            updateRecordingWindowSize()
        }
        .onChange(of: streamingPreview.isEnabledForSession) { _, _ in updateRecordingWindowSize() }
        .onChange(of: streamingPreview.stableText) { _, _ in updateRecordingWindowSize() }
        .onChange(of: streamingPreview.draftText) { _, _ in updateRecordingWindowSize() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            visionPermissionGranted = ActiveWindowSnapshotter.hasPermission()
        }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didChangeScreenNotification)) { notification in
            if let window = notification.object as? NSWindow, window.title == AppBrand.recordingWindowTitle {
                updateRecordingWindowSize()
            }
        }
        .onChange(of: showError) { _, newValue in
            updateStatus()
            if newValue { showErrorAlert() }
        }
        .onChange(of: permissionManager.allPermissionsGranted) { _, _ in
            audioRecorder.hasPermission = (permissionManager.microphonePermissionState == .granted)
            updateStatus()
        }
    }
}
