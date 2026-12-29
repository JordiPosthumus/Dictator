import Foundation
import AppKit
import CoreGraphics
import ApplicationServices

internal class KeyboardEventHandler {
    private var globalKeyMonitor: Any?
    private var globalFlagsMonitor: Any?
    private var localKeyMonitor: Any?
    private var localFlagsMonitor: Any?
    private var listenOnlyTap: CFMachPort?
    private var listenOnlyRunLoopSource: CFRunLoopSource?
    private var permissionObserver: NSObjectProtocol?
    private var activeAppObserver: NSObjectProtocol?
    private var lastObservedGlobalTimestamp: TimeInterval = -1
    private var lastObservedFlagsTimestamp: TimeInterval = -1
    private let isTestEnvironment: Bool
    
    init(isTestEnvironment: Bool = NSClassFromString("XCTestCase") != nil) {
        self.isTestEnvironment = isTestEnvironment
        
        // Avoid installing global monitors in tests to prevent flaky AppKit interactions
        if !isTestEnvironment {
            setupGlobalKeyMonitoring()
        }
    }
    
    private func setupGlobalKeyMonitoring() {
        // Passive observation never consumes another app's paste.
        globalKeyMonitor = NSEvent.addGlobalMonitorForEvents(matching: .keyDown) { [weak self] event in
            self?.processGlobalKeyDown(event)
        }

        globalFlagsMonitor = NSEvent.addGlobalMonitorForEvents(matching: .flagsChanged) { [weak self] event in
            self?.processCommandFlagsChanged(event)
        }

        localKeyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            Task { @MainActor in
                BareTapCoordinator.shared.recordChordKeyDown()
            }
            guard let self,
                  let window = NSApp.windows.first(where: { $0.title == AppBrand.recordingWindowTitle }),
                  window.isVisible, window.isKeyWindow else { return event }
            return self.handleKeyEvent(event, for: window)
        }

        localFlagsMonitor = NSEvent.addLocalMonitorForEvents(matching: .flagsChanged) { [weak self] event in
            self?.processCommandFlagsChanged(event)
            return event
        }

        installListenOnlyTapIfPermitted()

        permissionObserver = NotificationCenter.default.addObserver(
            forName: SetupPermissions.keyboardAccessChanged,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.installListenOnlyTapIfPermitted()
        }

        activeAppObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didBecomeActiveNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.installListenOnlyTapIfPermitted()
        }
    }

    /// Installs a CoreGraphics `.listenOnly` keyDown + flagsChanged event tap powered by macOS Input Monitoring
    /// (`CGPreflightListenEventAccess`), ensuring global `⌘V` paste auto-hide, `Escape` dismissal, and `⌘⌘`
    /// double-tap switching work across all apps without requiring full Accessibility UI-control permissions.
    private func installListenOnlyTapIfPermitted() {
        guard !isTestEnvironment, listenOnlyTap == nil else { return }
        guard CGPreflightListenEventAccess() || AXIsProcessTrusted() else { return }

        let mask = CGEventMask(
            (1 << CGEventType.keyDown.rawValue) | (1 << CGEventType.flagsChanged.rawValue)
        )
        let refcon = Unmanaged.passUnretained(self).toOpaque()
        guard let tap = CGEvent.tapCreate(
            tap: .cgSessionEventTap,
            place: .tailAppendEventTap,
            options: .listenOnly,
            eventsOfInterest: mask,
            callback: { _, type, cgEvent, userInfo in
                guard let userInfo else { return Unmanaged.passUnretained(cgEvent) }
                let handler = Unmanaged<KeyboardEventHandler>.fromOpaque(userInfo).takeUnretainedValue()
                if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
                    if let tap = handler.listenOnlyTap {
                        CGEvent.tapEnable(tap: tap, enable: true)
                    }
                    return Unmanaged.passUnretained(cgEvent)
                }
                if let nsEvent = NSEvent(cgEvent: cgEvent) {
                    if type == .keyDown {
                        handler.processGlobalKeyDown(nsEvent)
                    } else if type == .flagsChanged {
                        handler.processCommandFlagsChanged(nsEvent)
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

    /// Watches the *non-recording* Command key (e.g. Left ⌘ `keyCode == 55` when Right ⌘ `54` is the hold key)
    /// so double-tapping EITHER Left ⌘ or Right ⌘ toggles `Processed ↔ Raw` while the HUD is up!
    /// Physical edge deduplication is handled directly inside `BareTapCoordinator.handleSecondaryCommandTransition`.
    private func processCommandFlagsChanged(_ event: NSEvent) {
        guard event.keyCode == 54 || event.keyCode == 55 else { return }

        let configured = PressAndHoldSettings.configuration()
        // If Press & Hold already owns this specific Command key in `.hold` mode, let PressAndHoldKeyMonitor handle it.
        if configured.enabled && configured.mode == .hold && event.keyCode == configured.key.keyCode {
            return
        }

        let key: PressAndHoldKey = (event.keyCode == 54) ? .rightCommand : .leftCommand
        let isDown = PressAndHoldKeyMonitor.isModifierPressed(key, flags: event.modifierFlags)
        Task { @MainActor in
            if BareTapCoordinator.shared.handleSecondaryCommandTransition(isDown: isDown) == .doubleTapConfirmed {
                NotificationCenter.default.post(name: .stargateBareTapTriggered, object: nil)
            }
        }
    }

    private func processGlobalKeyDown(_ event: NSEvent) {
        // Deduplicate if both AppKit global monitor and CoreGraphics listen-only tap deliver the same event.
        if abs(event.timestamp - lastObservedGlobalTimestamp) < 0.0005 {
            return
        }
        lastObservedGlobalTimestamp = event.timestamp

        Task { @MainActor in
            BareTapCoordinator.shared.recordChordKeyDown()
        }
        guard let window = NSApp.windows.first(where: { $0.title == AppBrand.recordingWindowTitle }),
              window.isVisible else { return }
        if Self.isPasteShortcut(event) {
            Self.notifyPasteShortcut()
        } else if event.keyCode == 53 {
            NotificationCenter.default.post(name: .escapeKeyPressed, object: nil)
        }
    }

    @discardableResult
    func handleKeyEvent(_ event: NSEvent, for window: NSWindow) -> NSEvent? {
        let key = event.charactersIgnoringModifiers?.lowercased() ?? ""
        let modifiers = event.modifierFlags

        // When the user is inline-editing text in the recorder card, let normal typing,
        // spacebar, selection, and paste pass directly to the text editor.
        if window.firstResponder is NSTextView {
            if event.keyCode == 53 { // Escape exits inline edit cleanly
                NotificationCenter.default.post(name: .escapeKeyPressed, object: nil)
                return nil
            }
            return event
        }

        if Self.isPasteShortcut(event) {
            Self.notifyPasteShortcut()
            return event
        }
        
        // Handle space key
        if key == " " && !modifiers.contains(.command) {
            NotificationCenter.default.post(name: .spaceKeyPressed, object: nil)
            return nil // Consume the event
        }
        
        // Handle escape key
        if key == String(Character(UnicodeScalar(27)!)) { // Escape
            NotificationCenter.default.post(name: .escapeKeyPressed, object: nil)
            return nil // Consume the event
        }
        
        // Allow ⌘, for opening dashboard/settings replacement
        if key == "," && modifiers.contains(.command) {
            Task { @MainActor in
                DashboardWindowManager.shared.showDashboardWindow()
            }
            return nil // Consume the event
        }
        
        // Allow non-command keys to pass through
        return event
    }

    static func isPasteShortcut(_ event: NSEvent) -> Bool {
        guard event.type == .keyDown && !event.isARepeat else { return false }
        guard event.modifierFlags.contains(.command) && !event.modifierFlags.contains(.control) else { return false }
        // Match ANSI V keyCode (9) as well as layout-mapped "v" so non-QWERTY and modifier states both work reliably.
        return event.keyCode == 9 || event.charactersIgnoringModifiers?.lowercased() == "v"
    }

    private static func notifyPasteShortcut() {
        NotificationCenter.default.post(name: .transcriptPasteShortcut, object: nil,
            userInfo: ["pasteboardChangeCount": NSPasteboard.general.changeCount])
    }
    
    deinit {
        if let permissionObserver {
            NotificationCenter.default.removeObserver(permissionObserver)
        }
        if let activeAppObserver {
            NotificationCenter.default.removeObserver(activeAppObserver)
        }
        if let source = listenOnlyRunLoopSource {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes)
            listenOnlyRunLoopSource = nil
        }
        if let tap = listenOnlyTap {
            CFMachPortInvalidate(tap)
            listenOnlyTap = nil
        }
        if let monitor = globalKeyMonitor {
            NSEvent.removeMonitor(monitor)
            globalKeyMonitor = nil
        }
        if let monitor = globalFlagsMonitor {
            NSEvent.removeMonitor(monitor)
            globalFlagsMonitor = nil
        }
        if let monitor = localKeyMonitor {
            NSEvent.removeMonitor(monitor)
            localKeyMonitor = nil
        }
        if let monitor = localFlagsMonitor {
            NSEvent.removeMonitor(monitor)
            localFlagsMonitor = nil
        }
    }
}
