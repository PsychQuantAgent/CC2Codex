import Darwin
import Foundation

public struct CodexState: Sendable, Equatable {
    public var plugins: [String: Bool]
    public var skills: [String: Set<String>]
    public var catalog: URL?
    public var foreignCatalog: Bool
    public var errors: [String]

    public init(
        plugins: [String: Bool] = [:], skills: [String: Set<String>] = [:],
        catalog: URL? = nil, foreignCatalog: Bool = false, errors: [String] = []
    ) {
        self.plugins = plugins
        self.skills = skills
        self.catalog = catalog
        self.foreignCatalog = foreignCatalog
        self.errors = errors
    }

    public func entries(of pluginID: String) -> Set<String> {
        plugins[pluginID] == false ? [] : skills[pluginID] ?? []
    }
}

protocol CodexDriver: Sendable {
    func inspect() throws -> CodexState
    func addCatalog(_ url: URL) throws
    func removeCatalog() throws
    func add(_ alias: String) throws
    func remove(_ alias: String) throws
}

// 只呼叫外掛管理指令及讀取本機中繼資料的 JSON-RPC，不建立對話或要求模型執行任務。
public struct CodexClient: Sendable, CodexDriver {
    let locations: Locations
    public init(_ locations: Locations) { self.locations = locations }

    public func inspect() throws -> CodexState {
        let session = try CodexProcess(locations, arguments: ["app-server", "--stdio"])
        defer { session.stop() }
        _ = try session.request(
            1, "initialize",
            [
                "clientInfo": ["name": "cc2codex", "title": "CC2Codex", "version": Bridge.version],
                "capabilities": ["experimentalApi": true],
            ])
        try session.notify("initialized")
        guard let config = try session.request(2, "config/read", ["includeLayers": false])["config"] as? JSONObject
        else {
            throw BridgeError("Codex 未回傳設定，未變更任何外掛。")
        }
        var state = CodexState()
        for (id, entry) in config["plugins"] as? [String: JSONObject] ?? [:] {
            state.plugins[id] = entry["enabled"] as? Bool ?? true
        }
        if let market = (config["marketplaces"] as? [String: JSONObject])?[Bridge.catalog] {
            if market["source_type"] as? String == "local", let path = market["source"] as? String {
                state.catalog = URL(fileURLWithPath: path)
            } else {
                state.foreignCatalog = true
            }
        }
        let params: JSONObject = [
            "cwds": [FileManager.default.homeDirectoryForCurrentUser.path], "forceReload": true,
        ]
        let list = try session.request(3, "skills/list", params)
        guard let data = (list["data"] as? [JSONObject])?.first, let entries = data["skills"] as? [JSONObject]
        else {
            throw BridgeError("無法取得 Codex 技能清單，請更新 Codex CLI 後重試。")
        }
        for item in entries {
            guard let id = item["pluginId"] as? String, let name = item["name"] as? String,
                item["enabled"] as? Bool == true
            else { continue }
            let prefix = (id.split(separator: "@").first.map(String.init) ?? "") + ":"
            state.skills[id, default: []].insert(
                name.hasPrefix(prefix) ? String(name.dropFirst(prefix.count)) : name)
        }
        for error in data["errors"] as? [JSONObject] ?? [] {
            if let path = error["path"] as? String, path.contains("/" + Bridge.catalog + "/") {
                state.errors.append(URL(fileURLWithPath: path).deletingLastPathComponent().lastPathComponent)
            }
        }
        return state
    }

    private func change(_ arguments: [String], action: String) throws {
        let client = try CodexProcess(locations, arguments: ["plugin"] + arguments + ["--json"])
        defer { client.stop() }
        try client.finish(action: action)
    }
    func addCatalog(_ url: URL) throws {
        try change(["marketplace", "add", url.path], action: "加入本機市集")
    }
    func removeCatalog() throws {
        try change(["marketplace", "remove", Bridge.catalog], action: "移除本機市集")
    }
    func add(_ alias: String) throws {
        try change(["add", alias + "@" + Bridge.catalog], action: "啟用 \(alias)")
    }
    func remove(_ alias: String) throws {
        try change(["remove", alias + "@" + Bridge.catalog], action: "取消連結 \(alias)")
    }
}

