import BridgeCore
import SwiftUI

@main
struct CC2CodexApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var delegate
    @State private var model = Workspace()

    var body: some Scene {
        Window("CC2Codex", id: "main") {
            MainWindow(model: model)
                .frame(minWidth: 950, minHeight: 640)
                .task {
                    delegate.model = model
                    model.start()
                }
        }
        .defaultSize(width: 1168, height: 736)
        .commands {
            CommandGroup(after: .newItem) {
                Button("重新整理") { model.refresh() }
                    .keyboardShortcut("r").disabled(model.busy)
                Button("同步至 Codex") { model.synchronize() }
                    .keyboardShortcut(.return).disabled(!model.canSync)
                Divider()
                Button("取消所有連結…") { model.confirmRemoval = true }
                    .disabled(!model.canDisconnect)
            }
        }
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    weak var model: Workspace?
    func applicationWillTerminate(_ notification: Notification) { model?.stopWatching() }
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard let model, model.writing else { return .terminateNow }
        model.quitWhenFinished = true
        return .terminateLater
    }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
}
