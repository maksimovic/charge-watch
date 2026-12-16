import Foundation
import UserNotifications

final class Notifier: NSObject, UNUserNotificationCenterDelegate {
    enum Permission {
        case unknown
        case allowed
        case denied
    }

    private let center = UNUserNotificationCenter.current()
    private(set) var permission: Permission = .unknown
    private(set) var requestError: String?

    override init() {
        super.init()
        center.delegate = self
    }

    func requestPermission(completion: @escaping () -> Void) {
        center.requestAuthorization(options: [.alert, .sound]) { _, error in
            DispatchQueue.main.async {
                self.requestError = error?.localizedDescription
                self.refreshPermission(completion: completion)
            }
        }
    }

    func refreshPermission(completion: @escaping () -> Void) {
        center.getNotificationSettings { settings in
            let permission: Permission
            switch settings.authorizationStatus {
            case .authorized, .provisional: permission = .allowed
            case .denied: permission = .denied
            default: permission = .unknown
            }
            DispatchQueue.main.async {
                self.permission = permission
                completion()
            }
        }
    }

    func post(title: String, body: String) {
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default
        let request = UNNotificationRequest(identifier: "charge-watch-problem", content: content, trigger: nil)
        center.add(request)
    }

    func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification,
        withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
    ) {
        completionHandler([.banner, .sound])
    }
}
