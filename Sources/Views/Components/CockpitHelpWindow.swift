import AppKit
import SwiftUI

internal enum CockpitHelpLayout {
    static let coordinateSpace = "DictatorCockpitSwitchBay"
    static let cardWidth: CGFloat = 480
    /// Transparent space around the card so its soft shadow is not clipped by the tooltip window.
    static let shadowPadding: CGFloat = 20
    static let arrowWidth: CGFloat = 14
    static let arrowHeight: CGFloat = 7
    static let arrowEdgePadding: CGFloat = 24
    static let hudLeadingInset: CGFloat = 20
    static let switchGap: CGFloat = 8
    static let screenMargin: CGFloat = 12
}

internal enum CockpitHelpPalette {
    static let amber = Color(red: 1.0, green: 0.68, blue: 0.24)
    static let emerald = Color(red: 0.24, green: 0.88, blue: 0.56)
    static let electricCyan = Color(red: 0.30, green: 0.92, blue: 1.0)
    static let ideaLavender = Color(red: 0.74, green: 0.64, blue: 1.0)

    static func accent(for content: CockpitHelpContent) -> Color {
        if content.tone == .warning { return amber }
        switch content.control {
        case .vision: return electricCyan
        case .memory: return emerald
        case .auto: return amber
        case .suggest: return ideaLavender
        }
    }
}

/// Pure positioning math for the floating help card. Coordinates are AppKit screen points.
internal enum CockpitHelpPlacement {
    struct Layout: Equatable {
        let frame: CGRect
        let arrowOffset: CGFloat
        /// When the card has to move off its ideal anchor position, the pointer is hidden rather
        /// than left pointing at the wrong part of the HUD.
        let arrowVisible: Bool
    }

    static func originX(hudFrame: CGRect, windowWidth: CGFloat, visibleScreenFrame: CGRect) -> CGFloat {
        let minX = visibleScreenFrame.minX + CockpitHelpLayout.screenMargin
        let maxX = max(minX, visibleScreenFrame.maxX - windowWidth - CockpitHelpLayout.screenMargin)
        let desiredX = hudFrame.minX + CockpitHelpLayout.hudLeadingInset - CockpitHelpLayout.shadowPadding
        return min(max(desiredX, minX), maxX)
    }

    static func arrowOffset(switchMidX: CGFloat, windowX: CGFloat, cardWidth: CGFloat) -> CGFloat {
        let raw = switchMidX - (windowX + CockpitHelpLayout.shadowPadding)
        return min(max(raw, CockpitHelpLayout.arrowEdgePadding), cardWidth - CockpitHelpLayout.arrowEdgePadding)
    }

    static func layout(
        switchScreenFrame: CGRect,
        hudFrame: CGRect,
        visibleScreenFrame: CGRect,
        windowSize: CGSize
    ) -> Layout {
        let windowX = originX(hudFrame: hudFrame, windowWidth: windowSize.width, visibleScreenFrame: visibleScreenFrame)
        let minY = visibleScreenFrame.minY + CockpitHelpLayout.screenMargin
        let maxY = max(minY, visibleScreenFrame.maxY - windowSize.height - CockpitHelpLayout.screenMargin)
        // The card sits `shadowPadding` above the window bottom; put its arrow tip just above
        // the hovered switch.
        let desiredY = switchScreenFrame.maxY + CockpitHelpLayout.switchGap - CockpitHelpLayout.shadowPadding
        let windowY = min(max(desiredY, minY), maxY)
        let cardWidth = windowSize.width - CockpitHelpLayout.shadowPadding * 2
        let arrow = arrowOffset(switchMidX: switchScreenFrame.midX, windowX: windowX, cardWidth: cardWidth)
        return Layout(
            frame: CGRect(x: windowX, y: windowY, width: windowSize.width, height: windowSize.height),
            arrowOffset: arrow,
            arrowVisible: abs(windowY - desiredY) < 0.5
        )
    }
}

/// A borderless, click-through child window so the rich hover card can extend above the HUD
/// without being clipped, stealing focus, or receiving the pointer (which keeps the switch hovered).
internal final class CockpitTooltipPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

/// Owns the one reusable tooltip window. Main-thread only, driven by `CockpitHelpAnchorView`.
internal final class CockpitHelpPresenter {
    static let shared = CockpitHelpPresenter()
    /// Posted whenever a HUD hide tears the tooltip down so the HUD can clear its stale hover state.
    static let didHideNotification = Notification.Name("com.jordiposthumus.dictator.cockpitHelpDidHide")

