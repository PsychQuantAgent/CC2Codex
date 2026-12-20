import Darwin
import Foundation

public typealias ProgressSink = @Sendable (Int, Int, String) -> Void

public struct SyncReport: Codable, Sendable {
    public let dashboard: Dashboard
    public let installed: Int
    public let removed: Int
    public let changed: Bool
}

public struct Engine: Sendable {
    public let locations: Locations
    private let client: any CodexDriver
    private let tool: URL
    private var files: FileManager { .default }

    public init(locations: Locations = .local(), executable: URL? = nil) {
        self.locations = locations
        client = CodexClient(locations)
        let url = Bundle.main.executableURL ?? URL(fileURLWithPath: CommandLine.arguments[0])
        tool = (executable ?? url).standardizedFileURL.resolvingSymlinksInPath()
    }
    init(locations: Locations, client: any CodexDriver, tool: URL) {
        self.locations = locations
        self.client = client
        self.tool = tool
    }

    public func dashboard() throws -> Dashboard {
        let registry = try CatalogWriter.registry(at: locations.catalog)
        let inventory = try Scanner(locations).scan(adapting: registry.preferences.manualAdapters)
        let state: CodexState
        do {
            state = try client.inspect()
            try verifyOwnership(state, registry: registry)
        } catch {
            return Plan(
                inventory: inventory, state: CodexState(), registry: registry, tool: tool,
                excluded: registry.excluded, warning: error.localizedDescription
            ).dashboard
        }
        return Plan(inventory: inventory, state: state, registry: registry, tool: tool, excluded: registry.excluded)
            .dashboard
    }

    func verifyOwnership(_ state: CodexState, registry: Registry) throws {
        guard !state.foreignCatalog,
            state.catalog == nil
                || state.catalog?.resolvingSymlinksInPath().path == locations.catalog.resolvingSymlinksInPath().path
        else {
            throw BridgeError("已有另一個同名的 Codex 市集。已停止以保留原設定。")
        }
        for id in state.plugins.keys where id.hasSuffix("@" + Bridge.catalog) {
            let name = String(id.prefix(while: { $0 != "@" }))
            guard registry.records[name] != nil || state.plugins[id] == false else {
                throw BridgeError("偵測到沒有管理紀錄的 \(name)，不會接管這個外掛。")
            }
        }
    }

    public func render(id: String, entry: String) throws -> String {
        let registry = try CatalogWriter.registry(at: locations.catalog)
        guard !registry.excluded.contains(id) else { throw BridgeError("已暫停此來源。") }
        return try Scanner(locations).render(
            id: id, entry: entry, adapting: registry.preferences.manualAdapters, executable: tool)
    }

    public func preferences() throws -> BridgeOptions {
        try CatalogWriter.registry(at: locations.catalog).preferences
    }

