import AppKit
import Foundation
import SwiftUI

@MainActor
internal extension ContentView {
    func syncBareTapReadiness() {
        let ready = AppDefaults.stargateEnabled()
            && !audioRecorder.isRecording
            && !isEditingTranscript
            && (isProcessing || finalText != nil)
        BareTapCoordinator.shared.isHUDReadyForBareTap = ready
        if !ready {
            BareTapCoordinator.shared.cancelPending()
        }
    }

    func resetStargateSessionState() {
        stargateTask?.cancel()
        stargateTask = nil
        stargatePhase = nil
        stargateRequestInspection = nil
        dictatorDirective = nil
        isDictatorInputOpen = false
        isReasoningExpanded = false
        pendingStargateSummon = false
        preselectedChoiceWhileRunning = .upgraded
        currentDictationContextID = nil
        currentDictationTarget = nil
        lastVisionMutedForTarget = false
        syncBareTapReadiness()
    }

    /// Keeps the HUD alive while the read-only Dictator Input inspector is open, then resumes
    /// the normal auto-dismiss hold once it closes.
    func handleDictatorInputVisibility(_ isOpen: Bool) {
        let wasOpen = isDictatorInputOpen
        isDictatorInputOpen = isOpen
        guard isOpen else {
            guard wasOpen,
                  stargateRequestInspection != nil,
                  finalText != nil,
                  !isCardHovered,
                  !isReasoningExpanded,
                  !audioRecorder.isRecording,
                  !isProcessing,
                  !isEditingTranscript else { return }
            let isCoAuthorReady: Bool = {
                if case .ready = stargatePhase { return true }
                return false
            }()
            let hold: TimeInterval = isCoAuthorReady
                ? CoAuthorHold.totalSeconds
                : max(3.0, TranscriptPresentation.duration(for: finalText ?? ""))
            dismissDuration = hold
            remainingDismissDuration = hold
            if let window = NSApp.windows.first(where: { $0.title == AppBrand.recordingWindowTitle }) {
                window.alphaValue = 1.0
            }
            scheduleAutoDismiss(
                after: hold,
                requestID: activeTranscriptionID,
                gradualDecaySeconds: isCoAuthorReady ? CoAuthorHold.decaySeconds : 0
            )
            return
        }
        completionTask?.cancel()
        completionTask = nil
        dismissStartedAt = nil
        if let window = NSApp.windows.first(where: { $0.title == AppBrand.recordingWindowTitle }) {
            window.alphaValue = 1.0
        }
    }

    /// If Stargate silently retried text-only after rejecting image input, make the inspector
    /// reflect what the accepted request actually contained.
    func syncInspectionVisionUsage(usedVisionSnapshot: Bool) {
        guard var inspection = stargateRequestInspection,
              inspection.screenshotIncluded != usedVisionSnapshot else { return }
        inspection.screenshotIncluded = usedVisionSnapshot
        inspection.screenshotFallbackNote = usedVisionSnapshot
            ? nil
            : "The endpoint rejected image input, so this run was retried as text only. The screenshot above was captured but not used in the accepted request."
        stargateRequestInspection = inspection
    }

    /// Invoked right after a dictation finishes and `Raw` is ALREADY on the clipboard.
    func handlePostTranscriptionStargate(rawText: String, target: DictationTarget?) {
        currentDictationTarget = target
        lastVisionMutedForTarget = target?.isVisionAndFieldMuted ?? false

        let contextID = StargateStore.shared.recordCompletedDictation(
            rawText: rawText,
            target: target
        )
        currentDictationContextID = contextID

        guard AppDefaults.stargateEnabled(), !AppEnvironment.isRunningTests else {
            stargatePhase = nil
            syncBareTapReadiness()
            return
        }

        let mode = AppDefaults.stargateMode()
        // Anything addressed to "Dear Dictator" is an explicit request, regardless of AUTO or length.
        if dictatorDirective != nil {
            pendingStargateSummon = false
            summonStargate(explicit: true)
            return
        }
        if pendingStargateSummon {
            pendingStargateSummon = false
            summonStargate(explicit: true)
            return
        }

        if mode == .ambientAuto {
            let minWords = max(2, UserDefaults.standard.object(forKey: AppDefaults.Keys.stargateAmbientMinWords) as? Int ?? 5)
            let words = rawText.split(whereSeparator: { $0.isWhitespace }).count
            if words >= minWords {
                summonStargate(explicit: false)
                return
            }
        }

        stargatePhase = .idleCanSummon(mode: mode)
        syncBareTapReadiness()
        updateRecordingWindowSize()
    }

