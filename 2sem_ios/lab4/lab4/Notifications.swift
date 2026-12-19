import Foundation
import Combine
import UIKit
import UserNotifications
import Network

@MainActor
final class NotificationBridge: NSObject, UNUserNotificationCenterDelegate {
    var onOpen: ((String, String) -> Void)?
    override init() {
        super.init()

    }
    func permission() async -> Bool {
        (try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge])) ?? false
    }
    func notify(user: String, channel: String, count: Int) async {
        let content = UNMutableNotificationContent()
        content.title = channel
        content.body = String(format: String(localized: "Новых сообщений: %d"), count)
        content.userInfo = ["account": user, "channel": channel]
        content.sound = .default
        let request = UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil)
        try? await UNUserNotificationCenter.current().add(request)
    }
    func clear(user: String) async {
        let center = UNUserNotificationCenter.current()
        let delivered = await center.deliveredNotifications()
        let ids = delivered.filter { $0.request.content.userInfo["account"] as? String == user }.map { $0.request.identifier }
        center.removeDeliveredNotifications(withIdentifiers: ids)
        let pending = await center.pendingNotificationRequests()
        center.removePendingNotificationRequests(withIdentifiers: pending.filter { $0.content.userInfo["account"] as? String == user }.map(\.identifier))
    }
    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse) async {
        let info = response.notification.request.content.userInfo
        guard let user = info["account"] as? String, let channel = info["channel"] as? String else { return }
        await MainActor.run { self.onOpen?(user, channel) }
    }
    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter,
        willPresent notification: UNNotification) async -> UNNotificationPresentationOptions { [.banner, .sound] }
}

@MainActor
final class Connectivity: ObservableObject {
    @Published private(set) var online = true
    var onChange: ((Bool) -> Void)?
    private let monitor = NWPathMonitor()
    init() {
        monitor.pathUpdateHandler = { [weak self] path in
            let online = path.status == .satisfied
            Task { @MainActor in
                guard let self, self.online != online else { return }
                self.online = online
                self.onChange?(online)
            }
        }
        monitor.start(queue: DispatchQueue(label: "chat.network"))
    }
}

struct NotificationRoute: Equatable {
    let account: String
    let channel: String
}

final class NotificationRouter: NSObject, UIApplicationDelegate, UNUserNotificationCenterDelegate, ObservableObject {
    @Published var route: NotificationRoute?
    func application(_ application: UIApplication,
                     didFinishLaunchingWithOptions options: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        UNUserNotificationCenter.current().delegate = self
        return true
    }
    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse) async {
        let info = response.notification.request.content.userInfo
        guard let account = info["account"] as? String, let channel = info["channel"] as? String else { return }
        await MainActor.run { self.route = NotificationRoute(account: account, channel: channel) }
    }
    func userNotificationCenter(_ center: UNUserNotificationCenter,
        willPresent notification: UNNotification) async -> UNNotificationPresentationOptions { [.banner, .sound] }
}
