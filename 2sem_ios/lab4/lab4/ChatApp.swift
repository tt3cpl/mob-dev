import SwiftUI

@main
struct ChatApp: App {
    @StateObject private var state = ChatState()
    @UIApplicationDelegateAdaptor(NotificationRouter.self) private var router
    @Environment(\.scenePhase) private var phase
    var body: some Scene {
        WindowGroup {
            ChatRoot()
                .environmentObject(state)
                .onChange(of: phase, initial: true) { _, value in state.setPhase(value) }
                .onChange(of: router.route, initial: true) { _, route in
                    if let route, state.follow(route) { router.route = nil }
                }
                .onChange(of: state.session) { _, _ in
                    if let route = router.route, state.follow(route) { router.route = nil }
                }
        }
    }
}

struct ChatRoot: View {
    @EnvironmentObject private var state: ChatState
    var body: some View {
        GeometryReader { geometry in
            if state.session == nil {
                LoginView()
            } else if geometry.size.width > geometry.size.height || geometry.size.width >= 700 {
                HStack(spacing: 0) {
                    NavigationStack { ChannelsView() }
                        .frame(width: min(320, geometry.size.width * 0.38))
                    Divider()
                    if let channel = state.selected {
                        NavigationStack { MessagesView(channel: channel) }
                            .id(channel)
                    } else {
                        ContentUnavailableView("Выберите чат", systemImage: "bubble.left.and.bubble.right")
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                }
            } else {
                NavigationStack(path: Binding(
                    get: { state.selected.map { [$0] } ?? [] },
                    set: { path in
                        if let channel = path.last { state.open(channel) }
                        else { state.closeChat() }
                    })) {
                    ChannelsView()
                        .navigationDestination(for: String.self) { channel in
                            MessagesView(channel: channel)
                        }
                }
            }
        }
        .fullScreenCover(isPresented: Binding(
            get: { state.imageLink != nil },
            set: { if !$0 { state.imageLink = nil } })) {
                if let link = state.imageLink { FullImageView(link: link) }
            }
    }
}

struct LoginView: View {
    @EnvironmentObject private var state: ChatState
    @State private var name = ""
    @State private var password = ""
    @State private var demo = false
    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 18) {
                    Image(systemName: "bubble.left.and.bubble.right.fill")
                        .font(.system(size: 48)).foregroundStyle(.tint)
                        .accessibilityHidden(true)
                    TextField("Логин", text: $name)
                        .textContentType(.username).textInputAutocapitalization(.never)
                        .autocorrectionDisabled().textFieldStyle(.roundedBorder)
                    SecureField("Пароль", text: $password)
                        .textContentType(.password).textFieldStyle(.roundedBorder)
                    Toggle("Демонстрационный режим", isOn: $demo)
                    if demo { Text("Для входа введите пароль demo.").font(.footnote).foregroundStyle(.secondary) }
                    Button {
                        Task { await state.login(name: name.trimmingCharacters(in: .whitespacesAndNewlines),
                                                 password: password, useDemo: demo) }
                    } label: {
                        HStack {
                            if state.loginLoading { ProgressView() }
                            Text("Войти")
                        }.frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(state.loginLoading || name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || password.isEmpty)
                    if let error = state.loginError {
                        Text(error).foregroundStyle(.red).accessibilityAddTraits(.updatesFrequently)
                    }
                }
                .padding(24).frame(maxWidth: 420)
                .frame(maxWidth: .infinity)
            }
            .navigationTitle("Вход")
        }
    }
}

