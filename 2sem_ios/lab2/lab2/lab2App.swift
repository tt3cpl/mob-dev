import SwiftUI

@main
struct ContactsLabApp: App {
    @StateObject private var contacts = ContactsViewModel()

    var body: some Scene {
        WindowGroup {
            ContactsListView()
                .environmentObject(contacts)
                .task { await contacts.refreshAuthorizationAndLoadIfNeeded() }
        }
    }
}
