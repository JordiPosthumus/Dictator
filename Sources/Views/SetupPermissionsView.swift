import SwiftUI

internal struct SetupPermissionsView: View {
    @ObservedObject var permissions: SetupPermissions
    var configuration: PressAndHoldConfiguration
    private let pollTimer = Timer.publish(every: 1.0, on: .main, in: .common).autoconnect()

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label("Microphone", systemImage: permissions.microphoneAllowed ? "checkmark.circle.fill" : "mic")
                    .foregroundStyle(permissions.microphoneAllowed ? .green : .primary)
                Spacer()
                if permissions.microphoneAllowed {
                    Text("Allowed").foregroundStyle(.secondary)
                } else {
                    Button("Allow Microphone") { Task { await permissions.allowMicrophone() } }
                        .disabled(permissions.requestingMicrophone)
                }
            }
            if configuration.enabled {
                HStack {
                    Label("Recording key (Input Monitoring)", systemImage: permissions.keyboardAllowed ? "checkmark.circle.fill" : "keyboard")
                        .foregroundStyle(permissions.keyboardAllowed ? .green : .primary)
                    Spacer()
                    if permissions.keyboardAllowed {
                        Text("Allowed").foregroundStyle(.secondary)
                    } else {
                        Button("Allow in Settings") { permissions.allowKeyboard() }
                    }
                }
                if !permissions.keyboardAllowed {
                    Text("Toggle on Dictator in Privacy & Security → Input Monitoring so \(configuration.key.displayName) and instant ⌘V auto-hide work across apps (read-only key listening — no full Mac control required).")
                        .font(.caption).foregroundStyle(.secondary)
                    Text(SetupPermissions.restartNote)
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
        }
        .font(.system(size: 13))
        .fixedSize(horizontal: false, vertical: true)
        .onAppear { permissions.refresh() }
        .onReceive(pollTimer) { _ in permissions.refresh() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in permissions.refresh() }
    }
}
