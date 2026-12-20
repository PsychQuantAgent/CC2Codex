// Adapted from MacHelpdesk/mac-underbar v0.1.5. See NOTICE.md (MIT).
import AppKit

@MainActor
struct RunningApp {
    let verification: Verification

    static func isDownload(_ url: URL, downloads: URL) -> Bool {
        let path = url.standardizedFileURL.pathComponents
        let temporary =
            path.starts(with: ["/", "var", "folders"])
            || path.starts(with: ["/", "private", "var", "folders"])
        return path.starts(with: downloads.standardizedFileURL.pathComponents)
            || (temporary && path.contains("AppTranslocation"))
    }

    private var instances: [NSRunningApplication] {
        NSRunningApplication.runningApplications(withBundleIdentifier: Verification.identifier)
    }

    /// 先確認每一份都屬於同一版，再正常結束從下載檔啟動的副本。下載檔本身留在原處。
    private func existing(at url: URL) async throws -> NSRunningApplication? {
        let downloads = FileManager.default.homeDirectoryForCurrentUser.appending(path: "Downloads")
        var installed: NSRunningApplication?
        var duplicates: [NSRunningApplication] = []
        for app in instances {
            guard let source = app.bundleURL, verification.matches(app.processIdentifier, installedAt: url)
            else { throw InstallError.differentLocation }
            if source.standardizedFileURL.path == url.standardizedFileURL.path {
                guard installed == nil else { throw InstallError.duplicate }
                installed = app
            } else if Self.isDownload(source, downloads: downloads) {
                duplicates.append(app)
            } else {
                throw InstallError.differentLocation
            }
        }
        for duplicate in duplicates { try await quit(duplicate) }
        return installed
    }

    private func quit(_ app: NSRunningApplication) async throws {
        guard app.isTerminated || app.terminate() else { throw InstallError.busy }
        for _ in 0..<60 {
            if app.isTerminated && !instances.contains(app) { return }
            try await Task.sleep(for: .milliseconds(100))
        }
        throw InstallError.busy
    }

    func stop(at url: URL) async throws -> Bool {
        guard let app = try await existing(at: url) else { return false }
        try await quit(app)
        guard instances.isEmpty else { throw InstallError.busy }
        return true
    }

    func launch(at url: URL) async throws {
        if let app = try await existing(at: url) {
            guard !app.isTerminated, app.isFinishedLaunching else { throw InstallError.busy }
            return
        }
        let config = NSWorkspace.OpenConfiguration()
        config.activates = true
        let app = try await NSWorkspace.shared.openApplication(at: url, configuration: config)
        try await Task.sleep(for: .seconds(1))
        guard !app.isTerminated, app.isFinishedLaunching, try await existing(at: url) == app
        else { throw InstallError.launch }
    }
}
