import Contacts
import Foundation

struct ContactRecord: Identifiable, Hashable {
    let id: String
    let namePrefix: String
    let givenName: String
    let familyName: String
    let middleName: String
    let nameSuffix: String
    let nickname: String
    let organization: String
    let jobTitle: String
    let department: String
    let phones: [String]
    let emails: [String]
    let addresses: [String]
    let birthday: String?
    let websites: [String]
    let socialProfiles: [String]
    let instantMessages: [String]

    var displayName: String {
        let name = [namePrefix, givenName, middleName, familyName, nameSuffix]
            .filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
            .joined(separator: " ")
        if !name.isEmpty { return name }
        if !nickname.isEmpty { return nickname }
        return organization.isEmpty ? String(localized: "contact.noName") : organization
    }

    var initials: String {
        let letters = displayName.split(whereSeparator: \.isWhitespace).prefix(2).compactMap(\.first)
        return letters.isEmpty ? "?" : String(letters).uppercased()
    }

    var primaryPhone: String? { phones.first }

    init(_ contact: CNContact) {
        id = contact.identifier
        namePrefix = contact.namePrefix
        givenName = contact.givenName
        familyName = contact.familyName
        middleName = contact.middleName
        nameSuffix = contact.nameSuffix
        nickname = contact.nickname
        organization = contact.organizationName
        jobTitle = contact.jobTitle
        department = contact.departmentName
        phones = contact.phoneNumbers.map { $0.value.stringValue }.filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        emails = contact.emailAddresses.map { String($0.value) }.filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        addresses = contact.postalAddresses.map { value in
            let address = value.value
            return [address.street, address.city, address.state, address.postalCode, address.country]
                .filter { !$0.isEmpty }.joined(separator: ", ")
        }
        if let date = contact.birthday {
            var components = DateComponents()
            components.year = date.year
            components.month = date.month
            components.day = date.day
            birthday = Calendar.current.date(from: components).map {
                $0.formatted(date: .long, time: .omitted)
            }
        } else {
            birthday = nil
        }
        websites = contact.urlAddresses.map { String($0.value) }
        socialProfiles = contact.socialProfiles.map { profile in
            let service = profile.value.service.isEmpty ? String(localized: "contact.socialNetwork") : profile.value.service
            let username = profile.value.username
            return username.isEmpty ? service : "\(service): \(username)"
        }
        instantMessages = contact.instantMessageAddresses.map { item in
            let service = item.value.service.isEmpty ? String(localized: "contact.messenger") : item.value.service
            let username = item.value.username
            return username.isEmpty ? service : "\(service): \(username)"
        }
    }
}
