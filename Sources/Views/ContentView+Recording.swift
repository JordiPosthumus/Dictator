import SwiftUI
import AppKit
import AVFoundation

@MainActor
internal extension ContentView {
    func startRecording() {
        guard !isProcessing else { return }
        guard audioRecorder.hasPermission else {
            permissionManager.requestPermissionWithEducation()
            return
        }
        lastAudioURL = nil
        showSuccess = false
        finalText = nil
        originalFinalText = ""
        editableTranscript = ""
        isEditingTranscript = false
        lastSavedRecordID = nil
        lastDictionaryHitCount = 0
        dictionarySuggestion = nil
        dictionarySavedBanner = nil
        dismissStartedAt = nil
        dismissDuration = 0
        remainingDismissDuration = 0
        if !audioRecorder.startRecording() {
            errorMessage = LocalizedStrings.Errors.failedToStartRecording
            showError = true
        }
    }

    func stopAndProcess() {
        guard let audioURL = audioRecorder.stopRecording() else {
            errorMessage = LocalizedStrings.Errors.failedToGetRecordingURL
            showError = true
            return
        }
        NotificationCenter.default.post(name: .recordingStopped, object: nil)
        let duration = audioRecorder.lastRecordingDuration
        // Accidental taps on Right ⌘ (< 0.28 s) or quick modifier chords should dismiss
        // quietly rather than popping up a blocking modal "no audio data" alert.
        if let duration, duration < 0.28 {
            try? FileManager.default.removeItem(at: audioURL)
            streamingPreview.resetDisplay()
            dismissRecorder()
            return
        }
        processAudio(audioURL, duration: duration)
    }

    func transcribeExternalAudioFile(_ audioURL: URL) {
        guard !audioRecorder.isRecording else { return }
        processAudio(audioURL, duration: nil)
    }

