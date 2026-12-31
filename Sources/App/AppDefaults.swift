import Foundation

internal enum AppDefaults {
    internal enum Keys {
        static let transcriptionProvider = "transcriptionProvider"
        static let selectedParakeetModel = "selectedParakeetModel"

        static let startAtLogin = "startAtLogin"
        static let playCompletionSound = "playCompletionSound"
        static let transcriptionHistoryEnabled = "transcriptionHistoryEnabled"
        static let transcriptionRetentionPeriod = "transcriptionRetentionPeriod"
        static let enableSmartPaste = "enableSmartPaste"
        static let immediateRecording = "immediateRecording"
        static let transcriptionStreaming = "transcriptionStreaming"
        static let addTrailingSpace = "addTrailingSpace"
        static let normalizeSpokenNumbers = "normalizeSpokenNumbers"
        static let localhostSTTEnabled = "localhostSTTEnabled"
        static let localhostSTTPort = "localhostSTTPort"
        static let localhostSTTOrigins = "localhostSTTOrigins"
        static let globalHotkey = "globalHotkey"
        static let autoBoostMicrophoneVolume = "autoBoostMicrophoneVolume"

        static let pressAndHoldEnabled = "pressAndHoldEnabled"
        static let pressAndHoldKeyIdentifier = "pressAndHoldKeyIdentifier"
        static let pressAndHoldMode = "pressAndHoldMode"

        static let stargateEnabled = "stargateEnabled"
        static let stargateMode = "stargateMode"
        static let stargateVisionEnabled = "stargateVisionEnabled"
        static let stargateMemoryEnabled = "stargateMemoryEnabled"
        static let stargateSuggestEnabled = "stargateSuggestEnabled"
        static let stargateCrossAppMemory = "stargateCrossAppMemory"
        static let stargateBaseURL = "stargateBaseURL"
        static let stargateSelectedModel = "stargateSelectedModel"
        static let stargateIncludeFieldDraft = "stargateIncludeFieldDraft"
        static let stargateWindowMinutes = "stargateWindowMinutes"
        static let stargateHistoryTurns = "stargateHistoryTurns"
        static let stargateAmbientMinWords = "stargateAmbientMinWords"
        static let stargateCustomGuidance = "stargateCustomGuidance"
    }

    internal static let defaultTranscriptionProvider: TranscriptionProvider = .parakeet
    internal static let defaultParakeetModel: ParakeetModel = .v2English
    internal static let defaultGlobalHotkey = "⌥⌃Q"
    internal static let defaultStargateBaseURL = "http://127.0.0.1:30000/v1"
    internal static let rotateHeavyModelsID = "__rotate_heavy__"
    internal static let defaultStargateModel = "deepseek-v4.1-flash"
    internal static let defaultStargateWindowMinutes = 45
    internal static let defaultStargateHistoryTurns = 12
    internal static let stargateWindowMinuteOptions = [15, 30, 45, 90, 180, 360]
    internal static let stargateHistoryTurnOptions = [12, 20, 30, 40]
    internal static let stargateHistoryMinimumWordBudget = 1_200
    internal static let stargateHistoryWordsPerTurn = 100

    internal static func streamingEnabled(in defaults: UserDefaults = .standard) -> Bool {
        defaults.object(forKey: Keys.transcriptionStreaming) as? Bool ?? true
    }

    internal static func spokenNumbersEnabled(in defaults: UserDefaults = .standard) -> Bool {
        defaults.object(forKey: Keys.normalizeSpokenNumbers) as? Bool ?? true
    }

    internal static func stargateEnabled(in defaults: UserDefaults = .standard) -> Bool {
        defaults.object(forKey: Keys.stargateEnabled) as? Bool ?? true
    }

    internal static func stargateVisionEnabled(in defaults: UserDefaults = .standard) -> Bool {
        defaults.object(forKey: Keys.stargateVisionEnabled) as? Bool ?? true
    }

    internal static func stargateMemoryEnabled(in defaults: UserDefaults = .standard) -> Bool {
        defaults.object(forKey: Keys.stargateMemoryEnabled) as? Bool ?? true
    }

