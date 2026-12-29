import AppKit
import SwiftUI
import XCTest
@testable import Dictator

final class StargateCoAuthorTests: XCTestCase {

    // MARK: - Target Workspace Grouping & Personal-Chat Fences

    func testIDEFilesInSameProjectShareWorkspaceBucketWhileSeparateProjectsStayDistinct() {
        let fileA = DictationTarget(
            appName: "Antigravity",
            bundleIdentifier: "com.google.antigravity",
            windowTitle: "FloatingRecorderView.swift — Dictator — Antigravity",
            fieldRole: "AXTextArea",
            fieldLabel: "Ask anything..."
        )
        let fileB = DictationTarget(
            appName: "Antigravity",
            bundleIdentifier: "com.google.antigravity",
            windowTitle: "ContentView.swift — Dictator",
            fieldRole: "AXTextArea",
            fieldLabel: "Ask anything..."
        )
        let otherRepo = DictationTarget(
            appName: "Antigravity",
            bundleIdentifier: "com.google.antigravity",
            windowTitle: "router.py — my-backend-api",
            fieldRole: "AXTextArea",
            fieldLabel: "Ask anything..."
        )

        XCTAssertEqual(fileA.workspaceTitle, "Dictator")
        XCTAssertEqual(fileB.workspaceTitle, "Dictator")
        XCTAssertEqual(fileA.bucketKey, fileB.bucketKey)
        XCTAssertEqual(fileA.bucketDisplayTitle, "Antigravity › Dictator")

        XCTAssertEqual(otherRepo.workspaceTitle, "my-backend-api")
        XCTAssertNotEqual(fileA.bucketKey, otherRepo.bucketKey)
    }

    func testTargetGroupedPromptGroupsByWorkspacePlacesActiveTargetLastAndFencesPersonalChats() {
        let now = Date(timeIntervalSince1970: 1_800_000_300)

        let antigravityTarget = DictationTarget(
            appName: "Antigravity",
            bundleIdentifier: "com.google.antigravity",
            windowTitle: "ContentView.swift — Dictator",
            fieldRole: "AXTextArea",
            fieldLabel: "Ask anything...",
            existingTextSnippet: "We already migrated Parakeet to mlx-swift. "
        )
        let ghosttyTarget = DictationTarget(
            appName: "Ghostty",
            bundleIdentifier: "com.mitchellh.ghostty",
            windowTitle: "dev@mac-studio: ~/projects/stargate"
        )
        let messagesTarget = DictationTarget(
            appName: "Messages",
            bundleIdentifier: "com.apple.MobileSMS",
            windowTitle: "Alex"
        )

        let history: [StargateContextItem] = [
            StargateContextItem(
                id: UUID(),
                timestamp: now.addingTimeInterval(-14 * 60),
                rawText: "First Dictator note about Metal memory limits.",
                acceptedUpgradeText: nil,
                target: antigravityTarget
            ),
            StargateContextItem(
                id: UUID(),
                timestamp: now.addingTimeInterval(-10 * 60),
                rawText: "Checked port 30000 keepalive on local server.",
                acceptedUpgradeText: nil,
                target: ghosttyTarget
            ),
            StargateContextItem(
                id: UUID(),
                timestamp: now.addingTimeInterval(-7 * 60),
                rawText: "Hey let's grab tacos at 12:30 downstairs!",
                acceptedUpgradeText: nil,
                target: messagesTarget
            ),
            StargateContextItem(
                id: UUID(),
                timestamp: now.addingTimeInterval(-5 * 60),
                rawText: "Second Dictator note about Flight Log UI.",
                acceptedUpgradeText: nil,
                target: antigravityTarget
            ),
            StargateContextItem(
                id: UUID(),
                timestamp: now.addingTimeInterval(-2 * 60),
                rawText: "Restarted local proxy with 90s pool timeout.",
                acceptedUpgradeText: nil,
                target: ghosttyTarget
            )
        ]

        // Default memory scope (`allowCrossAppMemory == false`) keeps dictation strictly inside Current App/Workspace
        let defaultScopedPayload = StargateContextOrganizer.buildPrompt(
            newDictation: "Wait also make sure we show which model responded from that proxy.",
            activeTarget: antigravityTarget,
            recentHistory: history,
            dictionaryTerms: ["Dictator", "NemoChonkFlash"],
            invocationMode: .ambientAuto,
            wasExplicitlySummoned: true,
            hasVisionSnapshot: true,
            now: now
        )
        XCTAssertEqual(defaultScopedPayload.includedSameTargetCount, 2)
        XCTAssertEqual(defaultScopedPayload.includedOtherWorkspaceCount, 0)
        XCTAssertFalse(defaultScopedPayload.userPrompt.contains("Ghostty"))

        // Opt-in cross-app workspace memory (`allowCrossAppMemory: true`) groups by workspace while still fencing personal chats
        let payload = StargateContextOrganizer.buildPrompt(
            newDictation: "Wait also make sure we show which model responded from that proxy.",
            activeTarget: antigravityTarget,
            recentHistory: history,
            dictionaryTerms: ["Dictator", "NemoChonkFlash"],
            invocationMode: .ambientAuto,
            wasExplicitlySummoned: true,
            allowCrossAppMemory: true,
            hasVisionSnapshot: true,
            now: now
        )

        XCTAssertEqual(payload.includedSameTargetCount, 2)
        XCTAssertEqual(payload.includedOtherWorkspaceCount, 2)
        XCTAssertFalse(payload.userPrompt.contains("tacos"))
        XCTAssertFalse(payload.userPrompt.contains("Alex"))
        XCTAssertTrue(payload.userPrompt.contains("Visual Context: An image snapshot of the user's active window is attached."))

        let otherIdx = try? XCTUnwrap(payload.userPrompt.range(of: "=== OTHER RECENT WORKSPACES")?.lowerBound)
        let activeIdx = try? XCTUnwrap(payload.userPrompt.range(of: "=== ACTIVE WORKSPACE HISTORY")?.lowerBound)
        let turnIdx = try? XCTUnwrap(payload.userPrompt.range(of: "=== CURRENT TURN")?.lowerBound)
        XCTAssertNotNil(otherIdx)
        XCTAssertNotNil(activeIdx)
        XCTAssertNotNil(turnIdx)
        if let o = otherIdx, let a = activeIdx, let t = turnIdx {
            XCTAssertLessThan(o, a)
            XCTAssertLessThan(a, t)
        }
    }

