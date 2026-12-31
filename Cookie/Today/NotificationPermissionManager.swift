import Observation
import UserNotifications

/// Requests notification authorization strictly on first explicit user action
/// (never on app launch).
@MainActor
@Observable
final class NotificationPermissionManager {
    enum Status: Equatable {
        case notDetermined
        case authorized
        case denied
    }

    private(set) var status: Status = .notDetermined

    func refreshStatus() async {
        let settings = await UNUserNotificationCenter.current().notificationSettings()
        switch settings.authorizationStatus {
        case .authorized, .provisional, .ephemeral:
            status = .authorized
        case .denied:
            status = .denied
        case .notDetermined:
            status = .notDetermined
        @unknown default:
            status = .notDetermined
        }
    }

    func requestOnFirstNeed() async {
        do {
            let granted = try await UNUserNotificationCenter.current().requestAuthorization(
                options: [.alert, .sound, .badge]
            )
            status = granted ? .authorized : .denied
        } catch {
            await refreshStatus()
        }
    }
}
