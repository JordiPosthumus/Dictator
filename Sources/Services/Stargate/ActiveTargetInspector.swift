import AppKit
import ApplicationServices
import CoreGraphics
import Foundation

/// Snapshot of the app, window, and focused text input active at the exact moment dictation began.
internal struct DictationTarget: Codable, Equatable, Sendable {
    let appName: String
    let bundleIdentifier: String
    let processID: Int32?
    let windowID: UInt32?
    let windowTitle: String?
    let fieldRole: String?
    let fieldLabel: String?
    let existingTextSnippet: String?
    let capturedAt: Date

    init(
        appName: String,
        bundleIdentifier: String,
        processID: Int32? = nil,
        windowID: UInt32? = nil,
        windowTitle: String? = nil,
        fieldRole: String? = nil,
        fieldLabel: String? = nil,
        existingTextSnippet: String? = nil,
        capturedAt: Date = Date()
    ) {
        self.appName = Self.clean(appName, maxLength: 80) ?? "Unknown App"
        self.bundleIdentifier = bundleIdentifier.trimmingCharacters(in: .whitespacesAndNewlines)
        self.processID = processID
        self.windowID = windowID
        self.windowTitle = SecretScrubber.scrubOptional(Self.clean(windowTitle, maxLength: 140))
        self.fieldRole = Self.clean(fieldRole, maxLength: 48)
        self.fieldLabel = Self.clean(fieldLabel, maxLength: 96)
        self.existingTextSnippet = SecretScrubber.scrubOptional(Self.cleanSnippet(existingTextSnippet, maxLength: 320))
        self.capturedAt = capturedAt
    }

    var isVisionAndFieldMuted: Bool {
        SensitiveContextPolicy.shouldMuteVisualAndFieldScrape(for: self)
    }

    /// True for personal 1:1 / family messaging apps whose history should stay fenced
    /// away from work prompts (and vice versa).
    var isPersonalChat: Bool {
        let bundle = bundleIdentifier.lowercased()
        let name = appName.lowercased()
        if Self.personalChatBundles.contains(bundle) { return true }
        return Self.personalChatNames.contains(name)
    }