    private func processAudio(_ audioURL: URL, duration: TimeInterval?) {
        processingTask?.cancel()
        let requestID = UUID()
        activeTranscriptionID = requestID
        isProcessing = true
        showSuccess = false
        completionTask?.cancel()
        finalText = nil
        originalFinalText = ""
        editableTranscript = ""
        isEditingTranscript = false
        lastSavedRecordID = nil
        lastDictionaryHitCount = 0
        dictionarySuggestion = nil
        dictionarySavedBanner = nil
        dismissStartedAt = nil
        dismissDuration = 0
        remainingDismissDuration = 0
        transcriptPasteboardChangeCount = nil
        transcriptWasPasted = false
        transcriptionStartTime = Date()
        progressMessage = "Transcribing..."
        lastAudioURL = audioURL

        processingTask = Task {
            do {
                try Task.checkCancellation()
                // Skip AVURLAsset + AVAudioFile double-open for freshly recorded
                // 16 kHz Float32 WAV files; validate external or legacy files fully.
                if !Float32WAVWriter.isDirectParakeetWAV(url: audioURL) {
                    let validation = await AudioValidator.validateAudioFile(at: audioURL)
                    if case .invalid(let error) = validation { throw error }
                }
                try Task.checkCancellation()
                let rawText = try await parakeetService.transcribe(audioFileURL: audioURL)
                try Task.checkCancellation()
                guard activeTranscriptionID == requestID else { return }

                // If the user held the key in silence without speaking, dismiss quietly
                // without wiping their existing clipboard or saving a blank history entry.
                if rawText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    isProcessing = false
                    transcriptionStartTime = nil
                    streamingPreview.resetDisplay()
                    hideRecordingWindow()
                    return
                }

                let numberFormatted = AppDefaults.spokenNumbersEnabled()
                    ? SpokenNumberNormalizer.normalize(rawText)
                    : rawText
                let dictResult = CustomDictionaryStore.shared.apply(to: numberFormatted)
                // "Dear Dictator" notes and briefs are split off here, before anything touches the
                // clipboard, so they can never be pasted or saved as part of the message.
                let addressSplit = AppDefaults.stargateEnabled()
                    ? DictatorAddressParser.split(dictResult.text)
                    : DictatorAddressSplit(message: dictResult.text, directive: nil)
                let text = addressSplit.message
                let directive = addressSplit.directive
                lastDictionaryHitCount = dictResult.appliedCount
                let capturedTarget = await audioRecorder.resolveLastTarget()

                if directive?.mode == .draft {
                    // A spoken brief is not a message: leave the clipboard alone until the draft is ready.
                    transcriptPasteboardChangeCount = nil
                } else {
                    guard TranscriptClipboard.copy(text) else {
                        throw NSError(domain: "SpeedyWhisper.Clipboard", code: 1, userInfo: [NSLocalizedDescriptionKey: "Could not copy the transcript. Please retry."])
                    }
                    transcriptPasteboardChangeCount = NSPasteboard.general.changeCount
                }
                if DataManager.shared.isHistoryEnabled {
                    let wordCount = text.split(whereSeparator: { $0.isWhitespace }).count
                    let record = TranscriptionRecord(
                        text: text,
                        provider: .parakeet,
                        duration: duration,
                        modelUsed: parakeetService.selectedModel.rawValue,
                        wordCount: wordCount,
                        characterCount: text.count,
                        sourceAppBundleId: capturedTarget?.bundleIdentifier,
                        sourceAppName: capturedTarget?.appName
                    )
                    lastSavedRecordID = record.id
                    await DataManager.shared.saveTranscriptionQuietly(record)
                }
                guard activeTranscriptionID == requestID else { return }
                transcriptionStartTime = nil
                dictatorDirective = directive
                finishTranscription(text: text, requestID: requestID, target: capturedTarget)
            } catch is CancellationError {
                guard activeTranscriptionID == requestID else { return }
                isProcessing = false
                transcriptionStartTime = nil
            } catch {
                guard activeTranscriptionID == requestID else { return }
                isProcessing = false
                transcriptionStartTime = nil
                streamingPreview.resetDisplay()
                hideRecordingWindow()
                errorMessage = error.localizedDescription
                showError = true
            }
        }
    }

    func finishTranscription(text: String, requestID: UUID, target: DictationTarget? = nil) {
        isProcessing = false
        soundManager.playCompletionSound()
        // A paste can arrive after copying but before history finishes saving.
        guard !transcriptWasPasted else {
            resetStargateSessionState()
            finalText = nil
            showSuccess = false
            hideRecordingWindow()
            return
        }
        finalText = text
        originalFinalText = text
        editableTranscript = text
        isEditingTranscript = false
        dictionarySuggestion = nil
        dictionarySavedBanner = nil
        // Reset hover latch so a stationary cursor that happened to rest near screen center
        // never traps the Copied confirmation open; moving the mouse > 6 pt pauses it.
        isCardHovered = false
        copiedMouseAnchor = NSEvent.mouseLocation
        showSuccess = true
        syncBareTapReadiness()
        updateRecordingWindowSize()
        // A brief confirmation never takes keyboard focus or sends a paste event.
        NSApp.windows.first { $0.title == AppBrand.recordingWindowTitle }?.orderFrontRegardless()
        let fullDuration = TranscriptPresentation.duration(for: text)
        dismissDuration = fullDuration
        remainingDismissDuration = fullDuration
        scheduleAutoDismiss(after: fullDuration, requestID: requestID)
        handlePostTranscriptionStargate(rawText: text, target: target)
    }

    func scheduleAutoDismiss(after duration: TimeInterval, requestID: UUID?, gradualDecaySeconds: TimeInterval = 0) {
        completionTask?.cancel()
        completionTask = nil
        // A hover exit or option swap can request a fresh timer while the read-only Dictator Input
        // popover is open. Keep the HUD alive; closing the popover reschedules the normal hold.
        guard !isDictatorInputOpen else {
            dismissStartedAt = nil
            if let window = NSApp.windows.first(where: { $0.title == AppBrand.recordingWindowTitle }) {
                window.alphaValue = 1.0
            }
            return
        }
        dismissStartedAt = Date()
        if let window = NSApp.windows.first(where: { $0.title == AppBrand.recordingWindowTitle }) {
            window.alphaValue = 1.0
        }
        completionTask = Task { @MainActor in
            let decay = min(max(0, gradualDecaySeconds), max(0, duration * 0.6))
            let solidHold = max(0, duration - decay)
            do {
                if solidHold > 0 {
                    try await Task.sleep(for: .seconds(solidHold))
                }
                if decay > 0 {
                    let steps = max(10, Int(decay * 15))
                    let stepInterval = decay / Double(steps)
                    for step in 1...steps {
                        try await Task.sleep(for: .seconds(stepInterval))
                        guard activeTranscriptionID == requestID, !audioRecorder.isRecording, !isProcessing, !isEditingTranscript, !isDictatorInputOpen else { return }
                        if let window = NSApp.windows.first(where: { $0.title == AppBrand.recordingWindowTitle }) {
                            let progress = Double(step) / Double(steps)
                            window.alphaValue = CGFloat(max(0.04, 1.0 - progress * 0.96))
                        }
                    }
                }
            } catch {
                return
            }
            guard activeTranscriptionID == requestID, !audioRecorder.isRecording, !isProcessing, !isEditingTranscript, !isDictatorInputOpen else { return }
            resetStargateSessionState()
            hideRecordingWindow()
            showSuccess = false
            finalText = nil
            transcriptPasteboardChangeCount = nil
            dismissStartedAt = nil
        }
    }

    func handleHoverChanged(_ hovering: Bool) {
        guard finalText != nil, !isEditingTranscript, !audioRecorder.isRecording, !isProcessing else {
            if !hovering { isCardHovered = false }
            return
        }
        if hovering {
            // Ignore passive hover if the mouse has not moved since Copied appeared.
            if let anchor = copiedMouseAnchor {
                let nowLoc = NSEvent.mouseLocation
                if hypot(nowLoc.x - anchor.x, nowLoc.y - anchor.y) < 6 {
                    return
                }
            }
            guard !isCardHovered else { return }
            isCardHovered = true
            copiedMouseAnchor = nil
            if let window = NSApp.windows.first(where: { $0.title == AppBrand.recordingWindowTitle }) {
                window.alphaValue = 1.0
            }
            if let started = dismissStartedAt {
                let elapsed = Date().timeIntervalSince(started)
                remainingDismissDuration = max(1.4, remainingDismissDuration - elapsed)
            }
            completionTask?.cancel()
            completionTask = nil
            dismissStartedAt = nil
        } else {
            guard isCardHovered else { return }
            isCardHovered = false
            let isCoAuthorReady: Bool = {
                if case .ready = stargatePhase { return true }
                return false
            }()
            let resumeTime = isCoAuthorReady ? max(24.0, remainingDismissDuration) : max(2.0, remainingDismissDuration)
            remainingDismissDuration = resumeTime
            dismissDuration = max(dismissDuration, resumeTime)
            scheduleAutoDismiss(after: resumeTime, requestID: activeTranscriptionID, gradualDecaySeconds: isCoAuthorReady ? 12.0 : 0)
        }
    }

    func beginInlineEdit(customText: String? = nil) {
        let targetText = customText ?? finalText
        guard let current = targetText, !audioRecorder.isRecording, !isProcessing else { return }
        completionTask?.cancel()
        completionTask = nil
        dismissStartedAt = nil
        editableTranscript = current
        editingBaselineText = current
        isEditingTranscript = true
        dictionarySavedBanner = nil
        refreshDictionarySuggestion()
        updateRecordingWindowSize()
        if let window = NSApp.windows.first(where: { $0.title == AppBrand.recordingWindowTitle }) {
            NSApp.activate(ignoringOtherApps: true)
            window.makeKeyAndOrderFront(nil)
        }
    }

    func refreshDictionarySuggestion() {
        guard isEditingTranscript else {
            dictionarySuggestion = nil
            return
        }
        let baseline = editingBaselineText.isEmpty ? originalFinalText : editingBaselineText
        dictionarySuggestion = DictionaryEditDetector.suggest(
            original: baseline,
            edited: editableTranscript,
            existingEntries: CustomDictionaryStore.shared.entries
        )
    }

    func acceptDictionarySuggestion() {
        guard let suggestion = dictionarySuggestion else { return }
        CustomDictionaryStore.shared.addRule(
            heardAs: suggestion.heardAs,
            replaceWith: suggestion.replaceWith
        )
        dictionarySavedBanner = "Added “\(suggestion.replaceWith)” to Dictionary"
        dictionarySuggestion = nil
        lastDictionaryHitCount = max(1, lastDictionaryHitCount)
    }

    func commitInlineEdit() {
        guard isEditingTranscript else { return }
        let updated = editableTranscript.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !updated.isEmpty else {
            cancelInlineEdit()
            return
        }
        finalText = updated
        // Update whichever side-by-side pane matched the baseline being edited so the edit persists visibly too!
        if editingBaselineText == originalFinalText {
            originalFinalText = updated
            if case .ready(let m, let n, let lat, let tps, let pt, let ct, let vkb, let note, let upg, let trace, _, let lid) = stargatePhase {
                stargatePhase = .ready(
                    model: m, nodeHeader: n, latencySeconds: lat, tokensPerSecond: tps,
                    promptTokens: pt, cachedPromptTokens: ct, visionSnapshotKB: vkb,
                    note: note, upgradedText: upg, reasoningTrace: trace,
                    activeChoice: .raw, flightLogID: lid
                )
            }
        } else if case .ready(let m, let n, let lat, let tps, let pt, let ct, let vkb, let note, _, let trace, _, let lid) = stargatePhase {
            stargatePhase = .ready(
                model: m, nodeHeader: n, latencySeconds: lat, tokensPerSecond: tps,
                promptTokens: pt, cachedPromptTokens: ct, visionSnapshotKB: vkb,
                note: note, upgradedText: updated, reasoningTrace: trace,
                activeChoice: .upgraded, flightLogID: lid
            )
        }
        isEditingTranscript = false
        dictionarySuggestion = nil
        if TranscriptClipboard.copy(updated) {
            transcriptPasteboardChangeCount = NSPasteboard.general.changeCount
        }
        if let recordID = lastSavedRecordID {
            Task {
                try? await DataManager.shared.updateTranscriptionText(id: recordID, text: updated)
            }
        }
        updateRecordingWindowSize()
        // Return focus immediately to the user's app so they can hit ⌘V right away,
        // while keeping the compact confirmation visible for a couple seconds.
        NotificationCenter.default.post(name: .restoreFocusToPreviousApp, object: nil)
        let briefDuration: TimeInterval = 2.4
        dismissDuration = briefDuration
        remainingDismissDuration = briefDuration
        if !isCardHovered {
            scheduleAutoDismiss(after: briefDuration, requestID: activeTranscriptionID)
        }
    }

    func cancelInlineEdit() {
        guard isEditingTranscript else { return }
        isEditingTranscript = false
        editableTranscript = finalText ?? ""
        dictionarySuggestion = nil
        dictionarySavedBanner = nil
        updateRecordingWindowSize()
        NotificationCenter.default.post(name: .restoreFocusToPreviousApp, object: nil)
        let briefDuration: TimeInterval = 1.8
        dismissDuration = briefDuration
        remainingDismissDuration = briefDuration
        if !isCardHovered {
            scheduleAutoDismiss(after: briefDuration, requestID: activeTranscriptionID)
        }
    }

    func recopyCurrentTranscript() {
        guard let text = finalText, !text.isEmpty else { return }
        if TranscriptClipboard.copy(text) {
            transcriptPasteboardChangeCount = NSPasteboard.general.changeCount
        }
    }

    func recordingSessionDidStart() {
        completionTask?.cancel()
        completionTask = nil
        resetStargateSessionState()
        finalText = nil
        originalFinalText = ""
        editableTranscript = ""
        isEditingTranscript = false
        lastSavedRecordID = nil
        lastDictionaryHitCount = 0
        dictionarySuggestion = nil
        dictionarySavedBanner = nil
        dismissStartedAt = nil
        dismissDuration = 0
        remainingDismissDuration = 0
        transcriptPasteboardChangeCount = nil
        transcriptWasPasted = false
        processingTask?.cancel()
        processingTask = nil
        activeTranscriptionID = nil
        isProcessing = false
        transcriptionStartTime = nil
        showSuccess = false
    }

    func retryLastTranscription() {
        guard !isProcessing, !audioRecorder.isRecording else { return }
        guard let audioURL = lastAudioURL, FileManager.default.fileExists(atPath: audioURL.path) else {
            errorMessage = "No recording is available to retry. Please record again."
            showError = true
            return
        }
        processAudio(audioURL, duration: audioRecorder.lastRecordingDuration)
    }

    func showLastAudioFile() {
        guard let audioURL = lastAudioURL, FileManager.default.fileExists(atPath: audioURL.path) else {
            errorMessage = "The recording is no longer available."
            showError = true
            return
        }
        NSWorkspace.shared.activateFileViewerSelecting([audioURL])
    }
}
