import AppKit
import BridgeCore
import Observation
import SwiftUI

enum SectionFilter: String, CaseIterable, Identifiable {
    case all = "所有外掛"
    case ready = "已連結"
    case waiting = "待同步"
    case adapted = "額外指令"
    case extra = "需另外設定"
    case disabled = "已停用"
    var id: Self { self }
    var symbol: String {
        switch self {
        case .all: "square.grid.2x2"
        case .ready: "checkmark.circle"
        case .waiting: "arrow.triangle.2.circlepath"
        case .adapted: "hand.raised"
        case .extra: "slider.horizontal.3"
        case .disabled: "pause.circle"
        }
    }
    func accepts(_ row: PluginView) -> Bool {
        switch self {
        case .all: true
        case .ready: row.linked
        case .waiting: row.connection == .available
        case .adapted: row.isAdapted
        case .extra: row.connection == .missing || row.connection == .pending
        case .disabled: row.connection == .disabled || row.connection == .paused
        }
    }
}

@Observable @MainActor
final class Workspace {
    let engine: Engine
    var snapshot: Dashboard?
    var busy = false
    var writing = false
    var confirmRemoval = false
    var confirmPause: PluginView?
    var quitWhenFinished = false
    var status = "正在讀取外掛"
    var error: String?
    var progress: Double?
    var selection: String?
    var filter: SectionFilter = .all
    var marketplace: String?
    var search = ""
    @ObservationIgnored private var monitor: ChangeMonitor?
    @ObservationIgnored private var pendingChange = false
    var options: BridgeOptions { snapshot?.options ?? BridgeOptions() }
    func start() {
        if monitor == nil {
            monitor = ChangeMonitor(locations: engine.locations) { [weak self] source, catalog in
                guard let self, source || catalog else { return }
                if self.busy {
                    self.pendingChange = true
                    return
                }
                self.refresh()
            }
        }
        monitor?.start(watchClaude: (try? engine.preferences().autoSync) == true)
        refresh()
    }
    func stopWatching() {
        monitor?.stop()
        monitor = nil
    }
    func setWatch(_ value: Bool) {
        var changed = options
        changed.autoSync = value
        operation(.configure(changed))
    }
    func setAdapters(_ value: Bool) {
        var changed = options
        changed.manualAdapters = value
        operation(.configure(changed))
    }

    init(engine: Engine? = nil) {
        let helper = Bundle.main.bundleURL.appending(path: "Contents/Helpers/cc2codex")
        let dev = Bundle.main.executableURL?.deletingLastPathComponent().appending(path: "cc2codex")
        self.engine =
            engine ?? Engine(executable: FileManager.default.isExecutableFile(atPath: helper.path) ? helper : dev)
    }
    var canSync: Bool { !busy && snapshot?.codexReady == true }
    var canDisconnect: Bool { canSync && (snapshot?.managerEnabled == true || snapshot?.updated != nil) }
    var all: [PluginView] { snapshot?.items ?? [] }
    var markets: [String] { Set(all.map(\.source.marketplace)).sorted() }
    var visible: [PluginView] {
        let term = search.trimmingCharacters(in: .whitespaces)
        return all.filter { row in
            guard filter.accepts(row), marketplace == nil || marketplace == row.source.marketplace else {
                return false
            }
            if term.isEmpty || row.source.id.localizedCaseInsensitiveContains(term) { return true }
            return row.source.entries.contains {
                $0.name.localizedCaseInsensitiveContains(term) || $0.summary.localizedCaseInsensitiveContains(term)
            }
        }
    }
    var current: PluginView? { visible.first { $0.id == selection } ?? visible.first }
    func adjustSelection() {
        if selection == nil || !visible.contains(where: { $0.id == selection }) {
            selection = visible.first?.id
        }
    }
    func refresh() { operation(.read) }
    func synchronize() { operation(.sync) }
    func pause(_ row: PluginView) { operation(.pause(row.id)) }
    func resume(_ row: PluginView) { operation(.resume(row.id)) }
    func disconnect() { operation(.disconnect) }
    private enum Operation: Sendable, Equatable {
        case read, sync
        case configure(BridgeOptions)
        case pause(String)
        case resume(String)
        case disconnect
    }
    private func operation(_ action: Operation) {
        guard !busy else { return }
        busy = true
        writing = action != .read
        error = nil
        status = writing ? "正在確認外掛狀態" : "正在讀取外掛"
        progress = nil
        let engine = self.engine
        let listener: ProgressSink = { [weak self] step, count, label in
            Task { @MainActor in
                guard let self, self.busy else { return }
                self.progress = Double(step) / Double(max(count, 1))
                self.status = label
            }
        }
        Task {
            do {
                let (data, message) = try await Task.detached(priority: .userInitiated) {
                    () -> (Dashboard, String) in
                    switch action {
                    case .read: return (try engine.dashboard(), "已重新整理")
                    case .disconnect:
                        try engine.disconnect(progress: listener)
                        return (try engine.dashboard(), "已取消本工具建立的連結")
                    case .configure(let options):
                        let report = try engine.sync(options: options, progress: listener)
                        return (report.dashboard, "已儲存同步設定")
                    case .sync, .pause, .resume:
                        var pause: String?
                        var resume: String?
                        if case .pause(let id) = action { pause = id }
                        if case .resume(let id) = action { resume = id }
                        let result = try engine.sync(pausing: pause, resuming: resume, progress: listener)
                        let message = result.changed ? "同步完成，請在新的 Codex 對話使用" : "已是最新狀態"
                        return (result.dashboard, message)
                    }
                }.value
                let firstRun = snapshot == nil
                snapshot = data
                monitor?.start(watchClaude: data.options.autoSync)
                if let marketplace, !markets.contains(marketplace) { self.marketplace = nil }
                if firstRun && selection == nil {
                    selection = all.first(where: { $0.source.name == "harness-devtools" })?.id
                }
                adjustSelection()
                status = message
                self.error = data.warning
            } catch {
                self.error = error.localizedDescription
                status = "作業未完成"
            }
            progress = nil
            writing = false
            busy = false
            if quitWhenFinished {
                NSApp.reply(toApplicationShouldTerminate: true)
                return
            }
            if pendingChange {
                pendingChange = false
                refresh()
            } else if action == .read, self.error == nil, options.autoSync, canSync,
                let data = snapshot, data.pendingChanges > 0
            {
                synchronize()
            }
        }
    }
}

extension Connection {
    var symbol: String {
        switch self {
        case .available: "arrow.clockwise.circle"
        case .connected: "checkmark.circle.fill"
        case .native: "checkmark.seal.fill"
        case .paused, .disabled: "pause.circle"
        case .pending: "slider.horizontal.3"
        case .missing: "exclamationmark.triangle"
        }
    }
    var tint: Color {
        switch self {
        case .connected: .green
        case .native: .teal
        case .available: .blue
        case .paused, .disabled: .secondary
        case .pending: .orange
        case .missing: .red
        }
    }
}