    /// Normalized workspace / conversation title used for target grouping so switching files
    /// inside the same IDE project (`FileA.swift — Dictator` → `Dictator`) stays in one
    /// coherent project bucket, while separate projects (`Dictator` vs `my-backend-api`)
    /// or separate chat threads remain distinct buckets.
    var workspaceTitle: String? {
        guard var title = windowTitle, !title.isEmpty else { return nil }
        // Strip leading unread-badge noise such as "(3) " or "• ".
        title = title.replacingOccurrences(
            of: #"^(?:\(\d+\)\s*|[•●✷\*]\s*)+"#,
            with: "",
            options: .regularExpression
        )
        let separators = [" — ", " – ", " - ", " · "]
        var parts: [String] = [title]
        for sep in separators where title.contains(sep) {
            parts = title
                .components(separatedBy: sep)
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }
            break
        }
        // Remove trailing segment if it merely repeats the app name.
        if parts.count > 1,
           let last = parts.last,
           last.caseInsensitiveCompare(appName) == .orderedSame {
            parts.removeLast()
        }
        // In IDE / editor titles formatted strictly as `<SourceFilename.ext> — <ProjectName>`,
        // bucket by `<ProjectName>` so hopping across source files in one repo stays coherent.
        // CRITICAL AIR-GAP RULE: When the leading segment is an AI conversation/session title
        // (e.g. `"Scribe Kit App Check - AudioWhisper"` or `"Audio Loop - my-project"`), NEVER strip it —
        // preserve the full `<Conversation Title> › <Project>` so concurrent sessions in the same
        // project stay strictly air-gapped!
        if parts.count >= 2,
           Self.isEditorOrIDE(bundleIdentifier: bundleIdentifier, appName: appName),
           Self.looksLikeSourceFilename(parts[0]) {
            return parts.last
        }
        return parts.joined(separator: " › ")
    }

    /// Stable grouping key for partitioning dictation history by target workspace / session.
    /// Includes `::win#<windowID>` whenever a macOS window ID is known so hopping across tabs or
    /// files inside the *same* window (`win#128`) preserves continuity, while two separate side-by-side
    /// OS windows (`win#128` vs `win#402`) stay strictly air-gapped under every title format.
    var bucketKey: String {
        let base = bundleIdentifier.isEmpty ? appName.lowercased() : bundleIdentifier.lowercased()
        let wsLower = workspaceTitle?.lowercased() ?? ""
        let winSuffix: String = {
            if let wid = windowID, wid > 0 { return "::win#\(wid)" }
            return ""
        }()
        if !wsLower.isEmpty {
            return "\(base)::\(wsLower)\(winSuffix)"
        }
        return "\(base)\(winSuffix)"
    }

    /// Human-readable header for the workspace bucket (e.g. `Antigravity › AudioWhisper`).
    var bucketDisplayTitle: String {
        if let ws = workspaceTitle, !ws.isEmpty,
           ws.caseInsensitiveCompare(appName) != .orderedSame {
            return "\(appName) › \(ws)"
        }
        return appName
    }

    /// Full breadcrumb including the specific window/file and focused text box when known.
    var breadcrumb: String {
        var pieces = [appName]
        if let win = windowTitle, !win.isEmpty,
           win.caseInsensitiveCompare(appName) != .orderedSame {
            pieces.append(win)
        }
        if let field = fieldLabel, !field.isEmpty,
           field.caseInsensitiveCompare(windowTitle ?? "") != .orderedSame {
            pieces.append("“\(field)”")
        }
        return pieces.joined(separator: " › ")
    }

    // MARK: - Classification Helpers

    private static let personalChatBundles: Set<String> = [
        "com.apple.mobilesms",
        "net.whatsapp.whatsapp",
        "desktop.whatsapp",
        "org.whispersystems.signal-desktop",
        "ru.keepcoder.telegram",
        "com.tdesktop.telegram",
        "com.facebook.archon",
        "com.apple.facetime"
    ]

    private static let personalChatNames: Set<String> = [
        "messages", "whatsapp", "signal", "telegram", "messenger", "facetime"
    ]

    private static func isEditorOrIDE(bundleIdentifier: String, appName: String) -> Bool {
        let bundle = bundleIdentifier.lowercased()
        let name = appName.lowercased()
        let keywords = [
            "antigravity", "vscode", "visualstudio", "cursor", "windsurf",
            "zed", "xcode", "jetbrains", "sublime", "nova"
        ]
        return keywords.contains { bundle.contains($0) || name.contains($0) }
    }

    private static let sourceFileExtensions: Set<String> = [
        "swift", "py", "rs", "ts", "tsx", "js", "jsx", "mjs", "cjs",
        "go", "c", "cc", "cpp", "cxx", "h", "hpp", "m", "mm",
        "java", "kt", "scala", "rb", "php", "cs", "zig", "lua",
        "sh", "zsh", "bash", "json", "jsonc", "yaml", "yml", "toml",
        "xml", "plist", "html", "css", "scss", "sql", "md", "txt",
        "astro", "vue", "svelte", "dockerfile", "makefile", "gradle"
    ]

    /// True ONLY when `segment` looks like an actual code/document filename (no spaces, not truncated
    /// with `...`/`…`, and carries a known source extension or dotfile prefix like `.env.local`).
    static func looksLikeSourceFilename(_ segment: String) -> Bool {
        let trimmed = segment.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              !trimmed.contains(" "),
              !trimmed.hasSuffix("..."),
              !trimmed.hasSuffix("…") else {
            return false
        }
        if trimmed.hasPrefix(".") && trimmed.count > 1 {
            return true
        }
        guard let dotIdx = trimmed.lastIndex(of: "."), dotIdx > trimmed.startIndex else {
            return false
        }
        let ext = String(trimmed[trimmed.index(after: dotIdx)...]).lowercased()
        return sourceFileExtensions.contains(ext)
    }

    private static func clean(_ value: String?, maxLength: Int) -> String? {
        guard let value else { return nil }
        let collapsed = value
            .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !collapsed.isEmpty else { return nil }
        if collapsed.count <= maxLength { return collapsed }
        return String(collapsed.prefix(maxLength - 1)) + "…"
    }

    private static func cleanSnippet(_ value: String?, maxLength: Int) -> String? {
        guard let value else { return nil }
        let trimmed = value.trimmingCharacters(in: .newlines)
        guard !trimmed.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        if trimmed.count <= maxLength { return trimmed }
        return "…" + String(trimmed.suffix(maxLength - 1))
    }
}

