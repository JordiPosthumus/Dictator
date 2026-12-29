import AppKit
import SwiftUI

internal struct LocalSetupView: View {
    @ObservedObject var setup: LocalSetupManager
    var loginItems: LoginItemManager = .shared
    @ObservedObject var permissions: SetupPermissions = .shared
    var configuration: PressAndHoldConfiguration = PressAndHoldSettings.configuration()
    var onContinue: () -> Void
    var onResize: @MainActor (CGSize) -> Void = { _ in }

    private let rubyAccent = Color(red: 1.0, green: 0.22, blue: 0.26)
    private let cyan = Color(red: 0.25, green: 0.83, blue: 0.91)

    var body: some View {
        VStack(alignment: .leading, spacing: 22) {
            HStack(alignment: .center, spacing: 14) {
                appLogo
                    .frame(width: 56, height: 56)
                    .clipShape(RoundedRectangle(cornerRadius: 13, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 13, style: .continuous)
                            .stroke(.white.opacity(0.16), lineWidth: 0.8)
                    )
                VStack(alignment: .leading, spacing: 5) {
                    Text("Dictator").font(.system(size: 29, weight: .bold))
                    Text("YOUR VOICE. YOUR MAC. YOUR SUPREME CO-AUTHOR.")
                        .font(.system(size: 10, weight: .semibold)).tracking(1.1).foregroundStyle(.secondary)
                }
            }

            Text(setup.isReady ? (permissions.needsSetup(configuration: configuration) ? "Enable your recording key." : "You’re ready to dictate.") : "A little setup. Then speech runs locally.")
                .font(.system(size: 23, weight: .semibold))

            Text(setup.isReady
                 ? recordingInstructions
                 : "Dictator downloads its Apple Silicon speech model once (~2.4 GB). English dictation runs natively on Metal afterward—no Python runtime required.")
                .font(.system(size: 14)).foregroundStyle(.secondary)
                .lineSpacing(4).fixedSize(horizontal: false, vertical: true)

            if !setup.isReady {
                VStack(alignment: .leading, spacing: 17) {
                    ForEach(LocalSetupManager.Stage.allCases, id: \.rawValue) { stage in
                        HStack(spacing: 13) {
                            stageIcon(stage).frame(width: 22, height: 22)
                            Text(stage.title).font(.system(size: 14, weight: .medium))
                            Spacer()
                        }
                    }
                }
                .padding(20)
                .background(.white.opacity(0.045), in: RoundedRectangle(cornerRadius: 16))
            }

            if setup.isReady {
                SetupPermissionsView(permissions: permissions, configuration: configuration)
                    .padding(16)
                    .background(.white.opacity(0.045), in: RoundedRectangle(cornerRadius: 16))
                Text("Release \(configuration.key.displayName) to arm Raw immediately—pasting with ⌘V hides Dictator right away, or click ✦ Select Refined when you want Stargate’s upgrade (flick VISION · MEMORY · AUTO right on the HUD).")
                    .font(.caption).foregroundStyle(.secondary)
                    .lineSpacing(2)
                LoginItemControlView(manager: loginItems)
                    .toggleStyle(.switch)
                    .font(.system(size: 14))
            }

            if case .failed(let message) = setup.state {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Setup couldn’t finish. You can try again.").foregroundStyle(.orange)
                    DisclosureGroup("Details") {
                        ScrollView { Text(message).font(.system(size: 11)).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading) }
                            .frame(maxHeight: 80)
                    }.font(.system(size: 12))
                }
            } else if setup.state == .unsupported {
                Text("Dictator requires an Apple Silicon Mac (M1 or newer).")
                    .font(.system(size: 14)).foregroundStyle(.orange)
            }

            HStack {
                Image(systemName: "lock.shield").foregroundStyle(rubyAccent)
                Text(setup.isPreparing ? "Setup may take a few minutes." : "Speech runs 100% locally on Apple Silicon. Audio recordings never leave your Mac.")
                    .font(.system(size: 12)).foregroundStyle(.secondary)
                Spacer()
            }

