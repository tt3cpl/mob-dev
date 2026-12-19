import SwiftUI
import UIKit

@MainActor
final class ChatState: ObservableObject {
    @Published private(set) var session: Session?
    @Published private(set) var snapshot = OfflineSnapshot()
    @Published private(set) var local = LocalStore.Contents()
    @Published private(set) var channelLoading = false
    @Published private(set) var loginLoading = false
    @Published private(set) var loginError: String?
    @Published private(set) var channelError: String?
    @Published private(set) var errors: [String: String] = [:]
    @Published private(set) var loading: Set<String> = []
    @Published private(set) var moreAvailable: Set<String> = []
    @Published private(set) var cached: Set<String> = []
    @Published var selected: String?
    @Published var imageLink: String?
    @Published var scrollPositions: [String: String] = [:]
    @Published private(set) var notificationsEnabled = false
    @Published private(set) var online = true
    private var atEnd = false
    private var generation = UUID()
    private var pendingRoute: (String, String)?
    private var sending: Set<String> = []
    private var nextAttempt: [String: Date] = [:]
    private var retryDelay: [String: Double] = [:]
    private let secure = SecureSessionStore()
    private let disk = LocalStore()
    private let offline = OfflineStore()
    private let notifications = NotificationBridge()
    private let network = Connectivity()
    private let http: any ChatService = HTTPChatService()
    private let demo: any ChatService = DemoChatService()
    private var refreshing = false
    private let socket = ChatSocket()
    private var connected = false
    private var active = false
    private var worker: Task<Void, Never>?
    private var ticks = 0
    var channels: [String] { snapshot.channels }
    var histories: [String: [Message]] { snapshot.histories }

    init() {
        session = secure.read()
        if let session { restoreAccount(session) }
        notifications.onOpen = { [weak self] user, channel in
            guard let self else { return }
            if self.session?.name == user { self.open(channel) }
            else { self.pendingRoute = (user, channel) }
        }
        online = network.online
        socket.onConnected = { [weak self] value in self?.connected = value }
        socket.onMessage = { [weak self] message in
            guard let self, self.active, let channel = message.to, self.channels.contains(channel) || channel.hasSuffix("@channel") else { return }
            let id = self.generation
            Task {
                guard self.generation == id else { return }
                await self.apply([message], channel: channel, older: false, cursor: 0)
            }
        }
        network.onChange = { [weak self] online in
            guard let self else { return }
            self.online = online
            if online && self.active {
                self.reconnect()
                self.nextAttempt = [:]
                self.retryDelay = [:]
                Task { await self.drainAll() }
                self.requestPoll()
            } else {
                self.socket.disconnect()
            }
        }
    }

    private func restoreAccount(_ account: Session) {
        snapshot = offline.read(account.name)
        local = disk.read(account.name)
        cached = Set(snapshot.histories.keys)
        notificationsEnabled = UserDefaults.standard.bool(forKey: "chat.notify." + account.name)
        moreAvailable = Set(snapshot.histories.filter { !$0.value.isEmpty }.keys)
    }
    private func service(_ account: Session) -> any ChatService {
        account.token == "local-demo" ? demo : http
    }
    private func save() {
        guard let session else { return }
        offline.save(snapshot, user: session.name)
        disk.save(local, user: session.name)
    }
    func setPhase(_ phase: ScenePhase) {
        if phase == .active {
            active = true
            reconnect()
            startWorker()
            Task { await drainAll() }
            requestPoll()
        } else {
            active = false
            stopWorker()
        }
    }

