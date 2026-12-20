// Adapted from MacHelpdesk/mac-underbar v0.1.5. See NOTICE.md (MIT).
import Foundation
import Security

/// 安裝程式與 App 各有自己的識別碼，兩者必須由同一個 Developer ID 團隊簽署。
struct Verification {
    static let identifier = "org.psychquantagent.CC2Codex"
    private let requirement: SecRequirement

    init() throws {
        var current: SecCode?
        var code: SecStaticCode?
        var details: CFDictionary?
        guard SecCodeCopySelf([], &current) == errSecSuccess, let current,
            SecCodeCopyStaticCode(current, [], &code) == errSecSuccess, let code,
            SecCodeCopySigningInformation(code, SecCSFlags(rawValue: kSecCSSigningInformation), &details)
                == errSecSuccess,
            let info = details as? [String: Any],
            let team = info[kSecCodeInfoTeamIdentifier as String] as? String,
            team.range(of: #"^[A-Z0-9]{10}$"#, options: .regularExpression) != nil
        else { throw InstallError.invalidInstaller }
        let installer = try Self.requirement(for: Self.identifier + ".Installer", team: team)
        guard SecStaticCodeCheckValidity(code, Self.flags, installer) == errSecSuccess
        else { throw InstallError.invalidInstaller }
        requirement = try Self.requirement(for: Self.identifier, team: team)
    }

    private static let flags = SecCSFlags(
        rawValue: kSecCSCheckAllArchitectures | kSecCSStrictValidate | kSecCSCheckNestedCode)

    private static func requirement(for identifier: String, team: String) throws -> SecRequirement {
        let rule = """
            identifier "\(identifier)" and anchor apple generic
            and certificate 1[field.1.2.840.113635.100.6.2.6] exists
            and certificate leaf[field.1.2.840.113635.100.6.1.13] exists
            and certificate leaf[subject.OU] = "\(team)"
            """
        var requirement: SecRequirement?
        guard SecRequirementCreateWithString(rule as CFString, [], &requirement) == errSecSuccess,
            let requirement
        else { throw InstallError.invalidInstaller }
        return requirement
    }

    func build(at url: URL) throws -> Int {
        var code: SecStaticCode?
        guard SecStaticCodeCreateWithPath(url as CFURL, [], &code) == errSecSuccess, let code,
            SecStaticCodeCheckValidity(code, Self.flags, requirement) == errSecSuccess,
            let data = try? Data(contentsOf: url.appending(path: "Contents/Info.plist")),
            let info = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
            info["CFBundleIdentifier"] as? String == Self.identifier,
            info["CFBundleExecutable"] as? String == "CC2Codex",
            let value = info["CFBundleVersion"] as? String, let number = Int(value), number > 0
        else { throw InstallError.invalidApp }
        return number
    }

    /// 比對執行中的程式和已驗證的安裝檔，不能只靠 App 識別碼判斷。
    func matches(_ pid: pid_t, installedAt url: URL) -> Bool {
        var process: SecCode?
        var running: SecStaticCode?
        var installed: SecStaticCode?
        let attributes = [kSecGuestAttributePid as String: pid] as CFDictionary
        guard SecCodeCopyGuestWithAttributes(nil, attributes, [], &process) == errSecSuccess, let process,
            SecCodeCheckValidity(process, [], requirement) == errSecSuccess,
            SecCodeCopyStaticCode(process, [], &running) == errSecSuccess, let running,
            SecStaticCodeCreateWithPath(url as CFURL, [], &installed) == errSecSuccess, let installed,
            let expected = Self.codeHash(installed)
        else { return false }
        return Self.codeHash(running) == expected
    }

    private static func codeHash(_ code: SecStaticCode) -> Data? {
        var details: CFDictionary?
        guard SecCodeCopySigningInformation(code, [], &details) == errSecSuccess else { return nil }
        return (details as? [String: Any])?[kSecCodeInfoUnique as String] as? Data
    }
}
