import CryptoKit
import Foundation

public enum Bridge {
    public static let version = "0.1.0"
    public static let catalog = "cc2codex-local"
    public static let manager = "cc2codex"
    public static var managerID: String { "\(manager)@\(catalog)" }
    static func digest(_ value: String) -> String {
        SHA256.hash(data: Data(value.utf8)).prefix(10).map { String(format: "%02x", $0) }.joined()
    }
}

public struct BridgeError: LocalizedError, CustomStringConvertible, Sendable {
    public let description: String
    public init(_ description: String) { self.description = description }
    public var errorDescription: String? { description }
}

public struct Locations: Sendable {
    public let claude: URL
    public let codex: URL
    public let executable: URL?
    public var store: URL { codex.appending(path: "cc2codex") }
    public var catalog: URL { store.appending(path: "marketplace") }
    public init(claude: URL, codex: URL, executable: URL?) {
        self.claude = claude.standardizedFileURL
        self.codex = codex.standardizedFileURL
        self.executable = executable
    }
    public static func local() -> Locations {
        let env = ProcessInfo.processInfo.environment
        let home = FileManager.default.homeDirectoryForCurrentUser
        func folder(_ key: String, _ fallback: String) -> URL {
            if let path = env[key], path.hasPrefix("/") { return URL(fileURLWithPath: path) }
            return home.appending(path: fallback)
        }
        let paths =
            (env["PATH"] ?? "").split(separator: ":").map(String.init) + [
                "/opt/homebrew/bin", "/usr/local/bin", home.appending(path: ".local/bin").path,
                "/Applications/Codex.app/Contents/Resources",
                home.appending(path: "Applications/Codex.app/Contents/Resources").path,
            ]
        var programs = paths.filter { $0.hasPrefix("/") }.map { URL(fileURLWithPath: $0).appending(path: "codex") }
        if let selected = env["CC2CODEX_CLI"], selected.hasPrefix("/") {
            programs = [URL(fileURLWithPath: selected)]
        }
        return Locations(
            claude: folder("CLAUDE_CONFIG_DIR", ".claude"), codex: folder("CODEX_HOME", ".codex"),
            executable: programs.first { FileManager.default.isExecutableFile(atPath: $0.path) })
    }
}

public enum Component: String, Codable, CaseIterable, Sendable {
    case mcp = "MCP"
    case hooks = "掛鉤"
    case agents = "子代理"
    case lsp = "語言伺服器"
    case dependencies = "外掛相依性"
}

public struct BridgeOptions: Codable, Equatable, Sendable {
    public var autoSync: Bool
    public var manualAdapters: Bool

    public init(autoSync: Bool = false, manualAdapters: Bool = false) {
        self.autoSync = autoSync
        self.manualAdapters = manualAdapters
    }
}

public struct Entry: Codable, Identifiable, Equatable, Sendable {
    public enum Kind: String, Codable, Sendable {
        case skill, command, agent, mcp, hook, lsp, utility
        public var isAdapter: Bool { self != .skill && self != .command }
        public var needsPermission: Bool { [.mcp, .hook, .lsp].contains(self) }
        public var label: String {
            switch self {
            case .skill: "技能"
            case .command: "命令"
            case .agent: "角色指引"
            case .mcp: "MCP"
            case .hook: "手動掛鉤"
            case .lsp: "語言工具"
            case .utility: "替代指令"
            }
        }
    }
    public var id: String { name }
    public let name: String
    public let kind: Kind
    public let summary: String
    public let relativePath: String
    public let manual: Bool
    public let bundledHooks: Bool
}

public struct SourcePlugin: Codable, Identifiable, Sendable {
    public let id: String
    public let name: String
    public let marketplace: String
    public let version: String
    public let enabled: Bool
    public let entries: [Entry]
    public let components: [Component]
    public let warnings: [String]
    public let missing: Bool
}

public struct Inventory: Sendable {
    public let plugins: [SourcePlugin]
    let roots: [String: URL]
    public var enabledCount: Int { plugins.filter(\.enabled).count }
}

typealias JSONObject = [String: Any]

func readObject(_ url: URL) throws -> JSONObject {
    guard let object = try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? JSONObject else {
        throw BridgeError("無法讀取 \(url.lastPathComponent) 的內容。")
    }
    return object
}

func writeObject(_ object: JSONObject, at url: URL) throws {
    try JSONSerialization.data(
        withJSONObject: object, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
    )
    .write(to: url, options: .atomic)
}

func nameIsValid(_ input: String) -> Bool {
    !input.isEmpty && input.utf8.count <= 128
        && input.utf8.first.map {
            (48...57).contains($0) || (65...90).contains($0) || (97...122).contains($0)
        } == true
        && input.utf8.allSatisfy {
            (48...57).contains($0) || (65...90).contains($0) || (97...122).contains($0)
                || [45, 46, 95].contains($0)
        }
}

func slug(_ value: String) -> String {
    let text = value.lowercased().replacingOccurrences(
        of: "[^a-z0-9_-]+", with: "-", options: .regularExpression
    ).trimmingCharacters(in: CharacterSet(charactersIn: "-_"))
    if text.isEmpty { return "item-" + String(Bridge.digest(value).prefix(8)) }
    return String(text.prefix(60))
}

extension URL {
    var exists: Bool { FileManager.default.fileExists(atPath: path) }
    var isLink: Bool { (try? resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink) == true }
    func isChild(of root: URL) -> Bool {
        let parent = root.resolvingSymlinksInPath().standardizedFileURL.pathComponents
        let item = resolvingSymlinksInPath().standardizedFileURL.pathComponents
        return item.count > parent.count && item.starts(with: parent)
    }
}
