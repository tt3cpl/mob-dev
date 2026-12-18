import SwiftUI

struct ContactDetailView: View {
    let contact: ContactRecord

    var body: some View {
        List {
            Section {
                VStack(spacing: 12) {
                    Text(contact.initials)
                        .font(.largeTitle.weight(.semibold))
                        .foregroundStyle(.tint)
                        .frame(width: 88, height: 88)
                        .background(.tint.opacity(0.12), in: Circle())
                    Text(contact.displayName).font(.title2.weight(.semibold)).multilineTextAlignment(.center)
                    if !contact.organization.isEmpty { Text(contact.organization).foregroundStyle(.secondary) }
                }
                .frame(maxWidth: .infinity).padding(.vertical, 16)
                .listRowBackground(Color.clear)
            }
            if !contact.phones.isEmpty {
                Section("detail.phones") {
                    ForEach(Array(contact.phones.enumerated()), id: \.offset) { _, phone in
                        detailRow("phone", value: phone)
                    }
                }
            }
            if !contact.emails.isEmpty {
                Section("detail.emails") {
                    ForEach(Array(contact.emails.enumerated()), id: \.offset) { _, email in
                        detailRow("envelope", value: email)
                    }
                }
            }
            if !contact.jobTitle.isEmpty || !contact.department.isEmpty {
                Section("detail.work") {
                    if !contact.jobTitle.isEmpty { detailRow("briefcase", value: contact.jobTitle) }
                    if !contact.department.isEmpty { detailRow("building.2", value: contact.department) }
                }
            }
            if contact.birthday != nil || !contact.nickname.isEmpty {
                Section("detail.other") {
                    if let birthday = contact.birthday { detailRow("birthday", value: birthday) }
                    if !contact.nickname.isEmpty { detailRow("person.text.rectangle", value: contact.nickname) }
                }
            }
            if !contact.addresses.isEmpty {
                Section("detail.addresses") {
                    ForEach(Array(contact.addresses.enumerated()), id: \.offset) { _, address in
                        detailRow("mappin.and.ellipse", value: address)
                    }
                }
            }
            if !contact.websites.isEmpty {
                Section("detail.websites") {
                    ForEach(Array(contact.websites.enumerated()), id: \.offset) { _, website in
                        detailRow("link", value: website)
                    }
                }
            }
            if !contact.socialProfiles.isEmpty || !contact.instantMessages.isEmpty {
                Section("detail.social") {
                    ForEach(Array((contact.socialProfiles + contact.instantMessages).enumerated()), id: \.offset) { _, value in
                        detailRow("person.2", value: value)
                    }
                }
            }
            if contact.phones.isEmpty && contact.emails.isEmpty && contact.jobTitle.isEmpty && contact.department.isEmpty && contact.addresses.isEmpty && contact.birthday == nil && contact.nickname.isEmpty && contact.websites.isEmpty && contact.socialProfiles.isEmpty && contact.instantMessages.isEmpty {
                Section { Text("detail.noAdditionalInfo").foregroundStyle(.secondary) }
            }
        }
        .listStyle(.insetGrouped)
        .navigationTitle("detail.title")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func detailRow(_ symbol: String, value: String) -> some View {
        Label(value, systemImage: symbol).textSelection(.enabled)
    }
}
