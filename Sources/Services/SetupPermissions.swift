import AppKit
import AVFoundation
import Combine
import CoreGraphics
import ApplicationServices

@MainActor
internal final class SetupPermissions: ObservableObject {
    static let shared = SetupPermissions()
    static let keyboardAccessChanged = Notification.Name("Dictator.keyboardAccessChanged")
    static let restartNote = "If macOS prompts to Quit & Reopen Dictator after flipping the switch, confirm once and you’re set."

    @Published private(set) var microphone: AVAuthorizationStatus
    @Published private(set) var keyboardAllowed: Bool
    @Published private(set) var requestingMicrophone = false
    private let readMicrophone: () -> AVAuthorizationStatus
    private let readKeyboard: () -> Bool
    private let requestMicrophone: () async -> Bool
    private let openKeyboard: () -> Void
    private let openMicrophone: () -> Void

    var microphoneAllowed: Bool { microphone == .authorized }
    func needsSetup(configuration: PressAndHoldConfiguration) -> Bool {
        !microphoneAllowed || (configuration.enabled && !keyboardAllowed)
    }

    init(readMicrophone: @escaping () -> AVAuthorizationStatus = { AVCaptureDevice.authorizationStatus(for: .audio) },
         readKeyboard: @escaping () -> Bool = { CGPreflightListenEventAccess() || AXIsProcessTrusted() },
         requestMicrophone: @escaping () async -> Bool = { await AVCaptureDevice.requestAccess(for: .audio) },
         openKeyboard: @escaping () -> Void = {
             // Request read-only Input Monitoring (kTCCServiceListenEvent) rather than full Accessibility
             // UI-control privileges, avoiding macOS 26's "Override System Protections" warning while placing
             // Dictator directly in Privacy & Security -> Input Monitoring.
             _ = CGRequestListenEventAccess()
             if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ListenEvent") {
                 NSWorkspace.shared.open(url)
             }
         },
         openMicrophone: @escaping () -> Void = {
             if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone") {
                 NSWorkspace.shared.open(url)
             }
         }) {
        self.readMicrophone = readMicrophone
        self.readKeyboard = readKeyboard
        self.requestMicrophone = requestMicrophone
        self.openKeyboard = openKeyboard
        self.openMicrophone = openMicrophone
        microphone = readMicrophone()
        keyboardAllowed = readKeyboard()
    }

    func refresh() {
        microphone = readMicrophone()
        let allowed = readKeyboard()
        let changed = keyboardAllowed != allowed
        keyboardAllowed = allowed
        if changed { NotificationCenter.default.post(name: Self.keyboardAccessChanged, object: self) }
    }

    func allowMicrophone() async {
        guard !requestingMicrophone else { return }
        refresh()
        if microphone == .notDetermined {
            requestingMicrophone = true
            _ = await requestMicrophone()
            requestingMicrophone = false
            refresh()
        } else if !microphoneAllowed {
            openMicrophone()
        }
    }

    func allowKeyboard() { openKeyboard() }
}
