import Combine
import Foundation
import os.log

internal enum StargateOutcome: String, Codable, Equatable, Sendable {
    case accepted
    case keptRaw
    case noChange
    case cancelled
    case failed

    var badgeTitle: String {
        switch self {
        case .accepted: return "SELECTED ✦"
        case .keptRaw: return "RAW USED"
        case .noChange: return "ALREADY CRISP"
        case .cancelled: return "CANCELLED"
        case .failed: return "ERROR"
        }
    }
}

internal struct StargateFlightLogEntry: Codable, Equatable, Identifiable, Sendable {
    let id: UUID
    let dictationContextID: UUID?
    let timestamp: Date
    let wasSummoned: Bool
    let requestedModel: String
    let respondedModel: String
    let nodeHeader: String?
    let latencySeconds: TimeInterval
    var tokensPerSecond: Double = 0
    var promptTokens: Int = 0
    var cachedPromptTokens: Int = 0
    var hadVisionSnapshot: Bool = false
    var visionSnapshotKB: Int = 0
    let targetBreadcrumb: String
    let rawDictation: String
    let note: String
    let upgradedText: String
    let reasoningTrace: String
    let systemPrompt: String
    let userPrompt: String
    var outcome: StargateOutcome
    var errorMessage: String?

    var cacheHitPercentage: Int? {
        guard promptTokens > 0 else { return nil }
        return Int((Double(cachedPromptTokens) / Double(promptTokens) * 100.0).rounded())
    }
}

internal struct StargateModelScorecard: Equatable, Identifiable, Sendable {
    var id: String { modelID }
    let modelID: String
    let suggestedCount: Int
    let acceptedCount: Int
    let averageLatencySeconds: TimeInterval

    var acceptanceRate: Double {
        guard suggestedCount > 0 else { return 0 }
        return Double(acceptedCount) / Double(suggestedCount)
    }
}

@MainActor
internal final class StargateStore: ObservableObject {
    static let shared = StargateStore()

    enum ConnectionState: Equatable {
        case idle
        case checking
        case online(modelCount: Int)
        case offline(String)
    }

    @Published private(set) var contextHistory: [StargateContextItem] = []
    @Published private(set) var flightLog: [StargateFlightLogEntry] = []
    @Published private(set) var availableModels: [StargateRemoteModel] = []
    @Published private(set) var connectionState: ConnectionState = .idle
    @Published var selectedFlightLogID: UUID?

    private let storageURL: URL?
    private let service: StargateService
    private let defaults: UserDefaults
    private var rotationCursor: Int = 0
    /// Global safety ceiling across ALL apps and windows. Context is primarily bounded by the
    /// time-based prune below; this only needs to be large enough that a busy multi-app session
    /// can still fill one workspace's configured turn limit (up to 40) inside its window.
    private let maxContextItems = 240
    private let maxFlightLogItems = 40
    private let logger = Logger(subsystem: AppBrand.bundleIdentifier, category: "StargateStore")

    private struct PersistedPayload: Codable {
        var contextHistory: [StargateContextItem]
        var flightLog: [StargateFlightLogEntry]
        var rotationCursor: Int
    }

    init(
        storageURL: URL? = StargateStore.defaultStorageURL(),
        service: StargateService = StargateService(),
        defaults: UserDefaults = .standard
    ) {
        self.storageURL = AppEnvironment.isRunningTests ? nil : storageURL
        self.service = service
        self.defaults = defaults
        loadFromDisk()
    }

    init(
        testStorageURL: URL?,
        service: StargateService = StargateService(),
        defaults: UserDefaults = .standard
    ) {
        self.storageURL = testStorageURL
        self.service = service
        self.defaults = defaults
        loadFromDisk()
    }

    nonisolated static func defaultStorageURL() -> URL? {
        if let dir = try? HistoryStore.supportDirectory() {
            return dir.appendingPathComponent("dictator_state.json")
        }
        return nil
    }

    // MARK: - Live Model Discovery & Selection

    func refreshModels() async {
        let baseURL = defaults.string(forKey: AppDefaults.Keys.stargateBaseURL) ?? AppDefaults.defaultStargateBaseURL
        connectionState = .checking
        do {
            let models = try await service.fetchModels(baseURL: baseURL)
            availableModels = models
            connectionState = .online(modelCount: models.count)
        } catch {
            connectionState = .offline(error.localizedDescription)
        }
    }

    func markOnlineIfIdle(respondedModel: String) {
        if case .online = connectionState { return }
        if !availableModels.isEmpty {
            connectionState = .online(modelCount: availableModels.count)
        } else if !respondedModel.isEmpty {
            connectionState = .online(modelCount: 1)
        }
    }

    func markOffline(_ reason: String) {
        connectionState = .offline(reason)
    }

    func nextModelToRequest() -> String {
        let configured = defaults.string(forKey: AppDefaults.Keys.stargateSelectedModel)
            ?? AppDefaults.defaultStargateModel

        if configured == AppDefaults.rotateHeavyModelsID {
            let pool = StargateService.distinctHeavyModels(from: availableModels)
            guard !pool.isEmpty else { return AppDefaults.defaultStargateModel }
            let chosen = pool[rotationCursor % pool.count]
            rotationCursor = (rotationCursor + 1) % max(1, pool.count)
            saveToDisk()
            return chosen
        }

        if !availableModels.isEmpty,
           !availableModels.contains(where: { $0.id == configured }) {
            return StargateService.distinctHeavyModels(from: availableModels).first
                ?? availableModels.first?.id
                ?? configured
        }
        return configured
    }

