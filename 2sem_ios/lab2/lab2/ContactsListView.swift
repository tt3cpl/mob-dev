import SwiftUI

struct ContactsListView: View {
    @EnvironmentObject private var model: ContactsViewModel
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        NavigationStack {
            Group {
                switch model.state {
                case .permission:
                    messageView(title: "permission.title", detail: "permission.description", icon: "person.crop.circle.badge.questionmark") {
                        Button { Task { await model.requestAccess() } } label: {
                            Label("permission.allow", systemImage: "checkmark.shield")
                        }.buttonStyle(.borderedProminent).disabled(model.isRequestingPermission)
                    }
                case .loading:
                    ProgressView("state.loading").frame(maxWidth: .infinity, maxHeight: .infinity)
                case .loaded:
                    contactsList
                case .empty:
                    messageView(title: "state.emptyTitle", detail: "state.emptyDetail", icon: "person.2") {
                        Button("action.reload") { Task { await model.reloadContacts() } }
                            .buttonStyle(.bordered)
                    }
                case .denied:
                    messageView(title: "permission.deniedTitle", detail: "permission.deniedDetail", icon: "person.crop.circle.badge.xmark") {
                        VStack(spacing: 10) {
                            Button { Task { await model.requestAccess() } } label: {
                                Label("permission.tryAgain", systemImage: "arrow.clockwise")
                            }.buttonStyle(.borderedProminent)
                            Button("permission.openSettings", systemImage: "gear") { model.openSettings() }
                                .buttonStyle(.bordered)
                        }
                    }
                case .restricted:
                    messageView(title: "permission.restrictedTitle", detail: "permission.restrictedDetail", icon: "hand.raised") { EmptyView() }
                case .failed(let reason):
                    ContentUnavailableView {
                        Label("state.errorTitle", systemImage: "exclamationmark.triangle")
                    } description: {
                        Text(reason)
                    } actions: {
                        Button("action.retry") { Task { await model.loadContactsIfNeeded() } }
                            .buttonStyle(.borderedProminent)
                    }
                }
            }
            .navigationTitle("app.title")
            .navigationBarTitleDisplayMode(.large)
            .toolbar {
                if model.state == .loaded {
                    ToolbarItem(placement: .topBarTrailing) {
                        Menu {
                            ForEach(ContactsViewModel.SortOrder.allCases) { order in
                                Button {
                                    model.sortOrder = order
                                } label: {
                                    if model.sortOrder == order {
                                        Label(order.title, systemImage: "checkmark")
                                    } else {
                                        Text(order.title)
                                    }
                                }
                            }
                        } label: {
                            Label("sort.title", systemImage: "arrow.up.arrow.down")
                        }
                        .accessibilityIdentifier("sortMenu")
                    }
                }
            }
            .searchable(text: $model.query, prompt: Text("search.prompt"))
            .onChange(of: scenePhase) { _, phase in
                if phase == .active { Task { await model.refreshAuthorizationAndLoadIfNeeded() } }
                if phase == .background { model.noteBackground() }
            }
        }
    }

    private var contactsList: some View {
        List {
            Section {
                ForEach(model.filteredContacts) { contact in
                    NavigationLink(value: contact) {
                        ContactRow(contact: contact)
                    }
                    .accessibilityIdentifier("contact_\(contact.id)")
                }
            } header: {
                Text("contacts.count \(model.filteredContacts.count)")
                    .textCase(nil)
            }
            if model.filteredContacts.isEmpty {
                ContentUnavailableView.search(text: model.query)
                    .listRowSeparator(.hidden)
            }
        }
        .listStyle(.insetGrouped)
        .navigationDestination(for: ContactRecord.self) { ContactDetailView(contact: $0) }
    }

    private func messageView<Actions: View>(
        title: LocalizedStringKey,
        detail: LocalizedStringKey,
        icon: String,
        @ViewBuilder actions: () -> Actions
    ) -> some View {
        ContentUnavailableView {
            Label(title, systemImage: icon)
        } description: {
            Text(detail)
        } actions: {
            actions()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding()
    }
}

private struct ContactRow: View {
    let contact: ContactRecord

    var body: some View {
        HStack(spacing: 13) {
            Text(contact.initials)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.tint)
                .frame(width: 44, height: 44)
                .background(.tint.opacity(0.12), in: Circle())
            VStack(alignment: .leading, spacing: 4) {
                Text(contact.displayName).font(.body.weight(.medium)).foregroundStyle(.primary)
                if let phone = contact.primaryPhone {
                    Text(phone).font(.subheadline).foregroundStyle(.secondary)
                } else {
                    Text("contact.noPhone").font(.subheadline).foregroundStyle(.tertiary)
                }
            }
            Spacer(minLength: 4)
            if !contact.emails.isEmpty {
                Image(systemName: "envelope.fill")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .accessibilityLabel("contact.hasEmail")
            }
        }
        .padding(.vertical, 4)
    }
}
