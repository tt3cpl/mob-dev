import Foundation
import CryptoKit

struct OfflineSnapshot: Codable {
    var channels: [String] = []
    var histories: [String: [Message]] = [:]
    var newest: [String: Int64] = [:]
    var read: [String: Int64] = [:]
    var unread: [String: Set<Int64>] = [:]
    var muted: Set<String> = []
}

struct OfflineStore {
    private let files = FileManager.default
    private var root: URL {
        files.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("ChatOffline", isDirectory: true)
    }
    private func hash(_ value: String) -> String {
        SHA256.hash(data: Data(value.utf8)).map { String(format: "%02x", $0) }.joined()
    }
    private func folder(_ user: String) -> URL {
        root.appendingPathComponent(hash(user), isDirectory: true)
    }
    private func prepare(_ user: String) throws {
        try files.createDirectory(at: folder(user), withIntermediateDirectories: true)
    }
    func read(_ user: String) -> OfflineSnapshot {
        guard let data = try? Data(contentsOf: folder(user).appendingPathComponent("snapshot.json")),
              let snapshot = try? JSONDecoder().decode(OfflineSnapshot.self, from: data) else { return .init() }
        return snapshot
    }
    func save(_ snapshot: OfflineSnapshot, user: String) {
        var bounded = snapshot
        // Retain the newest 200 messages per channel and 1,000 per account.
        bounded.histories = snapshot.histories.mapValues { Array($0.suffix(200)) }
        let ordered = bounded.histories.flatMap { channel, messages in
            messages.map { (channel, $0.id, Int64($0.id) ?? 0) }
        }.sorted { $0.2 > $1.2 }
        if ordered.count > 1000 {
            let removed = Set(ordered.dropFirst(1000).map { $0.0 + "|" + $0.1 })
            for channel in bounded.histories.keys {
                bounded.histories[channel]?.removeAll { removed.contains(channel + "|" + $0.id) }
            }
        }
        guard let data = try? JSONEncoder().encode(bounded) else { return }
        do {
            try prepare(user)
            try data.write(to: folder(user).appendingPathComponent("snapshot.json"), options: .atomic)
        } catch { }
    }
    private func imageFile(_ link: String, thumbnail: Bool, user: String) -> URL {
        folder(user).appendingPathComponent("images", isDirectory: true)
            .appendingPathComponent(hash((thumbnail ? "thumb:" : "full:") + link))
    }
    func image(_ link: String, thumbnail: Bool, user: String) -> Data? {
        try? Data(contentsOf: imageFile(link, thumbnail: thumbnail, user: user))
    }
    func saveImage(_ data: Data, link: String, thumbnail: Bool, user: String) {
        let file = imageFile(link, thumbnail: thumbnail, user: user)
        do {
            try files.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try data.write(to: file, options: .atomic)
            let entries = try files.contentsOfDirectory(at: file.deletingLastPathComponent(), includingPropertiesForKeys: [.contentModificationDateKey, .fileSizeKey])
            let sorted = entries.sorted {
                ((try? $0.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast) <
                ((try? $1.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast)
            }
            let sizes = sorted.map { (try? $0.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0 }
            var total = sizes.reduce(0, +)
            for (index, entry) in sorted.enumerated() where total > 40 * 1024 * 1024 || sorted.count > 200 && index < sorted.count - 200 {
                try? files.removeItem(at: entry)
                total -= sizes[index]
            }
        } catch { }
    }
    func clear(_ user: String) { try? files.removeItem(at: folder(user)) }
}
