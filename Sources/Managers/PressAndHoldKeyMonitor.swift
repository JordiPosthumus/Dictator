import Foundation
import AppKit
import CoreGraphics
import ApplicationServices

internal enum PressAndHoldMode: String, CaseIterable, Identifiable {
    case hold
    case toggle

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .hold:
            return "Press and Hold"
        case .toggle:
            return "Press to Toggle"
        }
    }
}

internal enum PressAndHoldKey: String, CaseIterable, Identifiable {
    case rightCommand
    case leftCommand
    case rightOption
    case leftOption
    case rightControl
    case leftControl
    case globe

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .rightCommand:
            return "Right Command (⌘)"
        case .leftCommand:
            return "Left Command (⌘)"
        case .rightOption:
            return "Right Option (⌥)"
        case .leftOption:
            return "Left Option (⌥)"
        case .rightControl:
            return "Right Control (⌃)"
        case .leftControl:
            return "Left Control (⌃)"
        case .globe:
            return "Globe / Fn (🌐)"
        }
    }

    var keyCode: UInt16 {
        switch self {
        case .rightCommand:
            return 54
        case .leftCommand:
            return 55
        case .rightOption:
            return 61
        case .leftOption:
            return 58
        case .rightControl:
            return 62
        case .leftControl:
            return 59
        case .globe:
            return 63
        }
    }

    /// Modifier flag that macOS sets when the key is active.
    var modifierFlag: NSEvent.ModifierFlags {
        switch self {
        case .rightCommand, .leftCommand:
            return .command
        case .rightOption, .leftOption:
            return .option
        case .rightControl, .leftControl:
            return .control
        case .globe:
            return .function
        }
    }
}

internal struct PressAndHoldConfiguration: Equatable {
    var enabled: Bool
    var key: PressAndHoldKey
    var mode: PressAndHoldMode

    static let defaults = PressAndHoldConfiguration(
        enabled: true,
        key: .rightCommand,
        mode: .hold
    )
}

internal enum PressAndHoldSettings {
    private static let enabledKey = "pressAndHoldEnabled"
    private static let keyIdentifierKey = "pressAndHoldKeyIdentifier"
    private static let modeKey = "pressAndHoldMode"

    static func configuration(using defaults: UserDefaults = .standard) -> PressAndHoldConfiguration {
        let enabled = defaults.object(forKey: enabledKey) as? Bool ?? PressAndHoldConfiguration.defaults.enabled
        let keyIdentifier = defaults.string(forKey: keyIdentifierKey) ?? PressAndHoldConfiguration.defaults.key.rawValue
        let modeIdentifier = defaults.string(forKey: modeKey) ?? PressAndHoldConfiguration.defaults.mode.rawValue

        let key = PressAndHoldKey(rawValue: keyIdentifier) ?? legacyKey(from: keyIdentifier) ?? PressAndHoldConfiguration.defaults.key
        let mode = PressAndHoldMode(rawValue: modeIdentifier) ?? PressAndHoldConfiguration.defaults.mode

        return PressAndHoldConfiguration(enabled: enabled, key: key, mode: mode)
    }

    static func update(_ configuration: PressAndHoldConfiguration, using defaults: UserDefaults = .standard) {
        defaults.set(configuration.enabled, forKey: enabledKey)
        defaults.set(configuration.key.rawValue, forKey: keyIdentifierKey)
        defaults.set(configuration.mode.rawValue, forKey: modeKey)
        defaults.synchronize()

        NotificationCenter.default.post(name: .pressAndHoldSettingsChanged, object: configuration)
    }

    private static func legacyKey(from rawValue: String) -> PressAndHoldKey? {
        switch rawValue {
        case "option":
            return .leftOption
        case "control":
            return .leftControl
        case "fn", "globe":
            return .globe
        default:
            return nil
        }
    }
}

