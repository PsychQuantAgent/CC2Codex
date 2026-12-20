// Adapted from MacHelpdesk/mac-underbar v0.1.5. See NOTICE.md (MIT).
import Foundation
import Testing

@testable import Installer

@MainActor
struct InstallationTests {
    @Test func recognizesDownloadLocationsWithoutMatchingSimilarlyNamedFolders() {
        let downloads = URL(filePath: "/example/Downloads")
        for location in [
            "/example/Downloads/CC2Codex-2.app",
            "/var/folders/aa/example/T/AppTranslocation/example/d/CC2Codex-2.app",
            "/private/var/folders/aa/example/T/AppTranslocation/example/d/CC2Codex-2.app",
        ] {
            #expect(RunningApp.isDownload(URL(filePath: location), downloads: downloads))
        }
        for location in [
            "/example/Downloads-old/CC2Codex.app", "/example/Downloads/../Other/CC2Codex.app",
            "/Applications/CC2Codex.app", "/developer/AppTranslocation/CC2Codex.app",
        ] {
            #expect(!RunningApp.isDownload(URL(filePath: location), downloads: downloads))
        }
    }

    private final class Fixture {
        let files = FileManager.default
        let root: URL
        let personal: URL
        let shared: URL
        let payload: URL
        var stopped: [URL] = []
        var launched: [Int] = []
        var wasRunning = true
        var refuseStop = false
        var rejectStage = false
        var failLaunch = false
        var duringStop: (() throws -> Void)?

        init() throws {
            root = files.temporaryDirectory.appending(path: UUID().uuidString)
            personal = root.appending(path: "UserApps")
            shared = root.appending(path: "SharedApps")
            payload = root.appending(path: "Package/CC2Codex.app")
            try create(payload, build: 6)
        }

        func create(_ app: URL, build: Int) throws {
            try files.createDirectory(at: app, withIntermediateDirectories: true)
            try Data(String(build).utf8).write(to: app.appending(path: "version"))
        }

        func read(_ app: URL) throws -> Int {
            guard let value = try? String(contentsOf: app.appending(path: "version"), encoding: .utf8),
                let build = Int(value), build > 0
            else { throw InstallError.invalidApp }
            return build
        }

        @MainActor func run() async throws -> Installation.Result {
            try await Installation(
                payload: payload, personal: personal, shared: shared,
                verifiedBuild: { url in
                    if self.rejectStage && url.deletingLastPathComponent().lastPathComponent.hasPrefix(".underbar-")
                    {
                        throw InstallError.invalidApp
                    }
                    return try self.read(url)
                },
                stop: { url in
                    self.stopped.append(url)
                    if self.refuseStop { throw InstallError.busy }
                    try self.duringStop?()
                    return self.wasRunning
                },
                launch: { url in
                    let version = try self.read(url)
                    self.launched.append(version)
                    if self.failLaunch && version == 6 { throw InstallError.launch }
                }
            ).run()
        }
    }

    private func fixture(_ test: (Fixture) async throws -> Void) async throws {
        let fixture = try Fixture()
        defer { try? FileManager.default.removeItem(at: fixture.root) }
        try await test(fixture)
        for folder in [fixture.personal, fixture.shared] {
            let contents = (try? fixture.files.contentsOfDirectory(atPath: folder.path)) ?? []
            #expect(!contents.contains { $0.hasPrefix(".underbar-") })
        }
    }

    @Test func firstInstallUsesPersonalApplications() async throws {
        try await fixture { f in
            f.wasRunning = false
            let result = try await f.run()
            #expect(result == .installed)
            #expect(try f.read(f.personal.appending(path: "CC2Codex.app")) == 6)
            #expect(!f.files.fileExists(atPath: f.shared.path))
            #expect(f.launched == [6])
            #expect(try f.read(f.payload) == 6)
        }
    }

    @Test(arguments: [false, true])
    func replacesOnlyTheExistingCopy(inShared: Bool) async throws {
        try await fixture { f in
            let folder = inShared ? f.shared : f.personal
            let target = folder.appending(path: "CC2Codex.app")
            try f.create(target, build: 5)
            let leftover = target.appending(path: "obsolete")
            try Data([1]).write(to: leftover)
            let settings = f.root.appending(path: "settings.plist")
            try Data([2]).write(to: settings)
            let result = try await f.run()
            #expect(result == .updated)
            #expect(try f.read(target) == 6)
            #expect(!f.files.fileExists(atPath: leftover.path))
            #expect(f.stopped.map(\.path) == [target.path])
            #expect(f.launched == [6])
            #expect(try Data(contentsOf: settings) == Data([2]))
            #expect(!f.files.fileExists(atPath: (inShared ? f.personal : f.shared).path))
        }
    }

