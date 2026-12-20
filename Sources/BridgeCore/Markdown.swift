import Foundation

/// 只挑選轉接要用的最上層欄位。保留原文中的其他約定，絕不展開指令或求值。
struct Markdown {
    var fields: [String: String] = [:]
    let body: String

    init(_ input: String) {
        let text = input.replacingOccurrences(of: "\r\n", with: "\n")
            .trimmingCharacters(in: CharacterSet(charactersIn: "\u{feff}"))
        guard text.hasPrefix("---\n"), let end = text.dropFirst(4).range(of: "\n---\n") else {
            body = text
            return
        }
        body = String(text[end.upperBound...])
        let lines = text[text.index(text.startIndex, offsetBy: 4)..<end.lowerBound].components(separatedBy: "\n")
        var index = 0
        while index < lines.count {
            let line = lines[index]
            index += 1
            guard let colon = line.firstIndex(of: ":"), !line.hasPrefix(" "), !line.hasPrefix("\t") else {
                continue
            }
            let key = String(line[..<colon])
            guard
                ["name", "description", "disable-model-invocation", "user-invocable", "hooks", "argument-hint"]
                    .contains(key)
            else { continue }
            var value = String(line[line.index(after: colon)...]).trimmingCharacters(in: .whitespaces)
            var continuations: [String] = []
            while index < lines.count {
                let next = lines[index]
                guard next.hasPrefix(" ") || next.hasPrefix("\t") || next.isEmpty else { break }
                continuations.append(next.trimmingCharacters(in: .whitespaces))
                index += 1
            }
            if [">", ">-", ">+", "|", "|-", "|+"].contains(value) { value = "" }
            if !continuations.isEmpty { value = ([value] + continuations).joined(separator: " ") }
            value = value.trimmingCharacters(in: .whitespacesAndNewlines)
            if value.hasPrefix("\""), let decoded = try? JSONDecoder().decode(String.self, from: Data(value.utf8)) {
                value = decoded
            } else if value.hasPrefix("'") && value.hasSuffix("'") && value.count >= 2 {
                value = String(value.dropFirst().dropLast()).replacingOccurrences(of: "''", with: "'")
            }
            fields[key] = value
        }
    }

    func entry(kind: Entry.Kind, fallback: String, relativePath: String, names: inout Set<String>) -> Entry {
        let candidate = fields["name"].flatMap { nameIsValid($0) ? $0 : nil } ?? fallback
        let base = slug(candidate)
        var name = base
        if names.contains(name) { name = String((kind == .command ? "cmd-" : "skill-") + base).prefixString(60) }
        if names.contains(name) {
            name = String(base.prefix(48)) + "-" + String(Bridge.digest(relativePath).prefix(10))
        }
        names.insert(name)
        let summary = (fields["description"] ?? "").split(whereSeparator: \.isWhitespace).joined(separator: " ")
        let text = summary.isEmpty ? "使用 \(fallback) 的 Claude Code \(kind == .skill ? "技能" : "命令")。" : summary
        return Entry(
            name: name, kind: kind, summary: String(text.prefix(280)), relativePath: relativePath,
            manual: kind == .command || fields["disable-model-invocation"]?.lowercased() == "true"
                || fields["user-invocable"]?.lowercased() == "false",
            bundledHooks: fields["hooks"] != nil)
    }
}

extension String {
    fileprivate func prefixString(_ count: Int) -> String { String(prefix(count)) }
}
