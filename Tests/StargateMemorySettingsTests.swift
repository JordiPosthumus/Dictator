import XCTest
@testable import Dictator

final class StargateMemorySettingsTests: XCTestCase {
    private func makeDefaults() throws -> (UserDefaults, String) {
        let suiteName = "DictatorMemorySettingsTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defaults.removePersistentDomain(forName: suiteName)
        return (defaults, suiteName)
    }

    func testMemoryDefaultsAndValidation() throws {
        let (defaults, suiteName) = try makeDefaults()
        defer { defaults.removePersistentDomain(forName: suiteName) }

        XCTAssertEqual(AppDefaults.stargateWindowMinutes(in: defaults), 45)
        XCTAssertEqual(AppDefaults.stargateHistoryTurns(in: defaults), 12)
        XCTAssertEqual(AppDefaults.stargateHistoryWordBudget(forTurns: 12), 1_200)
        XCTAssertEqual(AppDefaults.stargateHistoryWordBudget(forTurns: 20), 2_000)
        XCTAssertEqual(AppDefaults.stargateHistoryWordBudget(forTurns: 40), 4_000)
        XCTAssertEqual(AppDefaults.stargateHistoryWordBudget(forTurns: 4), 1_200)

        defaults.set(360, forKey: AppDefaults.Keys.stargateWindowMinutes)
        defaults.set(40, forKey: AppDefaults.Keys.stargateHistoryTurns)
        XCTAssertEqual(AppDefaults.stargateWindowMinutes(in: defaults), 360)
        XCTAssertEqual(AppDefaults.stargateHistoryTurns(in: defaults), 40)

        // Values a picker cannot represent fall back to the documented defaults.
        defaults.set(120, forKey: AppDefaults.Keys.stargateWindowMinutes)
        defaults.set(17, forKey: AppDefaults.Keys.stargateHistoryTurns)
        XCTAssertEqual(AppDefaults.stargateWindowMinutes(in: defaults), 45)
        XCTAssertEqual(AppDefaults.stargateHistoryTurns(in: defaults), 12)
    }

    func testRegisteredDefaultsIncludeMemoryTurns() throws {
        let (defaults, suiteName) = try makeDefaults()
        defer { defaults.removePersistentDomain(forName: suiteName) }

        defaults.register(defaults: [AppDefaults.Keys.stargateHistoryTurns: 12])
        AppDefaults.register(using: defaults)

        XCTAssertEqual(AppDefaults.stargateHistoryTurns(in: defaults), 12)
        XCTAssertEqual(AppDefaults.stargateWindowMinutes(in: defaults), 45)
    }

    func testWideningWindowAndTurnsIncludesMoreSameWorkspaceHistory() {
        let now = Date(timeIntervalSince1970: 1_800_000_000) // divisible by the 15-minute cutoff epoch
        let target = DictationTarget(
            appName: "Safari",
            bundleIdentifier: "com.apple.Safari",
            processID: 1374,
            windowID: 138,
            windowTitle: "Dictator — DSH Local Build"
        )
        let history = (1...20).map { turn in
            StargateContextItem(
                id: UUID(),
                timestamp: now.addingTimeInterval(-Double(turn * 5) * 60),
                rawText: "Workspace history turn \(turn) about the co-author memory.",
                acceptedUpgradeText: nil,
                target: target
            )
        }

        func prompt(windowMinutes: Int, turns: Int) -> StargatePromptPayload {
            StargateContextOrganizer.buildPrompt(
                newDictation: "Continue from the recent turns.",
                activeTarget: target,
                recentHistory: history,
                dictionaryTerms: [],
                invocationMode: .ambientAuto,
                wasExplicitlySummoned: false,
                windowMinutes: windowMinutes,
                maxHistoryItems: turns,
                maxTotalHistoryWords: AppDefaults.stargateHistoryWordBudget(forTurns: turns),
                now: now
            )
        }

        let standard = prompt(windowMinutes: 45, turns: 12)
        XCTAssertEqual(standard.includedSameTargetCount, 9)
        XCTAssertFalse(standard.userPrompt.contains("Workspace history turn 20"))

        let expanded = prompt(windowMinutes: 360, turns: 40)
        XCTAssertEqual(expanded.includedSameTargetCount, 20)
        XCTAssertTrue(expanded.userPrompt.contains("Workspace history turn 20"))
        XCTAssertTrue(expanded.userPrompt.contains("Workspace history turn 1"))
    }

    @MainActor
    func testExtendedWindowRetainsLongerContextInStore() throws {
        let (defaults, suiteName) = try makeDefaults()
        defer { defaults.removePersistentDomain(forName: suiteName) }
        defaults.set(360, forKey: AppDefaults.Keys.stargateWindowMinutes)

        let store = StargateStore(testStorageURL: nil, defaults: defaults)
        let base = Date()
        let threeHoursAgo = store.recordCompletedDictation(
            rawText: "Context from three hours ago.",
            target: nil,
            timestamp: base.addingTimeInterval(-180 * 60)
        )
        store.recordCompletedDictation(rawText: "Current turn.", target: nil, timestamp: base)

        XCTAssertTrue(
            store.contextHistory.contains(where: { $0.id == threeHoursAgo }),
            "A six-hour window must also extend how long stored context survives"
        )
    }

    @MainActor
    func testBusyMultiAppSessionCanStillFillAFortyTurnWorkspace() throws {
        let (defaults, suiteName) = try makeDefaults()
        defer { defaults.removePersistentDomain(forName: suiteName) }
        defaults.set(360, forKey: AppDefaults.Keys.stargateWindowMinutes)
        defaults.set(40, forKey: AppDefaults.Keys.stargateHistoryTurns)

        let store = StargateStore(testStorageURL: nil, defaults: defaults)
        let focus = DictationTarget(appName: "Ghostty", bundleIdentifier: "com.mitchellh.ghostty", windowID: 7, windowTitle: "agent")
        let other = DictationTarget(appName: "Safari", bundleIdentifier: "com.apple.Safari", windowID: 9, windowTitle: "chat")
        let base = Date()
        // Three hours of interleaved dictation: one focus turn for every three elsewhere.
        for turn in 0..<160 {
            store.recordCompletedDictation(
                rawText: "Turn \(turn)",
                target: turn % 4 == 0 ? focus : other,
                timestamp: base.addingTimeInterval(Double(turn - 160) * 60)
            )
        }
        let focusTurns = store.contextHistory.filter { $0.target?.bucketKey == focus.bucketKey }
        XCTAssertEqual(focusTurns.count, 40, "The global cap must not starve one workspace of its configured turns")
    }
}