/// Captures the frontmost target app immediately on `@MainActor` (<0.05 ms) and resolves
/// window title + focused text-box metadata asynchronously via macOS Accessibility with a
/// strict 20 ms messaging timeout so audio capture is never delayed.
internal enum ActiveTargetInspector {
    struct AppSeed: Sendable {
        let pid: pid_t
        let appName: String
        let bundleIdentifier: String
        let capturedAt: Date
    }

    @MainActor
    static func captureCurrentAppSeed() -> AppSeed? {
        let myBundleID = Bundle.main.bundleIdentifier
        let candidate: NSRunningApplication? = {
            if let front = NSWorkspace.shared.frontmostApplication,
               front.bundleIdentifier != myBundleID {
                return front
            }
            if let stored = WindowController.storedTargetApp,
               stored.bundleIdentifier != myBundleID {
                return stored
            }
            return nil
        }()
        guard let app = candidate else { return nil }
        let name = app.localizedName ?? app.bundleIdentifier ?? "Unknown App"
        let bundle = app.bundleIdentifier ?? ""
        return AppSeed(
            pid: app.processIdentifier,
            appName: name,
            bundleIdentifier: bundle,
            capturedAt: Date()
        )
    }

    /// Starts an asynchronous snapshot right when recording begins so the result is already
    /// waiting long before the user releases the recording key.
    @MainActor
    static func beginCaptureTask(includeTextSnippet: Bool) -> Task<DictationTarget?, Never> {
        guard let seed = captureCurrentAppSeed() else {
            return Task { nil }
        }
        let trusted = AXIsProcessTrusted()
        return Task.detached(priority: .userInitiated) {
            inspect(seed: seed, axTrusted: trusted, includeTextSnippet: includeTextSnippet)
        }
    }

    private static func inspect(
        seed: AppSeed,
        axTrusted: Bool,
        includeTextSnippet: Bool
    ) -> DictationTarget {
        guard seed.pid > 0 else {
            return DictationTarget(
                appName: seed.appName,
                bundleIdentifier: seed.bundleIdentifier,
                processID: seed.pid,
                capturedAt: seed.capturedAt
            )
        }

        guard axTrusted else {
            // Even without Accessibility, CoreGraphics returns the frontmost window ID + title whenever
            // Screen Recording (`VISION`) is granted, preserving per-session air-gapping & sensitive-tab checks.
            let cgMeta = resolveWindowMetadataViaWindowList(for: seed.pid)
            return DictationTarget(
                appName: seed.appName,
                bundleIdentifier: seed.bundleIdentifier,
                processID: seed.pid,
                windowID: cgMeta.windowID,
                windowTitle: cgMeta.title,
                capturedAt: seed.capturedAt
            )
        }

        let appElement = AXUIElementCreateApplication(seed.pid)
        AXUIElementSetMessagingTimeout(appElement, 0.025)

        let axTitle = resolveWindowTitle(from: appElement)
        let cgMeta = resolveWindowMetadataViaWindowList(for: seed.pid, preferredTitle: axTitle)
        let matchedWindowID = cgMeta.windowID
        let windowTitle = axTitle ?? cgMeta.title
        let preliminary = DictationTarget(
            appName: seed.appName,
            bundleIdentifier: seed.bundleIdentifier,
            processID: seed.pid,
            windowID: matchedWindowID,
            windowTitle: windowTitle,
            capturedAt: seed.capturedAt
        )
        let allowSnippet = includeTextSnippet && !preliminary.isVisionAndFieldMuted
        let focusedInfo = resolveFocusedField(from: appElement, includeTextSnippet: allowSnippet)

        return DictationTarget(
            appName: seed.appName,
            bundleIdentifier: seed.bundleIdentifier,
            processID: seed.pid,
            windowID: matchedWindowID,
            windowTitle: windowTitle,
            fieldRole: focusedInfo.role,
            fieldLabel: focusedInfo.label,
            existingTextSnippet: focusedInfo.snippet,
            capturedAt: seed.capturedAt
        )
    }