    private var panel: CockpitTooltipPanel?
    private var host: NSHostingView<CockpitHelpWindowContent>?
    private weak var parentWindow: NSWindow?
    private var lastSignature: Signature?
    /// Set by any teardown. A queued anchor refresh must not resurrect the card; the next real
    /// hover (nil → content) explicitly resumes presentation.
    private var presentationSuppressed = false
    /// Defaults to the HUD's screen; tests and offscreen proof renders can supply a synthetic
    /// visible desktop frame so no tooltip flashes on the real screen.
    var visibleScreenFrameProvider: (NSWindow) -> CGRect = { window in
        window.screen?.visibleFrame ?? NSScreen.main?.visibleFrame ?? window.frame
    }

    private struct Signature: Equatable {
        let content: CockpitHelpContent
        let switchScreenFrame: CGRect
        let hudFrame: CGRect
        let visibleScreenFrame: CGRect
        let parentID: ObjectIdentifier
    }

    private init() {}

    func resumePresenting() {
        presentationSuppressed = false
    }

    func show(content: CockpitHelpContent, switchScreenFrame: CGRect, parentWindow: NSWindow) {
        guard !presentationSuppressed else { return }
        guard parentWindow.isVisible else { return }
        guard switchScreenFrame.width > 0, switchScreenFrame.height > 0 else { return }
        let visible = visibleScreenFrameProvider(parentWindow)
        let signature = Signature(
            content: content,
            switchScreenFrame: switchScreenFrame,
            hudFrame: parentWindow.frame,
            visibleScreenFrame: visible,
            parentID: ObjectIdentifier(parentWindow)
        )
        if panel?.isVisible == true, lastSignature == signature, self.parentWindow === parentWindow {
            return
        }

        let windowWidth = CockpitHelpLayout.cardWidth + CockpitHelpLayout.shadowPadding * 2
        let windowX = CockpitHelpPlacement.originX(
            hudFrame: parentWindow.frame,
            windowWidth: windowWidth,
            visibleScreenFrame: visible
        )
        let arrow = CockpitHelpPlacement.arrowOffset(
            switchMidX: switchScreenFrame.midX,
            windowX: windowX,
            cardWidth: CockpitHelpLayout.cardWidth
        )
        let root = CockpitHelpWindowContent(
            content: content,
            accent: CockpitHelpPalette.accent(for: content),
            arrowOffset: arrow,
            arrowVisible: true
        )

        ensurePanel()
        guard let panel, let host else { return }
        if host.rootView.content != content || host.rootView.arrowOffset != arrow {
            host.rootView = root
        }
        // Measure at the final card width so wrapped text determines the window height before we
        // position it. `fittingSize` is synchronous for a fixed-width hosting view.
        host.frame = CGRect(x: 0, y: 0, width: windowWidth, height: 10)
        host.layoutSubtreeIfNeeded()
        let fitting = host.fittingSize
        let windowSize = CGSize(
            width: windowWidth,
            height: ceil(max(fitting.height, 120))
        )
        let layout = CockpitHelpPlacement.layout(
            switchScreenFrame: switchScreenFrame,
            hudFrame: parentWindow.frame,
            visibleScreenFrame: visible,
            windowSize: windowSize
        )
        if host.rootView.arrowVisible != layout.arrowVisible {
            host.rootView = CockpitHelpWindowContent(
                content: content,
                accent: CockpitHelpPalette.accent(for: content),
                arrowOffset: layout.arrowOffset,
                arrowVisible: layout.arrowVisible
            )
        }
        host.frame = CGRect(origin: .zero, size: windowSize)
        panel.setFrame(layout.frame, display: true)
        panel.contentView?.frame = CGRect(origin: .zero, size: windowSize)

        if panel.parent !== parentWindow {
            panel.parent?.removeChildWindow(panel)
            parentWindow.addChildWindow(panel, ordered: .above)
        }
        panel.orderFrontRegardless()
        self.parentWindow = parentWindow
        lastSignature = signature
    }

    /// Hides the tooltip. With a window, only hides when that window owns the card; with nil,
    /// always hides (used when the anchor is removed).
    func hide(ifOwnedBy window: NSWindow?) {
        if let window, let parentWindow, window !== parentWindow { return }
        hideAll()
    }