    // MARK: - Dictation Context Trail

    @discardableResult
    func recordCompletedDictation(
        rawText: String,
        target: DictationTarget?,
        timestamp: Date = Date()
    ) -> UUID {
        pruneExpiredContext(now: timestamp)
        let id = UUID()
        let item = StargateContextItem(
            id: id,
            timestamp: timestamp,
            rawText: SecretScrubber.scrub(rawText),
            acceptedUpgradeText: nil,
            target: target
        )
        contextHistory.append(item)
        if contextHistory.count > maxContextItems {
            contextHistory.removeFirst(contextHistory.count - maxContextItems)
        }
        saveToDisk()
        return id
    }

    func removeDictationContext(id: UUID?) {
        guard let id else { return }
        let before = contextHistory.count
        contextHistory.removeAll { $0.id == id }
        if contextHistory.count != before {
            saveToDisk()
        }
    }

    func pruneExpiredContext(now: Date = Date()) {
        let configuredMinutes = AppDefaults.stargateWindowMinutes(in: defaults)
        let retentionSeconds = TimeInterval(max(configuredMinutes, 90) * 60)
        let cutoff = now.addingTimeInterval(-retentionSeconds)
        contextHistory.removeAll { $0.timestamp < cutoff }
    }

    func updateAcceptedTextForContext(id: UUID?, acceptedText: String?) {
        guard let id, let idx = contextHistory.firstIndex(where: { $0.id == id }) else { return }
        contextHistory[idx].acceptedUpgradeText = SecretScrubber.scrubOptional(acceptedText)
        saveToDisk()
    }

    // MARK: - Flight Log & Scorecards

    @discardableResult
    func recordFlightLog(_ entry: StargateFlightLogEntry) -> UUID {
        flightLog.insert(entry, at: 0)
        if flightLog.count > maxFlightLogItems {
            flightLog.removeLast(flightLog.count - maxFlightLogItems)
        }
        if selectedFlightLogID == nil {
            selectedFlightLogID = entry.id
        }
        saveToDisk()
        return entry.id
    }

    func setOutcome(for entryID: UUID, outcome: StargateOutcome) {
        guard let idx = flightLog.firstIndex(where: { $0.id == entryID }) else { return }
        if flightLog[idx].outcome == .noChange { return }
        flightLog[idx].outcome = outcome
        let entry = flightLog[idx]
        if outcome == .accepted {
            updateAcceptedTextForContext(id: entry.dictationContextID, acceptedText: entry.upgradedText)
        } else if outcome == .keptRaw {
            updateAcceptedTextForContext(id: entry.dictationContextID, acceptedText: nil)
        }
        saveToDisk()
    }

    func clearFlightLog() {
        flightLog.removeAll()
        contextHistory.removeAll()
        selectedFlightLogID = nil
        saveToDisk()
    }

    var modelScorecards: [StargateModelScorecard] {
        var buckets: [String: (suggested: Int, accepted: Int, totalLatency: TimeInterval)] = [:]
        for entry in flightLog {
            guard entry.outcome == .accepted || entry.outcome == .keptRaw else { continue }
            var current = buckets[entry.respondedModel] ?? (0, 0, 0)
            current.suggested += 1
            if entry.outcome == .accepted { current.accepted += 1 }
            current.totalLatency += entry.latencySeconds
            buckets[entry.respondedModel] = current
        }
        return buckets.map { modelID, stats in
            StargateModelScorecard(
                modelID: modelID,
                suggestedCount: stats.suggested,
                acceptedCount: stats.accepted,
                averageLatencySeconds: stats.suggested > 0 ? stats.totalLatency / Double(stats.suggested) : 0
            )
        }
        .sorted { lhs, rhs in
            if lhs.acceptanceRate != rhs.acceptanceRate { return lhs.acceptanceRate > rhs.acceptanceRate }
            return lhs.suggestedCount > rhs.suggestedCount
        }
    }

    // MARK: - Persistence (`0600` & History-Toggle Respecting)

    private func loadFromDisk() {
        guard let url = storageURL,
              let data = try? Data(contentsOf: url),
              let decoded = try? JSONDecoder().decode(PersistedPayload.self, from: data) else {
            return
        }
        self.contextHistory = decoded.contextHistory
        self.flightLog = decoded.flightLog
        self.rotationCursor = decoded.rotationCursor
        self.selectedFlightLogID = decoded.flightLog.first?.id
        pruneExpiredContext()
    }

    private func saveToDisk() {
        guard let url = storageURL else { return }
        let historyEnabled = defaults.object(forKey: AppDefaults.Keys.transcriptionHistoryEnabled) as? Bool ?? true
        if !historyEnabled {
            try? FileManager.default.removeItem(at: url)
            return
        }
        let payload = PersistedPayload(
            contextHistory: contextHistory,
            flightLog: flightLog,
            rotationCursor: rotationCursor
        )
        do {
            let data = try JSONEncoder().encode(payload)
            try data.write(to: url, options: .atomic)
            try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
        } catch {
            logger.error("Failed to persist Dictator Stargate state")
        }
    }
}
