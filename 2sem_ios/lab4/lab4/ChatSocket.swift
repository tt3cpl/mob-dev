import Foundation

private struct SocketEvent: Decodable {
    struct NewMessage: Decodable {
        let msg: Message
    }
    let NewMessage: NewMessage?
}

@MainActor
final class ChatSocket {
    var onMessage: ((Message) -> Void)?
    var onConnected: ((Bool) -> Void)?
    private var runner: Task<Void, Never>?
    private var socket: URLSessionWebSocketTask?

    func connect(_ session: Session) {
        disconnect()
        guard session.token != "local-demo" else { return }
        var url = URLComponents()
        url.scheme = "wss"
        url.host = "faerytea.name"
        // URLComponents encodes the account as a path component and the token as a query value.
        let name = session.name.addingPercentEncoding(withAllowedCharacters: CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-._~"))) ?? ""
        url.percentEncodedPath = "/ws/" + name
        url.queryItems = [URLQueryItem(name: "token", value: session.token)]
        url.percentEncodedQuery = url.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        guard let address = url.url else { return }
        runner = Task { [weak self] in
            guard let self else { return }
            while !Task.isCancelled {
                let connection = URLSession.shared.webSocketTask(with: address)
                self.socket = connection
                connection.resume()
                do {
                    while !Task.isCancelled {
                        let frame = try await connection.receive()
                        guard !Task.isCancelled else { break }
                        self.onConnected?(true)
                        let data: Data
                        switch frame {
                        case .data(let bytes): data = bytes
                        case .string(let text): data = Data(text.utf8)
                        @unknown default: continue
                        }
                        if let event = try? JSONDecoder().decode(SocketEvent.self, from: data),
                           let message = event.NewMessage?.msg {
                            self.onMessage?(message)
                        }
                    }
                } catch { }
                connection.cancel(with: .goingAway, reason: nil)
                if Task.isCancelled { break }
                self.onConnected?(false)
                do { try await Task.sleep(nanoseconds: 2_000_000_000) } catch { break }
            }
        }
    }

    func disconnect() {
        runner?.cancel()
        runner = nil
        socket?.cancel(with: .goingAway, reason: nil)
        socket = nil
        onConnected?(false)
    }
}
