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

        // Two concurrent Antigravity conversations inside the EXACT SAME project MUST stay strictly air-gapped!
        let sessionA = DictationTarget(
            appName: "Antigravity",
            bundleIdentifier: "com.google.antigravity",
            windowID: 128,
            windowTitle: "Scribe Kit App Check - Au..."
        )
        let sessionB = DictationTarget(
            appName: "Antigravity",
            bundleIdentifier: "com.google.antigravity",
            windowID: 128,
            windowTitle: "Thermometer UI Check - Au..."
        )
        let singleWordSession1 = DictationTarget(
            appName: "Antigravity",
            bundleIdentifier: "com.google.antigravity",
            windowID: 128,
            windowTitle: "Looper - shared-project"
        )
        let singleWordSession2 = DictationTarget(
            appName: "Antigravity",
            bundleIdentifier: "com.google.antigravity",
            windowID: 128,
            windowTitle: "Flipper - shared-project"
        )
        XCTAssertNotEqual(sessionA.bucketKey, sessionB.bucketKey)
        XCTAssertNotEqual(singleWordSession1.bucketKey, singleWordSession2.bucketKey)

        // Even two separate side-by-side OS windows with identically truncated 28-char titles or "New Conversation" stay air-gapped by windowID!
        let truncatedWin1 = DictationTarget(
            appName: "Antigravity",
            bundleIdentifier: "com.google.antigravity",
            windowID: 128,
            windowTitle: "Long Benchmark Run Alpha..."
        )
        let truncatedWin2 = DictationTarget(
            appName: "Antigravity",
            bundleIdentifier: "com.google.antigravity",
            windowID: 402,
            windowTitle: "Long Benchmark Run Alpha..."
        )
        XCTAssertNotEqual(truncatedWin1.bucketKey, truncatedWin2.bucketKey)

        // Two separate OS windows open on `.swift` files in the SAME repo ALSO stay strictly air-gapped by windowID,
        // while file-hopping inside the SAME OS window (`windowID: 128`) shares the window's workspace memory!
        let sameWinFile1 = DictationTarget(
            appName: "Antigravity",
            bundleIdentifier: "com.google.antigravity",
            windowID: 128,
            windowTitle: "ContentView.swift — Dictator"
        )
        let sameWinFile2 = DictationTarget(
            appName: "Antigravity",
            bundleIdentifier: "com.google.antigravity",
            windowID: 128,
            windowTitle: "StargateStore.swift — Dictator"
        )
        let separateWinFile = DictationTarget(
            appName: "Antigravity",
            bundleIdentifier: "com.google.antigravity",
            windowID: 402,
            windowTitle: "StargateStore.swift — Dictator"
        )
        XCTAssertEqual(sameWinFile1.bucketKey, sameWinFile2.bucketKey)
        XCTAssertNotEqual(sameWinFile2.bucketKey, separateWinFile.bucketKey)

        // Prove zero prompt cross-pollution when switching back and forth between Session A and Session B in the same repo
        let baseNow = Date(timeIntervalSince1970: 1_800_010_000)
        let interleavedSameProjectHistory: [StargateContextItem] = [
            StargateContextItem(
                id: UUID(),
                timestamp: baseNow.addingTimeInterval(-120),
                rawText: "SECRET_SESSION_A_TOPIC: Redesigning the menu bar moustache icon.",
                acceptedUpgradeText: nil,
                target: sessionA
            ),
            StargateContextItem(
                id: UUID(),
                timestamp: baseNow.addingTimeInterval(-60),
                rawText: "SESSION_B_TOPIC: Tuning audio buffer ring latency.",
                acceptedUpgradeText: nil,
                target: sessionB
            )
        ]
        let promptInB = StargateContextOrganizer.buildPrompt(
            newDictation: "Now check the buffer underrun counter.",
            activeTarget: sessionB,
            recentHistory: interleavedSameProjectHistory,
            dictionaryTerms: ["Dictator"],
            invocationMode: .ambientAuto,
            wasExplicitlySummoned: false,
            hasVisionSnapshot: true,
            now: baseNow
        )
        XCTAssertEqual(promptInB.includedSameTargetCount, 1)
        XCTAssertEqual(promptInB.includedOtherWorkspaceCount, 0)
        XCTAssertTrue(promptInB.userPrompt.contains("SESSION_B_TOPIC"))
        XCTAssertFalse(promptInB.userPrompt.contains("SECRET_SESSION_A_TOPIC"), "Concurrent session in same repo must NEVER leak into active session!")
        XCTAssertTrue(promptInB.userPrompt.contains("SPLIT-PANE AIR-GAP"))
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

        let envrcDirtyWindow = DictationTarget(
            appName: "Ghostty",
            bundleIdentifier: "com.mitchellh.ghostty",
            windowTitle: "nvim .envrc:14"
        )
        XCTAssertTrue(envrcDirtyWindow.isVisionAndFieldMuted)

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

    func testStreamingRequestLeavesOutputLengthUncappedAndHasNoPracticalTimeout() throws {
        let payload = StargatePromptPayload(
            systemPrompt: "sys",
            userPrompt: "write a long, thorough answer",
            targetBreadcrumb: "App",
            includedSameTargetCount: 0,
            includedOtherWorkspaceCount: 0,
            includedDictionaryTermsCount: 0
        )
        let endpoint = try StargateService.makeURL(
            baseURL: "http://127.0.0.1:30000/v1",
            path: "chat/completions"
        )
        let request = StargateService.makeStreamingRequest(
            endpoint: endpoint,
            model: "deepseek-v4.1-flash",
            payload: payload,
            windowSnapshot: nil,
            apiKey: "test-key",
            affinityID: "test-affinity"
        )
        let body = try XCTUnwrap(request.httpBody)
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: body) as? [String: Any])

        XCTAssertNil(json["max_tokens"], "Omitting max_tokens lets the model/server choose output length")
        XCTAssertNil(json["max_completion_tokens"], "No alternate completion cap either")
        XCTAssertEqual(json["stream"] as? Bool, true)
        XCTAssertEqual(json["model"] as? String, "deepseek-v4.1-flash")
        XCTAssertNotNil(json["stream_options"])

        XCTAssertEqual(request.httpMethod, "POST")
        XCTAssertEqual(request.value(forHTTPHeaderField: "Accept"), "text/event-stream")
        XCTAssertEqual(request.value(forHTTPHeaderField: "Content-Type"), "application/json")
        XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer test-key")
        XCTAssertEqual(request.value(forHTTPHeaderField: "x-ds4-affinity"), "test-affinity")
        XCTAssertEqual(request.timeoutInterval, StargateService.unboundedRequestTimeout)
        XCTAssertGreaterThan(request.timeoutInterval, 10 * 365 * 24 * 60 * 60, "No practical thinking timeout")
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

        // Verify system prompt explicitly protects upbeat warmth, outbound-only role fence, 3-Gear product engine, and zero-nanny restraint
        let sysPrompt = StargateContextOrganizer.buildStaticSystemPrompt(customGuidance: "")
        XCTAssertTrue(sysPrompt.contains("OUTBOUND EDITOR ONLY: NEVER ANSWER, FULFILL, OR EXECUTE THE REQUEST YOURSELF"))
        XCTAssertTrue(sysPrompt.contains("PRESERVE WARMTH, POSITIVITY & CAMARADERIE"))
        XCTAssertTrue(sysPrompt.contains("my bro"))
        XCTAssertTrue(sysPrompt.contains("ZERO NANNY GUARDRAILS, ZERO INVENTED SPECS, ZERO STALE HISTORY"))
        XCTAssertTrue(sysPrompt.contains("NEVER PARROT STALE HISTORY"))
        XCTAssertFalse(sysPrompt.contains("Oversight Radar"))
        XCTAssertTrue(sysPrompt.contains("GEAR 1: CRUISE"))
        XCTAssertTrue(sysPrompt.contains("GEAR 2: CO-PILOT"))
        XCTAssertTrue(sysPrompt.contains("GEAR 3: LAUNCHPAD"))
        XCTAssertTrue(sysPrompt.contains("TARGET RECIPIENT GATE"))
        XCTAssertTrue(sysPrompt.contains("TOPIC PIVOT → GEAR 3"))
        XCTAssertTrue(sysPrompt.contains("COLD-START CONTINUATION → GEAR 1 or 2"))
        XCTAssertTrue(sysPrompt.contains("Interactive Grill-Me Closing"))
        XCTAssertTrue(sysPrompt.contains("grill-me"))
        XCTAssertFalse(sysPrompt.contains("—"), "The static system prompt should not model em-dash style")

        // Verify Gear badge parsing (including combined `[NOTE: Gear 1 · NO_CHANGE]`) and uncapped CoT headroom
        let combinedNoChange = StargateContextOrganizer.parseModelOutput("[NOTE: Gear 1 · NO_CHANGE]")
        XCTAssertTrue(combinedNoChange.isNoChange)
        XCTAssertTrue(combinedNoChange.upgradedText.isEmpty)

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
        XCTAssertTrue(samplePayload.userPrompt.contains("Read visible agent questions"))
        let reqData = StargateService.encodeChatRequestJSON(
            model: "deepseek-v4.1-flash",
            payload: samplePayload,
            windowSnapshot: nil
        )
        let reqJSON = try XCTUnwrap(JSONSerialization.jsonObject(with: reqData) as? [String: Any])
        XCTAssertNil(reqJSON["max_tokens"], "Dictator must not cap how much the model can think or write")
        XCTAssertNil(reqJSON["max_completion_tokens"])

        // Verify 3-Level Spiciness Thermometer classification & locked 1040pt side-by-side frame across ALL 3 states (including NO EDITS!)
        let rawSample = "Sounds good my bro, let's check the audio research loop strategy before tonight."
        XCTAssertEqual(
            StargateEditSpiciness.classify(rawText: rawSample, upgradedText: rawSample, note: "No edits needed", isNoChange: true),
            .noEdits
        )
        XCTAssertEqual(
            StargateEditSpiciness.classify(
                rawText: "Make sure no PI leaks into the logs my bro.",
                upgradedText: "Make sure no PII leaks into the logs, my bro.",
                note: "Gear 1 · Fixed PI → PII",
                isNoChange: false
            ),
            .modest
        )
        // Short contractions & pure filler trimming must stay Modest (never false-trigger Spicy)
        XCTAssertEqual(
            StargateEditSpiciness.classify(
                rawText: "Its grill me",
                upgradedText: "It's a grill-me.",
                note: "Gear 1 · Polished typos",
                isNoChange: false
            ),
            .modest
        )
        XCTAssertEqual(
            StargateEditSpiciness.classify(
                rawText: "Um uh wait yeah push it",
                upgradedText: "Yeah, push it.",
                note: "Gear 1 · Stripped stumbles",
                isNoChange: false
            ),
            .modest
        )
        // Injecting a new clarification question onto an existing statement must elevate to Spicy
        let fiftyWordBase = Array(repeating: "We want automatic audio recording cleanup in HistoryStore so local disks stay tidy.", count: 4).joined(separator: " ")
        XCTAssertEqual(
            StargateEditSpiciness.classify(
                rawText: fiftyWordBase,
                upgradedText: fiftyWordBase + " Before changing code, please confirm whether we should prune by age or total folder size?",
                note: "Gear 2 · Added retention check",
                isNoChange: false
            ),
            .spicy
        )
        let spicySample = """
        Hey man, fresh idea! Let's design a browser-based co-op wave survival game.

        - Core loop & feel: punchy knockback, hit-stop, and readable wave escalation.
        - Drop-in co-op: safe mid-match spawns and host-drop recovery.
        - Quick-link stack: zero-install browser link for friends.

        Before writing code, grill me 1–2 short questions at a time on open design choices.
        """
        XCTAssertEqual(
            StargateEditSpiciness.classify(
                rawText: "Hey man fresh idea let's design a browser co-op wave survival game.",
                upgradedText: spicySample,
                note: "Gear 3 · Vision pillars + grill-me",
                isNoChange: false
            ),
            .spicy
        )

        let screenAvail = CGSize(width: 1512, height: 982)
        let noChangePhase = StargateHUDPhase.noChange(model: "deepseek-v4.1-flash", latencySeconds: 0.7, flightLogID: nil)
        let noEditsReadyPhase = StargateHUDPhase.ready(
            model: "deepseek-v4.1-flash",
            nodeHeader: "local-node-1",
            latencySeconds: 0.7,
            tokensPerSecond: 110,
            promptTokens: 1500,
            cachedPromptTokens: 1280,
            visionSnapshotKB: 120,
            note: "No edits needed: exact spoken words",
            upgradedText: rawSample,
            reasoningTrace: "Already crisp.",
            activeChoice: .upgraded,
            flightLogID: nil
        )
        let modestReadyPhase = StargateHUDPhase.ready(
            model: "deepseek-v4.1-flash",
            nodeHeader: "local-node-1",
            latencySeconds: 1.9,
            tokensPerSecond: 115,
            promptTokens: 1600,
            cachedPromptTokens: 1280,
            visionSnapshotKB: 124,
            note: "Gear 2 · Polished phrasing & PII fix",
            upgradedText: "Sounds good, my bro — let's check the audio research loop strategy and PII log scrubbing before tonight.",
            reasoningTrace: "Gear 2 light polish.",
            activeChoice: .upgraded,
            flightLogID: nil
        )
        let spicyReadyPhase = StargateHUDPhase.ready(
            model: "deepseek-v4.1-flash",
            nodeHeader: "local-node-1",
            latencySeconds: 4.5,
            tokensPerSecond: 120,
            promptTokens: 1600,
            cachedPromptTokens: 1280,
            visionSnapshotKB: 130,
            note: "Gear 3 · Co-op pillars + interactive grill-me",
            upgradedText: spicySample,
            reasoningTrace: "Gear 3 blank-slate kickoff.",
            activeChoice: .upgraded,
            flightLogID: nil
        )

        let lNoChange = StargateHUDLayoutHelper.computeLayout(
            transcript: rawSample, rawReferenceText: rawSample, finalTextIsNil: false, isEditing: false,
            stargatePhase: noChangePhase, isReasoningExpanded: false, available: screenAvail
        )
        let lNoEdits = StargateHUDLayoutHelper.computeLayout(
            transcript: rawSample, rawReferenceText: rawSample, finalTextIsNil: false, isEditing: false,
            stargatePhase: noEditsReadyPhase, isReasoningExpanded: false, available: screenAvail
        )
        let lModest = StargateHUDLayoutHelper.computeLayout(
            transcript: "Sounds good, my bro — let's check the audio research loop strategy and PII log scrubbing before tonight.",
            rawReferenceText: rawSample, finalTextIsNil: false, isEditing: false,
            stargatePhase: modestReadyPhase, isReasoningExpanded: false, available: screenAvail
        )
        let lSpicy = StargateHUDLayoutHelper.computeLayout(
            transcript: spicySample, rawReferenceText: rawSample, finalTextIsNil: false, isEditing: false,
            stargatePhase: spicyReadyPhase, isReasoningExpanded: false, available: screenAvail
        )
        XCTAssertEqual(lNoChange.size.width, 1080, "NO_CHANGE must render in the exact same 1080pt side-by-side width")
        XCTAssertEqual(lNoEdits.size.width, 1080)
        XCTAssertEqual(lModest.size.width, 1080)
        XCTAssertEqual(lSpicy.size.width, 1080)

        // Optional PNG snapshot export for visual verification across all 3 thermometer states
        if let renderDir = ProcessInfo.processInfo.environment["DICTATOR_RENDER_DIR"], !renderDir.isEmpty {
            let dirURL = URL(fileURLWithPath: renderDir, isDirectory: true)
            try? FileManager.default.createDirectory(at: dirURL, withIntermediateDirectories: true)
            let states: [(String, String, StargateHUDPhase, CGSize)] = [
                ("1_no_edits.png", rawSample, noEditsReadyPhase, lNoEdits.size),
                ("2_modest_edits.png", "Sounds good, my bro — let's check the audio research loop strategy and PII log scrubbing before tonight.", modestReadyPhase, lModest.size),
                ("3_spicy_edits.png", spicySample, spicyReadyPhase, lSpicy.size)
            ]
            for (filename, activeTxt, phase, sz) in states {
                let hud = FloatingRecorderView(
                    status: .success,
                    audioLevel: 0,
                    finalText: activeTxt,
                    availableSize: screenAvail,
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
                let host = NSHostingView(rootView: hud)
                host.frame = CGRect(origin: .zero, size: sz)
                host.wantsLayer = true
                host.layoutSubtreeIfNeeded()
                if let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) {
                    host.cacheDisplay(in: host.bounds, to: rep)
                    if let png = rep.representation(using: .png, properties: [:]) {
                        try? png.write(to: dirURL.appendingPathComponent(filename))
                    }
                }
            }
        }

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

    func testNeuralFlowIntegratorContinuityUnderTokenBursts() {
        let integrator = NeuralFlowIntegrator()
        var t: TimeInterval = 820_293_264.0 // realistic huge macOS reference timestamp
        var chars = 0
        var prev = integrator.step(now: t, charCount: chars, tokensPerSecond: 0)

        // Simulate 120 frames at 60 FPS with irregular heavy SSE word bursts.
        for frame in 1...120 {
            t += 1.0 / 60.0
            if frame % 5 == 0 {
                chars += 27 // crosses modulo-29 boundaries repeatedly
            }
            let cur = integrator.step(now: t, charCount: chars, tokensPerSecond: 96)

            let dClock = cur.clock - prev.clock
            let dPulse = abs(cur.pulse - prev.pulse)

            XCTAssertGreaterThan(dClock, 0, "Flow clock must advance monotonically")
            XCTAssertLessThan(dClock, 0.04, "Flow clock must never leap discontinuously on token bursts")
            XCTAssertLessThan(dPulse, 0.12, "Word-frequency glow pulse must swell smoothly")
            prev = cur
        }
    }

    func testNeuralFlowIntegratorQuickensWithThroughput() {
        func advance(tokensPerSecond: Double) -> Double {
            let integrator = NeuralFlowIntegrator()
            var t: TimeInterval = 820_293_264.0
            var snapshot = integrator.step(now: t, charCount: 0, tokensPerSecond: tokensPerSecond)
            for _ in 0..<90 {
                t += 1.0 / 60.0
                snapshot = integrator.step(now: t, charCount: 0, tokensPerSecond: tokensPerSecond)
            }
            return snapshot.clock
        }

        let calm = advance(tokensPerSecond: 0)
        let streaming = advance(tokensPerSecond: 160)
        XCTAssertGreaterThan(calm, 0)
        XCTAssertGreaterThan(streaming, calm, "Live token throughput should smoothly quicken ridge flow")
    }
}
