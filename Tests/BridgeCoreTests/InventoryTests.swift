import Foundation
import Testing

@testable import BridgeCore

final class Fixture {
    let temp = FileManager.default.temporaryDirectory.appending(path: "CC2Codex 試用 " + UUID().uuidString)
    var claude: URL { temp.appending(path: "Claude's Home") }
    var codex: URL { temp.appending(path: "Codex Space") }
    var locations: Locations { Locations(claude: claude, codex: codex, executable: nil) }
    var flags = [String: Bool]()
    var records = [String: [JSONObject]]()
    var fake: StubCodex
    var engine: Engine {
        Engine(locations: locations, client: fake, tool: temp.appending(path: "CLI's tool"))
    }
    init() {
        fake = StubCodex()
    }
    deinit { try? FileManager.default.removeItem(at: temp) }

    @discardableResult
    func add(
        _ id: String = "paper@examples", version: String = "1.0", active: Bool = true, scope: String = "user",
        files: [String: String] = ["skills/outline/SKILL.md": "---\nname: outline\ndescription: 列出大綱\n---\nHello"]
    ) throws -> URL {
        let root = claude.appending(path: "plugins/cache/\(id)/\(version)")
        for (relative, body) in files {
            let url = root.appending(path: relative)
            try FileManager.default.createDirectory(
                at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try body.write(to: url, atomically: true, encoding: .utf8)
        }
        flags[id] = active
        records[id] = [["scope": scope, "version": version, "installPath": root.path]]
        try save()
        return root
    }
    func save() throws {
        try FileManager.default.createDirectory(
            at: claude.appending(path: "plugins"), withIntermediateDirectories: true)
        try writeObject(["enabledPlugins": flags], at: claude.appending(path: "settings.json"))
        try writeObject(
            ["version": 2, "plugins": records], at: claude.appending(path: "plugins/installed_plugins.json"))
    }
}

// 每項測試有自己的獨立暫存目錄與替身，從不呼叫使用者環境的 Codex。
final class StubCodex: CodexDriver, @unchecked Sendable {
    var state = CodexState()
    var operations: [String] = []
    var failOnce: String?
    var omitOnce: String?
    func inspect() throws -> CodexState { state }
    func addCatalog(_ url: URL) throws {
        state.catalog = url
        operations.append("market+")
    }
    func removeCatalog() throws {
        state.catalog = nil
        operations.append("market-")
    }
    func add(_ alias: String) throws {
        let id = alias + "@" + Bridge.catalog
        let registry = try CatalogWriter.registry(at: #require(state.catalog))
        let entries = try #require(registry.records[alias]?.entries)
        state.plugins[id] = true
        state.skills[id] = Set(entries)
        operations.append("+" + alias)
        if omitOnce == alias {
            omitOnce = nil
            state.skills[id] = []
        }
        if failOnce == alias {
            failOnce = nil
            throw BridgeError("模擬失敗")
        }
    }
    func remove(_ alias: String) throws {
        let id = alias + "@" + Bridge.catalog
        state.plugins[id] = nil
        state.skills[id] = nil
        operations.append("-" + alias)
    }
}

struct InventoryTests {
    @Test func onlyUserScopeAndEnabledSources() throws {
        let f = Fixture()
        try f.add()
        try f.add("local@demo", scope: "project")
        try f.add("off@demo", active: false)
        let inventory = try Scanner(f.locations).scan()
        #expect(inventory.plugins.count == 2)
        #expect(inventory.enabledCount == 1)
        #expect(inventory.plugins.first { $0.name == "off" }?.entries.isEmpty == true)
        #expect(throws: BridgeError.self) { try f.engine.render(id: "off@demo", entry: "outline") }
    }

    @Test func foldedDescriptionAndManualFlag() throws {
        let f = Fixture()
        try f.add(files: [
            "skills/help/SKILL.md":
                "---\r\nname: hello\r\ndescription: >-\r\n  第一行\r\n  第二行\r\ndisable-model-invocation: true\r\n---\r\nBody"
        ])
        let list = try Scanner(f.locations).scan()
        let item = try #require(list.plugins.first?.entries.first)
        #expect(item.name == "hello")
        #expect(item.manual)
        #expect(item.summary == "第一行 第二行")
    }

