// Adapted from MacHelpdesk/mac-underbar v0.1.5. See NOTICE.md (MIT).
import SwiftUI

@main @MainActor
final class Installer: NSObject, NSApplicationDelegate {
    static func main() {
        let app = NSApplication.shared
        let delegate = Installer()
        app.setActivationPolicy(.accessory)
        app.delegate = delegate
        withExtendedLifetime(delegate) { app.run() }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        Task { await install() }
    }

    /// 命令列是 App 內已簽章的工具。遇到既有命令時保留原狀。
    private func installCommand() {
        let files = FileManager.default
        let home = files.homeDirectoryForCurrentUser
        let folder = home.appending(path: ".local/bin")
        let link = folder.appending(path: "cc2codex")
        let target = [home.appending(path: "Applications"), URL(filePath: "/Applications")]
            .map { $0.appending(path: "CC2Codex.app/Contents/Helpers/cc2codex") }
            .first { files.isExecutableFile(atPath: $0.path) }
        guard let target, !files.fileExists(atPath: link.path) else { return }
        do {
            try files.createDirectory(at: folder, withIntermediateDirectories: true)
            try files.createSymbolicLink(at: link, withDestinationURL: target)
        } catch {
            let alert = NSAlert()
            alert.messageText = "App 已安裝，未建立命令列捷徑"
            alert.informativeText = "仍可在 CC2Codex 中同步。命令列工具位於 " + target.path
            alert.runModal()
        }
    }

    private func install() async {
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""
        let host = NSHostingController(rootView: InstallStatus(version: version, result: nil))
        host.safeAreaRegions = []
        let window = NSPanel(contentViewController: host)
        window.styleMask = [.titled, .fullSizeContentView, .nonactivatingPanel]
        window.title = "安裝 CC2Codex"
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.isMovableByWindowBackground = true
        window.isReleasedWhenClosed = false
        window.hidesOnDeactivate = false
        window.level = .floating
        window.setContentSize(host.view.fittingSize)
        window.center()
        window.orderFrontRegardless()
        do {
            let verification = try Verification()
            let running = RunningApp(verification: verification)
            let payload = Bundle.main.bundleURL.appending(path: "Contents/Helpers/CC2Codex.app")
            let installation = Installation(
                payload: payload,
                personal: FileManager.default.homeDirectoryForCurrentUser.appending(path: "Applications"),
                shared: URL(filePath: "/Applications", directoryHint: .isDirectory),
                verifiedBuild: verification.build, stop: running.stop, launch: running.launch)
            let result = try await installation.run()
            installCommand()
            host.rootView = InstallStatus(version: version, result: result)
            try? await Task.sleep(for: .seconds(2))
        } catch {
            window.orderOut(nil)
            let alert = NSAlert()
            alert.messageText = "未完成安裝"
            alert.informativeText = error.localizedDescription
            alert.addButton(withTitle: "好")
            NSApp.activate()
            alert.runModal()
        }
        window.close()
        NSApp.terminate(nil)
    }
}

struct InstallStatus: View {
    let version: String
    let result: Installation.Result?

    private var title: LocalizedStringResource {
        switch result {
        case nil: "正在安裝 CC2Codex \(version)"
        case .installed: "已安裝 CC2Codex \(version)"
        case .updated: "已更新至 CC2Codex \(version)"
        case .current: "已安裝相同版本的 CC2Codex"
        }
    }

    var body: some View {
        HStack(spacing: 14) {
            Image(nsImage: NSApplication.shared.applicationIconImage)
                .resizable().frame(width: 58, height: 58)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 5) {
                Text(title).font(.headline)
                if result == nil {
                    Text("如有舊版，會在原位置更新。")
                } else {
                    Text("開啟 CC2Codex，按「同步至 Codex」。")
                }
            }
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            if result == nil {
                ProgressView().controlSize(.small)
            } else {
                Image(systemName: "checkmark.circle.fill")
                    .foregroundStyle(.green).font(.title2)
                    .accessibilityHidden(true)
            }
        }
        .padding(20)
        .frame(width: 410, height: 108)
    }
}
