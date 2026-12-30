import Foundation

/// In-memory snapshot of exactly what the current Stargate request was built from.
///
/// Deliberately not `Codable`: the window screenshot may contain sensitive on-screen content,
/// so it lives only for this run and is never written to preferences or Flight Logs. The
/// prompt strings are the same immutable payload handed to `StargateService`.
internal struct StargateRequestInspection: Identifiable, Equatable {
    let id: UUID
    let createdAt: Date
    let requestedModel: String
    let modeLabel: String
    let targetBreadcrumb: String
    let systemPrompt: String
    let userPrompt: String
    let screenshotJPEGData: Data?
    let screenshotWindowTitle: String?
    let screenshotWidth: Int
    let screenshotHeight: Int
    let visionSwitchOn: Bool
    var screenshotIncluded: Bool
    var screenshotFallbackNote: String?
    var logID: UUID?

    init(
        requestedModel: String,
        modeLabel: String,
        targetBreadcrumb: String,
        systemPrompt: String,
        userPrompt: String,
        windowSnapshot: ActiveWindowSnapshot?,
        visionSwitchOn: Bool
    ) {
        self.id = UUID()
        self.createdAt = Date()
        self.requestedModel = requestedModel
        self.modeLabel = modeLabel
        self.targetBreadcrumb = targetBreadcrumb
        self.systemPrompt = systemPrompt
        self.userPrompt = userPrompt
        self.screenshotJPEGData = windowSnapshot?.jpegData
        self.screenshotWindowTitle = windowSnapshot?.windowTitle
        self.screenshotWidth = windowSnapshot?.width ?? 0
        self.screenshotHeight = windowSnapshot?.height ?? 0
        self.visionSwitchOn = visionSwitchOn
        self.screenshotIncluded = windowSnapshot != nil
        self.screenshotFallbackNote = nil
        self.logID = nil
    }

    var screenshotKB: Int {
        guard let screenshotJPEGData else { return 0 }
        return max(1, (screenshotJPEGData.count + 512) / 1024)
    }

    var hasScreenshot: Bool {
        screenshotIncluded && screenshotJPEGData != nil
    }
}