    @Test func commandCollisionAndReferenceSkills() throws {
        let f = Fixture()
        try f.add(files: [
            "skills/hello/SKILL.md": "# Example", "commands/hello.md": "# Hello",
            "skills/hello/upstream/SKILL.md": "Not a second skill", "commands/group/demo.md": "Demo",
        ])
        let list = try Scanner(f.locations).scan()
        let entries = try #require(list.plugins.first?.entries)
        #expect(Set(entries.map(\.name)) == ["hello", "cmd-hello", "demo"])
        #expect(entries.filter { $0.manual }.count == 2)
    }

    @Test func missingSourceIsNotClaimedAsWorking() throws {
        let f = Fixture()
        try f.add(files: [:])
        let status = try f.engine.dashboard()
        #expect(status.items.first?.connection == .missing)
        #expect(status.verifiedCount == 0)
    }

    @Test func separateUntranslatedComponents() throws {
        let f = Fixture()
        try f.add(files: [
            ".mcp.json": "{}", "hooks/hooks.json": "{}", ".lsp.json": "{}", "agents/help.md": "Example",
        ])
        let row = try #require(f.engine.dashboard().items.first)
        #expect(row.connection == .pending)
        #expect(Set(row.source.components) == [.mcp, .hooks, .agents, .lsp])
    }

    @Test func neverExecutesOriginalAndNeverCopiesCredentials() throws {
        let f = Fixture()
        let marker = f.temp.appending(path: "unexpected")
        let body =
            "---\nname: demo\ndescription: 範例\nhooks:\n  Stop: []\n---\n!\u{60}touch '\(marker.path)'\u{60}\nORIGINAL_BODY"
        try f.add(files: [
            "skills/demo/SKILL.md": body, ".mcp.json": "PRIVATE_CONFIG", "hooks/hooks.json": "NO_HOOK",
            "extra": "other",
        ])
        _ = try f.engine.sync()
        let generated = f.locations.catalog.appending(path: "plugins/paper")
        let text = try String(contentsOf: generated.appending(path: "skills/demo/SKILL.md"), encoding: .utf8)
        #expect(!text.contains("ORIGINAL_BODY"))
        #expect(!text.contains("PRIVATE_CONFIG"))
        #expect(!text.contains("NO_HOOK"))
        #expect(!generated.appending(path: ".mcp.json").exists)
        #expect(!generated.appending(path: "hooks").exists)
        #expect(!generated.appending(path: "extra").exists)
        let result = try f.engine.render(id: "paper@examples", entry: "demo")
        #expect(result.contains("ORIGINAL_BODY"))
        #expect(!result.contains("Stop: []"))
        #expect(!marker.exists)
    }

    @Test func newBodyIsReadWithoutResyncAndDisabledSourceStops() throws {
        let f = Fixture()
        try f.add()
        _ = try f.engine.sync()
        try f.add(
            version: "2.0",
            files: ["skills/outline/SKILL.md": "---\nname: outline\ndescription: 列出大綱\n---\nNew body"])
        #expect(try f.engine.render(id: "paper@examples", entry: "outline").contains("New body"))
        #expect(try !f.engine.sync().changed)
        f.flags["paper@examples"] = false
        try f.save()
        #expect(throws: BridgeError.self) { try f.engine.render(id: "paper@examples", entry: "outline") }
        let result = try f.engine.sync()
        #expect(result.removed == 1)
        #expect(f.fake.state.plugins["paper@cc2codex-local"] == nil)
    }

    @Test func registryIDCannotEscapeFolder() throws {
        let f = Fixture()
        try f.save()
        f.records["../wrong@demo"] = [["scope": "user", "installPath": f.claude.path]]
        try f.save()
        #expect(throws: BridgeError.self) { try f.engine.sync() }
        #expect(f.fake.operations.isEmpty)
    }

    @Test func declaredCustomRootAndExternalResourceDoNotEscape() throws {
        let f = Fixture()
        try f.add(files: [
            ".claude-plugin/plugin.json": "{\"skills\":[\"./custom/tool\",\"../outside\"]}",
            "custom/tool/SKILL.md": "# Test",
        ])
        let row = try #require(Scanner(f.locations).scan().plugins.first)
        #expect(row.entries.map(\.name) == ["tool"])
        #expect(!row.warnings.isEmpty)
    }
}
