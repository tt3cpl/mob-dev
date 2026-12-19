import SwiftUI

@MainActor
final class ChatState: ObservableObject {
    @Published private(set) var session: Session?
    @Published private(set) var channels: [String] = []
    @Published private(set) var channelLoading = false
    @Published private(set) var channelError: String?
    @Published private(set) var loginLoading = false
    @Published private(set) var loginError: String?
    @Published private(set) var histories: [String: [Message]] = [:]
    @Published private(set) var loading: Set<String> = []
    @Published private(set) var moreAvailable: Set<String> = []
    @Published private(set) var errors: [String: String] = [:]
    @Published private(set) var local = LocalStore.Contents()
    @Published var scrollPositions: [String: String] = [:]
    @Published var selected: String?
    @Published var imageLink: String?
    private var generation = UUID()
    private let secure = SecureSessionStore()
    private let disk = LocalStore()
    private let http: any ChatService = HTTPChatService()
    private let demo: any ChatService = DemoChatService()
    private var started = false

    init() {
        session = secure.read()
        if let session { local = disk.read(session.name) }
    }

    private func service(_ session: Session) -> any ChatService {
        session.token == "local-demo" ? demo : http
    }

    func start() async {
        guard !started else { return }
        started = true
        if session != nil { await refreshChannels() }
    }

    func login(name: String, password: String, useDemo: Bool) async {
        guard !loginLoading else { return }
        loginLoading = true
        loginError = nil
        defer { loginLoading = false }
        do {
            let new = try await (useDemo ? demo : http).login(name: name, password: password)
            try secure.save(new)
            generation = UUID()
            local = disk.read(new.name)
            session = new
            await refreshChannels()
        } catch { loginError = describe(error) }
    }

    func logout() {
        guard let old = session else { return }
        generation = UUID()
        secure.clear()
        disk.clear(old.name)
        session = nil
        selected = nil
        scrollPositions = [:]
        imageLink = nil
        channels = []
        histories = [:]
        loading = []
        moreAvailable = []
        errors = [:]
        local = .init()
        channelLoading = false
        channelError = nil
        loginError = nil
        Task { await service(old).logout(session: old) }
    }

    private func handle(_ error: Error, generation id: UUID) -> String? {
        guard generation == id else { return nil }
        if case ChatError.unauthorized = error {
            logout()
            loginError = String(localized: "Сессия завершена. Войдите снова.")
            return nil
        }
        return describe(error)
    }

    private func describe(_ error: Error) -> String {
        switch error {
        case ChatError.credentials: return String(localized: "Неверный логин или пароль")
        case ChatError.connection: return String(localized: "Не удалось связаться с сервером")
        case ChatError.unauthorized: return String(localized: "Сессия завершена. Войдите снова.")
        case ChatError.decoding: return String(localized: "Не удалось прочитать ответ сервера")
        case ChatError.http(let status):
            return String(format: String(localized: "Ошибка сервера (HTTP %d)"), status)
        default: return String(localized: "Сервис временно недоступен")
        }
    }

    func refreshChannels() async {
        guard let session, !channelLoading else { return }
        let id = generation
        channelLoading = true
        channelError = nil
        defer { if generation == id { channelLoading = false } }
        do {
            let result = try await service(session).channels(session: session)
            guard generation == id else { return }
            channels = result
        } catch { if let message = handle(error, generation: id) { channelError = message } }
    }

    func open(_ channel: String) {
        selected = channel
        if histories[channel] == nil && !loading.contains(channel) {
            Task { await load(channel) }
        }
    }

    func load(_ channel: String, older: Bool = false) async {
        guard let session, !loading.contains(channel) else { return }
        let id = generation
        let cursor = older ? (histories[channel] ?? []).compactMap { Int64($0.id) }.min() ?? 0 : 0
        guard !older || cursor > 0 else { return }
        loading.insert(channel)
        errors[channel] = nil
        defer { if generation == id { loading.remove(channel) } }
        do {
            let page = try await service(session).messages(channel: channel, before: cursor, session: session)
            guard generation == id else { return }
            histories[channel] = MessagePage.merge(histories[channel] ?? [], with: page,
                                                  channel: channel, before: cursor)
            if older || !moreAvailable.contains(channel) {
                if page.count == 20 && (!older || page.contains(where: { (Int64($0.id) ?? Int64.max) < cursor })) {
                    moreAvailable.insert(channel)
                } else { moreAvailable.remove(channel) }
            }
            reconcile(channel)
        } catch { if let message = handle(error, generation: id) { errors[channel] = message } }
    }

