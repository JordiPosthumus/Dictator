import Foundation

/// Secure, Spotlight-excluded (`0700`) Application Support root for Dictator.
internal enum HistoryStore {
    static let supportRootOverrideKey = "DictatorSupportRoot"

    static func supportDirectory(applicationSupport: URL? = nil, defaults: UserDefaults = .standard) throws -> URL {
        let files = FileManager.default
        let support: URL
        if let applicationSupport {
            support = applicationSupport
        } else if let override = defaults.string(forKey: supportRootOverrideKey), !override.isEmpty {
            support = URL(fileURLWithPath: override, isDirectory: true)
            try files.createDirectory(at: support, withIntermediateDirectories: true)
        } else {
            support = try files.url(
                for: .applicationSupportDirectory,
                in: .userDomainMask,
                appropriateFor: nil,
                create: true
            )
        }
        let directory = support.appendingPathComponent(AppBrand.supportDirectoryName, isDirectory: true)
        try files.createDirectory(
            at: directory,
            withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700]
        )
        try? files.setAttributes([.posixPermissions: 0o700], ofItemAtPath: directory.path)
        return directory
    }

    static func prepareURL(applicationSupport: URL? = nil, defaults: UserDefaults = .standard) throws -> URL {
        let directory = try supportDirectory(applicationSupport: applicationSupport, defaults: defaults)
        return directory.appendingPathComponent("history.store")
    }
}