    private func stopWorker() {
        worker?.cancel()
        worker = nil
        socket.disconnect()
    }
    private func reconnect() {
        guard let session, network.online, active else { return }
        socket.connect(session)
    }
    private func startWorker() {
        guard worker == nil else { return }
        worker = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                if self.session != nil {
                    await self.drainAll()
                    if self.network.online || self.session?.token == "local-demo" {
                        self.ticks += 1
                        if self.ticks >= (self.connected ? 10 : 1) {
                            self.ticks = 0
                            self.requestPoll()
                        }
                    }
                }
                do { try await Task.sleep(nanoseconds: 3_000_000_000) } catch { return }
            }
        }
    }
    private func requestPoll() {
        guard active else { return }
        Task { await poll() }
    }
    func login(name: String, password: String, useDemo: Bool) async {
        guard !loginLoading else { return }
        loginLoading = true
        loginError = nil
        defer { loginLoading = false }
        do {
            let account = try await (useDemo ? demo : http).login(name: name, password: password)
            try secure.save(account)
            generation = UUID()
            session = account
            restoreAccount(account)
            reconnect()
            if let route = pendingRoute, route.0 == account.name {
                pendingRoute = nil
                open(route.1)
            }
            await poll()
            await drainAll()
        } catch { loginError = describe(error) }
    }
    func follow(_ route: NotificationRoute) -> Bool {
        if session?.name == route.account { open(route.channel); return true }
        pendingRoute = (route.account, route.channel)
        return false
    }
    func logout() { endSession(explicit: true) }
    private func endSession(explicit: Bool) {
        guard let old = session else { return }
        generation = UUID()
        socket.disconnect()
        secure.clear()
        if explicit {
            disk.clear(old.name)
            offline.clear(old.name)
            UserDefaults.standard.removeObject(forKey: "chat.notify." + old.name)
            Task { await notifications.clear(user: old.name) }
            pendingRoute = nil
            Task { await service(old).logout(session: old) }
        } else {
            for i in local.outgoing.indices where local.outgoing[i].status == .sending {
                local.outgoing[i].status = .uncertain
            }
            disk.save(local, user: old.name)
        }
        session = nil
        selected = nil
        imageLink = nil
        snapshot = .init()
        local = .init()
        cached = []
        loading = []
        moreAvailable = []
        errors = [:]
        scrollPositions = [:]
        sending = []
        nextAttempt = [:]
        retryDelay = [:]
        channelLoading = false
        channelError = nil
        notificationsEnabled = false
        refreshing = false
        atEnd = false
        loginError = explicit ? nil : String(localized: "Сессия завершена. Войдите снова.")
    }
    private func handle(_ error: Error, _ id: UUID) -> String? {
        guard id == generation else { return nil }
        if case ChatError.unauthorized = error { endSession(explicit: false); return nil }
        return describe(error)
    }
    private func describe(_ error: Error) -> String {
        switch error {
        case ChatError.credentials: return String(localized: "Неверный логин или пароль")
        case ChatError.connection, ChatError.notConnected: return String(localized: "Не удалось связаться с сервером")
        case ChatError.decoding: return String(localized: "Не удалось прочитать ответ сервера")
        case ChatError.http(let code): return String(format: String(localized: "Ошибка сервера (HTTP %d)"), code)
        default: return String(localized: "Сервис временно недоступен")
        }
    }
    func setNotifications(_ enabled: Bool) async {
        guard let account = session else { return }
        let id = generation
        let allowed = enabled ? await notifications.permission() : false
        guard id == generation else { return }
        notificationsEnabled = allowed
        UserDefaults.standard.set(allowed, forKey: "chat.notify." + account.name)
    }
    func muted(_ channel: String) -> Bool { snapshot.muted.contains(channel) }
    func toggleMute(_ channel: String) {
        if muted(channel) { snapshot.muted.remove(channel) } else { snapshot.muted.insert(channel) }
        save()
    }
    func unread(_ channel: String) -> Int { snapshot.unread[channel]?.count ?? 0 }
    func endVisible(_ channel: String, _ visible: Bool) {
        guard selected == channel else { return }
        atEnd = visible
        if visible { markRead(channel) }
    }
    private func markRead(_ channel: String) {
        if snapshot.unread[channel]?.isEmpty == false {
            snapshot.unread[channel] = []
            snapshot.read[channel] = snapshot.newest[channel]
            save()
        }
    }
    func open(_ channel: String) {
        if selected != channel { atEnd = false }
        selected = channel
        if network.online || session?.token == "local-demo" { Task { await load(channel) } }
        else if histories[channel] == nil { errors[channel] = String(localized: "Этот чат ещё не загружен") }
        else { cached.insert(channel) }
    }
    func closeChat() { selected = nil; atEnd = false }
    func poll() async {
        guard let session, !refreshing else { return }
        let id = generation
        refreshing = true
        defer { if generation == id { refreshing = false } }
        await refreshChannels()
        guard generation == id else { return }
        let names = channels
        // Bound concurrency so one slow channel cannot delay every other counter.
        for start in stride(from: 0, to: names.count, by: 6) {
            guard generation == id else { return }
            let batch = Array(names[start..<min(start + 6, names.count)])
            await withTaskGroup(of: Void.self) { group in
                for channel in batch {
                    group.addTask { await self.load(channel) }
                }
            }
        }
        if generation == id, let selected, !channels.contains(selected), session.name == self.session?.name {
            await load(selected)
        }
    }

    func refreshChannels() async {
        guard let session, !channelLoading else { return }
        let id = generation
        channelLoading = true
        defer { if generation == id { channelLoading = false } }
        do {
            let result = try await service(session).channels(session: session)
            guard id == generation else { return }
            snapshot.channels = Array(Set(result)).sorted()
            channelError = nil
            save()
        } catch { if let message = handle(error, id) { channelError = message } }
    }
    func load(_ channel: String, older: Bool = false) async {
        guard let session, !loading.contains(channel) else { return }
        let id = generation
        let cursor = older ? (histories[channel] ?? []).compactMap { Int64($0.id) }.min() ?? 0 : 0
        guard !older || cursor > 0 else { return }
        loading.insert(channel)
        defer { if generation == id { loading.remove(channel) } }
        do {
            let page = try await service(session).messages(channel: channel, before: cursor, session: session)
            guard id == generation else { return }
            await apply(page, channel: channel, older: older, cursor: cursor)
        } catch {
            if let message = handle(error, id) {
                errors[channel] = histories[channel] == nil ? message : String(localized: "Показаны сохранённые данные")
                if histories[channel] != nil { cached.insert(channel) }
            }
        }
    }
    private func apply(_ page: [Message], channel: String, older: Bool, cursor: Int64) async {
        guard let session else { return }
        let id = generation
        let valid = page.filter { $0.to == nil || $0.to == channel }
        var notifyCount = 0
        if !older, let previous = snapshot.newest[channel] {
            let fresh = valid.filter { (Int64($0.id) ?? 0) > previous && $0.from != session.name }
            let ids = Set(fresh.compactMap { Int64($0.id) })
            if active && selected == channel && atEnd {
                snapshot.unread[channel] = []
            } else {
                snapshot.unread[channel, default: []].formUnion(ids)
            }
            if (!active || selected != channel) && notificationsEnabled && !muted(channel) {
                notifyCount = ids.count
            }
        }
        if !older {
            let newest = valid.compactMap { Int64($0.id) }.max() ?? 0
            snapshot.newest[channel] = max(snapshot.newest[channel] ?? 0, newest)
        }
        snapshot.histories[channel] = MessagePage.merge(histories[channel] ?? [], with: valid,
                                                         channel: channel, before: cursor)
        if page.count == MessagePage.limit || older {
            if page.count == MessagePage.limit && (!older || valid.contains(where: { (Int64($0.id) ?? Int64.max) < cursor })) {
                moreAvailable.insert(channel)
            } else if older { moreAvailable.remove(channel) }
        }
        errors[channel] = nil
        cached.remove(channel)
        reconcile(channel)
        save()
        if notifyCount > 0 && generation == id {
            await notifications.notify(user: session.name, channel: channel, count: notifyCount)
        }
    }
    func draft(_ channel: String) -> String { local.drafts[channel] ?? "" }
    func setDraft(_ text: String, channel: String) { local.drafts[channel] = text; save() }
    func outgoing(_ channel: String) -> [Outgoing] { local.outgoing.filter { $0.channel == channel } }
    func submit(_ channel: String) {
        let text = draft(channel)
        guard session != nil, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              !outgoing(channel).contains(where: { $0.status == .uncertain && $0.text == text }) else { return }
        local.outgoing.append(Outgoing(id: UUID(), channel: channel, text: text, status: .queued,
                                       knownIDs: (histories[channel] ?? []).map(\.id)))
        if draft(channel) == text { local.drafts[channel] = "" }
        save()
        Task { await drain(channel) }
    }
    func retry(_ id: UUID) {
        guard let i = local.outgoing.firstIndex(where: { $0.id == id && $0.status == .uncertain }) else { return }
        let channel = local.outgoing[i].channel
        local.outgoing[i].status = .queued
        save()
        Task { await drain(channel) }
    }
    func remove(_ id: UUID) {
        local.outgoing.removeAll { $0.id == id && ($0.status == .queued || $0.status == .uncertain) }
        save()
        Task { await drainAll() }
    }
    func edit(_ id: UUID, text: String) {
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              let i = local.outgoing.firstIndex(where: { $0.id == id && $0.status == .queued }) else { return }
        local.outgoing[i].text = text
        save()
    }
    func drainAll() async {
        for channel in Set(local.outgoing.filter { $0.status == .queued }.map(\.channel)) {
            Task { await drain(channel) }
        }
    }
    private func drain(_ channel: String) async {
        guard active, let session, !sending.contains(channel),
              (nextAttempt[channel] ?? .distantPast) <= Date() else { return }
        let id = generation
        sending.insert(channel)
        defer { if generation == id { sending.remove(channel) } }
        while generation == id && active {
            guard let i = local.outgoing.firstIndex(where: { $0.channel == channel && $0.status != .sent }) else { return }
            // An uncertain earlier send must be resolved by the user first.
            guard local.outgoing[i].status == .queued else { return }
            let item = local.outgoing[i]
            local.outgoing[i].status = .sending
            save()
            do {
                let serverID = try await service(session).send(text: item.text, channel: channel, session: session)
                guard generation == id, let index = local.outgoing.firstIndex(where: { $0.id == item.id }) else { return }
                local.outgoing[index].status = .sent
                local.outgoing[index].serverID = serverID
                nextAttempt[channel] = nil
                retryDelay[channel] = nil
                save()
                // History refresh must never hold up the next queued message.
                Task { await self.load(channel) }
            } catch {
                guard generation == id else { return }
                if case ChatError.unauthorized = error {
                    if let index = local.outgoing.firstIndex(where: { $0.id == item.id }) {
                        local.outgoing[index].status = .queued
                        save()
                    }
                    endSession(explicit: false)
                    return
                }
                if let index = local.outgoing.firstIndex(where: { $0.id == item.id }) {
                    if case ChatError.notConnected = error {
                        local.outgoing[index].status = .queued
                        let delay = min(retryDelay[channel] ?? 3, 30)
                        nextAttempt[channel] = Date().addingTimeInterval(delay)
                        retryDelay[channel] = min(delay * 2, 30)
                    } else {
                        local.outgoing[index].status = .uncertain
                    }
                    save()
                }
                return
            }
        }
    }
    private func reconcile(_ channel: String) {
        let messages = histories[channel] ?? []
        local.outgoing.removeAll { item in
            guard item.channel == channel, item.status == .sent else { return false }
            if let serverID = item.serverID { return messages.contains { $0.id == serverID } }
            guard let user = session?.name, let known = item.knownIDs else { return false }
            return messages.filter { !known.contains($0.id) && $0.from == user && $0.data.Text?.text == item.text }.count == 1
        }
    }
    func imageData(_ link: String, thumbnail: Bool) async throws -> Data {
        guard let session else { throw ChatError.unauthorized }
        let id = generation
        if let data = offline.image(link, thumbnail: thumbnail, user: session.name) { return data }
        guard network.online else { throw ChatError.connection }
        do {
            let data = try await service(session).image(link: link, thumbnail: thumbnail, session: session)
            guard generation == id else { throw ChatError.unauthorized }
            offline.saveImage(data, link: link, thumbnail: thumbnail, user: session.name)
            return data
        } catch { _ = handle(error, id); throw error }
    }
}