    public func sync(
        pausing: String? = nil, resuming: String? = nil, options: BridgeOptions? = nil,
        progress: ProgressSink = { _, _, _ in }
    ) throws -> SyncReport {
        let lock = try StoreLock(locations.store)
        defer { lock.release() }
        let previous = try CatalogWriter.registry(at: locations.catalog)
        var requested = previous
        requested.options = options ?? previous.preferences
        let inventory = try Scanner(locations).scan(adapting: requested.preferences.manualAdapters)
        let before = try client.inspect()
        try verifyOwnership(before, registry: previous)
        guard !inventory.plugins.isEmpty || previous.records.isEmpty else {
            throw BridgeError("外掛清單為空，已保留先前的連結。若要全部移除，請使用 disconnect。")
        }
        var excluded = previous.excluded
        for id in [pausing, resuming].compactMap({ $0 }) {
            guard inventory.plugins.contains(where: { $0.id == id }) else { throw BridgeError("找不到指定的外掛。") }
        }
        if let pausing { excluded.insert(pausing) }
        if let resuming { excluded.remove(resuming) }
        let plan = Plan(inventory: inventory, state: before, registry: requested, tool: tool, excluded: excluded)
        // 只關閉自動同步時保留所有既有連結，尚未套用的差異等使用者按下同步。
        if let options, !options.autoSync, options.manualAdapters == previous.preferences.manualAdapters,
            pausing == nil, resuming == nil
        {
            if previous.preferences.autoSync {
                let marker = locations.catalog.appending(path: CatalogWriter.marker)
                try JSONEncoder().encode(requested).write(to: marker, options: .atomic)
            }
            return SyncReport(
                dashboard: plan.dashboard, installed: 0, removed: 0, changed: previous.preferences.autoSync)
        }
        if requested.preferences == previous.preferences && plan.changes.isEmpty && plan.removals.isEmpty
            && before.catalog != nil && previous.excluded == excluded
        {
            return SyncReport(dashboard: plan.dashboard, installed: 0, removed: 0, changed: false)
        }

        let target = locations.catalog
        let staged = locations.store.appending(path: "stage-" + UUID().uuidString)
        let hadOld = target.exists
        let writer = CatalogWriter(root: staged, renderer: tool)
        var discardStage = true
        defer { if discardStage && staged.exists { try? files.removeItem(at: staged) } }
        let total = plan.changes.count + plan.removals.count + 2
        progress(0, total, "準備本機市集")
        try writer.write(plan: plan)
        let move = UInt32(hadOld ? RENAME_SWAP : RENAME_EXCL)
        guard renamex_np(staged.path, target.path, move) == 0 else { throw BridgeError("無法寫入本機市集。") }
        var attempted: [String] = []
        do {
            if before.catalog == nil { try client.addCatalog(target) }
            for pkg in plan.changes {
                progress(1 + attempted.count, total, "連結 \(pkg.alias)")
                attempted.append(pkg.alias)
                try client.add(pkg.alias)
            }
            for name in plan.removals {
                progress(1 + attempted.count, total, "移除 \(name) 的舊入口")
                attempted.append(name)
                try client.remove(name)
            }
            progress(total - 1, total, "確認 Codex 實際載入的項目")
            let after = try client.inspect()
            let saved = try CatalogWriter.registry(at: target)
            try verifyOwnership(after, registry: saved)
            let verified = Plan(inventory: inventory, state: after, registry: saved, tool: tool, excluded: excluded)
            let incomplete = plan.packages.filter {
                let id = $0.alias + "@" + Bridge.catalog
                return after.plugins[id] != true || !Set($0.record.entries).isSubset(of: after.entries(of: id))
            }
            guard after.catalog != nil, incomplete.isEmpty, verified.removals.isEmpty, after.errors.isEmpty else {
                let trouble = (incomplete.map(\.alias) + after.errors).prefix(6).joined(separator: "、")
                throw BridgeError("Codex 載入結果不完整。\(trouble)")
            }
            progress(total, total, "同步完成")
            return SyncReport(
                dashboard: verified.dashboard, installed: plan.changes.count, removed: plan.removals.count,
                changed: true)
        } catch {
            // 僅回復本次處理的 CC2Codex 入口，不以舊設定檔覆蓋其他並行操作。
            let failure = error.localizedDescription
            guard renamex_np(target.path, staged.path, move) == 0 else {
                discardStage = false
                throw BridgeError("\(failure) 無法交換回原市集，請保留 \(staged.path)。")
            }
            var restored = true
            for name in attempted.reversed() {
                let id = name + "@" + Bridge.catalog
                do {
                    if before.plugins[id] == true {
                        try client.add(name)
                    } else if try client.inspect().plugins[id] == true {
                        try client.remove(name)
                    }
                } catch { restored = false }
            }
            if before.catalog == nil, let now = try? client.inspect(), now.catalog != nil {
                do { try client.removeCatalog() } catch { restored = false }
            }
            if let now = try? client.inspect() {
                for name in attempted {
                    let id = name + "@" + Bridge.catalog
                    if now.plugins[id] != before.plugins[id] || now.entries(of: id) != before.entries(of: id) {
                        restored = false
                    }
                }
                if (now.catalog == nil) != (before.catalog == nil) { restored = false }
            } else {
                restored = false
            }
            throw BridgeError(failure + (restored ? " 已回復原有連結。" : " 部分連結未能回復，請重新整理確認。"))
        }
    }

    public func disconnect(progress: ProgressSink = { _, _, _ in }) throws {
        let lock = try StoreLock(locations.store)
        defer { lock.release() }
        let previous = try CatalogWriter.registry(at: locations.catalog)
        let state = try client.inspect()
        try verifyOwnership(state, registry: previous)
        let current = previous.records.keys.filter { state.plugins[$0 + "@" + Bridge.catalog] != nil }.sorted()
        for (n, name) in current.enumerated() {
            progress(n, current.count + 1, "取消連結 \(name)")
            try client.remove(name)
        }
        if state.catalog != nil { try client.removeCatalog() }
        let checked = try client.inspect()
        guard
            checked.catalog == nil && !checked.plugins.keys.contains(where: { $0.hasSuffix("@" + Bridge.catalog) })
        else {
            throw BridgeError("仍有 Codex 入口未移除。已保留市集，請再試一次。")
        }
        if locations.catalog.exists { try files.removeItem(at: locations.catalog) }
        progress(current.count + 1, current.count + 1, "已取消連結")
    }

    public static func exportPlugin(to root: URL) throws {
        guard !root.exists else { throw BridgeError("匯出目錄已存在。") }
        let tool = URL(fileURLWithPath: "/cc2codex")
        let pkg = PackagePlan(
            alias: Bridge.manager, source: Bridge.managerID, entries: Management.entries, renderer: tool)
        try CatalogWriter(root: root, renderer: tool).writePackages([pkg], index: nil)
    }
}

struct StoreLock {
    let fd: Int32
    init(_ root: URL) throws {
        guard !root.isLink else { throw BridgeError("管理目錄不能是符號連結。") }
        try FileManager.default.createDirectory(
            at: root, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let url = root.appending(path: "sync.lock")
        fd = open(url.path, O_CREAT | O_NOFOLLOW | O_CLOEXEC | O_RDWR, 0o600)
        guard fd >= 0 else { throw BridgeError("無法建立同步鎖。") }
        guard flock(fd, LOCK_EX | LOCK_NB) == 0 else {
            close(fd)
            throw BridgeError("CC2Codex 正在同步，請稍後再試。")
        }
    }
    func release() {
        // 其他程序若短暫持有同一檔案的描述符，單靠 close 會讓下一次同步誤判為使用中。
        while flock(fd, LOCK_UN) != 0 && errno == EINTR {}
        close(fd)
    }
}