    // MARK: - 256-Token KV Prefix Cache Byte-Identity Proof

    func testConsecutiveTurnsInSameWorkspaceKeepByteIdenticalPrefixForKVCache() {
        // Choose timestamps inside the same 15-minute quantized epoch
        let baseEpoch = Date(timeIntervalSince1970: 1_800_000_000) // divisible by 900
        let target = DictationTarget(
            appName: "Antigravity",
            bundleIdentifier: "com.google.antigravity",
            windowTitle: "StargateService.swift — Dictator"
        )
        let turn0 = StargateContextItem(
            id: UUID(),
            timestamp: baseEpoch.addingTimeInterval(30),
            rawText: "First architectural note in this workspace.",
            acceptedUpgradeText: nil,
            target: target
        )
        let turn1 = StargateContextItem(
            id: UUID(),
            timestamp: baseEpoch.addingTimeInterval(95),
            rawText: "Second architectural note 65 seconds later.",
            acceptedUpgradeText: nil,
            target: target
        )

        let p1 = StargateContextOrganizer.buildPrompt(
            newDictation: "Second architectural note 65 seconds later.",
            activeTarget: target,
            recentHistory: [turn0],
            dictionaryTerms: ["Stargate", "Dictator"],
            invocationMode: .ambientAuto,
            wasExplicitlySummoned: false,
            now: baseEpoch.addingTimeInterval(95)
        )

        let p2 = StargateContextOrganizer.buildPrompt(
            newDictation: "Third note 2 minutes after that.",
            activeTarget: target,
            recentHistory: [turn0, turn1],
            dictionaryTerms: ["Dictator", "Stargate"], // reversed input order -> must sort identically!
            invocationMode: .tapToSummon,
            wasExplicitlySummoned: true, // switched mode -> systemPrompt must STILL be 100% identical!
            now: baseEpoch.addingTimeInterval(220)
        )

        XCTAssertEqual(p1.systemPrompt, p2.systemPrompt, "System prompt must stay 100% static across AMBIENT and SUMMONED runs")

        // Everything in p1.userPrompt prior to `=== CURRENT TURN` MUST be an exact prefix of p2.userPrompt!
        let p1PrefixEnd = try! XCTUnwrap(p1.userPrompt.range(of: "\n\n=== CURRENT TURN")?.lowerBound)
        let p1HistoryPrefix = String(p1.userPrompt[..<p1PrefixEnd])
        XCTAssertTrue(
            p2.userPrompt.hasPrefix(p1HistoryPrefix),
            "Turn N+1 must preserve a 100% byte-identical user prefix through Turn N for vLLM 256-token KV caching"
        )
    }