    func hideAll() {
        presentationSuppressed = true
        if let panel {
            panel.parent?.removeChildWindow(panel)
            panel.orderOut(nil)
        }
        parentWindow = nil
        lastSignature = nil
        NotificationCenter.default.post(name: Self.didHideNotification, object: self)
    }

    private func ensurePanel() {
        guard panel == nil else { return }
        let panel = CockpitTooltipPanel(
            contentRect: NSRect(x: 0, y: 0, width: 520, height: 220),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.isFloatingPanel = true
        panel.becomesKeyOnlyIfNeeded = true
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.ignoresMouseEvents = true
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = false
        panel.level = .modalPanel
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]

        let host = NSHostingView(
            rootView: CockpitHelpWindowContent(content: nil, accent: .clear, arrowOffset: 24, arrowVisible: true)
        )
        host.wantsLayer = true
        host.layer?.backgroundColor = NSColor.clear.cgColor
        host.autoresizingMask = [.width, .height]
        panel.contentView = host
        self.panel = panel
        self.host = host
    }
}

/// Wraps the card with transparent shadow padding so the tooltip window never clips its glow.
internal struct CockpitHelpWindowContent: View {
    let content: CockpitHelpContent?
    let accent: Color
    let arrowOffset: CGFloat
    let arrowVisible: Bool

    var body: some View {
        Group {
            if let content {
                CockpitHelpCard(content: content, accent: accent, arrowOffset: arrowOffset, arrowVisible: arrowVisible)
                    .padding(CockpitHelpLayout.shadowPadding)
            } else {
                Color.clear
            }
        }
        .environment(\.colorScheme, .dark)
        .accessibilityHidden(true)
    }
}

/// Rich hover card for one cockpit switch. Every state is explained: what it does now, what
/// changes when clicked, and the relevant privacy or scope guardrail.
internal struct CockpitHelpCard: View {
    let content: CockpitHelpContent
    let accent: Color
    let arrowOffset: CGFloat
    let arrowVisible: Bool

    private let amber = Color(red: 1.0, green: 0.68, blue: 0.24)
    private let cardBottomColor = Color(red: 0.012, green: 0.035, blue: 0.055)

    private var statusColor: Color {
        switch content.tone {
        case .warning: return amber
        case .active: return accent
        case .inactive: return .white.opacity(0.62)
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            cardBody
            arrowRow
        }
        .frame(width: CockpitHelpLayout.cardWidth)
    }

    private var cardBody: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .center, spacing: 8) {
                Image(systemName: content.iconSystemName)
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(accent)
                    .frame(width: 15)

                VStack(alignment: .leading, spacing: 1) {
                    Text("COCKPIT SWITCH")
                        .font(.system(size: 7.5, weight: .heavy, design: .monospaced))
                        .tracking(0.7)
                        .foregroundStyle(.white.opacity(0.38))
                    Text(content.title)
                        .font(.system(size: 12, weight: .heavy, design: .monospaced))
                        .tracking(0.5)
                        .foregroundStyle(.white.opacity(0.95))
                }

                Spacer(minLength: 8)

                HStack(spacing: 4) {
                    Circle()
                        .fill(statusColor)
                        .frame(width: 5, height: 5)
                        .shadow(color: statusColor.opacity(0.8), radius: 2.5)
                    Text(content.status)
                        .font(.system(size: 8, weight: .heavy, design: .monospaced))
                        .tracking(0.4)
                        .foregroundStyle(statusColor)
                        .lineLimit(1)
                }
                .padding(.horizontal, 7)
                .padding(.vertical, 4)
                .background(statusColor.opacity(0.12), in: Capsule())
                .overlay(Capsule().stroke(statusColor.opacity(0.35), lineWidth: 0.7))
            }

            Text(content.summary)
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundStyle(.white.opacity(0.94))
                .lineSpacing(2)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 8)

            VStack(alignment: .leading, spacing: 6) {
                ForEach(content.details, id: \.self) { detail in
                    HStack(alignment: .top, spacing: 7) {
                        Circle()
                            .fill(accent.opacity(0.9))
                            .frame(width: 3.5, height: 3.5)
                            .padding(.top, 4.5)
                        Text(detail)
                            .font(.system(size: 10.4, weight: .medium))
                            .foregroundStyle(.white.opacity(0.78))
                            .lineSpacing(2)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            .padding(.top, 8)

            Rectangle()
                .fill(.white.opacity(0.08))
                .frame(height: 0.75)
                .padding(.top, 9)
                .padding(.bottom, 7)

            Text(content.footer)
                .font(.system(size: 9.5, weight: .semibold))
                .foregroundStyle(accent.opacity(0.9))
                .lineLimit(1)
        }
        .padding(.horizontal, 13)
        .padding(.top, 11)
        .padding(.bottom, 10)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(
                    LinearGradient(
                        colors: [
                            Color(red: 0.043, green: 0.095, blue: 0.135),
                            cardBottomColor
                        ],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .stroke(accent.opacity(0.44), lineWidth: 0.9)
        )
        .shadow(color: .black.opacity(0.48), radius: 12, x: 0, y: 5)
    }

    private var arrowRow: some View {
        HStack(spacing: 0) {
            Color.clear
                .frame(width: max(0, arrowOffset - CockpitHelpLayout.arrowWidth / 2), height: 1)
            CockpitHelpArrow()
                .fill(cardBottomColor)
                .frame(width: CockpitHelpLayout.arrowWidth, height: CockpitHelpLayout.arrowHeight)
                .offset(y: -0.5)
            Spacer(minLength: 0)
        }
        .frame(
            width: CockpitHelpLayout.cardWidth,
            height: CockpitHelpLayout.arrowHeight,
            alignment: .leading
        )
        .opacity(arrowVisible ? 1 : 0)
    }
}

internal struct CockpitHelpArrow: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: rect.minX, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.midX, y: rect.maxY))
        path.closeSubpath()
        return path
    }
}

