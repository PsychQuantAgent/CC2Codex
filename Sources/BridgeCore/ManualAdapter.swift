import Foundation

/// 含原始設定的資料只存在當次操作的記憶體中。可寫入市集的是不含參數或憑證的 Entry。
struct ManualAdapter {
    enum Action {
        case mcp(String, JSONObject)
        case hook(String, JSONObject)
        case lsp(String, JSONObject)
        case agent
        case meter(String)
    }
    let entry: Entry
    let action: Action

    static func manifest(_ root: URL) -> JSONObject {
        for path in [".claude-plugin/plugin.json", "plugin.json", ".codex-plugin/plugin.json"] {
            let url = root.appending(path: path)
            if url.isChild(of: root), !url.isLink, let value = try? readObject(url) { return value }
        }
        return [:]
    }

    static func discover(root: URL, plugin: String, manifest: JSONObject) -> [Self] {
        var results = [Self]()
        var names = Set<String>()
        func insert(
            _ base: String, _ kind: Entry.Kind, _ description: String, _ action: Action,
            path: String = ""
        ) {
            let stem = slug(base)
            var name = stem
            var count = 1
            while !names.insert(name).inserted {
                count += 1
                name = String(stem.prefix(55)) + "-\(count)"
            }
            let entry = Entry(
                name: name, kind: kind, summary: description, relativePath: path, manual: true,
                bundledHooks: kind == .hook)
            results.append(Self(entry: entry, action: action))
        }
        func config(_ key: String, _ paths: [String]) -> JSONObject {
            for path in paths {
                let url = root.appending(path: path)
                guard url.isChild(of: root), !url.isLink,
                    let attrs = try? url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]),
                    attrs.isRegularFile == true, (attrs.fileSize ?? Int.max) <= 2_097_152,
                    let doc = try? readObject(url)
                else { continue }
                return doc[key] as? JSONObject ?? doc
            }
            return manifest[key] as? JSONObject ?? [:]
        }

        let agents = root.appending(path: "agents")
        if agents.isChild(of: root), !agents.isLink,
            let urls = try? FileManager.default.contentsOfDirectory(
                at: agents, includingPropertiesForKeys: nil, options: .skipsHiddenFiles)
        {
            for url in urls.sorted(by: { $0.path < $1.path }) where url.pathExtension == "md" && !url.isLink {
                guard let document = try? Scanner.markdown(url) else { continue }
                let name = url.deletingPathExtension().lastPathComponent
                let summary =
                    document.fields["description"]?.split(whereSeparator: \.isWhitespace).joined(separator: " ")
                    ?? name
                insert(
                    "agent-" + name, .agent, "手動讀取角色指引，不另啟子代理。\(String(summary.prefix(150)))",
                    .agent, path: "agents/" + url.lastPathComponent)
            }
        }

        let servers = config("mcpServers", [".mcp.json", "mcp.json"])
        for server in servers.keys.sorted() where nameIsValid(server) {
            guard let definition = servers[server] as? JSONObject,
                definition["disabled"] as? Bool != true, definition["enabled"] as? Bool != false
            else { continue }
            let type = definition["type"] as? String ?? (definition["command"] == nil ? "http" : "stdio")
            guard
                (type == "stdio" && definition["command"] is String)
                    || (type == "http" && definition["url"] is String)
            else { continue }
            insert(
                servers.count == 1 ? "mcp" : "mcp-" + server, .mcp,
                "手動列出 \(server) 的 MCP 工具或呼叫單一工具。每次連線前確認。", .mcp(server, definition))
        }

        let languages = config("lspServers", [".lsp.json"])
        for name in languages.keys.sorted() where nameIsValid(name) {
            guard let definition = languages[name] as? JSONObject,
                definition["command"] is String, definition["disabled"] as? Bool != true
            else { continue }
            insert(
                languages.count == 1 ? "symbols" : "symbols-" + name, .lsp,
                "用 \(name) 查詢指定檔案的符號。每次啟動前確認。", .lsp(name, definition))
        }

        let hooks = config("hooks", ["hooks/hooks.json"])
        for event in hooks.keys.sorted() where nameIsValid(event) {
            guard let groups = hooks[event] as? [JSONObject] else { continue }
            for group in groups {
                for hook in group["hooks"] as? [JSONObject] ?? [] {
                    guard hook["type"] as? String == "command", let command = hook["command"] as? String,
                        !command.isEmpty, hook["if"] == nil, hook["disabled"] as? Bool != true
                    else { continue }
                    let hint = group["matcher"] as? String
                    let scope = hint.map { "（原比對條件 \($0.prefix(65))）" } ?? ""
                    insert(
                        "hook-" + slug(event), .hook,
                        "手動執行一次 \(event)\(scope)。執行前顯示指令並確認，不監聽對話。", .hook(event, hook))
                }
            }
        }
        // 介面模組依賴 Claude Code 畫面，提供純文字替代計算，不載入原始模組。
        if hooks["modules"] is [String] {
            if plugin == "progress-bar" {
                insert("progress", .utility, "以已完成數和總數畫出文字進度，不監控背景工作。", .meter("progress"))
            } else if plugin == "token-weather" {
                insert("usage", .utility, "依使用量和容量計算上下文占比，不讀取對話紀錄。", .meter("usage"))
            }
        }
        return results
    }

    static func guide(source: String, entry: Entry, executable: URL?) -> String {
        let cli = executable.map { "'" + $0.path.replacingOccurrences(of: "'", with: "'\\''") + "'" } ?? "cc2codex"
        let invoke = "\(cli) invoke '\(source)' '\(entry.name)'"
        let usage: String
        switch entry.kind {
        case .mcp:
            usage = """
                列出工具：\(invoke) tools
                呼叫指定工具：\(invoke) call '工具名稱' --input
                --input 從標準輸入接收一個 JSON 物件。先依使用者的目的確認參數，不要把金鑰或私密設定放進對話或指令列。
                """
        case .hook:
            usage = """
                只在使用者明確指定執行這個掛鉤時呼叫 \(invoke) run
                事件需要資料時，加 --input 從標準輸入讀取使用者指定的 JSON 物件。沒有真實事件時不捏造工具使用紀錄。
                """
        case .lsp:
            usage = "由使用者選定原始碼檔案後，執行 \(invoke) '檔案路徑' 查詢檔案內的符號。"
        case .utility:
            let values = entry.name == "progress" ? "已完成數 總數" : "已使用的詞元數 上下文容量"
            usage = "純文字替代指令：\(invoke) \(values)。請以使用者提供或可確認的實際數字代入，沒有數字時先詢問。不要讀取其他對話或推測數字。"
        default: usage = ""
        }
        return """
            \(entry.summary)
            \(usage)
            這個指令需要你手動叫用。如果系統要求確認，等待使用者自行選擇。未同意、缺少相依工具或認證時停止。
            """
    }
}

