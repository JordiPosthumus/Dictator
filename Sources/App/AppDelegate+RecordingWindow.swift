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

            let rawThinkingSample = "Hey bro, why is the local benchmark failing on csm 1000000000? Also let's clean up that old checkpoint folder once the run finishes."
            let modestUpgraded = "Hey bro — why is the local benchmark failing on CSM 1B (`503 no_healthy_workers`)? Also, once the run finishes, let's clean up that old checkpoint folder."

            let rawCleanSample = "Sounds great, my bro — push that branch and let's call it a night."

            let rawSpicySample = "Okay fresh idea my friend — let's design a retro-futuristic browser co-op wave survival game we can jump into with a single link."
            let spicyText = """
            Okay, fresh idea, my friend! Let's design a retro-futuristic browser co-op wave survival game we can jump into with a single link.

            - Core loop & feel: punchy knockback, crisp hit-stop, and escalating wave variety.
            - Drop-in co-op: instant room link, safe mid-wave friend spawns, and host-drop recovery.
            - Tight v1 scope: one arena and two enemy archetypes so we prove the fun first.

            Before writing piles of code, grill me 1–2 short questions at a time on the open design forks.
            """

            let cases: [(String, String, String, StargateHUDPhase)] = [
                (
                    "ui-1-thinking-cortex.png",
                    rawThinkingSample,
                    rawThinkingSample,
                    .running(
                        explicit: false,
                        phase: .thinking,
                        model: "deepseek-v4.1-flash",
                        note: "",
                        partialText: "",
                        reasoningTrace: "Active app: Antigravity (Gear 2 Co-Pilot).\nGrounding 'csm 1000000000' from visible terminal pane to 'CSM 1B' (`503 no_healthy_workers`), structuring both points cleanly while keeping upbeat voice intact...",
                        tokensPerSecond: 118,
                        visionSnapshotKB: 112
                    )
                ),
                (
                    "ui-2-green-no-edits.png",
                    rawCleanSample,
                    rawCleanSample,
                    .ready(
                        model: "deepseek-v4.1-flash",
                        nodeHeader: "local-node-1",
                        latencySeconds: 0.9,
                        tokensPerSecond: 124,
                        promptTokens: 1540,
                        cachedPromptTokens: 1280,
                        visionSnapshotKB: 108,
                        note: "No edits needed — exact spoken words",
                        upgradedText: rawCleanSample,
                        reasoningTrace: "Gear 1 — already crisp and natural, zero copy fixes needed.",
                        activeChoice: .upgraded,
                        flightLogID: UUID()
                    )
                ),
                (
                    "ui-3-blue-modest.png",
                    rawThinkingSample,
                    modestUpgraded,
                    .ready(
                        model: "deepseek-v4.1-flash",
                        nodeHeader: "local-node-1",
                        latencySeconds: 1.9,
                        tokensPerSecond: 118,
                        promptTokens: 1620,
                        cachedPromptTokens: 1280,
                        visionSnapshotKB: 112,
                        note: "Gear 2 · Grounded CSM 1B error, kept warmth",
                        upgradedText: modestUpgraded,
                        reasoningTrace: "Gear 2 modest polish.",
                        activeChoice: .upgraded,
                        flightLogID: UUID()
                    )
                ),
                (
                    "ui-4-red-spicy.png",
                    rawSpicySample,
                    spicyText,
                    .ready(
                        model: "deepseek-v4.1-flash",
                        nodeHeader: "local-node-1",
                        latencySeconds: 4.1,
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
                contentRect: NSRect(x: -12000, y: -12000, width: 1080, height: 420),
                styleMask: [.borderless],
                backing: .buffered,
                defer: false
            )
            proofWindow.backgroundColor = .clear
            proofWindow.isOpaque = false
            proofWindow.hasShadow = true

            var capturedFiles: [String] = []
            for (fname, rawRef, activeTxt, phase) in cases {
                let layout = StargateHUDLayoutHelper.computeLayout(
                    transcript: activeTxt,
                    rawReferenceText: rawRef,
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
                    lastDuration: 9,
                    finalText: activeTxt,
                    availableSize: avail,
                    stargatePhase: phase,
                    rawReferenceText: rawRef,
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
                    NSRect(origin: CGPoint(x: -12000, y: -12000), size: layout.size),
                    display: true
                )
                host.layoutSubtreeIfNeeded()
                try? await Task.sleep(for: .milliseconds(280))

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