    // MARK: - Secret Scrubbing, Sensitive Window Auto-Mute, & Transport Guard

    func testSecretScrubberAndSensitiveWindowPolicy() {
        let dirty = "export OPENAI_API_KEY=sk-proj-1234567890abcdefghijklmnop and token ghp_ABCDEFGHIJKLMNOPQRSTUVWXYZ1234"
        let clean = SecretScrubber.scrub(dirty)
        XCTAssertFalse(clean.contains("sk-proj-"))
        XCTAssertFalse(clean.contains("ghp_"))
        XCTAssertTrue(clean.contains("[REDACTED_SECRET]"))

        let envWindow = DictationTarget(
            appName: "Antigravity",
            bundleIdentifier: "com.google.antigravity",
            windowTitle: ".env.local — Dictator"
        )
        let vaultApp = DictationTarget(
            appName: "1Password",
            bundleIdentifier: "com.1password.1password",
            windowTitle: "Work Vault"
        )
        let normalWindow = DictationTarget(
            appName: "Antigravity",
            bundleIdentifier: "com.google.antigravity",
            windowTitle: "ContentView.swift — Dictator"
        )

        XCTAssertTrue(envWindow.isVisionAndFieldMuted)
        XCTAssertTrue(vaultApp.isVisionAndFieldMuted)
        XCTAssertFalse(normalWindow.isVisionAndFieldMuted)

        // Browser windows without a verified title auto-mute VISION so Private/Incognito tabs are never captured blindly
        let unverifiedSafari = DictationTarget(
            appName: "Safari",
            bundleIdentifier: "com.apple.Safari",
            windowTitle: nil
        )
        let privateSafari = DictationTarget(
            appName: "Safari",
            bundleIdentifier: "com.apple.Safari",
            windowTitle: "Start Page — Private Browsing"
        )
        let verifiedSafari = DictationTarget(
            appName: "Safari",
            bundleIdentifier: "com.apple.Safari",
            windowTitle: "GitHub - JordiPosthumus/Dictator"
        )
        XCTAssertTrue(unverifiedSafari.isVisionAndFieldMuted)
        XCTAssertTrue(privateSafari.isVisionAndFieldMuted)
        XCTAssertFalse(verifiedSafari.isVisionAndFieldMuted)

        // Keychain API key helper & Authorization header attachment
        defer { StargateKeychain.deleteAPIKey() }
        StargateKeychain.deleteAPIKey()
        XCTAssertNil(StargateKeychain.loadAPIKey())
        XCTAssertTrue(StargateKeychain.saveAPIKey("  test-token-123  "))
        XCTAssertEqual(StargateKeychain.loadAPIKey(), "test-token-123")
        var authedReq = URLRequest(url: URL(string: "https://openrouter.ai/api/v1/models")!)
        StargateService.applyAuthorizationHeader(to: &authedReq, apiKey: StargateKeychain.loadAPIKey())
        XCTAssertEqual(authedReq.value(forHTTPHeaderField: "Authorization"), "Bearer test-token-123")

        // Transport guard allows loopback/private LAN HTTP, blocks remote cleartext HTTP
        XCTAssertNoThrow(try StargateService.makeURL(baseURL: "http://127.0.0.1:30000/v1", path: "models"))
        XCTAssertNoThrow(try StargateService.makeURL(baseURL: "http://192.168.1.50:30000/v1", path: "models"))
        XCTAssertNoThrow(try StargateService.makeURL(baseURL: "https://api.openai.com/v1", path: "models"))
        XCTAssertThrowsError(try StargateService.makeURL(baseURL: "http://api.example.com/v1", path: "models"))
    }

