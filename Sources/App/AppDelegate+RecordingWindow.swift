import AppKit
import os.log
import SwiftData
import SwiftUI

internal extension AppDelegate {
    @objc func toggleRecordWindow() {
        guard ensureLocalSetupReady() else { return }
        if recordingWindow == nil {
            createRecordingWindow()
        }
        windowController.toggleRecordWindow(recordingWindow)
    }

    func showRecordingIndicator() {
        if recordingWindow == nil { createRecordingWindow() }
        guard let window = recordingWindow else { return }
        windowController.showRecordingIndicator(window)
    }

    func showRecordingWindowForProcessing(completion: (() -> Void)? = nil) {
        if recordingWindow == nil {
            createRecordingWindow()
        }

        guard let window = recordingWindow else {
            completion?()
            return
        }

        if window.isVisible {
            completion?()
        } else {
            windowController.toggleRecordWindow(window) {
                completion?()
            }
        }
    }

    func createRecordingWindow() {
        guard let recorder = audioRecorder else {
            Logger.app.error("Cannot create recording window: AudioRecorder not initialized")
            return
        }

        let windowSize = LayoutMetrics.RecordingWindow.size
        let window = ChromelessWindow(
            contentRect: NSRect(origin: .zero, size: windowSize),
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )

        window.title = AppBrand.recordingWindowTitle
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        window.isMovableByWindowBackground = true
        window.backgroundColor = .clear
        window.level = .modalPanel
        window.collectionBehavior = [.canJoinAllSpaces, .fullScreenPrimary, .fullScreenAuxiliary]
        window.hasShadow = true
        window.isOpaque = false

        let contentView = ContentView(audioRecorder: recorder)
            .modelContainer(DataManager.shared.sharedModelContainer ?? createFallbackModelContainer())

        let hostingView = NSHostingView(rootView: contentView)
        hostingView.sizingOptions = []
        window.contentView = hostingView
        windowController.centerRecordingWindow(window)
        window.isReleasedWhenClosed = false

        window.standardWindowButton(.closeButton)?.isHidden = true
        window.standardWindowButton(.miniaturizeButton)?.isHidden = true
        window.standardWindowButton(.zoomButton)?.isHidden = true

        recordingWindowDelegate = RecordingWindowDelegate { [weak self] in
            self?.onRecordingWindowClosed()
        }
        window.delegate = recordingWindowDelegate

        recordingWindow = window
    }

    private func onRecordingWindowClosed() {
        recordingWindow = nil
        recordingWindowDelegate = nil
        Logger.app.info("Recording window closed and references cleaned up")
    }

    private func createFallbackModelContainer() -> ModelContainer {
        do {
            let schema = Schema([TranscriptionRecord.self])
            let config = ModelConfiguration(schema: schema, isStoredInMemoryOnly: true)
            return try ModelContainer(for: schema, configurations: [config])
        } catch {
            fatalError("Failed to create fallback ModelContainer: \(error)")
        }
    }

    @objc func restoreFocusToPreviousApp() {
        windowController.restoreFocusToPreviousApp()
    }

    func runInstalledUIProofCaptureIfRequested() {
        let args = CommandLine.arguments
        guard let flagIdx = args.firstIndex(of: "--capture-installed-ui-proof"),
              flagIdx + 1 < args.count else {
            return
        }
        let outDir = URL(fileURLWithPath: args[flagIdx + 1], isDirectory: true)
        try? FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)

