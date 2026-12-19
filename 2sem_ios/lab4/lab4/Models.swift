import Foundation

struct Session: Codable, Equatable {
    let name: String
    let token: String
}

struct Message: Codable, Identifiable, Equatable {
    let id: String
    let from: String
    let to: String?
    let data: MessageData
    let time: Int64?

    enum CodingKeys: String, CodingKey {
        case id, from, to, data, time
    }

    init(id: String, from: String, to: String?, data: MessageData, time: Int64?) {
        self.id = id
        self.from = from
        self.to = to
        self.data = data
        self.time = time
    }

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        if let string = try? values.decode(String.self, forKey: .id) {
            id = string
        } else {
            id = String(try values.decode(Int64.self, forKey: .id))
        }
        from = try values.decode(String.self, forKey: .from)
        to = try values.decodeIfPresent(String.self, forKey: .to)
        data = try values.decode(MessageData.self, forKey: .data)
        if let text = try? values.decode(String.self, forKey: .time) {
            time = Int64(text)
        } else {
            time = try values.decodeIfPresent(Int64.self, forKey: .time)
        }
    }

    func encode(to encoder: Encoder) throws {
        var values = encoder.container(keyedBy: CodingKeys.self)
        try values.encode(id, forKey: .id)
        try values.encode(from, forKey: .from)
        try values.encodeIfPresent(to, forKey: .to)
        try values.encode(data, forKey: .data)
        if let time { try values.encode(String(time), forKey: .time) }
    }
}

struct MessageData: Codable, Equatable {
    let Text: TextData?
    let Image: ImageData?
}

struct TextData: Codable, Equatable {
    let text: String
}

struct ImageData: Codable, Equatable {
    let link: String?
}

struct LoginBody: Encodable {
    let name: String
    let pwd: String
}

struct SendBody: Encodable {
    let from: String
    let to: String
    let data: MessageData
}

enum SendStatus: String, Codable {
    case queued, sending, sent, uncertain
}

struct Outgoing: Codable, Identifiable {
    let id: UUID
    let channel: String
    var text: String
    var status: SendStatus
    var serverID: String?
    var knownIDs: [String]? = nil
}

enum ChatError: Error {
    case credentials, unauthorized, connection, notConnected, server, decoding
    case http(Int)
}

enum MessagePage {
    static let limit = 20

    // The server returns IDs smaller than lastKnownId in reverse mode.
    static func query(before: Int64) -> [URLQueryItem] {
        let boundary = before == 0 ? Int64.max : before
        return [
            URLQueryItem(name: "limit", value: String(limit)),
            URLQueryItem(name: "lastKnownId", value: String(boundary)),
            URLQueryItem(name: "reverse", value: "true")
        ]
    }

    static func merge(_ existing: [Message], with page: [Message],
                      channel: String, before: Int64) -> [Message] {
        var byID: [String: Message] = [:]
        for message in existing + page {
            if let destination = message.to, destination != channel { continue }
            if before > 0, let id = Int64(message.id), id >= before,
               !existing.contains(where: { $0.id == message.id }) { continue }
            byID[message.id] = message
        }
        return byID.values.sorted {
            if let a = Int64($0.id), let b = Int64($1.id) { return a < b }
            return $0.id < $1.id
        }
    }
}