    func testActiveWindowSnapshotScalingAndMultimodalEncoding() throws {
        let scaled = ActiveWindowSnapshotter.scaledDimensions(width: 3840, height: 2160, maxLongEdge: 1344)
        XCTAssertEqual(scaled.width, 1344)
        XCTAssertEqual(scaled.height, 756)

        let snap = ActiveWindowSnapshot(jpegData: Data([0xFF, 0xD8, 0xFF, 0xD9]), width: 640, height: 480, windowTitle: "Dictator")
        let payload = StargatePromptPayload(
            systemPrompt: "sys",
            userPrompt: "hello world",
            targetBreadcrumb: "App",
            includedSameTargetCount: 0,
            includedOtherWorkspaceCount: 0,
            includedDictionaryTermsCount: 0
        )
        let jsonData = StargateService.encodeChatRequestJSON(model: "deepseek-v4.1-flash", payload: payload, windowSnapshot: snap)
        let jsonString = String(data: jsonData, encoding: .utf8) ?? ""
        XCTAssertTrue(jsonString.contains("image_url"))
        XCTAssertTrue(jsonString.contains("data:image/jpeg;base64,"))
        XCTAssertTrue(jsonString.contains("include_usage"))
    }

    func testDecodeStargateModelsAndCompletionUsageMetrics() throws {
        let nemoJSON = """
        {
          "id": "chatcmpl-1",
          "model": "deepseek-v4.1-flash",
          "choices": [{
            "message": {
              "role": "assistant",
              "content": "[NOTE: Elevated prompt]\\nAudit UnifiedAudioCapture buffer lifecycles.",
              "reasoning_content": "Checking buffer lifecycle requirements."
            }
          }],
          "usage": {
            "prompt_tokens": 1024,
            "completion_tokens": 48,
            "prompt_tokens_details": {
              "cached_tokens": 768
            }
          }
        }
        """.data(using: .utf8)!

        let res = try StargateService.decodeNonStreamingCompletion(
            nemoJSON,
            requestedModel: "PoolModel",
            nodeHeader: "local-node-1",
            latencySeconds: 1.0,
            usedVisionSnapshot: true
        )
        XCTAssertEqual(res.respondedModel, "deepseek-v4.1-flash")
        XCTAssertEqual(res.promptTokens, 1024)
        XCTAssertEqual(res.cachedPromptTokens, 768)
        XCTAssertTrue(res.usedVisionSnapshot)
    }

    // MARK: - BareTapCoordinator & Roomy 860pt HAL 9000 HUD Render

