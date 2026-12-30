import AppKit
import SwiftUI

/// Read-only "show me exactly what was sent" inspector for the current Stargate run.
///
/// Opened from the HUD's `Dictator Input` button. Keeps the screen calm by defaulting to the
/// prompt/context payload, collapsing the large static system prompt, and putting the window
/// screenshot behind its own tab. Nothing in here is editable or persisted.
internal struct DictatorInputInspectorView: View {
    let inspection: StargateRequestInspection
    var onOpenFlightLog: (() -> Void)? = nil
    let onClose: () -> Void

    @State private var tab: InspectorTab = .prompt
    @State private var showSystemPrompt = false
    @State private var copiedLabel: String?

    init(
        inspection: StargateRequestInspection,
        onOpenFlightLog: (() -> Void)? = nil,
        onClose: @escaping () -> Void,
        startsOnScreenshot: Bool = false
    ) {
        self.inspection = inspection
        self.onOpenFlightLog = onOpenFlightLog
        self.onClose = onClose
        _tab = State(initialValue: startsOnScreenshot ? .screenshot : .prompt)
    }

    private enum InspectorTab: String, CaseIterable, Identifiable {
        case prompt = "Prompt & Context"
        case screenshot = "Screenshot"
        var id: String { rawValue }
    }

    private let cyan = Color(red: 0.30, green: 0.92, blue: 1.0)
    private let emerald = Color(red: 0.24, green: 0.88, blue: 0.56)
    private let amber = Color(red: 1.0, green: 0.68, blue: 0.24)
    private let inspectorBackground = Color(red: 0.018, green: 0.042, blue: 0.062)
    private let codeBackground = Color.black.opacity(0.34)

    var body: some View {
        VStack(spacing: 0) {
            header
            hairline
            tabPicker
            tabContent
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            hairline
            footer
        }
        .frame(width: 680, height: 590)
        .background(inspectorBackground)
        .environment(\.colorScheme, .dark)
    }

    private var hairline: some View {
        Rectangle()
            .fill(cyan.opacity(0.14))
            .frame(height: 1)
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 10) {
                ZStack {
                    Circle().fill(cyan.opacity(0.12))
                    Image(systemName: "doc.text.magnifyingglass")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(cyan)
                }
                .frame(width: 30, height: 30)
                .overlay(Circle().stroke(cyan.opacity(0.26), lineWidth: 0.75))

                VStack(alignment: .leading, spacing: 2) {
                    Text("Dictator Input")
                        .font(.system(size: 15, weight: .bold))
                        .foregroundStyle(.white)
                    Text("Exactly what Stargate received for this run.")
                        .font(.system(size: 11))
                        .foregroundStyle(.white.opacity(0.58))
                }

                Spacer(minLength: 8)

                Button(action: onClose) {
                    Image(systemName: "xmark")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(.white.opacity(0.62))
                        .frame(width: 24, height: 24)
                        .background(.white.opacity(0.06), in: Circle())
                }
                .buttonStyle(.plain)
                .help("Close inspector")
                .accessibilityLabel("Close Dictator Input")
            }

            HStack(spacing: 6) {
                chip(inspection.requestedModel, icon: "sparkles", tint: cyan)
                chip(inspection.modeLabel, icon: "command", tint: .white.opacity(0.72))
                chip(
                    inspection.hasScreenshot ? "Screenshot included" : "Text only",
                    icon: inspection.hasScreenshot ? "photo.fill" : "eye.slash",
                    tint: inspection.hasScreenshot ? emerald : .white.opacity(0.62)
                )
                Spacer(minLength: 4)
                Text(inspection.createdAt.formatted(date: .omitted, time: .shortened))
                    .font(.system(size: 10, weight: .medium, design: .monospaced))
                    .foregroundStyle(.white.opacity(0.42))
            }

