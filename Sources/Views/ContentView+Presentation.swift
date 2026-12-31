import SwiftUI
import AppKit

@MainActor
internal extension ContentView {
    func dismissRecorder() {
        if !transcriptWasPasted, let unpastedID = currentDictationContextID {
            StargateStore.shared.removeDictationContext(id: unpastedID)
        }
        completionTask?.cancel()
        completionTask = nil
        resetStargateSessionState()
        finalText = nil
        originalFinalText = ""
        editableTranscript = ""
        isEditingTranscript = false
        isCardHovered = false
        copiedMouseAnchor = nil
        dictionarySuggestion = nil
        dictionarySavedBanner = nil
        dismissStartedAt = nil
        transcriptPasteboardChangeCount = nil
        transcriptWasPasted = false
        processingTask?.cancel()
        processingTask = nil
        activeTranscriptionID = nil
        if audioRecorder.isRecording {
            audioRecorder.cancelRecording()
            NotificationCenter.default.post(name: .recordingStopped, object: nil)
        }
        streamingPreview.resetDisplay()
        isProcessing = false
        transcriptionStartTime = nil
        showSuccess = false
        hideRecordingWindow()
    }

    func updateRecordingWindowSize() {
        guard let window = NSApp.windows.first(where: { $0.title == AppBrand.recordingWindowTitle }) else { return }
        let currentDisplay = window.screen ?? WindowController.recordingScreen()
        let placement = RecorderPlacementStore.active
        // A fixed placement anchor chooses both the target display and the layout budget, so a
        // multi-display setup cannot compute the layout for one screen and draw it on another.
        let available = placement?.display.visibleFrame.size
            ?? currentDisplay?.visibleFrame.size
            ?? TranscriptPresentation.defaultAvailableSize
        transcriptAvailableSize = available
        let activeText = isEditingTranscript
            ? editableTranscript
            : (finalText ?? (streamingPreview.stableText + streamingPreview.draftText))
        let computed = StargateHUDLayoutHelper.computeLayout(
            transcript: activeText,
            rawReferenceText: originalFinalText,
            finalTextIsNil: finalText == nil && !isEditingTranscript,
            isEditing: isEditingTranscript,
            stargatePhase: stargatePhase,
            isReasoningExpanded: isReasoningExpanded,
            available: available
        )
        let size = computed.size
        let frame: CGRect
        if let placement {
            frame = placement.frame(for: size)
        } else {
            let screen = currentDisplay?.frame ?? window.frame
            frame = RecorderWindowGeometry.centered(size: size, on: screen)
        }
        if abs(window.frame.origin.x - frame.origin.x) > 0.5
            || abs(window.frame.origin.y - frame.origin.y) > 0.5
            || abs(window.frame.size.width - frame.size.width) > 0.5
            || abs(window.frame.size.height - frame.size.height) > 0.5 {
            window.setFrame(frame, display: true)
        }
    }

    /// Immediately cancels any in-flight Stargate refinement and drops the Dictator HUD out of sight
    /// the instant the user pastes (`⌘V`) the armed transcript—even if a clipboard manager bumped
    /// `NSPasteboard.changeCount` after Dictator placed the text on the pasteboard.
    func dismissCompletedTranscriptAfterPaste(changeCount: Int) {
        guard !audioRecorder.isRecording, !isEditingTranscript else { return }

        let currentPasteboardCount = NSPasteboard.general.changeCount
        let matchesChangeCount = (transcriptPasteboardChangeCount != nil
            && transcriptPasteboardChangeCount == changeCount
            && transcriptPasteboardChangeCount == currentPasteboardCount)

        let clipboardString = NSPasteboard.general.string(forType: .string)
        let matchesArmedTranscript: Bool = {
            guard let clip = clipboardString, !clip.isEmpty else { return false }
            if let active = finalText, !active.isEmpty, clip == active { return true }
            if !originalFinalText.isEmpty, clip == originalFinalText { return true }
            return false
        }()

        guard matchesChangeCount || matchesArmedTranscript else { return }

        transcriptWasPasted = true
        completionTask?.cancel()
        completionTask = nil
        dismissStartedAt = nil
        resetStargateSessionState()
        showSuccess = false
        finalText = nil
        originalFinalText = ""
        transcriptPasteboardChangeCount = nil
        hideRecordingWindow(quickFade: true)
    }

    func hideRecordingWindow(quickFade: Bool = false) {
        guard let window = NSApp.windows.first(where: { $0.title == AppBrand.recordingWindowTitle }) else { return }
        let ownedFocus = window.isKeyWindow
        if quickFade && window.isVisible {
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.11
                context.timingFunction = CAMediaTimingFunction(name: .easeIn)
                window.animator().alphaValue = 0.0
            } completionHandler: {
                Task { @MainActor in
                    window.orderOut(nil)
                    window.alphaValue = 1.0
                }
            }
        } else {
            window.orderOut(nil)
            window.alphaValue = 1.0
        }
        CockpitHelpPresenter.shared.hideAll()
        RecorderPlacementStore.endSession()
        if ownedFocus {
            NotificationCenter.default.post(name: .restoreFocusToPreviousApp, object: nil)
        }
    }
}

internal enum RecorderWindowGeometry {
    static func centered(size: CGSize, on screen: CGRect) -> CGRect {
        CGRect(x: screen.midX - size.width / 2, y: screen.midY - size.height / 2,
               width: size.width, height: size.height)
    }

    static func resized(_ frame: CGRect, to size: CGSize, inside visible: CGRect) -> CGRect {
        let x = max(visible.minX, min(frame.midX - size.width / 2, visible.maxX - size.width))
        let y = max(visible.minY, min(frame.minY, visible.maxY - size.height))
        return CGRect(origin: CGPoint(x: x, y: y), size: size)
    }
}
