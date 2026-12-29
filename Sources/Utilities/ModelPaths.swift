import Foundation

internal enum ModelPaths {
    static let rootOverrideKey = "DictatorModelRoot"

    static func root(defaults: UserDefaults = .standard) -> URL {
        if let override = defaults.string(forKey: rootOverrideKey), !override.isEmpty {
            return URL(fileURLWithPath: override, isDirectory: true)
        }
        if let dir = try? HistoryStore.supportDirectory(defaults: defaults) {
            return dir.appendingPathComponent("models", isDirectory: true)
        }
        return FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/\(AppBrand.supportDirectoryName)/models", isDirectory: true)
    }

    static func directory(for model: ParakeetModel, defaults: UserDefaults = .standard) -> URL {
        root(defaults: defaults).appendingPathComponent(model.rawValue, isDirectory: true)
    }

    static func isPrepared(_ model: ParakeetModel, defaults: UserDefaults = .standard) -> Bool {
        isPrepared(model, root: root(defaults: defaults))
    }

    static func isPrepared(_ model: ParakeetModel, root: URL) -> Bool {
        guard model.isBark else { return false }
        let directory = root.appendingPathComponent(model.rawValue, isDirectory: true)
        return ["config.json", "model.safetensors"].allSatisfy { name in
            let url = directory.appendingPathComponent(name)
            guard let size = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize else { return false }
            return size > 0 && FileManager.default.isReadableFile(atPath: url.path)
        }
    }
}