    private static func resolveWindowTitle(from appElement: AXUIElement) -> String? {
        guard let winRef = copyAttribute(appElement, attribute: kAXFocusedWindowAttribute) else {
            return nil
        }
        let window = winRef as! AXUIElement
        AXUIElementSetMessagingTimeout(window, 0.020)
        if let title = copyString(window, attribute: kAXTitleAttribute), !title.isEmpty {
            return title
        }
        if let doc = copyString(window, attribute: kAXDocumentAttribute),
           let url = URL(string: doc) {
            return url.lastPathComponent
        }
        return nil
    }

    private static func resolveWindowMetadataViaWindowList(
        for pid: pid_t,
        preferredTitle: String? = nil
    ) -> (windowID: UInt32?, title: String?) {
        guard let infoList = CGWindowListCopyWindowInfo(
            [.optionOnScreenOnly, .excludeDesktopElements],
            kCGNullWindowID
        ) as? [[String: Any]] else {
            return (nil, nil)
        }

        var candidates: [(windowID: UInt32?, title: String?)] = []
        for entry in infoList {
            guard let ownerPID = entry[kCGWindowOwnerPID as String] as? Int32,
                  ownerPID == pid else {
                continue
            }
            let layer = (entry[kCGWindowLayer as String] as? Int) ?? 0
            guard layer == 0 else { continue }

            // Skip tiny Electron/macOS titlebar or invisible 30px chrome shims so we always
            // match the real document/conversation window.
            if let bounds = entry[kCGWindowBounds as String] as? [String: Any] {
                let w = (bounds["Width"] as? NSNumber)?.doubleValue ?? 0
                let h = (bounds["Height"] as? NSNumber)?.doubleValue ?? 0
                if w < 120 || h < 80 { continue }
            }

            let winNum = (entry[kCGWindowNumber as String] as? NSNumber)?.uint32Value
            let rawName = (entry[kCGWindowName as String] as? String)?
                .trimmingCharacters(in: .whitespacesAndNewlines)
            let cleanTitle = (rawName?.isEmpty == false) ? rawName : nil
            candidates.append((windowID: winNum, title: cleanTitle))
        }

        if let want = preferredTitle?.trimmingCharacters(in: .whitespacesAndNewlines), !want.isEmpty {
            if let exact = candidates.first(where: { ($0.title ?? "").caseInsensitiveCompare(want) == .orderedSame }) {
                return exact
            }
            // Never pick a background window whose non-nil title conflicts with `preferredTitle`;
            // fall back to the frontmost window (`candidates.first`), which is focused in z-order.
            if let untitledFront = candidates.first(where: { $0.title == nil }) {
                return (windowID: untitledFront.windowID, title: want)
            }
            return (windowID: candidates.first?.windowID, title: want)
        }
        // `CGWindowListCopyWindowInfo` orders on-screen windows front-to-back: `candidates.first`
        // is ALWAYS the frontmost window of `pid`. Never skip past an untitled frontmost window
        // to borrow a background window's title or ID!
        return candidates.first ?? (nil, nil)
    }