            HStack(spacing: 6) {
                Image(systemName: "macwindow")
                    .font(.system(size: 9.5))
                    .foregroundStyle(.white.opacity(0.42))
                Text(inspection.targetBreadcrumb)
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(.white.opacity(0.58))
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .help(inspection.targetBreadcrumb)
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 14)
        .padding(.bottom, 12)
    }

    private var tabPicker: some View {
        HStack(spacing: 10) {
            Picker("Inspector section", selection: $tab) {
                ForEach(InspectorTab.allCases) { tab in
                    Text(tab.rawValue).tag(tab)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .frame(width: 310)

            Spacer()

            Text("Read-only · same payload sent to Stargate")
                .font(.system(size: 10))
                .foregroundStyle(.white.opacity(0.40))
        }
        .padding(.horizontal, 16)
        .padding(.top, 12)
        .padding(.bottom, 10)
    }

    @ViewBuilder
    private var tabContent: some View {
        switch tab {
        case .prompt:
            promptTab
        case .screenshot:
            screenshotTab
        }
    }

    private var promptTab: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                Text("Message order: static system prompt, then the user and workspace context below. When VISION is on, the window JPEG is attached to that user message.")
                    .font(.system(size: 10.5))
                    .foregroundStyle(.white.opacity(0.50))
                    .fixedSize(horizontal: false, vertical: true)

                promptBox(
                    title: "User & Workspace Context Sent",
                    subtitle: "Transcript, target, history, dictionary terms, and any field context.",
                    content: inspection.userPrompt,
                    copyID: "context",
                    copyLabel: "Copy Context"
                )

                systemPromptBox
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 14)
        }
    }

    private var systemPromptBox: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                Button {
                    withAnimation(.easeInOut(duration: 0.16)) {
                        showSystemPrompt.toggle()
                    }
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: showSystemPrompt ? "chevron.down" : "chevron.right")
                            .font(.system(size: 8.5, weight: .bold))
                        Text("Static System Prompt Sent")
                            .font(.system(size: 11, weight: .semibold))
                        Text(showSystemPrompt ? "Hide" : "Show")
                            .font(.system(size: 9.5, weight: .semibold))
                            .foregroundStyle(cyan.opacity(0.78))
                    }
                    .foregroundStyle(.white.opacity(0.86))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("The static system prefix, collapsed to keep this view calm.")

                Spacer(minLength: 6)

                copyButton("Copy System", text: inspection.systemPrompt, copyID: "system")
            }
            .padding(10)

            if showSystemPrompt {
                Rectangle()
                    .fill(cyan.opacity(0.12))
                    .frame(height: 1)

                promptText(inspection.systemPrompt)
            }
        }
        .background(codeBackground, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .stroke(cyan.opacity(0.18), lineWidth: 0.75)
        )
    }

    @ViewBuilder
    private var screenshotTab: some View {
        if inspection.hasScreenshot, let data = inspection.screenshotJPEGData, let image = NSImage(data: data) {
            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    Text("The exact focused-window JPEG attached to the vision request.")
                        .font(.system(size: 10.5))
                        .foregroundStyle(.white.opacity(0.52))

                    Image(nsImage: image)
                        .resizable()
                        .interpolation(.high)
                        .scaledToFit()
                        .frame(maxWidth: .infinity)
                        .background(Color.black.opacity(0.55))
                        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .stroke(cyan.opacity(0.20), lineWidth: 0.75)
                        )

                    HStack(spacing: 8) {
                        if let title = inspection.screenshotWindowTitle, !title.isEmpty {
                            Label(title, systemImage: "macwindow")
                                .lineLimit(1)
                                .truncationMode(.middle)
                                .help(title)
                        }
                        Spacer(minLength: 4)
                        Text("\(inspection.screenshotWidth) × \(inspection.screenshotHeight) · \(inspection.screenshotKB) KB")
                            .font(.system(size: 10, weight: .medium, design: .monospaced))
                            .foregroundStyle(.white.opacity(0.50))
                    }
                    .font(.system(size: 10.5))
                    .foregroundStyle(.white.opacity(0.58))

                    Label("This image is held in RAM for this run only and is never written to Flight Logs or preferences.", systemImage: "lock")
                        .font(.system(size: 10.5))
                        .foregroundStyle(amber.opacity(0.86))
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 14)
            }
        } else {
            VStack(spacing: 10) {
                Image(systemName: "eye.slash")
                    .font(.system(size: 26, weight: .light))
                    .foregroundStyle(.white.opacity(0.42))
                Text("No Screenshot Sent")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.82))
                Text(noScreenshotExplanation)
                    .font(.system(size: 11))
                    .foregroundStyle(.white.opacity(0.52))
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: 420)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .padding(24)
        }
    }

    private var noScreenshotExplanation: String {
        if let note = inspection.screenshotFallbackNote, !note.isEmpty {
            return note
        }
        if !inspection.visionSwitchOn {
            return "VISION was off for this run, so the model received text only. Toggle VISION on before summoning to attach the active window."
        }
        return "No focused-window snapshot was available for this target, so the model received text only."
    }

    private var footer: some View {
        HStack(spacing: 10) {
            Label("Live inspector; not saved to history", systemImage: "clock.arrow.circlepath")
                .font(.system(size: 10))
                .foregroundStyle(.white.opacity(0.42))

            Spacer()

            if let onOpenFlightLog {
                Button(action: onOpenFlightLog) {
                    HStack(spacing: 4) {
                        Text("Flight Log")
                        Image(systemName: "arrow.up.right")
                            .font(.system(size: 8, weight: .bold))
                    }
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(cyan.opacity(0.92))
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(cyan.opacity(0.10), in: Capsule())
                    .overlay(Capsule().stroke(cyan.opacity(0.28), lineWidth: 0.7))
                }
                .buttonStyle(.plain)
                .help("Open this run in Dashboard → Stargate Flight Log")
            }

            Button(action: onClose) {
                Text("Done")
                    .font(.system(size: 10.5, weight: .bold))
                    .foregroundStyle(Color(red: 0.02, green: 0.08, blue: 0.10))
                    .padding(.horizontal, 13)
                    .padding(.vertical, 5)
                    .background(cyan, in: Capsule())
            }
            .buttonStyle(.plain)
            .keyboardShortcut(.defaultAction)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 11)
    }

    private func promptBox(
        title: String,
        subtitle: String,
        content: String,
        copyID: String,
        copyLabel: String
    ) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .center, spacing: 8) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.86))
                    Text(subtitle)
                        .font(.system(size: 9.5))
                        .foregroundStyle(.white.opacity(0.44))
                }
                Spacer(minLength: 6)
                copyButton(copyLabel, text: content, copyID: copyID)
            }
            .padding(10)

            Rectangle()
                .fill(cyan.opacity(0.12))
                .frame(height: 1)

            promptText(content)
        }
        .background(codeBackground, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .stroke(cyan.opacity(0.18), lineWidth: 0.75)
        )
    }

    private func promptText(_ content: String) -> some View {
        Text(content.isEmpty ? "(empty)" : content)
            .font(.system(size: 11, design: .monospaced))
            .lineSpacing(2.5)
            .foregroundStyle(.white.opacity(0.84))
            .textSelection(.enabled)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(10)
    }

    private func copyButton(_ label: String, text: String, copyID: String) -> some View {
        Button {
            _ = TranscriptClipboard.copy(text)
            copiedLabel = copyID
            Task { @MainActor in
                try? await Task.sleep(for: .seconds(1.4))
                if copiedLabel == copyID {
                    copiedLabel = nil
                }
            }
        } label: {
            Text(copiedLabel == copyID ? "Copied" : label)
                .font(.system(size: 9.5, weight: .semibold))
                .foregroundStyle(copiedLabel == copyID ? emerald : cyan.opacity(0.92))
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background((copiedLabel == copyID ? emerald : cyan).opacity(0.10), in: Capsule())
                .overlay(Capsule().stroke((copiedLabel == copyID ? emerald : cyan).opacity(0.28), lineWidth: 0.65))
                .fixedSize()
        }
        .buttonStyle(.plain)
        .help("Copy to clipboard")
    }

    private func chip(_ text: String, icon: String, tint: Color) -> some View {
        HStack(spacing: 4) {
            Image(systemName: icon)
                .font(.system(size: 8.5, weight: .semibold))
            Text(text)
                .font(.system(size: 9.5, weight: .semibold))
                .lineLimit(1)
        }
        .foregroundStyle(tint)
        .padding(.horizontal, 7)
        .padding(.vertical, 3)
        .background(.white.opacity(0.055), in: Capsule())
        .overlay(Capsule().stroke(.white.opacity(0.12), lineWidth: 0.65))
    }
}
