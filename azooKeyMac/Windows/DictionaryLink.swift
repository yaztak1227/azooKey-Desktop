import AppKit
import Core
import Network
import SwiftUI

private final class LocalOnly: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}

@MainActor
final class DictionaryLink: ObservableObject {
    static let shared = DictionaryLink()
    private static let enabledKey = "KotonohaPushEnabled"
    @Published private(set) var enabled = UserDefaults.standard.bool(forKey: enabledKey)
    @Published private(set) var message = ""
    @Published private(set) var busy = false
    @Published private(set) var status = ""
    private var listener: NWListener?
    private var token = ""
    private var active = 0

    func setEnabled(_ value: Bool) {
        enabled = value
        UserDefaults.standard.set(value, forKey: Self.enabledKey)
        listener?.cancel()
        listener = nil
        token = ""
        status = ""
        startIfEnabled()
    }

    func startIfEnabled() {
        guard enabled, listener == nil else { return }
        do {
            let params = NWParameters.tcp
            params.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: 18766)
            let server = try NWListener(using: params)
            token = UUID().uuidString
            self.listener = server
            server.stateUpdateHandler = { [weak server] state in
                Task { @MainActor in
                    guard let server, self.listener === server else { return }
                    switch state {
                    case .ready: self.status = "受信待機中"
                    case .failed, .waiting: self.status = "待機できません。ポート18766を確認し、再度有効にしてください。"
                    default: break
                    }
                }
            }
            server.newConnectionHandler = { connection in
                Task { @MainActor in
                    guard self.enabled, self.active < 8 else { connection.cancel(); return }
                    self.active += 1
                    connection.start(queue: .main)
                    let request = LocalDictionaryRequest(connection)
                    defer { self.active -= 1 }
                    await request.handle(self)
                }
            }
            server.start(queue: .main)
        } catch {
            status = error.localizedDescription
        }
    }

    func receive() async {
        guard !busy else { return }
        busy = true
        defer { busy = false }
        message = "ことのは帳から受信中…"
        do {
            let config = URLSessionConfiguration.ephemeral
            config.timeoutIntervalForRequest = 15
            config.urlCache = nil
            let session = URLSession(configuration: config, delegate: LocalOnly(), delegateQueue: nil)
            defer { session.invalidateAndCancel() }
            let (bytes, response) = try await session.bytes(from: URL(string: "http://127.0.0.1:8765/azookey/export")!)
            guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw DictionaryImportError("ことのは帳の書き出しに失敗しました。") }
            let data = try await Self.read(bytes)
            _ = try await apply(data)
        } catch {
            message = "更新できません。\(error.localizedDescription)"
        }
    }

    nonisolated private static func read(_ bytes: URLSession.AsyncBytes) async throws -> Data {
        var data = Data()
        for try await byte in bytes {
            guard data.count < DictionaryFile.linkByteLimit else { throw DictionaryImportError("辞書が10 MiBを超えています。") }
            data.append(byte)
        }
        return data
    }

    func commit(_ change: ImportedDictionary.Change) async throws -> [ImportRow] {
        guard let delegate = NSApp.delegate as? AppDelegate else { throw DictionaryImportError("変換器に接続できません。") }
        let memory = AppGroup.memoryDirectoryURL()
        let rows = try await Task.detached(priority: .userInitiated) {
            try CompiledUserDictionaryStore.update(memoryDirectoryURL: memory, change: change)
        }.value
        delegate.reloadUserDictionary(memoryDirectoryURL: memory)
        return rows
    }

    private func apply(_ data: Data) async throws -> [String: Any] {
        struct Export: Decodable { let entries: [ImportedWord] }
        guard let payload = try? JSONDecoder().decode(Export.self, from: data) else {
            throw DictionaryImportError("ことのは帳の辞書形式を確認してください。")
        }
        let rows = try await commit(.replaceKotonoha(payload.entries))
        let registered = rows.filter { $0.issue == nil }.count
        let duplicates = rows.filter(\.duplicate).count
        let invalid = rows.count - registered - duplicates
        message = "ことのは帳を更新しました。登録 \(registered)件、重複 \(duplicates)件、対象外 \(invalid)件"
        return ["ok": true, "registered": registered, "duplicates": duplicates, "invalid": invalid]
    }

    fileprivate func respond(method: String, headers: [String: String], data: Data) async -> (Int, [String: Any]) {
        guard enabled, !token.isEmpty else { return (403, ["ok": false, "error": "連携が無効です。"]) }
        switch method {
        case "OPTIONS": return (204, [:])
        case "GET": return (200, ["token": token])
        case "POST":
            guard headers["x-azookey-token"] == token,
                  headers["content-type"]?.lowercased().split(separator: ";").first == "application/json" else {
                return (403, ["ok": false, "error": "ことのは帳から再実行してください。"])
            }
            guard !busy else { return (409, ["ok": false, "error": "辞書を更新中です。"]) }
            busy = true
            defer { busy = false }
            do {
                return (200, try await apply(data))
            } catch {
                message = "更新できません。\(error.localizedDescription)"
                return (422, ["ok": false, "error": message])
            }
        default: return (405, ["ok": false, "error": "未対応の操作です。"])
        }
    }
}