struct ChannelsView: View {
    @EnvironmentObject private var state: ChatState
    var body: some View {
        List {
            if state.channelLoading && state.channels.isEmpty {
                ProgressView("Загрузка каналов")
            }
            if let error = state.channelError {
                Section {
                    Text(error).foregroundStyle(.red)
                    Button("Повторить") { Task { await state.refreshChannels() } }
                }
            }
            if state.channels.isEmpty && !state.channelLoading && state.channelError == nil {
                Text("Каналов пока нет").foregroundStyle(.secondary)
            }
            ForEach(state.channels, id: \.self) { channel in
                Button {
                    state.open(channel)
                } label: {
                    HStack {
                        Image(systemName: "number").foregroundStyle(.secondary)
                        Text(channel).foregroundStyle(.primary)
                        Spacer()
                        if state.unread(channel) > 0 {
                            Text(String(state.unread(channel))).font(.caption.bold())
                                .padding(6).background(.tint, in: Capsule()).foregroundStyle(.white)
                        }
                        if state.selected == channel {
                            Image(systemName: "checkmark").foregroundStyle(.tint)
                        }
                    }
                    .contentShape(Rectangle())
                }
                .listRowBackground(state.selected == channel ? Color.accentColor.opacity(0.13) : Color.clear)
                .contextMenu {
                    Button(state.muted(channel) ? "Включить уведомления" : "Отключить уведомления") {
                        state.toggleMute(channel)
                    }
                }
            }
        }
        .safeAreaInset(edge: .bottom) {
            Toggle("Уведомления", isOn: Binding(get: { state.notificationsEnabled },
                set: { value in Task { await state.setNotifications(value) } }))
                .padding().background(.bar)
        }
        .refreshable { await state.refreshChannels() }
        .navigationTitle("Каналы")
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button("Выйти") { state.logout() }
            }
        }
    }
}

struct MessagesView: View {
    @EnvironmentObject private var state: ChatState
    let channel: String
    @State private var retryID: UUID?
    @State private var editingID: UUID?
    @State private var editText = ""
    @State private var atBottom = false
    private var draft: Binding<String> {
        Binding(get: { state.draft(channel) }, set: { state.setDraft($0, channel: channel) })
    }

    var body: some View {
        VStack(spacing: 0) {
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 12) {
                        if state.cached.contains(channel) || !state.online {
                            Text("Показаны сохранённые данные").font(.caption).foregroundStyle(.secondary)
                        }
                        if state.histories[channel] == nil && !state.online {
                            Text("Этот чат ещё не загружен")
                        }
                        if state.moreAvailable.contains(channel) {
                            Button("Загрузить предыдущие") {
                                let anchor = state.histories[channel]?.first?.id
                                Task {
                                    await state.load(channel, older: true)
                                    if let anchor { proxy.scrollTo(anchor, anchor: .top) }
                                }
                            }.disabled(state.loading.contains(channel))
                        }
                        if state.loading.contains(channel) { ProgressView().frame(maxWidth: .infinity) }
                        if let error = state.errors[channel] {
                            Text(error).foregroundStyle(.red)
                            Button("Повторить") { Task { await state.load(channel) } }
                        }
                        if let messages = state.histories[channel], messages.isEmpty && !state.loading.contains(channel) {
                            Text("Сообщений пока нет").foregroundStyle(.secondary)
                        }
                        ForEach(state.histories[channel] ?? []) { message in
                            MessageRow(message: message).id(message.id)
                        }
                        ForEach(state.outgoing(channel)) { item in
                            VStack(alignment: .leading, spacing: 6) {
                                Text(item.text).textSelection(.enabled)
                                Text(statusTitle(item.status)).font(.caption).foregroundStyle(.secondary)
                                if item.status == .queued {
                                    HStack {
                                        Button("Изменить") { editText = item.text; editingID = item.id }
                                        Button("Отменить") { state.remove(item.id) }
                                    }.font(.footnote)
                                }
                                if item.status == .uncertain {
                                    HStack {
                                        Button("Повторить") { retryID = item.id }
                                        Button("Убрать из очереди") { state.remove(item.id) }
                                    }.font(.footnote)
                                }
                            }
                            .padding(12)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(.quaternary, in: RoundedRectangle(cornerRadius: 12))
                        }
                        Color.clear.frame(height: 2).id("bottom")
                            .onAppear { atBottom = true; state.endVisible(channel, true) }
                            .onDisappear { atBottom = false; state.endVisible(channel, false) }
                    }
                    .padding()
                    .scrollTargetLayout()
                }
                .defaultScrollAnchor(.bottom)
                .scrollPosition(id: Binding<String?>(
                    get: { state.scrollPositions[channel] },
                    set: { state.scrollPositions[channel] = $0 }
                ), anchor: .top)
                .refreshable { await state.load(channel) }
                .overlay(alignment: .bottomTrailing) {
                    if !atBottom && state.unread(channel) > 0 {
                        Button("Новые сообщения") { proxy.scrollTo("bottom", anchor: .bottom) }
                            .buttonStyle(.borderedProminent).padding()
                    }
                }
                .onChange(of: state.outgoing(channel).count) { _, _ in
                    withAnimation { proxy.scrollTo("bottom", anchor: .bottom) }
                }
            }
            Divider()
            HStack(alignment: .bottom) {
                TextField("Сообщение", text: draft, axis: .vertical)
                    .lineLimit(1...5).textFieldStyle(.roundedBorder)
                Button {
                    state.submit(channel)
                } label: {
                    Image(systemName: "arrow.up.circle.fill").font(.title)
                }
                .accessibilityLabel("Отправить")
                .disabled(state.draft(channel).trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ||
                          state.outgoing(channel).contains { $0.status == .sending })
            }.padding()
        }
        .navigationTitle(channel)
        .navigationBarTitleDisplayMode(.inline)
        .alert("Изменить сообщение", isPresented: Binding(
            get: { editingID != nil }, set: { if !$0 { editingID = nil } })) {
                TextField("Сообщение", text: $editText)
                Button("Сохранить") { if let editingID { state.edit(editingID, text: editText) }; editingID = nil }
                Button("Отмена", role: .cancel) { editingID = nil }
            }
        .alert("Повторить отправку?", isPresented: Binding(
            get: { retryID != nil }, set: { if !$0 { retryID = nil } })) {
                Button("Повторить") { if let retryID { state.retry(retryID) }; retryID = nil }
                Button("Отмена", role: .cancel) { retryID = nil }
            } message: {
                Text("Сообщение могло быть доставлено. Повтор может создать дубликат.")
            }
    }

    private func statusTitle(_ status: SendStatus) -> LocalizedStringKey {
        switch status {
        case .queued: return "В очереди"
        case .sending: return "Отправляется"
        case .sent: return "Отправлено"
        case .uncertain: return "Не удалось подтвердить отправку"
        }
    }
}