    /// Quick double-tap on Command (`⌘⌘`) while the HUD is open:
    /// - If not started yet → summons Stargate refinement.
    /// - If ready → toggles glowing armed clipboard choice back and forth (`✦ Processed ↔ Raw`)
    ///   and refreshes the hold timer so you have plenty of tries to switch!
    func handleStargateBareTap() {
        guard AppDefaults.stargateEnabled(), !audioRecorder.isRecording, !isEditingTranscript else {
            return
        }

        if isProcessing {
            pendingStargateSummon.toggle()
            return
        }

        guard finalText != nil else { return }

        // In draft mode the left card is the spoken brief, which is never pasted, so there is
        // nothing to swap to. Only a failed or idle draft can be re-run.
        if dictatorDirective?.mode == .draft {
            switch stargatePhase {
            case .running, .ready:
                return
            default:
                summonStargate(explicit: true)
                return
            }
        }

        switch stargatePhase {
        case .none, .idleCanSummon, .noChange, .failed:
            summonStargate(explicit: true)
        case .running:
            // Even while Processed is still streaming, double-tapping `⌘⌘` toggles whether Raw stays locked
            // or Processed auto-arms on completion, with a clear audio tick!
            preselectedChoiceWhileRunning = (preselectedChoiceWhileRunning == .upgraded) ? .raw : .upgraded
            soundManager.playCompletionSound()
        case .ready(_, _, _, _, _, _, _, let note, let upgradedText, _, let activeChoice, _):
            let spice = StargateEditSpiciness.classify(
                rawText: originalFinalText,
                upgradedText: upgradedText,
                note: note,
                isNoChange: false
            )
            // If the run made zero edits, double-tapping `⌘⌘` summons an explicit deeper pass instead of swapping identical text!
            if spice == .noEdits {
                summonStargate(explicit: true)
                return
            }
            let next: StargateActiveChoice = (activeChoice == .upgraded) ? .raw : .upgraded
            applyStargateChoice(next)
        }
    }

    func toggleVisionSwitch() {
        let currentlyGranted = ActiveWindowSnapshotter.hasPermission()
        visionPermissionGranted = currentlyGranted
        let currentlyEnabled = AppDefaults.stargateVisionEnabled()

        // If VISION is switched ON in prefs, but macOS Screen Recording isn't granted yet,
        // clicking the amber `ALLOW 📷` button requests permission & opens Screen Recording Settings!
        if currentlyEnabled && !currentlyGranted {
            _ = ActiveWindowSnapshotter.requestPermission()
            visionPermissionGranted = ActiveWindowSnapshotter.hasPermission()
            if !visionPermissionGranted,
               let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture") {
                NSWorkspace.shared.open(url)
            }
            return
        }