@MainActor
private final class LocalDictionaryRequest {
    private let connection: NWConnection
    private var buffer = Data()
    private var origin: String?

    init(_ connection: NWConnection) { self.connection = connection }

    private func receive() async throws {
        let chunk: Data = try await withCheckedThrowingContinuation { continuation in
            connection.receive(minimumIncompleteLength: 1, maximumLength: 65536) { data, _, _, _ in
                if let data, !data.isEmpty {
                    continuation.resume(returning: data)
                } else {
                    continuation.resume(throwing: DictionaryImportError("データを受信できません。"))
                }
            }
        }
        buffer.append(chunk)
    }

    func handle(_ link: DictionaryLink) async {
        let timeout = Task {
            try await Task.sleep(for: .seconds(15))
            connection.cancel()
        }
        defer { timeout.cancel() }
        do {
            let separator = Data("\r\n\r\n".utf8)
            while buffer.range(of: separator) == nil {
                guard buffer.count < 16384 else { return send(400) }
                try await receive()
            }
            guard let end = buffer.range(of: separator), end.lowerBound <= 16384,
                  let raw = String(data: buffer[..<end.lowerBound], encoding: .utf8) else { return send(400) }
            let lines = raw.components(separatedBy: "\r\n")
            let request = lines[0].components(separatedBy: " ")
            guard request.count == 3, request[1] == "/v1/kotonoha", request[2] == "HTTP/1.1" else { return send(400) }
            var headers = [String: String]()
            for line in lines.dropFirst() {
                let parts = line.split(separator: ":", maxSplits: 1, omittingEmptySubsequences: false)
                guard parts.count == 2, headers[parts[0].lowercased()] == nil else { return send(400) }
                headers[parts[0].lowercased()] = parts[1].trimmingCharacters(in: .whitespaces)
            }
            guard headers["host"] == "127.0.0.1:18766", let source = headers["origin"],
                  ["http://127.0.0.1:8765", "http://localhost:8765"].contains(source) else { return send(403) }
            origin = source
            guard headers["transfer-encoding"] == nil,
                  let length = Int(headers["content-length"] ?? "0"), length >= 0 else { return send(400) }
            guard length <= DictionaryFile.linkByteLimit else { return send(413) }
            buffer.removeSubrange(..<end.upperBound)
            while buffer.count < length { try await receive() }
            guard buffer.count == length else { return send(400) }
            timeout.cancel()
            let result = await link.respond(method: request[0], headers: headers, data: buffer)
            send(result.0, result.1)
        } catch {
            connection.cancel()
        }
    }

    private func send(_ code: Int, _ object: [String: Any] = ["ok": false, "error": "リクエストを確認してください。"]) {
        let body = code == 204 ? Data() : (try? JSONSerialization.data(withJSONObject: object)) ?? Data()
        var head = "HTTP/1.1 \(code) \(code < 300 ? "OK" : "Error")\r\nConnection: close\r\nCache-Control: no-store\r\n"
        if let origin {
            head += "Access-Control-Allow-Origin: \(origin)\r\nVary: Origin\r\nAccess-Control-Allow-Methods: POST, GET, OPTIONS\r\n"
            head += "Access-Control-Allow-Headers: Content-Type, X-AzooKey-Token\r\nAccess-Control-Allow-Private-Network: true\r\n"
        }
        head += "Content-Type: application/json\r\nContent-Length: \(body.count)\r\n\r\n"
        connection.send(content: Data(head.utf8) + body, completion: .contentProcessed { [connection] _ in connection.cancel() })
    }
}

struct DictionaryLinkControls: View {
    @ObservedObject private var link = DictionaryLink.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Button("ことのは帳から辞書の更新を受け取る") { Task { await link.receive() } }
                .disabled(link.busy)
            Text("このMacのことのは帳（ポート8765）から専用辞書を全件更新します。手動登録とファイル登録は残ります。")
                .font(.caption)
            Toggle("ことのは帳との連携（ことのは帳からの更新を許可）", isOn: Binding(get: { link.enabled }, set: link.setEnabled))
                .disabled(link.busy)
            if !link.status.isEmpty { Text(link.status).font(.caption) }
            if !link.message.isEmpty { Text(link.message).font(.caption).textSelection(.enabled) }
        }
    }
}