    @MainActor
    func testBareTapCoordinatorAndHAL9000CoAuthorHUDRender() async throws {
        let coord = BareTapCoordinator()
        coord.isHUDReadyForBareTap = true
        var holdFired = false
        // Tap 1: primes double-tap window without triggering swap yet
        XCTAssertTrue(coord.handleModifierKeyDown(now: 100.0, holdThreshold: 0.35) { holdFired = true })
        XCTAssertEqual(coord.handleModifierKeyUp(now: 100.24), .firstBareTap)
        // Tap 2 after a realistic 520 ms gap + 220 ms hold (740 ms keyUp-to-keyUp!): still confirms `⌘⌘` swap!
        XCTAssertTrue(coord.handleModifierKeyDown(now: 100.76, holdThreshold: 0.35) { holdFired = true })
        XCTAssertEqual(coord.handleModifierKeyUp(now: 100.98), .doubleTapConfirmed)
        XCTAssertFalse(holdFired)

        // Secondary Command key (Left ⌘) double-tap also confirms swap & deduplicates duplicate physical down events
        XCTAssertNil(coord.handleSecondaryCommandTransition(isDown: true, now: 200.0))
        XCTAssertNil(coord.handleSecondaryCommandTransition(isDown: true, now: 200.004))
        XCTAssertEqual(coord.handleSecondaryCommandTransition(isDown: false, now: 200.15), .firstBareTap)
        XCTAssertNil(coord.handleSecondaryCommandTransition(isDown: true, now: 200.65))
        XCTAssertEqual(coord.handleSecondaryCommandTransition(isDown: false, now: 200.82), .doubleTapConfirmed)

        // Verify system prompt explicitly protects upbeat warmth, 3-Gear engine, and non-hallucination guardrail
        let sysPrompt = StargateContextOrganizer.buildStaticSystemPrompt(customGuidance: "")
        XCTAssertTrue(sysPrompt.contains("PRESERVE WARMTH, POSITIVITY & CAMARADERIE"))
        XCTAssertTrue(sysPrompt.contains("my bro"))
        XCTAssertTrue(sysPrompt.contains("FRAME CONSIDERATIONS, NEVER INVENT ARBITRARY SPECS"))
        XCTAssertTrue(sysPrompt.contains("GEAR 1 — CRUISE"))
        XCTAssertTrue(sysPrompt.contains("GEAR 2 — CO-PILOT"))
        XCTAssertTrue(sysPrompt.contains("GEAR 3 — LAUNCHPAD"))
        XCTAssertTrue(sysPrompt.contains("TARGET RECIPIENT GATE"))
        XCTAssertTrue(sysPrompt.contains("TOPIC PIVOT → GEAR 3"))
        XCTAssertTrue(sysPrompt.contains("COLD-START CONTINUATION → GEAR 1 or 2"))
        XCTAssertTrue(sysPrompt.contains("Interactive Grill-Me Closing"))
        XCTAssertTrue(sysPrompt.contains("grill-me"))

        // Verify Gear badge parsing and 4096-token CoT headroom
        let parsedGear3 = StargateContextOrganizer.parseModelOutput(
            "[NOTE: Gear 3 · Expanded co-op survival vision pillars]\nHey man, fresh idea! Let's design a co-op wave survival game."
        )
        XCTAssertFalse(parsedGear3.isNoChange)
        XCTAssertEqual(parsedGear3.note, "Gear 3 · Expanded co-op survival vision pillars")
        XCTAssertEqual(parsedGear3.upgradedText, "Hey man, fresh idea! Let's design a co-op wave survival game.")

        let samplePayload = StargateContextOrganizer.buildPrompt(
            newDictation: "Hey man, fresh idea!",
            activeTarget: nil,
            recentHistory: [],
            dictionaryTerms: [],
            invocationMode: .ambientAuto,
            wasExplicitlySummoned: false,
            hasVisionSnapshot: true
        )
        XCTAssertTrue(samplePayload.userPrompt.contains("Read any visible agent questions"))
        let reqData = StargateService.encodeChatRequestJSON(
            model: "deepseek-v4.1-flash",
            payload: samplePayload,
            windowSnapshot: nil
        )
        let reqJSON = try XCTUnwrap(JSONSerialization.jsonObject(with: reqData) as? [String: Any])
        XCTAssertEqual(reqJSON["max_tokens"] as? Int, 4096)

        // Verify long rewritten text expands side-by-side layout height dynamically beyond compact height
        let longRewrite = Array(repeating: "Hey my bro, this is a rich multi-line rewritten paragraph that wraps across the half-width side-by-side card.", count: 8).joined(separator: "\n\n")
        let tallLayout = StargateHUDLayoutHelper.computeLayout(
            transcript: longRewrite,
            rawReferenceText: "short raw note",
            finalTextIsNil: false,
            isEditing: false,
            stargatePhase: .ready(
                model: "deepseek-v4.1-flash",
                nodeHeader: nil,
                latencySeconds: 1.5,
                tokensPerSecond: 90,
                promptTokens: 800,
                cachedPromptTokens: 512,
                visionSnapshotKB: nil,
                note: "Expanded with upbeat tone",
                upgradedText: longRewrite,
                reasoningTrace: "",
                activeChoice: .upgraded,
                flightLogID: nil
            ),
            isReasoningExpanded: false,
            available: CGSize(width: 1512, height: 982)
        )
        XCTAssertGreaterThan(tallLayout.size.height, 480)

        // Verify huge streaming thinking trace NEVER blows up the window larger than the Raw text,
        // and only resizes once `.ready` arrives with the final refined text!
        let hugeThinking = Array(repeating: "Reasoning step analyzing phrasing and tone...", count: 40).joined(separator: "\n")
        let runningLayout = StargateHUDLayoutHelper.computeLayout(
            transcript: "short raw note",
            rawReferenceText: "short raw note",
            finalTextIsNil: false,
            isEditing: false,
            stargatePhase: .running(
                explicit: false,
                phase: .thinking,
                model: "deepseek-v4.1-flash",
                note: "",
                partialText: "",
                reasoningTrace: hugeThinking,
                tokensPerSecond: 95,
                visionSnapshotKB: nil
            ),
            isReasoningExpanded: false,
            available: CGSize(width: 1512, height: 982)
        )
        XCTAssertLessThanOrEqual(runningLayout.size.height, 360)
        XCTAssertGreaterThan(tallLayout.size.height, runningLayout.size.height + 120)

        let readyPhase = StargateHUDPhase.ready(
            model: "deepseek-v4.1-flash",
            nodeHeader: "local-node-1",
            latencySeconds: 1.8,
            tokensPerSecond: 49.5,
            promptTokens: 1280,
            cachedPromptTokens: 1024,
            visionSnapshotKB: 184,
            note: "Sharpened architecture prompt",
            upgradedText: "1. First full paragraph that never clips.\n\n2. Second full paragraph inside a roomy 960pt side-by-side ScrollView.",
            reasoningTrace: "Inspecting active window and prior workspace history...",
            activeChoice: .upgraded,
            flightLogID: UUID()
        )
        let view = FloatingRecorderView(
            status: .success,
            audioLevel: 0,
            recordingStartedAt: nil,
            finalText: "1. First full paragraph that never clips.\n\n2. Second full paragraph inside a roomy 960pt side-by-side ScrollView.",
            stargatePhase: readyPhase,
            rawReferenceText: "uh first paragraph and second paragraph",
            isReasoningExpanded: true,
            onPrimaryAction: {},
            onDismiss: {}
        )
        let hosting = NSHostingView(rootView: view)
        hosting.frame = CGRect(x: 0, y: 0, width: 960, height: 520)
        hosting.layoutSubtreeIfNeeded()
        XCTAssertGreaterThanOrEqual(hosting.fittingSize.width, 920)
    }