            Button {
                if setup.isReady { onContinue() }
                else { Task { await setup.prepare() } }
            } label: {
                Text(buttonTitle).font(.system(size: 15, weight: .semibold))
                    .frame(maxWidth: .infinity).padding(.vertical, 14)
                    .background(cyan.opacity(setup.isPreparing ? 0.35 : 1), in: RoundedRectangle(cornerRadius: 11))
            }
            .buttonStyle(.plain).foregroundStyle(.black)
            .disabled(setup.isPreparing || setup.state == .unsupported || (setup.isReady && !permissions.microphoneAllowed))
            .keyboardShortcut(.defaultAction)
        }
        .padding(32).frame(width: 530)
        .background(Color(red: 0.035, green: 0.042, blue: 0.062))
        .preferredColorScheme(.dark)
        .fixedSize(horizontal: false, vertical: true)
        .background(GeometryReader { geometry in Color.clear.preference(key: SetupSizePreference.self, value: geometry.size) })
        .onPreferenceChange(SetupSizePreference.self) { size in Task { @MainActor in onResize(size) } }
    }

    @ViewBuilder
    private var appLogo: some View {
        if let bundled = Bundle.module.image(forResource: "DictatorLogo") {
            Image(nsImage: bundled).resizable().scaledToFit()
        } else if let appIcon = NSApp?.applicationIconImage {
            Image(nsImage: appIcon).resizable().scaledToFit()
        } else {
            Image(systemName: "camera.aperture")
                .resizable()
                .scaledToFit()
                .padding(10)
                .foregroundStyle(rubyAccent)
        }
    }

    private var buttonTitle: String {
        if setup.isReady {
            if !permissions.microphoneAllowed { return "Allow microphone to continue" }
            if configuration.enabled && !permissions.keyboardAllowed { return "Continue with menu bar only" }
            return "Start dictating"
        }
        if setup.isPreparing { return "Preparing Dictator…" }
        if case .failed = setup.state { return "Try again" }
        return "Prepare Dictator"
    }

    private var recordingInstructions: String {
        guard configuration.enabled else { return "Start recording from the menu bar icon, speak, stop, then paste with ⌘V." }
        if configuration.mode == .hold {
            return "Hold \(configuration.key.displayName) while speaking, then release and paste with ⌘V. Allow Input Monitoring below so \(configuration.key.displayName) works in every app."
        }
        return "Press \(configuration.key.displayName) to control dictation, then paste with ⌘V. Allow Input Monitoring below so \(configuration.key.displayName) works in every app."
    }

    @ViewBuilder private func stageIcon(_ stage: LocalSetupManager.Stage) -> some View {
        if setup.isReady || completed(stage) {
            Image(systemName: "checkmark.circle.fill").foregroundStyle(cyan)
        } else if setup.state == .preparing(stage) {
            ProgressView().controlSize(.small)
        } else {
            Text("\(stage.rawValue + 1)").font(.system(size: 11, weight: .bold))
                .frame(width: 21, height: 21).background(.white.opacity(0.08), in: Circle()).foregroundStyle(.secondary)
        }
    }

    private func completed(_ stage: LocalSetupManager.Stage) -> Bool {
        if case .preparing(let current) = setup.state { return stage.rawValue < current.rawValue }
        return false
    }
}

private struct SetupSizePreference: PreferenceKey {
    static let defaultValue = CGSize.zero
    static func reduce(value: inout CGSize, nextValue: () -> CGSize) { value = nextValue() }
}

@MainActor
internal final class LocalSetupWindowController {
    static let shared = LocalSetupWindowController()
    private var window: NSWindow?
    private var completion: (() -> Void)?

    func show(onContinue: @escaping () -> Void) {
        completion = onContinue
        if window == nil {
            let host = NSHostingView(rootView: LocalSetupView(setup: .shared, onContinue: { [weak self] in
                self?.window?.close()
                self?.completion?()
            }, onResize: { [weak self] size in
                guard size.width > 0, size.height > 0 else { return }
                self?.window?.setContentSize(size)
            }))
            let panel = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 530, height: 580),
                                 styleMask: [.titled, .closable], backing: .buffered, defer: false)
            panel.title = "Welcome to Dictator"
            panel.contentView = host
            panel.setContentSize(host.fittingSize)
            panel.isReleasedWhenClosed = false
            panel.center()
            window = panel
        }
        window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }
}