/// Observes global keyboard events so that modifier-only keys (e.g. right command)
/// can trigger recording. Uses NSEvent global monitors, which continue to fire even
/// when the app is not focused.
internal final class PressAndHoldKeyMonitor {
    typealias EventMonitorFactory = (NSEvent.EventTypeMask, @escaping (NSEvent) -> Void) -> Any?
    typealias EventMonitorRemoval = (Any) -> Void
    typealias LocalMonitorFactory = (NSEvent.EventTypeMask, @escaping (NSEvent) -> NSEvent?) -> Any?

    private let configuration: PressAndHoldConfiguration
    private let keyDownHandler: () -> Void
    private let keyUpHandler: (() -> Void)?
    private let addGlobalMonitor: EventMonitorFactory
    private let removeMonitor: EventMonitorRemoval
    private let addLocalMonitor: LocalMonitorFactory
    private var localFlagsMonitor: Any?

    private var flagsMonitor: Any?
    private var keyDownMonitor: Any?
    private var keyUpMonitor: Any?
    private var listenOnlyTap: CFMachPort?
    private var listenOnlyRunLoopSource: CFRunLoopSource?
    private let enableListenOnlyTap: Bool
    private let monitorQueue = DispatchQueue(label: "com.jordiposthumus.dictator.pressAndHoldMonitor")

    private var isPressed = false

    init(
        configuration: PressAndHoldConfiguration,
        keyDownHandler: @escaping () -> Void,
        keyUpHandler: (() -> Void)? = nil,
        addGlobalMonitor: @escaping EventMonitorFactory = NSEvent.addGlobalMonitorForEvents(matching:handler:),
        addLocalMonitor: @escaping LocalMonitorFactory = NSEvent.addLocalMonitorForEvents(matching:handler:),
        removeMonitor: @escaping EventMonitorRemoval = NSEvent.removeMonitor(_:),
        enableListenOnlyTap: Bool = (NSClassFromString("XCTestCase") == nil)
    ) {
        self.configuration = configuration
        self.keyDownHandler = keyDownHandler
        self.keyUpHandler = keyUpHandler
        self.addGlobalMonitor = addGlobalMonitor
        self.addLocalMonitor = addLocalMonitor
        self.removeMonitor = removeMonitor
        self.enableListenOnlyTap = enableListenOnlyTap
    }

    func start() {
        stop()

        let modifierFlag = configuration.key.modifierFlag
        if modifierFlag == .command || modifierFlag == .option || modifierFlag == .control || modifierFlag == .function {
            flagsMonitor = addGlobalMonitor(.flagsChanged) { [weak self] event in
                self?.handleModifierEvent(event)
            }
            localFlagsMonitor = addLocalMonitor(.flagsChanged) { [weak self] event in
                self?.handleModifierEvent(event)
                return event // Observe only; preserve normal Command shortcuts.
            }
            installListenOnlyEventTap(mask: 1 << CGEventType.flagsChanged.rawValue)
        } else {
            keyDownMonitor = addGlobalMonitor(.keyDown) { [weak self] event in
                self?.handleKeyEvent(event, isKeyDown: true)
            }
            keyUpMonitor = addGlobalMonitor(.keyUp) { [weak self] event in
                self?.handleKeyEvent(event, isKeyDown: false)
            }
            let mask = (1 << CGEventType.keyDown.rawValue) | (1 << CGEventType.keyUp.rawValue)
            installListenOnlyEventTap(mask: mask)
        }
    }

