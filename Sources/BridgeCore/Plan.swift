import Foundation

public enum Connection: String, Codable, CaseIterable, Sendable {
    case available = "待同步"
    case connected = "已連結"
    case native = "原生支援"
    case paused = "暫停"
    case disabled = "已停用"
    case pending = "需另外設定"
    case missing = "來源異常"
}

public struct PluginView: Identifiable, Codable, Sendable {
    public var id: String { source.id }
    public let source: SourcePlugin
    public let alias: String
    public let connection: Connection
    public let native: Set<String>
    public let verified: Set<String>
    public let reason: String
    public var isAdapted: Bool { source.entries.contains { $0.kind.isAdapter } }
    public var canPause: Bool { [.available, .connected, .paused].contains(connection) }
    public var verifiedCount: Int { verified.count + native.count }
    public var linked: Bool { connection == .connected || connection == .native }
    public var pendingCount: Int { connection == .available ? source.entries.count - native.count : 0 }
    public func invocation(_ entry: Entry) -> String {
        let prefix = native.contains(entry.name) ? source.name : alias
        return "$" + prefix + ":" + entry.name
    }
}

public struct Dashboard: Codable, Sendable {
    public let items: [PluginView]
    public let options: BridgeOptions
    public var adapterCount: Int { items.filter { $0.linked && $0.isAdapted }.count }
    public let managerEnabled: Bool
    public let pendingRemoval: Int
    public let codexReady: Bool
    public let warning: String?
    public let updated: Date?
    public var active: Int { items.filter(\.source.enabled).count }
    public var linkCount: Int { items.filter(\.linked).count }
    public var nativeCount: Int { items.filter { $0.connection == .native }.count }
    public var pendingChanges: Int { items.filter { $0.connection == .available }.count + pendingRemoval }
    public var verifiedCount: Int { items.map(\.verifiedCount).reduce(0, +) }
    public var entryCount: Int { items.map { $0.source.entries.count }.reduce(0, +) }
    public var extraCommands: Int {
        items.filter { $0.linked && $0.isAdapted }.map(\.verifiedCount).reduce(0, +)
    }
    public var manualCount: Int { items.filter { $0.connection == .pending || $0.connection == .missing }.count }
    public var blocked: Int { items.filter { !$0.source.components.isEmpty }.count }
}

struct CatalogRecord: Codable, Equatable, Sendable {
    let source: String
    let version: String
    let entries: [String]
}

struct Registry: Codable, Equatable, Sendable {
    var format = "cc2codex-local-v1"
    var records: [String: CatalogRecord] = [:]
    var excluded: Set<String> = []
    var updated: Date?
    var tool: String = ""
    var options: BridgeOptions?
    var preferences: BridgeOptions { options ?? BridgeOptions() }
}

struct PackagePlan: Sendable {
    let alias: String
    let source: String
    let version: String
    let entries: [Entry]
    var record: CatalogRecord {
        let revision =
            source == Bridge.managerID
            ? version + "-"
                + Bridge.digest(
                    entries.map { $0.summary + Management.content($0, tool: "cc2codex") }.joined(separator: "\n"))
            : version
        return CatalogRecord(source: source, version: revision, entries: entries.map(\.name))
    }

    init(alias: String, source: String, entries: [Entry], renderer: URL) {
        self.alias = alias
        self.source = source
        self.entries = entries
        // 版本與路徑在叫用時重新解析。索引或轉接器改變才需要重新安裝。
        let parts = entries.map {
            [$0.name, $0.kind.rawValue, $0.summary, String($0.manual), $0.relativePath].joined(separator: "\0")
        }
        let seed = ([Bridge.version, renderer.path, alias, source] + parts).joined(separator: "\n")
        version = source == Bridge.managerID ? Bridge.version : Bridge.version + "-" + Bridge.digest(seed)
    }
}

struct Plan: Sendable {
    let dashboard: Dashboard
    let packages: [PackagePlan]
    let changes: [PackagePlan]
    let removals: [String]
    let excluded: Set<String>