    func draft(_ channel: String) -> String { local.drafts[channel] ?? "" }

    func setDraft(_ text: String, channel: String) {
        local.drafts[channel] = text
        persist()
    }

    private func persist() {
        if let session { disk.save(local, user: session.name) }
    }

    func submit(_ channel: String) {
        let text = draft(channel)
        guard session != nil, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              !local.outgoing.contains(where: { $0.channel == channel && ($0.status == .sending || ($0.status == .uncertain && $0.text == text)) }) else { return }
        let item = Outgoing(id: UUID(), channel: channel, text: text, status: .sending, knownIDs: (histories[channel] ?? []).map(\.id))
        local.outgoing.append(item)
        persist()
        Task { await transmit(item.id) }
    }

    func retry(_ id: UUID) {
        guard let index = local.outgoing.firstIndex(where: { $0.id == id && $0.status == .uncertain }),
              !local.outgoing.contains(where: { $0.channel == local.outgoing[index].channel && $0.status == .sending }) else { return }
        local.outgoing[index].status = .sending
        persist()
        Task { await transmit(id) }
    }

    func restore(_ id: UUID) {
        guard let item = local.outgoing.first(where: { $0.id == id && $0.status == .uncertain }) else { return }
        let existing = draft(item.channel)
        local.drafts[item.channel] = existing.isEmpty ? item.text : existing + "\n" + item.text
        local.outgoing.removeAll { $0.id == id }
        persist()
    }

    private func transmit(_ itemID: UUID) async {
        guard let session, let item = local.outgoing.first(where: { $0.id == itemID }) else { return }
        let id = generation
        do {
            let serverID = try await service(session).send(text: item.text, channel: item.channel, session: session)
            guard generation == id, let index = local.outgoing.firstIndex(where: { $0.id == itemID }) else { return }
            local.outgoing[index].status = .sent
            local.outgoing[index].serverID = serverID
            if draft(item.channel) == item.text { local.drafts[item.channel] = "" }
            persist()
            // If another load is in progress, its result remains valid. Refresh again once it completes.
            while loading.contains(item.channel) && generation == id {
                try? await Task.sleep(nanoseconds: 100_000_000)
            }
            if generation == id { await load(item.channel) }
        } catch {
            guard generation == id else { return }
            if let message = handle(error, generation: id) {
                if let index = local.outgoing.firstIndex(where: { $0.id == itemID }) {
                    local.outgoing[index].status = .uncertain
                    persist()
                    errors[item.channel] = message
                }
            }
        }
    }

    private func reconcile(_ channel: String) {
        let messages = histories[channel] ?? []
        local.outgoing.removeAll { item in
            guard item.channel == channel, item.status == .sent else { return false }
            if let serverID = item.serverID {
                return messages.contains { $0.id == serverID }
            }
            guard let user = session?.name, let known = item.knownIDs else { return false }
            let candidates = messages.filter {
                !known.contains($0.id) && $0.from == user && $0.data.Text?.text == item.text
            }
            return candidates.count == 1
        }
        persist()
    }

    func outgoing(_ channel: String) -> [Outgoing] { local.outgoing.filter { $0.channel == channel } }

    func imageData(_ link: String, thumbnail: Bool) async throws -> Data {
        guard let session else { throw ChatError.unauthorized }
        let id = generation
        do {
            let data = try await service(session).image(link: link, thumbnail: thumbnail, session: session)
            guard generation == id else { throw ChatError.unauthorized }
            return data
        } catch {
            _ = handle(error, generation: id)
            throw error
        }
    }
}