    /// SUGGEST switch: lets Dictator add one high-value idea. Persistent, on by default.
    internal static func stargateSuggestEnabled(in defaults: UserDefaults = .standard) -> Bool {
        defaults.object(forKey: Keys.stargateSuggestEnabled) as? Bool ?? true
    }

    internal static func stargateCrossAppMemory(in defaults: UserDefaults = .standard) -> Bool {
        defaults.object(forKey: Keys.stargateCrossAppMemory) as? Bool ?? false
    }

    internal static func stargateWindowMinutes(in defaults: UserDefaults = .standard) -> Int {
        let value = defaults.object(forKey: Keys.stargateWindowMinutes) as? Int ?? defaultStargateWindowMinutes
        return stargateWindowMinuteOptions.contains(value) ? value : defaultStargateWindowMinutes
    }

    internal static func stargateHistoryTurns(in defaults: UserDefaults = .standard) -> Int {
        let value = defaults.object(forKey: Keys.stargateHistoryTurns) as? Int ?? defaultStargateHistoryTurns
        return stargateHistoryTurnOptions.contains(value) ? value : defaultStargateHistoryTurns
    }

    /// Raising the turn limit also widens the history word ceiling, so extra turns are not
    /// silently dropped by the default 1,200-word guard.
    internal static func stargateHistoryWordBudget(forTurns turns: Int) -> Int {
        max(stargateHistoryMinimumWordBudget, turns * stargateHistoryWordsPerTurn)
    }

    internal static func stargateMode(in defaults: UserDefaults = .standard) -> StargateInvocationMode {
        let raw = defaults.string(forKey: Keys.stargateMode) ?? StargateInvocationMode.ambientAuto.rawValue
        return StargateInvocationMode(rawValue: raw) ?? .ambientAuto
    }

    internal static func register(using defaults: UserDefaults = .standard) {
        defaults.register(defaults: [
            Keys.transcriptionProvider: defaultTranscriptionProvider.rawValue,
            Keys.selectedParakeetModel: defaultParakeetModel.rawValue,
            Keys.startAtLogin: false,
            Keys.playCompletionSound: true,
            Keys.transcriptionHistoryEnabled: true,
            Keys.transcriptionRetentionPeriod: RetentionPeriod.forever.rawValue,
            Keys.autoBoostMicrophoneVolume: true,
            Keys.enableSmartPaste: false,
            Keys.immediateRecording: false,
            Keys.transcriptionStreaming: true,
            Keys.addTrailingSpace: true,
            Keys.normalizeSpokenNumbers: true,
            Keys.localhostSTTEnabled: true,
            Keys.localhostSTTPort: 8112,
            Keys.localhostSTTOrigins: ["http://127.0.0.1:*", "http://localhost:*"],
            Keys.globalHotkey: defaultGlobalHotkey,

            Keys.pressAndHoldEnabled: PressAndHoldConfiguration.defaults.enabled,
            Keys.pressAndHoldKeyIdentifier: PressAndHoldConfiguration.defaults.key.rawValue,
            Keys.pressAndHoldMode: PressAndHoldConfiguration.defaults.mode.rawValue,

            Keys.stargateEnabled: true,
            Keys.stargateMode: StargateInvocationMode.ambientAuto.rawValue,
            Keys.stargateVisionEnabled: true,
            Keys.stargateMemoryEnabled: true,
            Keys.stargateSuggestEnabled: true,
            Keys.stargateCrossAppMemory: false,
            Keys.stargateBaseURL: defaultStargateBaseURL,
            Keys.stargateSelectedModel: defaultStargateModel,
            Keys.stargateIncludeFieldDraft: true,
            Keys.stargateWindowMinutes: defaultStargateWindowMinutes,
            Keys.stargateHistoryTurns: defaultStargateHistoryTurns,
            Keys.stargateAmbientMinWords: 5,
            Keys.stargateCustomGuidance: ""
        ])
    }
}