    private func installListenOnlyEventTap(mask: Int) {
        guard enableListenOnlyTap, (CGPreflightListenEventAccess() || AXIsProcessTrusted()) else { return }
        let refcon = Unmanaged.passUnretained(self).toOpaque()
        guard let tap = CGEvent.tapCreate(
            tap: .cgSessionEventTap,
            place: .tailAppendEventTap,
            options: .listenOnly,
            eventsOfInterest: CGEventMask(mask),
            callback: { _, type, cgEvent, userInfo in
                guard let userInfo else { return Unmanaged.passUnretained(cgEvent) }
                let monitor = Unmanaged<PressAndHoldKeyMonitor>.fromOpaque(userInfo).takeUnretainedValue()
                if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
                    if let tap = monitor.listenOnlyTap {
                        CGEvent.tapEnable(tap: tap, enable: true)
                    }
                    return Unmanaged.passUnretained(cgEvent)
                }
                if let nsEvent = NSEvent(cgEvent: cgEvent) {
                    switch type {
                    case .flagsChanged:
                        monitor.handleModifierEvent(nsEvent)
                    case .keyDown:
                        monitor.handleKeyEvent(nsEvent, isKeyDown: true)
                    case .keyUp:
                        monitor.handleKeyEvent(nsEvent, isKeyDown: false)
                    default:
                        break
                    }
                }
                return Unmanaged.passUnretained(cgEvent)
            },
            userInfo: refcon
        ) else { return }

        let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0)
        listenOnlyTap = tap
        listenOnlyRunLoopSource = source
        if let source {
            CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        }
        CGEvent.tapEnable(tap: tap, enable: true)
    }

    func stop() {
        if let source = listenOnlyRunLoopSource {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes)
            listenOnlyRunLoopSource = nil
        }
        if let tap = listenOnlyTap {
            CFMachPortInvalidate(tap)
            listenOnlyTap = nil
        }
        if let monitor = localFlagsMonitor {
            removeMonitor(monitor)
            localFlagsMonitor = nil
        }
        if let monitor = flagsMonitor {
            removeMonitor(monitor)
            flagsMonitor = nil
        }
        if let monitor = keyDownMonitor {
            removeMonitor(monitor)
            keyDownMonitor = nil
        }
        if let monitor = keyUpMonitor {
            removeMonitor(monitor)
            keyUpMonitor = nil
        }
        isPressed = false
    }

    deinit {
        stop()
    }

    private func handleModifierEvent(_ event: NSEvent) {
        guard event.type == .flagsChanged, event.keyCode == configuration.key.keyCode else { return }

        let isDown = Self.isModifierPressed(configuration.key, flags: event.modifierFlags)
        monitorQueue.async { [weak self] in self?.processTransition(isKeyDownEvent: isDown) }
    }

    static func isModifierPressed(_ key: PressAndHoldKey, flags: NSEvent.ModifierFlags) -> Bool {
        // Device-specific masks distinguish a released right modifier when its
        // left counterpart remains held (IOLLEvent.h NX_DEVICE*KEYMASK values).
        let mask: UInt
        let pair: UInt
        switch key {
        case .rightCommand: (mask, pair) = (0x10, 0x18)
        case .leftCommand: (mask, pair) = (0x08, 0x18)
        case .rightOption: (mask, pair) = (0x40, 0x60)
        case .leftOption: (mask, pair) = (0x20, 0x60)
        case .rightControl: (mask, pair) = (0x2000, 0x2001)
        case .leftControl: (mask, pair) = (0x01, 0x2001)
        case .globe: return flags.contains(.function)
        }
        if flags.rawValue & pair != 0 { return flags.rawValue & mask != 0 }
        return flags.contains(key.modifierFlag)
    }

    private func handleKeyEvent(_ event: NSEvent, isKeyDown: Bool) {
        guard event.keyCode == configuration.key.keyCode else { return }

        if isKeyDown, event.isARepeat {
            return
        }

        monitorQueue.async { [weak self] in
            self?.processTransition(isKeyDownEvent: isKeyDown)
        }
    }

    func processTransition(isKeyDownEvent: Bool) {
        if isKeyDownEvent {
            guard !isPressed else { return }
            isPressed = true
            Task { @MainActor [keyDownHandler] in
                keyDownHandler()
            }
        } else {
            guard isPressed else { return }
            isPressed = false
            guard let keyUpHandler else { return }
            Task { @MainActor in
                keyUpHandler()
            }
        }
    }
}
