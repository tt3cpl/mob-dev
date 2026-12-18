import Contacts
import Foundation
import SwiftUI
import UIKit

@MainActor
final class ContactsViewModel: ObservableObject {
    enum ScreenState: Equatable {
        case permission
        case loading
        case loaded
        case empty
        case denied
        case restricted
        case failed(String)
    }

    @Published private(set) var contacts: [ContactRecord] = []
    @Published private(set) var state: ScreenState = .permission
    @Published var query = ""
    @Published var sortOrder: SortOrder = .ascending
    @Published var isRequestingPermission = false

    private let store = CNContactStore()
    private var hasLoadedContacts = false
    private var isLoading = false
    private var loadGeneration = 0
    private var returnedFromSettings = false
    private var enteredBackground = false

    enum SortOrder: String, CaseIterable, Identifiable {
        case ascending
        case descending
        var id: String { rawValue }
        var title: String { String(localized: self == .ascending ? "sort.ascending" : "sort.descending") }
    }

    var filteredContacts: [ContactRecord] {
        let search = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let matching = search.isEmpty
            ? contacts
            : contacts.filter { $0.displayName.localizedCaseInsensitiveContains(search) }
        return matching.sorted {
            let result = $0.displayName.localizedStandardCompare($1.displayName)
            return sortOrder == .ascending ? result == .orderedAscending : result == .orderedDescending
        }
    }

    func refreshAuthorizationAndLoadIfNeeded() async {
        let authorization = CNContactStore.authorizationStatus(for: .contacts)
        if returnedFromSettings || (enteredBackground && isLimited(authorization)) {
            invalidateContacts()
        }
        returnedFromSettings = false
        enteredBackground = false
        if #available(iOS 18.0, *), authorization == .limited {
            await loadContactsIfNeeded()
            return
        }
        switch authorization {
        case .authorized:
            await loadContactsIfNeeded()
        case .notDetermined:
            invalidateContacts()
            state = .permission
        case .denied:
            invalidateContacts()
            state = .denied
        case .restricted:
            invalidateContacts()
            state = .restricted
        case .limited:
            if #available(iOS 18.0, *) {
                await loadContactsIfNeeded()
            } else {
                state = .denied
            }
        @unknown default:
            invalidateContacts()
            state = .denied
        }
    }

    private func isLimited(_ status: CNAuthorizationStatus) -> Bool {
        if #available(iOS 18.0, *) { return status == .limited }
        return false
    }

    private func canReadContacts() -> Bool {
        let status = CNContactStore.authorizationStatus(for: .contacts)
        return status == .authorized || isLimited(status)
    }

    private func invalidateContacts() {
        loadGeneration += 1
        isLoading = false
        hasLoadedContacts = false
        contacts = []
    }

    func noteBackground() {
        enteredBackground = true
    }

    func reloadContacts() async {
        invalidateContacts()
        await loadContactsIfNeeded()
    }

    func requestAccess() async {
        guard !isRequestingPermission else { return }
        isRequestingPermission = true
        defer { isRequestingPermission = false }
        do {
            let granted = try await store.requestAccess(for: .contacts)
            if granted {
                hasLoadedContacts = false
                await loadContactsIfNeeded()
            } else {
                await refreshAuthorizationAndLoadIfNeeded()
            }
        } catch {
            state = .failed(error.localizedDescription)
        }
    }

    func loadContactsIfNeeded() async {
        guard !hasLoadedContacts, !isLoading else { return }
        guard canReadContacts() else {
            await refreshAuthorizationAndLoadIfNeeded()
            return
        }
        isLoading = true
        loadGeneration += 1
        let generation = loadGeneration
        defer { if generation == loadGeneration { isLoading = false } }
        state = .loading
        do {
            let fetched = try await Task.detached(priority: .userInitiated) { [store] in
                let keys: [CNKeyDescriptor] = [
                    CNContactIdentifierKey as CNKeyDescriptor,
                    CNContactNamePrefixKey as CNKeyDescriptor,
                    CNContactGivenNameKey as CNKeyDescriptor,
                    CNContactFamilyNameKey as CNKeyDescriptor,
                    CNContactMiddleNameKey as CNKeyDescriptor,
                    CNContactNameSuffixKey as CNKeyDescriptor,
                    CNContactNicknameKey as CNKeyDescriptor,
                    CNContactOrganizationNameKey as CNKeyDescriptor,
                    CNContactJobTitleKey as CNKeyDescriptor,
                    CNContactDepartmentNameKey as CNKeyDescriptor,
                    CNContactPhoneNumbersKey as CNKeyDescriptor,
                    CNContactEmailAddressesKey as CNKeyDescriptor,
                    CNContactPostalAddressesKey as CNKeyDescriptor,
                    CNContactBirthdayKey as CNKeyDescriptor,
                    CNContactUrlAddressesKey as CNKeyDescriptor,
                    CNContactSocialProfilesKey as CNKeyDescriptor,
                    CNContactInstantMessageAddressesKey as CNKeyDescriptor
                ]
                let request = CNContactFetchRequest(keysToFetch: keys)
                request.sortOrder = .userDefault
                var records: [ContactRecord] = []
                try store.enumerateContacts(with: request) { contact, _ in
                    records.append(ContactRecord(contact))
                }
                return records
            }.value
            guard generation == loadGeneration else { return }
            guard canReadContacts() else {
                await refreshAuthorizationAndLoadIfNeeded()
                return
            }
            contacts = fetched
            hasLoadedContacts = true
            state = fetched.isEmpty ? .empty : .loaded
        } catch {
            guard generation == loadGeneration else { return }
            guard canReadContacts() else {
                await refreshAuthorizationAndLoadIfNeeded()
                return
            }
            hasLoadedContacts = false
            state = .failed(error.localizedDescription)
        }
    }

    func openSettings() {
        guard let url = URL(string: UIApplication.openSettingsURLString) else { return }
        returnedFromSettings = true
        UIApplication.shared.open(url)
    }
}