    @MainActor
    func testDictatorOnboardingAndPasteShortcutInvariants() throws {
        XCTAssertEqual(SetupPermissions.keyboardAccessChanged.rawValue, "Dictator.keyboardAccessChanged")
        XCTAssertTrue(SetupPermissions.restartNote.contains("Dictator"))
        XCTAssertFalse(SetupPermissions.restartNote.contains("ScribeKitt"))

        let cmdV = try XCTUnwrap(NSEvent.keyEvent(
            with: .keyDown,
            location: .zero,
            modifierFlags: [.command],
            timestamp: 1.0,
            windowNumber: 0,
            context: nil,
            characters: "v",
            charactersIgnoringModifiers: "v",
            isARepeat: false,
            keyCode: 9
        ))
        XCTAssertTrue(KeyboardEventHandler.isPasteShortcut(cmdV))

        let ctrlCmdV = try XCTUnwrap(NSEvent.keyEvent(
            with: .keyDown,
            location: .zero,
            modifierFlags: [.command, .control],
            timestamp: 1.1,
            windowNumber: 0,
            context: nil,
            characters: "v",
            charactersIgnoringModifiers: "v",
            isARepeat: false,
            keyCode: 9
        ))
        XCTAssertFalse(KeyboardEventHandler.isPasteShortcut(ctrlCmdV))

        // Verify cancelled/unpasted dictation pruning and expired history pruning in StargateStore
        let suiteName = "DictatorMemoryPruneTests.\(UUID().uuidString)"
        let testDefaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { testDefaults.removePersistentDomain(forName: suiteName) }
        testDefaults.set(45, forKey: AppDefaults.Keys.stargateWindowMinutes)

        let store = StargateStore(testStorageURL: nil, defaults: testDefaults)
        let baseNow = Date()
        let staleID = store.recordCompletedDictation(
            rawText: "Old note from three hours ago",
            target: nil,
            timestamp: baseNow.addingTimeInterval(-180 * 60)
        )
        let freshID = store.recordCompletedDictation(
            rawText: "Fresh note just now",
            target: nil,
            timestamp: baseNow
        )
        XCTAssertFalse(store.contextHistory.contains(where: { $0.id == staleID }))
        XCTAssertTrue(store.contextHistory.contains(where: { $0.id == freshID }))

        // Simulating Esc / abort before paste removes the unpasted dictation from context memory
        store.removeDictationContext(id: freshID)
        XCTAssertTrue(store.contextHistory.isEmpty)
    }
}
