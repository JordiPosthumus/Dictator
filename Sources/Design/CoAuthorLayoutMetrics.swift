import CoreGraphics

/// Shared vertical metrics for the Co-Author workspace and the full-height eye cockpit.
internal enum CoAuthorLayoutMetrics {
    static let topBarHeight: CGFloat = 22
    static let sectionSpacing: CGFloat = 8
    static let reasoningHeight: CGFloat = 126
    /// Outer padding each card applies around its visible rounded border.
    static let cardOuterPadding: CGFloat = 3
    static let rowCoordinateSpace = "recorderMainRow"

    /// Top inset of the cards within the Co-Author workspace.
    static func cardTopInset(reasoningExpanded: Bool) -> CGFloat {
        var inset = topBarHeight + sectionSpacing
        if reasoningExpanded {
            inset += reasoningHeight + sectionSpacing
        }
        return inset
    }

    /// Visible rounded-card bounds derived from the measured Co-Author workspace frame.
    static func visualCardRect(workspaceFrame: CGRect, reasoningExpanded: Bool) -> CGRect? {
        let inset = cardTopInset(reasoningExpanded: reasoningExpanded)
        guard workspaceFrame.height > inset + cardOuterPadding * 2 else { return nil }
        return CGRect(
            x: workspaceFrame.minX + cardOuterPadding,
            y: workspaceFrame.minY + inset + cardOuterPadding,
            width: max(0, workspaceFrame.width - cardOuterPadding * 2),
            height: workspaceFrame.height - inset - cardOuterPadding * 2
        )
    }
}
