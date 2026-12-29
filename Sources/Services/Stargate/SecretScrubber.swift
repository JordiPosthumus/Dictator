import Foundation

/// Deterministic pre-flight credential redactor and sensitive-window policy.
/// Ensures API keys, bearer tokens, private keys, password managers, `.env` tabs, and personal chats
/// never leak into Stargate prompts, KV caches, screenshots, or Flight Logs.
internal enum SecretScrubber {
    private static let patterns: [NSRegularExpression] = {
        let rawPatterns = [
            #"-----BEGIN [A-Z0-9 ]*PRIVATE KEY-----[\s\S]*?(?:-----END [A-Z0-9 ]*PRIVATE KEY-----|$)"#,
            #"\bsk-[A-Za-z0-9_\-]{20,}\b"#,
            #"\b(?:ghp|gho|ghu|ghs|ghr)_[A-Za-z0-9]{20,}\b"#,
            #"\bgithub_pat_[A-Za-z0-9_]{22,}\b"#,
            #"\bAKIA[0-9A-Z]{16}\b"#,
            #"\bxox[baprs]-[A-Za-z0-9\-]{16,}\b"#,
            #"(?i)\bBearer\s+[A-Za-z0-9._\-]{20,}\b"#,
            #"(?i)\b(?:api[_-]?key|secret[_-]?key|access[_-]?token|auth[_-]?token|password|passwd)\s*[:=]\s*['"]?[A-Za-z0-9._\-/+=]{8,}['"]?"#
        ]
        return rawPatterns.compactMap { try? NSRegularExpression(pattern: $0) }
    }()

    static func scrub(_ input: String) -> String {
        guard !input.isEmpty else { return input }
        var current = input
        for regex in patterns {
            let range = NSRange(current.startIndex..<current.endIndex, in: current)
            current = regex.stringByReplacingMatches(
                in: current,
                options: [],
                range: range,
                withTemplate: "[REDACTED_SECRET]"
            )
        }
        return current
    }

    static func scrubOptional(_ input: String?) -> String? {
        guard let input else { return nil }
        return scrub(input)
    }
}

internal enum SensitiveContextPolicy {
    private static let blockedBundleSubstrings: [String] = [
        "1password", "bitwarden", "keychainaccess", "passwords",
        "dashlane", "lastpass", "keepass", "protonpass"
    ]

    private static let blockedAppNames: Set<String> = [
        "1password", "bitwarden", "keychain access", "passwords",
        "dashlane", "lastpass", "keepassxc", "proton pass"
    ]

    private static let browserBundleSubstrings: [String] = [
        "com.apple.safari", "com.google.chrome", "company.thebrowser.browser",
        "org.mozilla.firefox", "com.brave.browser", "com.microsoft.edgemac",
        "com.kagi.kagimacos", "com.vivaldi.vivaldi", "com.duckduckgo.macos",
        "app.zen-browser.zen", "org.chromium.chromium"
    ]

    private static let browserAppNames: Set<String> = [
        "safari", "google chrome", "chrome", "arc", "firefox",
        "brave browser", "microsoft edge", "orion", "vivaldi", "duckduckgo", "zen"
    ]

    private static let sensitiveTitleRegex: NSRegularExpression? = try? NSRegularExpression(
        pattern: #"(?i)(?:^|[\s/\\])(?:\.env(?:rc|\.[a-z0-9_\-]+)?|\.npmrc|\.netrc|id_rsa|id_ed25519|credentials\.json|secrets\.ya?ml)(?:$|[\s\u2013\u2014\-:*+\)])|\b(?:private browsing|incognito)\b"#
    )

    /// Returns `true` when active-window Vision snapshots and text-field cursor snippets
    /// must be automatically muted for safety.
    static func shouldMuteVisualAndFieldScrape(for target: DictationTarget?) -> Bool {
        guard let target else { return false }
        if target.fieldRole == "SecureField" { return true }
        if target.isPersonalChat { return true }

        let bundleLower = target.bundleIdentifier.lowercased()
        let appLower = target.appName.lowercased()
        if blockedAppNames.contains(appLower) { return true }
        if blockedBundleSubstrings.contains(where: { bundleLower.contains($0) }) { return true }

        if let title = target.windowTitle, !title.isEmpty {
            if let regex = sensitiveTitleRegex {
                let range = NSRange(title.startIndex..<title.endIndex, in: title)
                if regex.firstMatch(in: title, options: [], range: range) != nil {
                    return true
                }
            }
        } else {
            // If the active target is a web browser and its window title could not be verified,
            // mute VISION automatically so Private/Incognito tabs are never snapshotted blindly.
            let isBrowser = browserAppNames.contains(appLower)
                || browserBundleSubstrings.contains(where: { bundleLower.contains($0) })
            if isBrowser {
                return true
            }
        }
        return false
    }
}
