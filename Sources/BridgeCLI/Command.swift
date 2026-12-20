import BridgeCore
import Foundation

@main
struct Command {
    static let help = """
        CC2Codex \(Bridge.version) · 讓 Codex 使用本機的 Claude Code 技能與命令

          cc2codex status [--json]           查詢兩邊的狀態
          cc2codex find 關鍵字 [--json]     查詢外掛與技能，不執行它們
          cc2codex list [--json]             顯示來源、叫用名稱與待處理項目
          cc2codex sync [--dry-run] [--json] 同步已啟用的技能和命令
          cc2codex render 外掛@市集 技能     讀取來源指引，不執行原始命令
          cc2codex pause 外掛@市集           暫停指定來源並同步
          cc2codex resume 外掛@市集          恢復指定來源並同步
          cc2codex disconnect --yes          僅移除 CC2Codex 管理的連結

        不會啟動 MCP、掛鉤、語言伺服器或子代理，也不改寫 Claude Code。
        """
    static func main() {
        do { try run() } catch {
            stderr("CC2Codex · \(error.localizedDescription)")
            exit(1)
        }
    }

    static func stderr(_ text: String) {
        FileHandle.standardError.write(Data((text + "\n").utf8))
    }

    static func run() throws {
        let args = Array(CommandLine.arguments.dropFirst())
        let command = args.first ?? "status"
        if ["--help", "-h", "help"].contains(command) {
            print(help)
            return
        }
        if ["--version", "version"].contains(command) {
            print(Bridge.version)
            return
        }
        let params = Array(args.dropFirst().filter { $0 != "--json" })
        let json = args.contains("--json")
        let engine = Engine()
        let progress: ProgressSink = { n, total, label in
            if !json { stderr("[\(n)/\(total)] \(label)") }
        }
        switch command {
        case "find":
            guard params.count == 1, let query = params.first, !query.isEmpty else { throw BridgeError(help) }
            let page = try engine.dashboard()
            var results = [[String: String]]()
            for row in page.items
            where row.source.enabled && row.connection != .paused && row.connection != .disabled {
                for entry in row.source.entries {
                    let label = row.invocation(entry)
                    guard
                        [row.id, entry.name, entry.summary, label].contains(where: {
                            $0.localizedCaseInsensitiveContains(query)
                        })
                    else { continue }
                    results.append([
                        "source": row.id, "entry": entry.name, "invocation": label,
                        "kind": entry.kind.rawValue, "state": row.connection.rawValue, "description": entry.summary,
                    ])
                }
            }
            if json {
                try encode(results)
            } else {
                for item in results.prefix(35) {
                    print(
                        [item["invocation"], item["source"], item["entry"], item["state"]].compactMap { $0 }.joined(
                            separator: "  "))
                }
                print("找到 \(results.count) 筆。")
            }
        case "status" where params.isEmpty, "list" where params.isEmpty, "sync" where params == ["--dry-run"]:
            let dashboard = try engine.dashboard()
            if json { try encode(dashboard) } else { show(dashboard, list: command == "list") }
        case "sync", "pause", "resume":
            guard params.count == (command == "sync" ? 0 : 1) else { throw BridgeError(help) }
            let report = try engine.sync(
                pausing: command == "pause" ? params.first : nil,
                resuming: command == "resume" ? params.first : nil, progress: progress)
            if json {
                try encode(report)
            } else {
                print(report.changed ? "本次建立或更新 \(report.installed) 個外掛，移除 \(report.removed) 個舊入口。" : "目前已同步，無需變更。")
                show(report.dashboard, list: false)
            }
        case "render":
            guard params.count == 2 else { throw BridgeError(help) }
            print(try engine.render(id: params[0], entry: params[1]))
        case "disconnect":
            guard params == ["--yes"] else { throw BridgeError("確定要移除本工具管理的所有連結時，請加上 --yes。") }
            try engine.disconnect(progress: progress)
            if json { print("{\"disconnected\":true}") }
        case "export-plugin":
            guard params.count == 1 else { throw BridgeError(help) }
            try Engine.exportPlugin(to: URL(fileURLWithPath: params[0]))
        default: throw BridgeError(help)
        }
    }

    static func show(_ d: Dashboard, list: Bool) {
        if let warning = d.warning { stderr(warning) }
        print("Claude Code 啟用 \(d.active) / \(d.items.count) 個外掛。")
        print(
            "Codex 已連結 \(d.linkCount) 個（含原生 \(d.nativeCount) 個），確認載入 \(d.verifiedCount) / \(d.entryCount) 個技能與命令。")
        print("待同步 \(d.pendingChanges) 個，需另外設定 \(d.manualCount) 個。")
        if list {
            for row in d.items {
                print(
                    "\n\(row.source.id)  \(row.connection.rawValue)  \(row.source.components.map(\.rawValue).joined(separator:"、"))"
                )
                if row.source.entries.isEmpty || row.connection == .disabled || row.connection == .missing {
                    print("  \(row.reason)")
                }
                for entry in row.source.entries {
                    print("  \(row.invocation(entry))  \(entry.kind == .skill ? "技能" : "命令")")
                }
            }
        }
    }
    static func encode<T: Encodable>(_ value: T) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        encoder.dateEncodingStrategy = .iso8601
        FileHandle.standardOutput.write(try encoder.encode(value))
        print()
    }
}
