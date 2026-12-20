import Foundation

struct ActionRunner {
    let root: URL
    let toolStore: URL
    let source: String
    let entry: String
    var directory: String { FileManager.default.currentDirectoryPath }

    func run(
        _ action: ManualAdapter.Action, arguments: [String], payload: JSONObject,
        approve: ApproveAction
    ) throws -> String {
        func authorize(_ operation: String, _ target: String) throws {
            let fields = payload.keys.sorted().map { String($0.prefix(60)) }.joined(separator: "、")
            let detail = target + (fields.isEmpty ? "" : "\n輸入欄位　" + fields)
            let consent = ActionConsent(
                source: source, entry: entry, action: operation, detail: detail, directory: directory)
            guard approve(consent) else { throw BridgeError("這次操作已取消，未啟動外部程式或連線。") }
        }

        switch action {
        case .agent: throw BridgeError("請使用 render 讀取角色指引。")
        case .meter(let type):
            guard arguments.count == 2, let used = Int(arguments[0]), let total = Int(arguments[1]),
                used >= 0, total > 0, used <= total
            else { throw BridgeError("請提供已用數量與總量兩個整數。") }
            let ratio = Double(used) / Double(total)
            let count = Int((ratio * 20).rounded())
            let title = type == "progress" ? "工作進度" : "上下文用量"
            let bar = String(repeating: "█", count: count) + String(repeating: "░", count: 20 - count)
            return
                "\(title)  \(bar)  \((ratio*100).formatted(.number.precision(.fractionLength(1))))%（\(used) / \(total)）"
        case .hook(let event, let definition):
            guard arguments == ["run"], let command = definition["command"] as? String,
                !command.isEmpty, command.utf8.count <= 8192, !command.contains("\0")
            else {
                throw BridgeError("手動掛鉤請使用 run，選用 --input 可由標準輸入提供 JSON。")
            }
            try authorize("執行 \(event) 掛鉤", command)
            var json = payload
            json["hook_event_name"] = event
            json["cwd"] = directory
            json["session_id"] = "cc2codex-" + UUID().uuidString
            if event == "SessionStart" { json["source"] = "startup" }
            let process = try LocalChannel(command: "/bin/sh", args: ["-c", command], env: environment)
            defer { process.stop() }
            return try process.runOnce(json, timeout: min(60, max(1, definition["timeout"] as? Int ?? 15)))
        case .mcp(let server, let definition):
            let method: String
            var fields: JSONObject = [:]
            let operation: String
            if arguments == ["tools"], payload.isEmpty {
                operation = "列出 \(server) 的 MCP 工具"
                method = "tools/list"
            } else if arguments.count == 2, arguments[0] == "call", nameIsValid(arguments[1]) {
                operation = "呼叫 MCP 工具 \(server) · \(arguments[1])"
                method = "tools/call"
                fields = ["name": arguments[1], "arguments": payload]
            } else {
                throw BridgeError("請使用 tools 或 call 工具名稱。選用 --input 可由標準輸入提供 JSON。")
            }
            let transport: RPCChannel
            if definition["type"] as? String == "http" || definition["command"] == nil {
                guard let path = definition["url"] as? String, let url = URL(string: path),
                    url.scheme?.lowercased() == "https", let host = url.host, !host.isEmpty,
                    url.user == nil, url.password == nil, !path.contains("$")
                else {
                    throw BridgeError("只支援固定的 HTTPS MCP 服務網址。")
                }
                try authorize(operation, "HTTPS　\(host)")
                let headers = try expandedMap(definition["headers"])
                transport = try WebChannel(url: url, headers: headers)
            } else {
                guard let command = definition["command"] as? String else { throw BridgeError("缺少 MCP 執行檔。") }
                try authorize(operation, "本機程式　\(command)\n來源　\(root.path)")
                transport = try localChannel(definition)
            }
            defer { transport.stop() }
            let start = try transport.call(
                1, "initialize",
                [
                    "protocolVersion": "2025-06-18", "capabilities": JSONObject(),
                    "clientInfo": ["name": "CC2Codex", "version": Bridge.version],
                ])
            guard let initialization = start as? JSONObject, let v = initialization["protocolVersion"] as? String,
                ["2025-11-25", "2025-06-18", "2025-03-26", "2024-11-05"].contains(v)
            else {
                throw BridgeError("服務未回覆相容的 MCP 版本。")
            }
            (transport as? WebChannel)?.version = v
            try transport.notify("notifications/initialized", [:])
            return try printable(transport.call(2, method, fields))
        case .lsp(let name, let definition):
            guard arguments.count == 1, let command = definition["command"] as? String else {
                throw BridgeError("請指定一個要列出符號的原始碼檔案。")
            }
            let file = URL(fileURLWithPath: arguments[0]).resolvingSymlinksInPath()
            guard let mapping = definition["extensionToLanguage"] as? [String: String],
                let language = mapping["." + file.pathExtension],
                let attr = try? file.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]),
                attr.isRegularFile == true, (attr.fileSize ?? Int.max) <= 1_048_576
            else {
                throw BridgeError("請選擇此語言伺服器支援、大小不超過 1 MiB 的原始碼檔案。")
            }
            try authorize("用 \(name) 讀取符號", "\(command)\n\(file.path)")
            let text = try String(contentsOf: file, encoding: .utf8)
            let channel = try localChannel(definition, lsp: true)
            defer { channel.stop() }
            let parent = file.deletingLastPathComponent()
            let info: JSONObject = ["uri": file.absoluteString, "languageId": language, "version": 1, "text": text]
            var initialize: JSONObject = [
                "processId": ProcessInfo.processInfo.processIdentifier,
                "rootUri": parent.absoluteString,
                "capabilities": ["textDocument": ["documentSymbol": ["hierarchicalDocumentSymbolSupport": true]]],
            ]
            if command == "typescript-language-server" {
                let ts = toolStore.appending(path: "typescript/node_modules/typescript/lib/tsserver.js")
                if ts.exists { initialize["initializationOptions"] = ["tsserver": ["path": ts.path]] }
            }
            _ = try channel.call(1, "initialize", initialize)
            try channel.notify("initialized", [:])
            try channel.notify("textDocument/didOpen", ["textDocument": info])
            let result = try channel.call(
                2, "textDocument/documentSymbol", ["textDocument": ["uri": file.absoluteString]])
            try? channel.notify("textDocument/didClose", ["textDocument": ["uri": file.absoluteString]])
            _ = try? channel.call(3, "shutdown", [:])
            try? channel.notify("exit", [:])
            return try printable(result)
        }
    }

    private func printable(_ object: Any) throws -> String {
        let data = try JSONSerialization.data(
            withJSONObject: object,
            options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes, .fragmentsAllowed])
        guard data.count <= 4_194_304 else { throw BridgeError("回傳資料過大，請縮小查詢範圍。") }
        return String(decoding: data, as: UTF8.self)
    }

    private var environment: [String: String] {
        let allowed = ["PATH", "HOME", "LANG", "LC_ALL", "USER", "TMPDIR", "SHELL", "LOGNAME", "TERM"]
        var env = ProcessInfo.processInfo.environment.filter { allowed.contains($0.key) }
        env["CLAUDE_PLUGIN_ROOT"] = root.path
        env["CLAUDE_PROJECT_DIR"] = directory
        env["PATH"] = (env["PATH"] ?? "/usr/bin:/bin") + ":/opt/homebrew/bin:/usr/local/bin"
        return env
    }
    private func expand(_ raw: String) throws -> String {
        let pattern = try NSRegularExpression(pattern: #"\$\{([A-Za-z_][A-Za-z0-9_]*)\}"#)
        let matches = pattern.matches(in: raw, range: NSRange(raw.startIndex..., in: raw))
        var out = raw
        for match in matches.reversed() {
            guard let r = Range(match.range, in: out), let kr = Range(match.range(at: 1), in: out) else { continue }
            let key = String(out[kr])
            guard let value = environment[key] ?? ProcessInfo.processInfo.environment[key], !value.isEmpty else {
                throw BridgeError("缺少 \(key) 環境變數，請在本機設定後重試。請勿將憑證貼進對話。")
            }
            out.replaceSubrange(r, with: value)
        }
        guard !out.contains("\0") else { throw BridgeError("設定值包含無效字元。") }
        return out
    }
    private func expandedMap(_ raw: Any?) throws -> [String: String] {
        guard let raw else { return [:] }
        guard let fields = raw as? [String: String] else { throw BridgeError("設定欄位格式不相容。") }
        return try fields.mapValues(expand)
    }
    private func localChannel(_ definition: JSONObject, lsp: Bool = false) throws -> LocalChannel {
        guard let command = definition["command"] as? String, !command.isEmpty else { throw BridgeError("缺少執行檔。") }
        let name = try expand(command)
        let args = try (definition["args"] as? [String] ?? []).map(expand)
        var env = environment
        env.merge(try expandedMap(definition["env"])) { _, new in new }
        var options: [URL]
        if name.hasPrefix("/") {
            options = [URL(fileURLWithPath: name)]
        } else if name.contains("/") {
            let relative = root.appending(path: name).standardizedFileURL
            guard relative.isChild(of: root) else { throw BridgeError("執行檔超出外掛目錄。") }
            options = [relative]
        } else {
            options = (env["PATH"] ?? "").split(separator: ":").filter { $0.hasPrefix("/") }.map {
                URL(fileURLWithPath: String($0)).appending(path: name)
            }
        }
        if lsp && name == "typescript-language-server" {
            options.insert(
                toolStore.appending(path: "typescript/node_modules/.bin/typescript-language-server"), at: 0)
        }
        guard let executable = options.first(where: { FileManager.default.isExecutableFile(atPath: $0.path) })
        else {
            throw BridgeError("未找到 \(URL(fileURLWithPath:name).lastPathComponent)，請先安裝所需工具。")
        }
        return try LocalChannel(command: executable.path, args: args, env: env, lsp: lsp)
    }
}
