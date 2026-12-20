import Darwin
import Foundation

protocol RPCChannel: AnyObject {
    func exchange(_ message: Data, expecting id: Int?) throws -> JSONObject?
    func stop()
}

extension RPCChannel {
    func call(_ id: Int, _ method: String, _ params: JSONObject) throws -> Any {
        let request: JSONObject = ["jsonrpc": "2.0", "id": id, "method": method, "params": params]
        let data = try JSONSerialization.data(withJSONObject: request)
        guard let value = try exchange(data, expecting: id), value["id"] as? Int == id else {
            throw BridgeError("服務沒有回傳正確的要求編號。")
        }
        guard value["error"] == nil, let result = value["result"] else {
            throw BridgeError("服務無法處理 \(method)。請檢查工具名稱、參數和登入狀態。")
        }
        return result
    }
    func notify(_ method: String, _ params: JSONObject) throws {
        let request: JSONObject = ["jsonrpc": "2.0", "method": method, "params": params]
        _ = try exchange(JSONSerialization.data(withJSONObject: request), expecting: nil)
    }
}

final class LocalChannel: RPCChannel {
    private let process = Process()
    private let input = Pipe()
    private let output = Pipe()
    private var buffer = Data()
    private let lsp: Bool
    private let limit = 4_194_304

    init(command: String, args: [String], env: [String: String], lsp: Bool = false) throws {
        self.lsp = lsp
        process.executableURL = URL(fileURLWithPath: command)
        process.arguments = args
        process.environment = env
        process.standardInput = input
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        do { try process.run() } catch { throw BridgeError("無法啟動指定工具，請檢查安裝位置和執行權限。") }
        let fd = input.fileHandleForWriting.fileDescriptor
        _ = fcntl(fd, F_SETNOSIGPIPE, 1)
        _ = fcntl(fd, F_SETFL, fcntl(fd, F_GETFL) | O_NONBLOCK)
    }

    func stop() {
        try? input.fileHandleForWriting.close()
        if process.isRunning { process.terminate() }
        try? output.fileHandleForReading.close()
    }
    private func send(_ message: Data, until end: ContinuousClock.Instant) throws {
        let fd = input.fileHandleForWriting.fileDescriptor
        try message.withUnsafeBytes { (bytes: UnsafeRawBufferPointer) in
            var offset = 0
            while offset < bytes.count, let base = bytes.baseAddress {
                guard ContinuousClock.now < end else { throw BridgeError("工具沒有在期限內讀取輸入。") }
                var p = pollfd(fd: fd, events: Int16(POLLOUT), revents: 0)
                if poll(&p, 1, 150) <= 0 { continue }
                let count = write(fd, base.advanced(by: offset), bytes.count - offset)
                if count < 0 && (errno == EAGAIN || errno == EINTR) { continue }
                guard count > 0 else { throw BridgeError("工具已中斷連線。") }
                offset += count
            }
        }
    }
    private func receive(until end: ContinuousClock.Instant) throws -> Bool {
        let fd = output.fileHandleForReading.fileDescriptor
        var p = pollfd(fd: fd, events: Int16(POLLIN), revents: 0)
        while ContinuousClock.now < end {
            if poll(&p, 1, 150) <= 0 { continue }
            var bytes = [UInt8](repeating: 0, count: 65536)
            let n = read(fd, &bytes, bytes.count)
            if n < 0 && errno == EINTR { continue }
            guard n > 0 else { return false }
            guard buffer.count + n <= limit + 65536 else { throw BridgeError("工具回傳內容過大。") }
            buffer.append(contentsOf: bytes.prefix(n))
            return true
        }
        throw BridgeError("工具未在期限內回應。")
    }

    func runOnce(_ object: JSONObject, timeout: Int) throws -> String {
        let end = ContinuousClock.now + .seconds(timeout)
        try send(try JSONSerialization.data(withJSONObject: object) + Data([10]), until: end)
        try? input.fileHandleForWriting.close()
        while try receive(until: end) {}
        while process.isRunning && ContinuousClock.now < end { usleep(5_000) }
        guard !process.isRunning, process.terminationStatus == 0 else {
            throw BridgeError("掛鉤未正常結束，沒有重新執行。")
        }
        return buffer.isEmpty ? "掛鉤已執行一次，沒有文字輸出。" : String(decoding: buffer, as: UTF8.self)
    }
    private func nextMessage() throws -> Data? {
        if !lsp {
            guard let newline = buffer.firstIndex(of: 10) else { return nil }
            let line = Data(buffer[..<newline])
            buffer.removeSubrange(...newline)
            return line
        }
        guard let boundary = buffer.range(of: Data("\r\n\r\n".utf8)) else { return nil }
        let header = String(decoding: buffer[..<boundary.lowerBound], as: UTF8.self)
        guard
            let field = header.components(separatedBy: "\r\n").first(where: {
                $0.lowercased().hasPrefix("content-length:")
            }),
            let size = Int(field.dropFirst(15).trimmingCharacters(in: .whitespaces)), (0...limit).contains(size)
        else { throw BridgeError("語言伺服器的回應長度無效。") }
        guard buffer.endIndex - boundary.upperBound >= size else { return nil }
        let packet = Data(buffer[boundary.upperBound..<(boundary.upperBound + size)])
        buffer.removeSubrange(..<(boundary.upperBound + size))
        return packet
    }

