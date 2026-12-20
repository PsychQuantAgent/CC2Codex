import Foundation
import Testing

@testable import BridgeCore

struct SyncTests {
    @Test func overlappingSyncIsRejectedButNextSyncCanStartWithAnInheritedDescriptor() throws {
        let f = Fixture()
        try f.add()
        let first = try StoreLock(f.locations.store)
        let otherDescriptor = dup(first.fd)
        defer { if otherDescriptor >= 0 { close(otherDescriptor) } }
        #expect(throws: BridgeError.self) { try f.engine.sync() }
        #expect(f.fake.operations.isEmpty)
        first.release()
        try #require(otherDescriptor >= 0)
        let result = try f.engine.sync()
        #expect(result.dashboard.verifiedCount == 1)
    }

    @Test func consecutivePauseAndResumeDoesNotLeaveLocksBehind() throws {
        let f = Fixture()
        try f.add()
        for _ in 1...15 {
            _ = try f.engine.sync(pausing: "paper@examples")
            let restored = try f.engine.sync(resuming: "paper@examples")
            #expect(restored.dashboard.verifiedCount == 1)
        }
    }

    @Test func dryRunDoesNotModifyAnything() throws {
        let f = Fixture()
        try f.add()
        let page = try f.engine.dashboard()
        #expect(page.pendingChanges == 1)
        #expect(f.fake.operations.isEmpty)
        #expect(!f.locations.store.exists)
    }

    @Test func verifiedSyncIsIdempotent() throws {
        let f = Fixture()
        try f.add()
        let first = try f.engine.sync()
        #expect(first.installed == 2)
        #expect(first.dashboard.verifiedCount == 1)
        #expect(first.dashboard.managerEnabled)
        f.fake.operations.removeAll()
        let second = try f.engine.sync()
        #expect(!second.changed)
        #expect(f.fake.operations.isEmpty)
        #expect(second.dashboard.updated == first.dashboard.updated)
    }

    @Test func existingNativeAndUserDisabledNeverOverwritten() throws {
        let f = Fixture()
        try f.add()
        try f.add("keep-off@home")
        f.fake.state.plugins = ["paper@examples": true, "keep-off@home": false]
        f.fake.state.skills = ["paper@examples": ["outline"]]
        let start = f.fake.state
        let report = try f.engine.sync()
        #expect(report.installed == 1)
        #expect(report.dashboard.nativeCount == 1)
        #expect(report.dashboard.verifiedCount == 1)
        #expect(report.dashboard.items.first { $0.id == "keep-off@home" }?.connection == .disabled)
        try f.engine.disconnect()
        #expect(f.fake.state == start)
    }

    @Test func duplicateNamesAndPartiallyAvailableNativeUseSeparateNamespaces() throws {
        let f = Fixture()
        try f.add(files: ["skills/outline/SKILL.md": "skill", "commands/preview.md": "hello"])
        try f.add("paper@other")
        f.fake.state.plugins["paper@examples"] = true
        f.fake.state.skills["paper@examples"] = ["outline"]
        let rows = try f.engine.sync().dashboard.items
        #expect(Set(rows.map(\.alias)).count == 2)
        let source = try #require(rows.first { $0.id == "paper@examples" })
        #expect(source.alias != "paper")
        #expect(source.native == ["outline"])
        #expect(source.verified == ["preview"])
        #expect(source.verifiedCount == 2)
        #expect(f.fake.state.skills["paper@examples"] == ["outline"])
    }

    @Test func singlePauseAndResume() throws {
        let f = Fixture()
        try f.add()
        try f.add("notes@other")
        _ = try f.engine.sync()
        _ = try f.engine.sync(pausing: "paper@examples")
        #expect(f.fake.state.plugins["paper@cc2codex-local"] == nil)
        #expect(f.fake.state.plugins["notes@cc2codex-local"] == true)
        #expect(throws: BridgeError.self) { try f.engine.render(id: "paper@examples", entry: "outline") }
        let resumed = try f.engine.sync(resuming: "paper@examples")
        #expect(resumed.installed == 1)
        #expect(resumed.dashboard.verifiedCount == 2)
    }

    @Test func cannotClaimForeignMarketplace() throws {
        let f = Fixture()
        try f.add()
        f.fake.state.catalog = f.temp.appending(path: "other")
        #expect(throws: BridgeError.self) { try f.engine.sync() }
        #expect(!f.locations.catalog.exists)
        #expect(f.fake.operations.isEmpty)
    }

    @Test func cannotOverwriteUnmanagedFolder() throws {
        let f = Fixture()
        try f.add()
        try FileManager.default.createDirectory(at: f.locations.catalog, withIntermediateDirectories: true)
        let original = f.locations.catalog.appending(path: "keep")
        try Data([9]).write(to: original)
        #expect(throws: BridgeError.self) { try f.engine.sync() }
        #expect(throws: BridgeError.self) { try f.engine.disconnect() }
        #expect(try Data(contentsOf: original) == Data([9]))
    }

    @Test func firstSyncFailureRollsBackMarketplaceAndNewPlugins() throws {
        let f = Fixture()
        try f.add()
        try f.add("notes@other")
        f.fake.state.plugins["unrelated@original"] = true
        let before = f.fake.state
        f.fake.failOnce = "paper"
        #expect(throws: BridgeError.self) { try f.engine.sync() }
        #expect(f.fake.state == before)
        #expect(!f.locations.catalog.exists)
    }

    @Test func failedUpgradeRestoresPreviousCatalogAndSkills() throws {
        let f = Fixture()
        try f.add()
        _ = try f.engine.sync()
        let before = f.fake.state
        let marker = f.locations.catalog.appending(path: CatalogWriter.marker)
        let old = try Data(contentsOf: marker)
        try f.add(version: "2", files: ["skills/new/SKILL.md": "new"])
        f.fake.failOnce = "paper"
        #expect(throws: BridgeError.self) { try f.engine.sync() }
        #expect(f.fake.state == before)
        #expect(try Data(contentsOf: marker) == old)
        #expect(try f.engine.sync().dashboard.verifiedCount == 1)
        #expect(f.fake.state.skills["paper@cc2codex-local"] == ["new"])
    }

    @Test func installWithoutLoadingIsNotSuccess() throws {
        let f = Fixture()
        try f.add()
        f.fake.omitOnce = "paper"
        #expect(throws: BridgeError.self) { try f.engine.sync() }
        #expect(f.fake.state.plugins.isEmpty)
        #expect(!f.locations.catalog.exists)
    }

    @Test func brokenClaudeInventoryDoesNotRemoveExistingEntries() throws {
        let f = Fixture()
        try f.add()
        _ = try f.engine.sync()
        let previous = f.fake.state
        try Data("bad json".utf8).write(to: f.claude.appending(path: "plugins/installed_plugins.json"))
        #expect(throws: (any Error).self) { try f.engine.sync() }
        #expect(f.fake.state == previous)
        f.records.removeAll()
        try f.save()
        #expect(throws: BridgeError.self) { try f.engine.sync() }
        #expect(f.fake.state == previous)
    }

    @Test func aliasNeverUsesThePluginManagerName() throws {
        let f = Fixture()
        try f.add("cc2codex@examples")
        let page = try f.engine.sync().dashboard
        #expect(page.items.first?.alias != Bridge.manager)
        #expect(page.managerEnabled)
    }
}