    init(
        inventory: Inventory, state: CodexState, registry: Registry, tool: URL, excluded: Set<String>,
        warning: String? = nil
    ) {
        var rows = [PluginView]()
        var packages = [PackagePlan]()
        var changed = [PackagePlan]()
        var aliases: Set<String> = [Bridge.manager]
        let ownSuffix = "@" + Bridge.catalog
        let foreign = state.plugins.filter { !$0.key.hasSuffix(ownSuffix) }
        let grouped = Dictionary(grouping: inventory.plugins, by: { slug($0.name) })
        let unmanagedNames = Set(foreign.keys.map { $0.split(separator: "@").first.map(String.init) ?? "" })

        func append(_ package: PackagePlan) {
            let key = package.alias + ownSuffix
            packages.append(package)
            if registry.records[package.alias] != package.record || state.plugins[key] != true
                || !Set(package.record.entries).isSubset(of: state.entries(of: key)) || registry.tool != tool.path
            {
                changed.append(package)
            }
        }

        let managerKeys = foreign.keys.filter { $0.hasPrefix(Bridge.manager + "@") }
        let manager = managerKeys.first ?? Bridge.managerID
        let managerEnabled = Set(Management.entries.map(\.name)).isSubset(of: state.entries(of: manager))
        if managerKeys.isEmpty && state.plugins[Bridge.managerID] != false {
            append(
                PackagePlan(
                    alias: Bridge.manager, source: Bridge.managerID, entries: Management.entries, renderer: tool))
        }

        for source in inventory.plugins {
            let base = slug(source.name)
            var alias = base
            let nativeIDs = foreign.keys.filter { $0.hasPrefix(source.name + "@") }
            let nativeDisabled =
                foreign[source.id] == false || (!nativeIDs.isEmpty && nativeIDs.allSatisfy { foreign[$0] == false })
            let names = Set(source.entries.map(\.name))
            let native = names.intersection(state.entries(of: source.id))
            let transferable = source.entries.filter { !native.contains($0.name) }
            if grouped[base]?.count ?? 0 > 1 || unmanagedNames.contains(base) || aliases.contains(alias) {
                alias = String(base.prefix(36)) + "-" + String(slug(source.marketplace).prefix(22))
            }
            if aliases.contains(alias) || unmanagedNames.contains(alias) {
                alias = String(base.prefix(42)) + "-" + String(Bridge.digest(source.id).prefix(10))
            }
            aliases.insert(alias)
            let managedID = alias + ownSuffix
            let loaded = state.entries(of: managedID).intersection(transferable.map(\.name))
            let status: Connection
            let reason: String
            if !source.enabled {
                status = .disabled
                reason = "已在 Claude Code 停用，保持原狀。"
            } else if source.missing || !source.warnings.isEmpty {
                status = .missing
                reason = source.warnings.first ?? "來源無法讀取。"
            } else if nativeDisabled || state.plugins[managedID] == false {
                status = .disabled
                reason = "已在 Codex 停用，保持原狀。"
            } else if names.isEmpty {
                status = .pending
                reason = "這個外掛沒有現成的技能或命令。"
            } else if transferable.isEmpty {
                status = .native
                reason = "沿用 Codex 已載入的原生外掛。"
                alias = source.name
            } else if excluded.contains(source.id) {
                status = .paused
                reason = "已暫停此來源的轉接，Claude Code 原檔不受影響。"
            } else {
                let pkg = PackagePlan(alias: alias, source: source.id, entries: transferable, renderer: tool)
                append(pkg)
                let ready = !changed.contains { $0.alias == alias }
                status = ready ? .connected : .available
                if source.entries.contains(where: { $0.kind.isAdapter }) {
                    reason = ready ? "這些指令由 CC2Codex 新增。選一個複製，再貼到 Codex 叫用。" : "同步後會新增可手動叫用的指令。"
                } else {
                    reason = ready ? "Codex 已載入，叫用時會讀取目前的原始檔。" : "同步後即可在 Codex 叫用。"
                }
            }
            rows.append(
                PluginView(
                    source: source, alias: alias, connection: status, native: native,
                    verified: loaded, reason: reason))
        }
        self.packages = packages
        self.changes = changed
        self.excluded = excluded
        let wanted = Set(packages.map(\.alias))
        removals = registry.records.keys.filter { !wanted.contains($0) && state.plugins[$0 + ownSuffix] == true }
            .sorted()
        dashboard = Dashboard(
            items: rows, options: registry.preferences, managerEnabled: managerEnabled,
            pendingRemoval: removals.count,
            codexReady: warning == nil, warning: warning, updated: registry.updated)
    }
}
