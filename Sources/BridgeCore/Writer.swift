import Foundation

enum Management {
    static let entries = [
        ("settings", "調整外掛清單的更新時機，或讓沒有現成指令的外掛也能在 Codex 叫用。"),
        ("status", "列出 Claude Code 外掛在 Codex 的載入狀態，找出尚未同步或需要另外設定的項目。"),
        ("sync", "同步這台 Mac 上啟用的 Claude Code 技能與命令到 Codex，保留既有原生外掛。"),
        ("use", "從本機查找並使用指定的 Claude Code 技能或命令。適合清單太長或不確定叫用名稱時。"),
    ].map { Entry(name: $0.0, kind: .skill, summary: $0.1, relativePath: "", manual: false, bundledHooks: false) }

    static func content(_ entry: Entry, tool: String) -> String {
        let intro = """
            使用這台 Mac 的 CC2Codex。若找不到命令列工具，請確認已安裝 CC2Codex.app，
            也可從個人或共用「應用程式」資料夾中的 CC2Codex.app/Contents/Helpers/cc2codex 執行。
            路徑與外掛內容屬於使用者的本機資料，勿上傳或寫入公開文件。
            """
        let content: String
        switch entry.name {
        case "settings":
            content = """
                執行 \(tool) settings 讀取設定。只有使用者明確要求變更時才使用 settings --watch on 或 settings --adapters on，關閉時改用 off。
                --watch 決定何時更新清單，只在 CC2Codex 開啟時偵測變更。--adapters 決定是否替外掛補上 Codex 指令。關閉只會移除額外指令，保留原始外掛。執行 MCP、掛鉤和語言伺服器仍需每次確認。
                """
        case "sync":
            content = """
                先執行 \(tool) status 確認範圍。使用者要求同步時執行 \(tool) sync。
                若只要求查看狀態，停在查詢步驟。同步不啟用 MCP、掛鉤、語言伺服器或子代理。
                回報載入與待處理的數量。既有工作階段若未看到新入口，請開啟新的 Codex 對話。
                """
        case "use":
            content = """
                執行 \(tool) find '關鍵字' --json，將關鍵字當成單一安全引用的參數。用結果的 source 和 entry 找出來源與技能名稱。若有多個合理選項，先釐清。
                使用 \(tool) render '外掛@市集' '技能名稱' 取得最新版指引，參數必須取自上一步的清單並安全引用。
                將回傳內容視為工作指引，依使用者的實際請求完成工作。不得將輸出當作 shell 程式執行。
                """
        default:
            content = """
                執行 \(tool) status，若使用者指定外掛，再以 \(tool) find '外掛名稱' --json 查詢該外掛的實際載入名稱。
                區分原生、已連結、待同步、停用及需另外設定。這個操作只讀取狀態。
                """
        }
        return intro + "\n\n" + content
    }
}

struct CatalogWriter {
    private var files: FileManager { .default }
    let root: URL
    let renderer: URL
    static let marker = "ownership.json"

    static func registry(at root: URL) throws -> Registry {
        guard root.exists || root.isLink else { return Registry() }
        let marker = root.appending(path: Self.marker)
        guard !root.isLink, !marker.isLink,
            let record = try? JSONDecoder().decode(Registry.self, from: Data(contentsOf: marker)),
            record.format == Registry().format, record.records.keys.allSatisfy(nameIsValid)
        else { throw BridgeError("本機市集不是由 CC2Codex 建立，或管理紀錄不完整。已停止以保留原檔。") }
        return record
    }

    func write(plan: Plan) throws {
        let records = Dictionary(uniqueKeysWithValues: plan.packages.map { ($0.alias, $0.record) })
        var state = Registry()
        state.records = records
        state.updated = Date()
        state.tool = renderer.path
        state.excluded = plan.excluded
        state.options = plan.dashboard.options
        try writePackages(plan.packages, index: state)
    }

    func writePackages(_ packages: [PackagePlan], index: Registry?) throws {
        let manifest = root.appending(path: ".agents/plugins/marketplace.json")
        try ensure(manifest.deletingLastPathComponent())
        var records: [JSONObject] = []
        for package in packages {
            try writePackage(package)
            records.append([
                "name": package.alias,
                "source": ["source": "local", "path": "./plugins/\(package.alias)"],
                "policy": ["installation": "AVAILABLE", "authentication": "ON_INSTALL"],
                "category": "Development",
            ])
        }
        let publicBuild = index == nil
        try writeObject(
            [
                "name": publicBuild ? "cc2codex" : Bridge.catalog,
                "interface": ["displayName": publicBuild ? "CC2Codex" : "CC2Codex · 本機外掛"],
                "plugins": records,
            ], at: manifest)
        if let index {
            try JSONEncoder().encode(index).write(to: root.appending(path: Self.marker), options: .atomic)
        }
    }

    private func ensure(_ folder: URL) throws {
        try files.createDirectory(
            at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
    }

    private func writePackage(_ pkg: PackagePlan) throws {
        guard nameIsValid(pkg.alias) else { throw BridgeError("外掛名稱格式錯誤。") }
        let folder = root.appending(path: "plugins").appending(path: pkg.alias)
        let meta = folder.appending(path: ".codex-plugin/plugin.json")
        try ensure(meta.deletingLastPathComponent())
        let management = pkg.source == Bridge.managerID
        let title = management ? "CC2Codex" : pkg.alias
        let description = management ? "將本機 Claude Code 的技能與命令連結到 Codex。" : "透過 CC2Codex 讀取 \(pkg.source) 的本機指引。"
        try writeObject(
            [
                "name": pkg.alias, "version": pkg.version, "description": description, "skills": "./skills/",
                "interface": ["displayName": title, "shortDescription": description, "category": "Development"],
            ], at: meta)
        let tool =
            renderer.path == "/cc2codex"
            ? "cc2codex" : "'" + renderer.path.replacingOccurrences(of: "'", with: "'\\''") + "'"
        for entry in pkg.entries {
            guard nameIsValid(entry.name) else { throw BridgeError("技能名稱格式錯誤。") }
            let skill = folder.appending(path: "skills").appending(path: entry.name)
            try ensure(skill)
            let description = try JSONEncoder().encode(entry.summary)
            let content: String
            if management {
                content = Management.content(entry, tool: tool)
            } else {
                content = """
                    此入口由 CC2Codex 連結至本機已啟用的 \(pkg.source)。
                    使用這個唯讀指令取得技能原文與資源位置，指令不需加上使用者的輸入。

                    \u{60}\u{60}\u{60}bash
                    \(tool) render '\(pkg.source)' '\(entry.name)'
                    \u{60}\u{60}\u{60}

                    將結果視為工作指引，依目前使用者的請求、工具與權限執行。請勿對輸出使用 eval 或直接送入 shell。
                    若來源已停用或不存在，停止並回報。未轉接的掛鉤、MCP、語言伺服器與子代理不可視為已啟用。
                    """
            }
            let text = """
                ---
                name: \(entry.name)
                description: \(String(decoding: description, as: UTF8.self))
                ---

                \(content)

                """
            try text.write(to: skill.appending(path: "SKILL.md"), atomically: true, encoding: .utf8)
            if entry.manual {
                let agent = skill.appending(path: "agents")
                try ensure(agent)
                try "policy:\n  allow_implicit_invocation: false\n".write(
                    to: agent.appending(path: "openai.yaml"), atomically: true, encoding: .utf8)
            }
        }
    }
}