public struct ActionConsent: Sendable {
    public let source: String
    public let entry: String
    public let action: String
    public let detail: String
    public let directory: String
}

public typealias ApproveAction = (ActionConsent) -> Bool

extension Engine {
    public func invoke(
        id: String, entry: String, arguments: [String], input: Data? = nil,
        approve: ApproveAction
    ) throws -> String {
        let registry = try CatalogWriter.registry(at: locations.catalog)
        guard registry.preferences.manualAdapters, !registry.excluded.contains(id),
            registry.records.values.contains(where: { $0.source == id && $0.entries.contains(entry) })
        else {
            throw BridgeError("此指令尚未連結或已停用。請先開啟「替外掛補上 Codex 指令」。")
        }
        let inventory = try Scanner(locations).scan(only: id, adapting: true)
        guard let root = inventory.roots[id], let row = inventory.plugins.first, row.enabled,
            let action = ManualAdapter.discover(
                root: root, plugin: row.name, manifest: ManualAdapter.manifest(root)
            )
            .first(where: { $0.entry.name == entry }),
            row.entries.contains(action.entry)
        else { throw BridgeError("找不到已啟用的指令，請重新同步。") }
        let payload: JSONObject
        if let input {
            guard input.count <= 65536, let value = try JSONSerialization.jsonObject(with: input) as? JSONObject
            else {
                throw BridgeError("輸入必須是小於等於 64 KiB 的 JSON 物件。")
            }
            payload = value
        } else {
            payload = [:]
        }
        return try ActionRunner(
            root: root, toolStore: locations.store.appending(path: "tools"), source: id, entry: entry
        ).run(
            action.action, arguments: arguments,
            payload: payload, approve: approve)
    }
}
