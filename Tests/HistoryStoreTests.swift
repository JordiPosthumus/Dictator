import XCTest
import SwiftData
import SQLite3
@testable import Dictator

@MainActor
final class HistoryStoreTests: XCTestCase {
    private func temporaryRoot() throws -> URL {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("dictator-history-test-\(UUID())")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        addTeardownBlock { try FileManager.default.removeItem(at: root) }
        return root
    }

    private func container(_ url: URL) throws -> ModelContainer {
        let schema = Schema([TranscriptionRecord.self])
        return try ModelContainer(for: schema, configurations: [ModelConfiguration(schema: schema, url: url)])
    }

    func testNewInstallationUsesDedicatedNoindexStoreWith0700Permissions() throws {
        let root = try temporaryRoot()
        let url = try HistoryStore.prepareURL(applicationSupport: root)
        XCTAssertEqual(url, root.appendingPathComponent("Dictator.noindex/history.store"))
        let perms = try FileManager.default.attributesOfItem(atPath: url.deletingLastPathComponent().path)[.posixPermissions] as? Int
        XCTAssertEqual(perms, 0o700)
        let context = ModelContext(try container(url))
        context.insert(TranscriptionRecord(text: "New private history", provider: .parakeet))
        try context.save()
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<TranscriptionRecord>()), 1)
    }

    func testSupportRootOverrideKeepsTestHistoryOutOfTheSharedLocation() throws {
        let root = try temporaryRoot()
        let name = "Dictator.HistoryStoreTests.\(UUID())"
        let defaults = UserDefaults(suiteName: name)!
        defer { defaults.removePersistentDomain(forName: name) }
        defaults.set(root.path, forKey: HistoryStore.supportRootOverrideKey)

        let url = try HistoryStore.prepareURL(defaults: defaults)
        XCTAssertEqual(url, root.appendingPathComponent("Dictator.noindex/history.store"))
        XCTAssertTrue(FileManager.default.fileExists(atPath: url.deletingLastPathComponent().path))
    }
}