        let next = !currentlyEnabled
        UserDefaults.standard.set(next, forKey: AppDefaults.Keys.stargateVisionEnabled)
        if next && !currentlyGranted {
            _ = ActiveWindowSnapshotter.requestPermission()
            visionPermissionGranted = ActiveWindowSnapshotter.hasPermission()
            if !visionPermissionGranted,
               let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture") {
                NSWorkspace.shared.open(url)
            }
        }
    }

    func toggleMemorySwitch() {
        let next = !AppDefaults.stargateMemoryEnabled()
        UserDefaults.standard.set(next, forKey: AppDefaults.Keys.stargateMemoryEnabled)
    }

    func toggleAutoSwitch() {
        let current = AppDefaults.stargateMode()
        let next: StargateInvocationMode = (current == .ambientAuto) ? .tapToSummon : .ambientAuto
        UserDefaults.standard.set(next.rawValue, forKey: AppDefaults.Keys.stargateMode)
        if case .idleCanSummon = stargatePhase {
            if next == .ambientAuto {
                summonStargate(explicit: false)
            } else {
                stargatePhase = .idleCanSummon(mode: next)
            }
        }
    }

    func selectStargateModelFromHUD(_ modelID: String) {
        UserDefaults.standard.set(modelID, forKey: AppDefaults.Keys.stargateSelectedModel)
        // If a result or idle state is currently up, re-run immediately with the newly selected brain!
        if finalText != nil, !audioRecorder.isRecording, !isProcessing {
            summonStargate(explicit: true)
        }
    }

    func summonStargate(explicit: Bool) {
        guard !originalFinalText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return
        }
        stargateTask?.cancel()
        isReasoningExpanded = false
        preselectedChoiceWhileRunning = .upgraded

        // Keep the window comfortably up while Dictator processes; `⌘V` or `Esc` clears immediately.
        completionTask?.cancel()
        completionTask = nil
        dismissStartedAt = nil
        if let window = NSApp.windows.first(where: { $0.title == AppBrand.recordingWindowTitle }) {
            window.alphaValue = 1.0
        }

        let store = StargateStore.shared
        let requestedModel = store.nextModelToRequest()
        let baseURL = UserDefaults.standard.string(forKey: AppDefaults.Keys.stargateBaseURL)
            ?? AppDefaults.defaultStargateBaseURL
        let windowMinutes = AppDefaults.stargateWindowMinutes()
        let historyTurns = AppDefaults.stargateHistoryTurns()
        let customGuidance = UserDefaults.standard.string(forKey: AppDefaults.Keys.stargateCustomGuidance) ?? ""
        let memoryEnabled = AppDefaults.stargateMemoryEnabled()
        let allowCrossAppMemory = AppDefaults.stargateCrossAppMemory()
        let includeFieldDraft = UserDefaults.standard.object(forKey: AppDefaults.Keys.stargateIncludeFieldDraft) as? Bool ?? true
        let hasScreenPerm = ActiveWindowSnapshotter.hasPermission()
        visionPermissionGranted = hasScreenPerm
        let visionEnabled = AppDefaults.stargateVisionEnabled() && hasScreenPerm

        let currentContextID = currentDictationContextID
        let targetSnapshot = currentDictationTarget
        let priorHistory = store.contextHistory.filter { $0.id != currentContextID }
        let dictionaryTerms = CustomDictionaryStore.shared.entries
            .filter(\.isEnabled)
            .map(\.replacement)

        let runSessionID = activeTranscriptionID
        let rawSnapshot = originalFinalText
        let directiveSnapshot = dictatorDirective
        let isDraft = directiveSnapshot?.mode == .draft
        let suggestionsEnabled = AppDefaults.stargateSuggestEnabled()

        stargatePhase = .running(
            explicit: explicit,
            phase: .connecting,
            model: requestedModel,
            note: "",
            partialText: "",
            reasoningTrace: "",
            tokensPerSecond: 0,
            visionSnapshotKB: nil
        )
        updateRecordingWindowSize()

        let service = StargateService()
        stargateTask = Task {
            // Capture active window snapshot in RAM if VISION switch is lit (and target isn't muted).
            var windowImage: ActiveWindowSnapshot? = nil
            if visionEnabled {
                windowImage = await ActiveWindowSnapshotter.captureFocusedWindow(for: targetSnapshot)
                if let img = windowImage {
                    await MainActor.run {
                        guard activeTranscriptionID == runSessionID else { return }
                        visionShutterCounter &+= 1
                        stargatePhase = .running(
                            explicit: explicit,
                            phase: .connecting,
                            model: requestedModel,
                            note: "",
                            partialText: "",
                            reasoningTrace: "",
                            tokensPerSecond: 0,
                            visionSnapshotKB: img.sizeKB
                        )
                    }
                }
            }

            let effectiveTarget: DictationTarget? = {
                guard let t = targetSnapshot else { return nil }
                if includeFieldDraft { return t }
                return DictationTarget(
                    appName: t.appName,
                    bundleIdentifier: t.bundleIdentifier,
                    processID: t.processID,
                    windowID: t.windowID,
                    windowTitle: t.windowTitle,
                    fieldRole: t.fieldRole,
                    fieldLabel: t.fieldLabel,
                    existingTextSnippet: nil,
                    capturedAt: t.capturedAt
                )
            }()

            let promptPayload = StargateContextOrganizer.buildPrompt(
                newDictation: rawSnapshot,
                activeTarget: effectiveTarget,
                recentHistory: priorHistory,
                dictionaryTerms: dictionaryTerms,
                invocationMode: AppDefaults.stargateMode(),
                wasExplicitlySummoned: explicit,
                memoryEnabled: memoryEnabled,
                allowCrossAppMemory: allowCrossAppMemory,
                hasVisionSnapshot: windowImage != nil,
                customGuidance: customGuidance,
                windowMinutes: windowMinutes,
                maxHistoryItems: historyTurns,
                maxTotalHistoryWords: AppDefaults.stargateHistoryWordBudget(forTurns: historyTurns),
                suggestionsEnabled: suggestionsEnabled,
                directive: directiveSnapshot
            )
            let snapKB = windowImage?.sizeKB
            stargateRequestInspection = StargateRequestInspection(
                requestedModel: requestedModel,
                modeLabel: {
                    switch directiveSnapshot?.mode {
                    case .draft: return "Dear Dictator · Draft"
                    case .edit: return "Dear Dictator · Note"
                    case nil: return explicit ? "Manual R⌘" : "Auto"
                    }
                }(),
                targetBreadcrumb: promptPayload.targetBreadcrumb,
                systemPrompt: promptPayload.systemPrompt,
                userPrompt: promptPayload.userPrompt,
                windowSnapshot: windowImage,
                visionSwitchOn: visionEnabled
            )

            do {
                let result = try await service.streamCoAuthor(
                    baseURL: baseURL,
                    model: requestedModel,
                    payload: promptPayload,
                    windowSnapshot: windowImage
                ) { update in
                    await MainActor.run {
                        guard activeTranscriptionID == runSessionID, !Task.isCancelled else { return }
                        stargatePhase = .running(
                            explicit: explicit,
                            phase: update.phase,
                            model: update.respondedModel,
                            note: update.note,
                            partialText: update.partialUpgradedText,
                            reasoningTrace: update.reasoningTrace,
                            tokensPerSecond: update.tokensPerSecond,
                            visionSnapshotKB: snapKB
                        )
                        updateRecordingWindowSize()
                    }
                }

                try Task.checkCancellation()
                guard activeTranscriptionID == runSessionID, !transcriptWasPasted else { return }
                store.markOnlineIfIdle(respondedModel: result.respondedModel)
                syncInspectionVisionUsage(usedVisionSnapshot: result.usedVisionSnapshot)

                let isEffectivelyNoChange = !isDraft && (result.isNoChange || StargateEditSpiciness.classify(
                    rawText: rawSnapshot,
                    upgradedText: result.upgradedText,
                    note: result.note,
                    isNoChange: false
                ) == .noEdits)

                if isDraft && result.upgradedText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    stargatePhase = .failed(message: "Dictator returned an empty draft. Double-tap ⌘⌘ to try again.")
                    updateRecordingWindowSize()
                    if !isCardHovered && !isDictatorInputOpen {
                        let hold: TimeInterval = 3.5
                        dismissDuration = hold
                        remainingDismissDuration = hold
                        scheduleAutoDismiss(after: hold, requestID: runSessionID)
                    }
                    return
                }

                if isEffectivelyNoChange {
                    let logID = store.recordFlightLog(
                        StargateFlightLogEntry(
                            id: UUID(),
                            dictationContextID: currentContextID,
                            timestamp: Date(),
                            wasSummoned: explicit,
                            requestedModel: result.requestedModel,
                            respondedModel: result.respondedModel,
                            nodeHeader: result.nodeHeader,
                            latencySeconds: result.latencySeconds,
                            tokensPerSecond: result.tokensPerSecond,
                            promptTokens: result.promptTokens,
                            cachedPromptTokens: result.cachedPromptTokens,
                            hadVisionSnapshot: result.usedVisionSnapshot,
                            visionSnapshotKB: result.usedVisionSnapshot ? (snapKB ?? 0) : 0,
                            targetBreadcrumb: promptPayload.targetBreadcrumb,
                            rawDictation: rawSnapshot,
                            note: result.note,
                            upgradedText: rawSnapshot,
                            reasoningTrace: result.reasoningTrace,
                            systemPrompt: promptPayload.systemPrompt,
                            userPrompt: promptPayload.userPrompt,
                            outcome: .noChange
                        )
                    )
                    stargateRequestInspection?.logID = logID
                    // Render NO_CHANGE in the exact same 1040pt 50/50 side-by-side frame with the
                    // calm emerald `NO EDITS` thermometer badge so the UI never jumps shape!
                    stargatePhase = .ready(
                        model: result.respondedModel,
                        nodeHeader: result.nodeHeader,
                        latencySeconds: result.latencySeconds,
                        tokensPerSecond: result.tokensPerSecond,
                        promptTokens: result.promptTokens,
                        cachedPromptTokens: result.cachedPromptTokens,
                        visionSnapshotKB: result.usedVisionSnapshot ? snapKB : nil,
                        note: "No edits needed: exact spoken words",
                        upgradedText: rawSnapshot,
                        reasoningTrace: result.reasoningTrace,
                        activeChoice: .upgraded,
                        flightLogID: logID
                    )
                    updateRecordingWindowSize()
                    scheduleCoAuthorHold(requestID: runSessionID)
                    return
                }

                // AUTO-ARM PROCESSED ON COMPLETION (unless user double-tapped `⌘⌘` during streaming to keep Raw!).
                // A draft always arms the draft: the spoken brief is never pasteable.
                let initialChoice: StargateActiveChoice = isDraft ? .upgraded : preselectedChoiceWhileRunning
                let chosenText = (initialChoice == .upgraded) ? result.upgradedText : rawSnapshot
                finalText = chosenText
                editableTranscript = chosenText
                if TranscriptClipboard.copy(chosenText) {
                    transcriptPasteboardChangeCount = NSPasteboard.general.changeCount
                }
                store.updateAcceptedTextForContext(
                    id: currentContextID,
                    acceptedText: initialChoice == .upgraded ? result.upgradedText : nil
                )
                if let recordID = lastSavedRecordID {
                    Task {
                        try? await DataManager.shared.updateTranscriptionText(id: recordID, text: chosenText)
                    }
                }

                let logID = store.recordFlightLog(
                    StargateFlightLogEntry(
                        id: UUID(),
                        dictationContextID: currentContextID,
                        timestamp: Date(),
                        wasSummoned: explicit,
                        requestedModel: result.requestedModel,
                        respondedModel: result.respondedModel,
                        nodeHeader: result.nodeHeader,
                        latencySeconds: result.latencySeconds,
                        tokensPerSecond: result.tokensPerSecond,
                        promptTokens: result.promptTokens,
                        cachedPromptTokens: result.cachedPromptTokens,
                        hadVisionSnapshot: result.usedVisionSnapshot,
                        visionSnapshotKB: result.usedVisionSnapshot ? (snapKB ?? 0) : 0,
                        targetBreadcrumb: promptPayload.targetBreadcrumb,
                        rawDictation: rawSnapshot,
                        note: result.note,
                        upgradedText: result.upgradedText,
                        reasoningTrace: result.reasoningTrace,
                        systemPrompt: promptPayload.systemPrompt,
                        userPrompt: promptPayload.userPrompt,
                        outcome: initialChoice == .upgraded ? .accepted : .keptRaw
                    )
                )
                stargateRequestInspection?.logID = logID

                stargatePhase = .ready(
                    model: result.respondedModel,
                    nodeHeader: result.nodeHeader,
                    latencySeconds: result.latencySeconds,
                    tokensPerSecond: result.tokensPerSecond,
                    promptTokens: result.promptTokens,
                    cachedPromptTokens: result.cachedPromptTokens,
                    visionSnapshotKB: result.usedVisionSnapshot ? snapKB : nil,
                    note: result.note,
                    upgradedText: result.upgradedText,
                    reasoningTrace: result.reasoningTrace,
                    activeChoice: initialChoice,
                    flightLogID: logID
                )

                updateRecordingWindowSize()
                // Stay comfortably readable for 30s, then gradually fade out over 15s (45s total),
                // while `⌘V` (paste) or `Esc` clears immediately!
                scheduleCoAuthorHold(requestID: runSessionID)
            } catch is CancellationError {
                return
            } catch {
                guard activeTranscriptionID == runSessionID else { return }
                store.markOffline(error.localizedDescription)

                // If this was an automatic background pass and no LLM server is listening locally,
                // stay quiet and leave Raw cleanly armed instead of flashing a failure banner.
                if !explicit && StargateService.isTransientConnectionOffline(error) {
                    stargatePhase = .idleCanSummon(mode: AppDefaults.stargateMode())
                    updateRecordingWindowSize()
                    if !isCardHovered && !isDictatorInputOpen {
                        let hold = max(3.0, TranscriptPresentation.duration(for: rawSnapshot))
                        dismissDuration = hold
                        remainingDismissDuration = hold
                        scheduleAutoDismiss(after: hold, requestID: runSessionID)
                    }
                    return
                }

                let failureLogID = store.recordFlightLog(
                    StargateFlightLogEntry(
                        id: UUID(),
                        dictationContextID: currentContextID,
                        timestamp: Date(),
                        wasSummoned: explicit,
                        requestedModel: requestedModel,
                        respondedModel: requestedModel,
                        nodeHeader: nil,
                        latencySeconds: 0,
                        targetBreadcrumb: promptPayload.targetBreadcrumb,
                        rawDictation: rawSnapshot,
                        note: "Connection failed",
                        upgradedText: "",
                        reasoningTrace: "",
                        systemPrompt: promptPayload.systemPrompt,
                        userPrompt: promptPayload.userPrompt,
                        outcome: .failed,
                        errorMessage: error.localizedDescription
                    )
                )
                stargateRequestInspection?.logID = failureLogID
                stargatePhase = .failed(message: "Stargate unavailable (\(error.localizedDescription))")
                updateRecordingWindowSize()
                if !isCardHovered && !isDictatorInputOpen {
                    let hold: TimeInterval = 3.5
                    dismissDuration = hold
                    remainingDismissDuration = hold
                    scheduleAutoDismiss(after: hold, requestID: runSessionID)
                }
            }
        }
    }

    func cancelStargateRun() {
        stargateTask?.cancel()
        stargateTask = nil
        stargatePhase = .idleCanSummon(mode: AppDefaults.stargateMode())
        finalText = originalFinalText
        editableTranscript = originalFinalText
        // A cancelled draft leaves the clipboard alone: the brief was never meant to be pasted.
        if dictatorDirective?.mode != .draft, TranscriptClipboard.copy(originalFinalText) {
            transcriptPasteboardChangeCount = NSPasteboard.general.changeCount
        }
        updateRecordingWindowSize()
        if !isCardHovered {
            let hold = max(3.0, TranscriptPresentation.duration(for: originalFinalText))
            dismissDuration = hold
            remainingDismissDuration = hold
            scheduleAutoDismiss(after: hold, requestID: activeTranscriptionID)
        }
    }

    func applyStargateChoice(_ choice: StargateActiveChoice, playFeedbackSound: Bool = true) {
        // The spoken brief behind a draft is never pasteable.
        if dictatorDirective?.mode == .draft, choice == .raw { return }
        guard case .ready(
            let model,
            let node,
            let latency,
            let tps,
            let promptTok,
            let cachedTok,
            let visionKB,
            let note,
            let upgradedText,
            let reasoningTrace,
            _,
            let logID
        ) = stargatePhase else {
            return
        }

        stargatePhase = .ready(
            model: model,
            nodeHeader: node,
            latencySeconds: latency,
            tokensPerSecond: tps,
            promptTokens: promptTok,
            cachedPromptTokens: cachedTok,
            visionSnapshotKB: visionKB,
            note: note,
            upgradedText: upgradedText,
            reasoningTrace: reasoningTrace,
            activeChoice: choice,
            flightLogID: logID
        )

        let chosenText = (choice == .upgraded) ? upgradedText : originalFinalText
        finalText = chosenText
        editableTranscript = chosenText

        if TranscriptClipboard.copy(chosenText) {
            transcriptPasteboardChangeCount = NSPasteboard.general.changeCount
        }
        if let logID {
            StargateStore.shared.setOutcome(for: logID, outcome: choice == .upgraded ? .accepted : .keptRaw)
        }
        if let recordID = lastSavedRecordID {
            Task {
                try? await DataManager.shared.updateTranscriptionText(id: recordID, text: chosenText)
            }
        }
        if playFeedbackSound {
            soundManager.playCompletionSound()
        }

        updateRecordingWindowSize()
        // Restore full 100% window opacity and reset the calm 45s (30s solid + 15s gradual decay) window on every `⌘⌘` swap!
        scheduleCoAuthorHold(requestID: activeTranscriptionID)
    }

    func toggleReasoningExpanded() {
        isReasoningExpanded.toggle()
        if isReasoningExpanded {
            completionTask?.cancel()
            completionTask = nil
            dismissStartedAt = nil
        }
        updateRecordingWindowSize()
    }

    func openStargatePromptInspector(flightLogID: UUID?) {
        if let flightLogID {
            StargateStore.shared.selectedFlightLogID = flightLogID
        }
        DashboardWindowManager.shared.showDashboardWindow(selectedNav: .stargate)
    }

    /// Single home for the calm co-author hold (30 s solid + 15 s gradual decay). The countdown is
    /// armed but not started while the user is hovering, reading the thought trace, or inspecting
    /// Dictator Input; those interactions restart it when they end.
    func scheduleCoAuthorHold(requestID: UUID?) {
        let hold = CoAuthorHold.totalSeconds
        dismissDuration = hold
        remainingDismissDuration = hold
        guard !isCardHovered, !isReasoningExpanded, !isDictatorInputOpen else { return }
        scheduleAutoDismiss(after: hold, requestID: requestID, gradualDecaySeconds: CoAuthorHold.decaySeconds)
    }
}

/// Timing for how long a finished co-author result stays on screen.
internal enum CoAuthorHold {
    static let totalSeconds: TimeInterval = 45.0
    static let decaySeconds: TimeInterval = 15.0
}