        Task { @MainActor in
            let screen = NSScreen.main ?? NSScreen.screens.first
            let avail = screen?.visibleFrame.size ?? CGSize(width: 1512, height: 982)
            let screenFrame = screen?.frame ?? CGRect(x: 0, y: 0, width: 1512, height: 982)

            let rawSample = "Okay, that's incredible, my friend. I'm testing this thing now and want to see at a single glance whether the edits were green, amber, or spicy red."
            let modestText = "Okay, that's incredible, my friend! I'm testing this right now and want to tell in 0.1 seconds whether Dictator made no edits, modest edits, or a spicy rewrite."
            let spicyText = """
            Okay, fresh idea, my friend! Let's design a retro-futuristic co-op wave survival game we can jump into with a single browser link.

            - Core loop & feel: punchy knockback, hit-stop, and escalating wave variety.
            - Drop-in co-op: safe mid-match friend spawns and host-drop recovery.
            - Scope for v1: one arena and two enemy types so we prove the fun first.

            Before writing code, grill me 1–2 short questions at a time on the open forks.
            """

            let cases: [(String, String, StargateHUDPhase)] = [
                (
                    "installed_0_thinking.png",
                    rawSample,
                    .running(
                        explicit: false,
                        phase: .thinking,
                        model: "deepseek-v4.1-flash",
                        note: "",
                        partialText: "",
                        reasoningTrace: "Checking active conversation context and determining editorial gear...",
                        tokensPerSecond: 118,
                        visionSnapshotKB: 112
                    )
                ),
                (
                    "installed_1_green_no_edits.png",
                    rawSample,
                    .ready(
                        model: "deepseek-v4.1-flash",
                        nodeHeader: "local-node-1",
                        latencySeconds: 0.7,
                        tokensPerSecond: 120,
                        promptTokens: 1540,
                        cachedPromptTokens: 1280,
                        visionSnapshotKB: 112,
                        note: "No edits needed — exact spoken words",
                        upgradedText: rawSample,
                        reasoningTrace: "Already crisp.",
                        activeChoice: .upgraded,
                        flightLogID: UUID()
                    )
                ),
                (
                    "installed_2_amber_modest.png",
                    modestText,
                    .ready(
                        model: "deepseek-v4.1-flash",
                        nodeHeader: "local-node-1",
                        latencySeconds: 1.9,
                        tokensPerSecond: 118,
                        promptTokens: 1620,
                        cachedPromptTokens: 1280,
                        visionSnapshotKB: 112,
                        note: "Gear 2 · Tightened phrasing, kept warmth",
                        upgradedText: modestText,
                        reasoningTrace: "Gear 2 modest polish.",
                        activeChoice: .upgraded,
                        flightLogID: UUID()
                    )
                ),
                (
                    "installed_3_red_spicy.png",
                    spicyText,
                    .ready(
                        model: "deepseek-v4.1-flash",
                        nodeHeader: "local-node-1",
                        latencySeconds: 4.3,
                        tokensPerSecond: 122,
                        promptTokens: 1680,
                        cachedPromptTokens: 1280,
                        visionSnapshotKB: 118,
                        note: "Gear 3 · Co-op pillars + interactive grill-me",
                        upgradedText: spicyText,
                        reasoningTrace: "Gear 3 blank-slate expansion.",
                        activeChoice: .upgraded,
                        flightLogID: UUID()
                    )
                )
            ]

            let proofWindow = ChromelessWindow(
                contentRect: NSRect(x: 0, y: 0, width: 1080, height: 420),
                styleMask: [.borderless],
                backing: .buffered,
                defer: false
            )
            proofWindow.backgroundColor = .clear
            proofWindow.isOpaque = false
            proofWindow.hasShadow = true
            proofWindow.level = .modalPanel

            var capturedFiles: [String] = []
            for (fname, activeTxt, phase) in cases {
                let layout = StargateHUDLayoutHelper.computeLayout(
                    transcript: activeTxt,
                    rawReferenceText: rawSample,
                    finalTextIsNil: false,
                    isEditing: false,
                    stargatePhase: phase,
                    isReasoningExpanded: false,
                    available: avail
                )
                let view = FloatingRecorderView(
                    status: .success,
                    audioLevel: 0,
                    recordingStartedAt: nil,
                    lastDuration: 11,
                    finalText: activeTxt,
                    availableSize: avail,
                    stargatePhase: phase,
                    rawReferenceText: rawSample,
                    visionEnabled: true,
                    visionPermissionGranted: true,
                    memoryEnabled: true,
                    autoModeEnabled: true,
                    onPrimaryAction: {},
                    onDismiss: {},
                    onBeginEdit: {},
                    onBeginEditSpecific: { _ in },
                    onRecopy: {},
                    onToggleStargateChoice: {},
                    onInspectStargatePrompt: { _ in }
                )
                let host = NSHostingView(rootView: view)
                host.frame = CGRect(origin: .zero, size: layout.size)
                host.wantsLayer = true
                proofWindow.contentView = host
                proofWindow.setFrame(
                    RecorderWindowGeometry.centered(size: layout.size, on: screenFrame),
                    display: true
                )
                proofWindow.orderFrontRegardless()
                host.layoutSubtreeIfNeeded()
                try? await Task.sleep(for: .milliseconds(260))

                let outURL = outDir.appendingPathComponent(fname)
                try? FileManager.default.removeItem(at: outURL)
                if let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) {
                    host.cacheDisplay(in: host.bounds, to: rep)
                    if let png = rep.representation(using: .png, properties: [:]) {
                        try? png.write(to: outURL)
                    }
                }
                if FileManager.default.fileExists(atPath: outURL.path) {
                    capturedFiles.append(fname)
                }
            }

            proofWindow.orderOut(nil)
            let manifest: [String: Any] = [
                "bundlePath": Bundle.main.bundlePath,
                "executablePath": Bundle.main.executablePath ?? "",
                "version": VersionInfo.version,
                "pid": ProcessInfo.processInfo.processIdentifier,
                "capturedFiles": capturedFiles
            ]
            if let json = try? JSONSerialization.data(withJSONObject: manifest, options: [.prettyPrinted, .sortedKeys]) {
                try? json.write(to: outDir.appendingPathComponent("installed_proof_manifest.json"))
            }
            exit(0)
        }
    }
}