    @Test func sameBuildDoesNotReplaceOrQuit() async throws {
        try await fixture { f in
            let target = f.personal.appending(path: "CC2Codex.app")
            try f.create(target, build: 6)
            let sentinel = target.appending(path: "sentinel")
            try Data([3]).write(to: sentinel)
            let result = try await f.run()
            #expect(result == .current)
            #expect(f.stopped.isEmpty)
            #expect(f.launched == [6])
            #expect(try Data(contentsOf: sentinel) == Data([3]))
        }
    }

    @Test func willNotDowngradeOrReplaceUnrecognizedApp() async throws {
        for version in [0, 7] {
            try await fixture { f in
                let target = f.personal.appending(path: "CC2Codex.app")
                try f.create(target, build: version)
                await #expect(throws: InstallError.self) { try await f.run() }
                #expect(f.stopped.isEmpty && f.launched.isEmpty)
                #expect(try Data(contentsOf: target.appending(path: "version")) == Data(String(version).utf8))
            }
        }
    }

    @Test func duplicateInstallationsAreNotTouched() async throws {
        try await fixture { f in
            try f.create(f.personal.appending(path: "CC2Codex.app"), build: 4)
            try f.create(f.shared.appending(path: "CC2Codex.app"), build: 5)
            await #expect(throws: InstallError.self) { try await f.run() }
            #expect(f.stopped.isEmpty && f.launched.isEmpty)
            #expect(try f.read(f.personal.appending(path: "CC2Codex.app")) == 4)
            #expect(try f.read(f.shared.appending(path: "CC2Codex.app")) == 5)
        }
    }

    @Test func fileOrSymlinkIsNotReplaced() async throws {
        try await fixture { f in
            try f.files.createDirectory(at: f.personal, withIntermediateDirectories: false)
            let target = f.personal.appending(path: "CC2Codex.app")
            try Data([9]).write(to: target)
            await #expect(throws: InstallError.self) { try await f.run() }
            #expect(try Data(contentsOf: target) == Data([9]))
            try f.files.removeItem(at: target)
            let other = f.root.appending(path: "Other.app")
            try f.create(other, build: 2)
            try f.files.createSymbolicLink(at: target, withDestinationURL: other)
            await #expect(throws: InstallError.self) { try await f.run() }
            #expect(try f.read(other) == 2)
            try f.files.removeItem(at: other)
            await #expect(throws: InstallError.self) { try await f.run() }
            #expect(try f.files.destinationOfSymbolicLink(atPath: target.path) == other.path)
            #expect(f.stopped.isEmpty && f.launched.isEmpty)
        }
    }

    @Test func refusesToQuitOrInvalidStageKeepsOldVersion() async throws {
        for refuseStop in [false, true] {
            try await fixture { f in
                let target = f.personal.appending(path: "CC2Codex.app")
                try f.create(target, build: 5)
                f.refuseStop = refuseStop
                f.rejectStage = !refuseStop
                await #expect(throws: InstallError.self) { try await f.run() }
                #expect(f.stopped.count == (refuseStop ? 1 : 0))
                #expect(f.launched.isEmpty)
                #expect(try f.read(target) == 5)
            }
        }
    }

    @Test func failedLaunchRestoresAndRestartsOnlyPreviouslyRunningCopy() async throws {
        for running in [false, true] {
            try await fixture { f in
                let target = f.shared.appending(path: "CC2Codex.app")
                try f.create(target, build: 5)
                f.wasRunning = running
                f.failLaunch = true
                await #expect(throws: InstallError.self) { try await f.run() }
                #expect(try f.read(target) == 5)
                #expect(f.launched == (running ? [6, 5] : [6]))
            }
        }
    }

    @Test func failedFreshInstallLeavesNoBrokenApp() async throws {
        try await fixture { f in
            f.wasRunning = false
            f.failLaunch = true
            await #expect(throws: InstallError.self) { try await f.run() }
            #expect(!f.files.fileExists(atPath: f.personal.appending(path: "CC2Codex.app").path))
            #expect(f.launched == [6])
        }
    }

    @Test func doesNotOverwriteAnAppChangedWhileQuitting() async throws {
        try await fixture { f in
            let target = f.personal.appending(path: "CC2Codex.app")
            try f.create(target, build: 5)
            let moved = f.root.appending(path: "Moved.app")
            f.duringStop = { [unowned f] in
                try f.files.moveItem(at: target, to: moved)
                try f.create(target, build: 8)
            }
            await #expect(throws: InstallError.self) { try await f.run() }
            #expect(try f.read(target) == 8)
            #expect(try f.read(moved) == 5)
            #expect(f.launched.isEmpty)
        }
    }
}