    private static func resolveFocusedField(
        from appElement: AXUIElement,
        includeTextSnippet: Bool
    ) -> (role: String?, label: String?, snippet: String?) {
        guard let focusedRef = copyAttribute(appElement, attribute: kAXFocusedUIElementAttribute) else {
            return (nil, nil, nil)
        }
        let element = focusedRef as! AXUIElement
        AXUIElementSetMessagingTimeout(element, 0.020)

        let role = copyString(element, attribute: kAXRoleAttribute)
        let subrole = copyString(element, attribute: kAXSubroleAttribute)

        // Never inspect password or secure text fields.
        if subrole == (kAXSecureTextFieldSubrole as String) {
            return ("SecureField", nil, nil)
        }

        let label = firstNonEmpty([
            copyString(element, attribute: kAXPlaceholderValueAttribute),
            copyString(element, attribute: kAXDescriptionAttribute),
            copyString(element, attribute: kAXTitleAttribute)
        ])

        guard includeTextSnippet, isTextEntryRole(role) else {
            return (role, label, nil)
        }

        let snippet = extractTextBeforeCursor(from: element)
        return (role, label, snippet)
    }

    private static func isTextEntryRole(_ role: String?) -> Bool {
        guard let role else { return false }
        let editableRoles: Set<String> = [
            kAXTextAreaRole as String,
            kAXTextFieldRole as String,
            kAXComboBoxRole as String,
            "AXSearchField"
        ]
        return editableRoles.contains(role)
    }

    /// Reads at most ~280 characters preceding the caret using O(1) parameterized range queries
    /// when supported, falling back to `kAXValueAttribute` only on bounded fields.
    private static func extractTextBeforeCursor(from element: AXUIElement) -> String? {
        if let selRef = copyAttribute(element, attribute: kAXSelectedTextRangeAttribute),
           CFGetTypeID(selRef) == AXValueGetTypeID() {
            let axVal = selRef as! AXValue
            var selected = CFRange(location: 0, length: 0)
            if AXValueGetValue(axVal, .cfRange, &selected), selected.location >= 0 {
                let start = max(0, selected.location - 280)
                let length = selected.location - start
                if length > 0 {
                    var queryRange = CFRange(location: start, length: length)
                    if let paramVal = AXValueCreate(.cfRange, &queryRange) {
                        var sliceRef: CFTypeRef?
                        let err = AXUIElementCopyParameterizedAttributeValue(
                            element,
                            kAXStringForRangeParameterizedAttribute as CFString,
                            paramVal,
                            &sliceRef
                        )
                        if err == .success, let str = sliceRef as? String {
                            return str
                        }
                    }
                } else if selected.location == 0 {
                    // Cursor is at position 0; nothing precedes it.
                    return nil
                }
            }
        }

        // Safe bounded fallback when parameterized range queries aren't implemented (e.g. web views).
        if let countRef = copyAttribute(element, attribute: kAXNumberOfCharactersAttribute) as? NSNumber,
           countRef.intValue > 6_000 {
            return nil
        }
        guard let full = copyString(element, attribute: kAXValueAttribute),
              !full.isEmpty,
              full.count <= 6_000 else {
            return nil
        }
        // Avoid echoing the placeholder string itself when Cocoa reports placeholder as value.
        if let placeholder = copyString(element, attribute: kAXPlaceholderValueAttribute),
           full == placeholder {
            return nil
        }
        return String(full.suffix(280))
    }

    private static func copyAttribute(_ element: AXUIElement, attribute: String) -> CFTypeRef? {
        var value: CFTypeRef?
        let status = AXUIElementCopyAttributeValue(element, attribute as CFString, &value)
        guard status == .success else { return nil }
        return value
    }

    private static func copyString(_ element: AXUIElement, attribute: String) -> String? {
        guard let ref = copyAttribute(element, attribute: attribute) as? String else {
            return nil
        }
        let trimmed = ref.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    private static func firstNonEmpty(_ candidates: [String?]) -> String? {
        for item in candidates {
            if let item, !item.isEmpty { return item }
        }
        return nil
    }
}