private final class CodexProcess {
    private let process = Process()
    private let input = Pipe()
    private let output = Pipe()
    private var buffer = Data()
    private var stdinClosed = false
    private let limit = 64 * 1_024 * 1_024

    init(_ locations: Locations, arguments: [String]) throws {
        guard let executable = locations.executable else {
            throw BridgeError("找不到 Codex CLI。請安裝 Codex，或用 CC2CODEX_CLI 指定完整路徑。")
        }
        process.executableURL = executable
        process.arguments = arguments
        process.currentDirectoryURL = FileManager.default.homeDirectoryForCurrentUser
        var env = ProcessInfo.processInfo.environment
        env["CODEX_HOME"] = locations.codex.path
        env["PATH"] = (env["PATH"] ?? "/usr/bin:/bin") + ":/opt/homebrew/bin:/usr/local/bin"
        process.environment = env
        process.standardInput = input
        process.standardOutput = output
        // 錯誤輸出可能包含本機的認證資訊，不寫入暫存檔或送入發行紀錄。
        process.standardError = FileHandle.nullDevice
        do { try process.run() } catch { throw BridgeError("無法啟動 Codex CLI。請確認安裝位置與執行權限。") }
    }

    private func closeInput() {
        guard !stdinClosed else { return }
        stdinClosed = true
        try? input.fileHandleForWriting.close()
    }
    func stop() {
        closeInput()
        if process.isRunning {
            for _ in 0..<15 {
                if !process.isRunning { return }
                usleep(10_000)
            }
            if process.isRunning { process.terminate() }
        }
    }
    func finish(action: String) throws {
        closeInput()
        let end = ContinuousClock.now + .seconds(35)
        while try receive(until: end) {}
        while process.isRunning && ContinuousClock.now < end { usleep(5_000) }
        guard !process.isRunning, process.terminationStatus == 0 else {
            throw BridgeError("Codex 無法\(action)。請確認 CLI 版本、權限和市集來源。")
        }
    }
    private func send(_ packet: JSONObject) throws {
        var data = try JSONSerialization.data(withJSONObject: packet)
        data.append(10)
        try input.fileHandleForWriting.write(contentsOf: data)
    }
    func notify(_ method: String) throws { try send(["method": method, "params": JSONObject()]) }
    func request(_ id: Int, _ method: String, _ params: JSONObject) throws -> JSONObject {
        try send(["method": method, "params": params, "id": id])
        let end = ContinuousClock.now + .seconds(25)
        while ContinuousClock.now < end {
            if let newline = buffer.firstIndex(of: 10) {
                let line = Data(buffer[..<newline])
                buffer.removeSubrange(...newline)
                guard let item = try? JSONSerialization.jsonObject(with: line) as? JSONObject,
                    item["id"] as? Int == id
                else { continue }
                guard let result = item["result"] as? JSONObject else {
                    throw BridgeError("Codex 不支援 \(method)，請確認 Codex CLI 版本。")
                }
                return result
            }
            guard try receive(until: end) else { break }
        }
        throw BridgeError("Codex 未完成 \(method)。請檢查 CLI 與設定檔。")
    }

    private func receive(until end: ContinuousClock.Instant) throws -> Bool {
        let fd = output.fileHandleForReading.fileDescriptor
        var event = pollfd(fd: fd, events: Int16(POLLIN), revents: 0)
        while ContinuousClock.now < end {
            let result = poll(&event, 1, 200)
            if result < 0 && errno != EINTR { throw BridgeError("無法接收 Codex 回應。") }
            if result <= 0 { continue }
            var bytes = [UInt8](repeating: 0, count: 65536)
            let n = read(fd, &bytes, bytes.count)
            if n < 0 && errno == EINTR { continue }
            guard n > 0 else { return false }
            guard buffer.count + n < limit else { throw BridgeError("Codex 回傳內容過大，已停止讀取。") }
            buffer.append(contentsOf: bytes.prefix(n))
            return true
        }
        throw BridgeError("等待 Codex 回應逾時。沒有啟動對話或執行外掛命令。")
    }
}
