import Foundation
import TeamsLiteCore
import UserNotifications

@MainActor
final class NativeNotificationBridge: NSObject, NotificationDelivering, UNUserNotificationCenterDelegate {
    private weak var coordinator: AppCoordinator?
    private let isBundledApp: Bool

    init(coordinator: AppCoordinator) {
        self.coordinator = coordinator
        self.isBundledApp = Bundle.main.bundleIdentifier != nil && Bundle.main.bundleURL.pathExtension == "app"
        super.init()
        if isBundledApp {
            let center = UNUserNotificationCenter.current()
            center.delegate = self
            center.requestAuthorization(options: [.alert, .sound, .badge]) { _, _ in }
        }
    }

    func post(alert: InAppAlert) {
        guard isBundledApp else { return }

        let content = UNMutableNotificationContent()
        content.title = "\(alert.accountName) · \(alert.conversationTitle)"
        content.subtitle = alert.senderName
        content.body = alert.preview
        content.sound = .default
        content.userInfo = DestinationNotificationCodec.encode(
            destination: alert.destination,
            messageKey: alert.messageKey
        )

        let request = UNNotificationRequest(
            identifier: alert.id.uuidString,
            content: content,
            trigger: nil
        )
        UNUserNotificationCenter.current().add(request) { _ in }
    }

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse
    ) async {
        let userInfo = response.notification.request.content.userInfo
        guard let destination = DestinationNotificationCodec.decode(from: userInfo) else { return }
        await coordinator?.openDestination(destination)
    }
}