struct MessageRow: View {
    @EnvironmentObject private var state: ChatState
    let message: Message
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(message.from).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
            if let text = message.data.Text?.text { Text(text).textSelection(.enabled) }
            if let link = message.data.Image?.link {
                Button { state.imageLink = link } label: {
                    RemoteImage(link: link, thumbnail: true)
                        .frame(maxWidth: 220, maxHeight: 160)
                }.accessibilityLabel("Открыть изображение")
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.quaternary, in: RoundedRectangle(cornerRadius: 12))
    }
}

struct RemoteImage: View {
    @EnvironmentObject private var state: ChatState
    let link: String
    let thumbnail: Bool
    @State private var image: UIImage?
    @State private var failed = false
    @State private var attempt = 0
    var body: some View {
        Group {
            if let image {
                Image(uiImage: image).resizable().scaledToFit()
            } else if failed {
                VStack {
                    if !thumbnail && !state.online { Text("Для загрузки изображения нужен интернет") }
                    Button("Повторить") { attempt += 1 }
                }
            } else { ProgressView("Загрузка изображения") }
        }
        .task(id: attempt) {
            failed = false
            do {
                let data = try await state.imageData(link, thumbnail: thumbnail)
                guard let decoded = UIImage(data: data) else { failed = true; return }
                image = decoded
            } catch { if !Task.isCancelled { failed = true } }
        }
    }
}

struct FullImageView: View {
    @EnvironmentObject private var state: ChatState
    let link: String
    @State private var scale: CGFloat = 1
    @GestureState private var magnification: CGFloat = 1
    var body: some View {
        NavigationStack {
            GeometryReader { geometry in
                ScrollView([.horizontal, .vertical]) {
                    RemoteImage(link: link, thumbnail: false)
                        .frame(width: geometry.size.width * scale, height: geometry.size.height * scale)
                        .scaleEffect(magnification)
                        .gesture(MagnifyGesture()
                            .updating($magnification) { value, state, _ in state = value.magnification }
                            .onEnded { value in scale = min(5, max(1, scale * value.magnification)) })
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .navigationTitle("Изображение")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .topBarLeading) {
                Button("Закрыть") { state.imageLink = nil }
            } }
        }
    }
}