    func exchange(_ message: Data, expecting id: Int?) throws -> JSONObject? {
        let end = ContinuousClock.now + .seconds(30)
        let packet = lsp ? Data("Content-Length: \(message.count)\r\n\r\n".utf8) + message : message + Data([10])
        try send(packet, until: end)
        guard let id else { return nil }
        while ContinuousClock.now < end {
            if let data = try nextMessage() {
                guard let object = try? JSONSerialization.jsonObject(with: data) as? JSONObject else { continue }
                if object["method"] == nil && object["id"] as? Int == id { return object }
                // 拒絕伺服器的額外請求，不代為開檔、執行命令或回覆機密資訊。
                if let requestID = object["id"], object["method"] != nil {
                    let error: JSONObject = ["code": -32601, "message": "Unsupported client method"]
                    let response: JSONObject = ["jsonrpc": "2.0", "id": requestID, "error": error]
                    _ = try exchange(JSONSerialization.data(withJSONObject: response), expecting: nil)
                }
                continue
            }
            guard try receive(until: end) else { break }
        }
        throw BridgeError("連線已中斷，工具未回傳結果。")
    }
}

final class WebChannel: RPCChannel {
    let url: URL
    let headers: [String: String]
    var version: String?
    private var sessionID: String?
    init(url: URL, headers: [String: String]) throws {
        try headers.keys.forEach { key in
            guard key.range(of: "^[A-Za-z0-9-]+$", options: .regularExpression) != nil,
                ![
                    "host", "connection", "transfer-encoding", "content-length", "mcp-session-id",
                    "mcp-protocol-version",
                ]
                .contains(key.lowercased()),
                headers[key]?.rangeOfCharacter(from: .newlines) == nil
            else { throw BridgeError("連線標頭無效。") }
        }
        self.url = url
        self.headers = headers
    }
    func exchange(_ message: Data, expecting id: Int?) throws -> JSONObject? {
        var request = URLRequest(url: url, timeoutInterval: 25)
        request.httpMethod = "POST"
        request.httpBody = message
        request.allHTTPHeaderFields = headers
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json, text/event-stream", forHTTPHeaderField: "Accept")
        request.setValue(version, forHTTPHeaderField: "MCP-Protocol-Version")
        request.setValue(sessionID, forHTTPHeaderField: "Mcp-Session-Id")
        let receiver = WebReceiver(expected: id)
        let response = try receiver.request(request)
        if let session = receiver.sessionID { sessionID = session }
        return response
    }
    func stop() {
        guard let sessionID else { return }
        var request = URLRequest(url: url, timeoutInterval: 3)
        request.httpMethod = "DELETE"
        request.allHTTPHeaderFields = headers
        request.setValue(version, forHTTPHeaderField: "MCP-Protocol-Version")
        request.setValue(sessionID, forHTTPHeaderField: "Mcp-Session-Id")
        _ = try? WebReceiver(expected: nil).request(request)
        self.sessionID = nil
    }
}

// 回應只由 URLSession 的單一委派佇列寫入，等候方取得完成訊號後才讀取。
private final class WebReceiver: NSObject, URLSessionDataDelegate, @unchecked Sendable {
    let expected: Int?
    private let done = DispatchSemaphore(value: 0)
    private var status = 0
    private var finished = false
    private var eventStream = false
    private var response: JSONObject?
    private var bytes = Data()
    private var total = 0
    private(set) var sessionID: String?
    init(expected: Int?) { self.expected = expected }
    func request(_ request: URLRequest) throws -> JSONObject? {
        let config = URLSessionConfiguration.ephemeral
        config.httpShouldSetCookies = false
        config.urlCredentialStorage = nil
        config.urlCache = nil
        let client = URLSession(configuration: config, delegate: self, delegateQueue: nil)
        defer { client.invalidateAndCancel() }
        client.dataTask(with: request).resume()
        guard done.wait(timeout: .now() + request.timeoutInterval + 1) == .success else {
            throw BridgeError("遠端 MCP 連線逾時。請先確認原要求的狀態。")
        }
        guard (200..<300).contains(status) else { throw BridgeError("MCP 回應異常（HTTP \(status)），請檢查網路與授權。") }
        guard expected == nil || response != nil else { throw BridgeError("無法辨識遠端 MCP 回應。") }
        return response
    }
    private func finish() {
        if !finished {
            finished = true
            done.signal()
        }
    }
    func urlSession(
        _ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void
    ) {
        completionHandler(nil)
    }
    func urlSession(
        _ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse,
        completionHandler: @escaping @Sendable (URLSession.ResponseDisposition) -> Void
    ) {
        guard let http = response as? HTTPURLResponse else {
            completionHandler(.cancel)
            finish()
            return
        }
        status = http.statusCode
        sessionID = http.value(forHTTPHeaderField: "Mcp-Session-Id")
        eventStream = http.mimeType == "text/event-stream"
        if expected == nil || !(200..<300).contains(status) {
            completionHandler(.cancel)
            finish()
        } else {
            completionHandler(.allow)
        }
    }
    private func consume(_ data: Data) {
        guard let object = try? JSONSerialization.jsonObject(with: data) as? JSONObject,
            object["method"] == nil, object["id"] as? Int == expected
        else { return }
        response = object
        finish()
    }
    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        guard !finished else { return }
        total += data.count
        guard total <= 4_194_304 else {
            finish()
            return
        }
        bytes.append(data)
        if eventStream {
            while !finished, let end = bytes.firstIndex(of: 10) {
                let line = String(decoding: bytes[..<end], as: UTF8.self)
                bytes.removeSubrange(...end)
                if line.hasPrefix("data:") { consume(Data(line.dropFirst(5).utf8)) }
            }
        }
    }
    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        guard !finished else { return }
        if error == nil && !eventStream { consume(bytes) }
        finish()
    }
}