/// Invisible AppKit anchor that converts the hovered switch's SwiftUI frame into screen
/// coordinates and drives the floating help card.
internal struct CockpitHelpAnchorView: NSViewRepresentable {
    let content: CockpitHelpContent?
    let switchFrame: CGRect

    func makeCoordinator() -> Coordinator {
        Coordinator()
    }

    func makeNSView(context: Context) -> CockpitHelpAnchorNSView {
        let view = CockpitHelpAnchorNSView()
        let coordinator = context.coordinator
        coordinator.view = view
        view.onWindowChanged = { [weak coordinator, weak view] in
            guard let view else { return }
            coordinator?.refresh(in: view)
        }
        return view
    }

    func updateNSView(_ nsView: CockpitHelpAnchorNSView, context: Context) {
        let wasEmpty = context.coordinator.content == nil
        context.coordinator.content = content
        if wasEmpty, content != nil {
            CockpitHelpPresenter.shared.resumePresenting()
        }
        context.coordinator.switchFrame = switchFrame
        context.coordinator.view = nsView
        context.coordinator.refresh(in: nsView)
    }

    static func dismantleNSView(_ nsView: CockpitHelpAnchorNSView, coordinator: Coordinator) {
        nsView.onWindowChanged = nil
        CockpitHelpPresenter.shared.hide(ifOwnedBy: nsView.window)
    }

    final class Coordinator {
        weak var view: CockpitHelpAnchorNSView?
        var content: CockpitHelpContent?
        var switchFrame: CGRect = .zero
        private var refreshScheduled = false

        func refresh(in view: CockpitHelpAnchorNSView) {
            self.view = view
            guard !refreshScheduled else { return }
            refreshScheduled = true
            // Coalesce SwiftUI's layout/preference updates and resolve on the next tick, once the
            // anchor view has its final position. This prevents a first-frame jump or flash.
            DispatchQueue.main.async { [weak self, weak view] in
                guard let self, let view else { return }
                self.refreshScheduled = false
                self.performRefresh(in: view)
            }
        }

        private func performRefresh(in view: CockpitHelpAnchorNSView) {
            guard let window = view.window else {
                CockpitHelpPresenter.shared.hide(ifOwnedBy: nil)
                return
            }
            guard window.isVisible else {
                CockpitHelpPresenter.shared.hide(ifOwnedBy: window)
                return
            }
            guard let content, switchFrame.width > 0, switchFrame.height > 0 else {
                CockpitHelpPresenter.shared.hide(ifOwnedBy: window)
                return
            }
            let rectInWindow = view.convert(switchFrame, to: nil)
            let screenRect = window.convertToScreen(rectInWindow)
            CockpitHelpPresenter.shared.show(
                content: content,
                switchScreenFrame: screenRect,
                parentWindow: window
            )
        }
    }
}

internal final class CockpitHelpAnchorNSView: NSView {
    var onWindowChanged: (() -> Void)?
    override var isFlipped: Bool { true }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        onWindowChanged?()
    }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}
