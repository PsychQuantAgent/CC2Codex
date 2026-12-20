import Foundation
import Testing

@testable import BridgeCore

@MainActor
struct ChangeMonitorTests {
    @Test func watchesAtomicReplacementsAndStopsWhenDisabled() async throws {
        let fixture = Fixture()
        try fixture.add()
        var sourceCount = 0
        var catalogCount = 0
        let observer = ChangeMonitor(locations: fixture.locations) { source, catalog in
            if source { sourceCount += 1 }
            if catalog { catalogCount += 1 }
        }
        defer { observer.stop() }
        func awaitSource(_ count: Int) async throws {
            for _ in 0..<60 {
                if sourceCount >= count { return }
                try await Task.sleep(for: .milliseconds(100))
            }
            Issue.record("未收到外掛清單更新通知。")
        }
        observer.start(watchClaude: true)
        let settings = fixture.claude.appending(path: "settings.json")
        let original = try Data(contentsOf: settings)
        try original.write(to: settings, options: .atomic)
        try await awaitSource(1)
        try Data("{\"enabledPlugins\":{}}".utf8).write(to: settings, options: .atomic)
        try await awaitSource(2)
        try original.write(to: settings, options: .atomic)
        try await awaitSource(3)
        observer.start(watchClaude: false)
        let last = sourceCount
        try original.write(to: settings, options: .atomic)
        try await Task.sleep(for: .milliseconds(1100))
        #expect(sourceCount == last)
        #expect(catalogCount == 0)
    }
}
