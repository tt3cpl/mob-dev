import Foundation

protocol ChatService {
    func login(name: String, password: String) async throws -> Session
    func channels(session: Session) async throws -> [String]
    func messages(channel: String, before: Int64, session: Session) async throws -> [Message]
    func send(text: String, channel: String, session: Session) async throws -> String?
    func image(link: String, thumbnail: Bool, session: Session) async throws -> Data
    func logout(session: Session) async
}

struct HTTPChatService: ChatService {
    let base = URL(string: "https://faerytea.name/")!

    private func request(_ path: String, method: String = "GET", token: String? = nil,
                         body: Data? = nil, query: [URLQueryItem] = [],
                         login: Bool = false) async throws -> Data {
        guard var parts = URLComponents(url: base, resolvingAgainstBaseURL: false) else { throw ChatError.server }
        parts.percentEncodedPath = "/" + path
        if !query.isEmpty { parts.queryItems = query }
        guard let url = parts.url else { throw ChatError.server }
        var req = URLRequest(url: url, timeoutInterval: 25)
        req.httpMethod = method
        req.httpBody = body
        if body != nil { req.setValue("application/json", forHTTPHeaderField: "Content-Type") }
        if let token { req.setValue(token, forHTTPHeaderField: "X-Auth-Token") }
        do {
            let (data, response) = try await URLSession.shared.data(for: req)
            guard let http = response as? HTTPURLResponse else { throw ChatError.server }
            if http.statusCode == 401 { throw login ? ChatError.credentials : ChatError.unauthorized }
            if login && [400, 403].contains(http.statusCode) { throw ChatError.credentials }
            guard (200..<300).contains(http.statusCode) else { throw ChatError.http(http.statusCode) }
            return data
        } catch let error as ChatError { throw error }
        catch let error as URLError {
            // These failures occur before a connection to the server is established.
            switch error.code {
            case .notConnectedToInternet, .cannotFindHost, .dnsLookupFailed, .cannotConnectToHost:
                throw ChatError.notConnected
            default:
                // A lost response or timeout may follow a successful server write.
                throw ChatError.connection
            }
        } catch { throw ChatError.connection }
    }

    private func segment(_ value: String) -> String {
        value.addingPercentEncoding(withAllowedCharacters: .alphanumerics.union(CharacterSet(charactersIn: "-._~@"))) ?? ""
    }

    func login(name: String, password: String) async throws -> Session {
        let data = try await request("login", method: "POST",
            body: JSONEncoder().encode(LoginBody(name: name, pwd: password)), login: true)
        let raw = String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        let token = (try? JSONDecoder().decode(String.self, from: data)) ?? raw
        guard !token.isEmpty else { throw ChatError.server }
        return Session(name: name, token: token)
    }

    func channels(session: Session) async throws -> [String] {
        let data = try await request("channels", token: session.token)
        return try JSONDecoder().decode([String].self, from: data)
    }

    func messages(channel: String, before: Int64, session: Session) async throws -> [Message] {
        let data = try await request("channel/" + segment(channel), token: session.token,
                                     query: MessagePage.query(before: before))
        do {
            return try JSONDecoder().decode([Message].self, from: data)
        } catch {
            throw ChatError.decoding
        }
    }

    func send(text: String, channel: String, session: Session) async throws -> String? {
        let body = SendBody(from: session.name, to: channel,
                            data: MessageData(Text: TextData(text: text), Image: nil))
        let data = try await request("messages", method: "POST", token: session.token,
                                     body: JSONEncoder().encode(body))
        if let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            return object["id"] as? String ?? (object["id"] as? NSNumber)?.stringValue
        }
        let raw = String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        let unquoted = (try? JSONDecoder().decode(String.self, from: data)) ?? raw
        return Int64(unquoted) == nil ? nil : unquoted
    }

    func image(link: String, thumbnail: Bool, session: Session) async throws -> Data {
        let components = link.split(separator: "/", omittingEmptySubsequences: true).map(String.init)
        guard !components.isEmpty, !components.contains("."), !components.contains(".."),
              !link.contains("://") else { throw ChatError.server }
        let path = components.map { segment($0) }.joined(separator: "/")
        return try await request((thumbnail ? "thumb/" : "img/") + path, token: session.token)
    }

    func logout(session: Session) async {
        _ = try? await request("logout", method: "POST", token: session.token)
    }
}

// Offline demonstration uses a separate session namespace and never contacts the server.
actor DemoChatService: ChatService {
    private var sent: [String: [Message]] = [:]
    private var next: Int64 = 1000
    func login(name: String, password: String) async throws -> Session {
        guard password == "demo" else { throw ChatError.credentials }
        return Session(name: "demo:" + name, token: "local-demo")
    }
    func channels(session: Session) async throws -> [String] { ["Общий", "Учёба", "Проекты"] }
    func messages(channel: String, before: Int64, session: Session) async throws -> [Message] {
        let seed = (1...65).map { i in
            Message(id: String(i), from: "Участник", to: channel,
                    data: MessageData(Text: TextData(text: "Сообщение \(i) · \(channel)"), Image: nil), time: nil)
        }
        let all = seed + (sent[channel] ?? [])
        return Array(all.filter { before == 0 || (Int64($0.id) ?? 0) < before }.suffix(20))
    }
    func send(text: String, channel: String, session: Session) async throws -> String? {
        next += 1
        let id = String(next)
        sent[channel, default: []].append(Message(id: id, from: session.name, to: channel,
            data: MessageData(Text: TextData(text: text), Image: nil), time: nil))
        return id
    }
    func image(link: String, thumbnail: Bool, session: Session) async throws -> Data { throw ChatError.server }
    func logout(session: Session) async {}
}
