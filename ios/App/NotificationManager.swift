import Foundation
import UserNotifications
#if canImport(TeteFSDCore)
import TeteFSDCore
#endif
#if os(iOS)
import BackgroundTasks
#endif

public final class NotificationManager: NSObject, UNUserNotificationCenterDelegate, @unchecked Sendable {
    public static let shared = NotificationManager()
    public static let bgTaskIdentifier = "com.mymolasses.tetefsd.refresh"
    private let seenKey = "tetefsd.lastSeenNotificationID"

    private override init() {
        super.init()
    }

    public func configure() {
        let center = UNUserNotificationCenter.current()
        center.delegate = self
    }

    public func requestAuthorization() async -> Bool {
        do {
            return try await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge])
        } catch {
            return false
        }
    }

    public func deliverNewNotifications(_ incoming: [DriveFSDNotification]) async {
        let savedID = UserDefaults.standard.integer(forKey: seenKey)
        var dedup = FSDNotificationDeduplicator(lastSeenID: savedID)
        let fresh = dedup.filterNew(incoming)
        guard !fresh.isEmpty else { return }
        UserDefaults.standard.set(dedup.lastSeenID, forKey: seenKey)

        for item in fresh {
            await postLocalNotification(item)
        }
    }

    public func lastSeenNotificationID() -> Int {
        UserDefaults.standard.integer(forKey: seenKey)
    }

    public func postLocalNotification(_ item: DriveFSDNotification) async {
        let content = UNMutableNotificationContent()
        content.title = item.title
        content.body = item.body
        content.sound = .default
        content.userInfo = [
            "notification_id": item.id,
            "drive_id": item.driveId ?? 0,
            "fsd_percentage": item.fsdPercentage,
            "fsd_km": item.fsdKm
        ]

        let req = UNNotificationRequest(
            identifier: "tetefsd-drive-\(item.id)-\(UUID().uuidString.prefix(6))",
            content: content,
            trigger: nil
        )
        try? await UNUserNotificationCenter.current().add(req)
    }

    // Always show banner + sound even when app is open in foreground
    public func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification
    ) async -> UNNotificationPresentationOptions {
        [.banner, .list, .sound]
    }

    #if os(iOS)
    public func scheduleBackgroundRefresh() {
        let request = BGAppRefreshTaskRequest(identifier: Self.bgTaskIdentifier)
        request.earliestBeginDate = Date(timeIntervalSinceNow: 15 * 60)
        try? BGTaskScheduler.shared.submit(request)
    }
    #endif
}
