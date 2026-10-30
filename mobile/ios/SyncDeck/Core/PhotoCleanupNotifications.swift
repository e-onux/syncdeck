import Foundation
import Observation
import UserNotifications

@MainActor
protocol PhotoCleanupNotifying: AnyObject {
    func requestPermission() async
    func offer(profileID: String, name: String, count: Int, groupSize: Int, remainder: Bool) async
    func clear(profileID: String)
}

@MainActor
protocol CleanupNotificationCenter: AnyObject {
    func requestPermission() async
    func isAuthorized() async -> Bool
    func requests() async -> [UNNotificationRequest]
    func add(_ request: UNNotificationRequest) async throws
    func clear(_ identifiers: [String])
}

@MainActor
private final class SystemCleanupNotificationCenter: CleanupNotificationCenter {
    private let center = UNUserNotificationCenter.current()
    func requestPermission() async { _ = try? await center.requestAuthorization(options: [.alert, .sound]) }
    func isAuthorized() async -> Bool {
        let status = await center.notificationSettings().authorizationStatus
        return status == .authorized || status == .provisional || status == .ephemeral
    }
    func requests() async -> [UNNotificationRequest] {
        let delivered = await center.deliveredNotifications().map(\.request)
        return delivered + (await center.pendingNotificationRequests())
    }
    func add(_ request: UNNotificationRequest) async throws { try await center.add(request) }
    func clear(_ identifiers: [String]) {
        center.removePendingNotificationRequests(withIdentifiers: identifiers)
        center.removeDeliveredNotifications(withIdentifiers: identifiers)
    }
}

/// One outstanding reminder per profile. Taps are queued until the root view
/// is ready, including a cold launch; notification delivery never deletes.
@MainActor
@Observable
final class PhotoCleanupNotifications: NSObject, PhotoCleanupNotifying {
    static let shared = PhotoCleanupNotifications(registerDelegate: true)
    nonisolated static let category = "PHOTO_CLEANUP"
    nonisolated static let action = "CONFIRM_PHOTO_CLEANUP"
    nonisolated static let profileKey = "photoCleanupProfileID"

    private let center: any CleanupNotificationCenter
    private var offered: [String: Int] = [:]
    private(set) var requestedProfiles: [String] = []
    var isCleaning = false

    init(center: (any CleanupNotificationCenter)? = nil, registerDelegate: Bool = false) {
        self.center = center ?? SystemCleanupNotificationCenter()
        super.init()
        if registerDelegate {
            let system = UNUserNotificationCenter.current()
            system.delegate = self
            let clean = UNNotificationAction(identifier: Self.action, title: String(localized: "Confirm cleanup"), options: [.foreground])
            system.setNotificationCategories([UNNotificationCategory(identifier: Self.category, actions: [clean], intentIdentifiers: [])])
        }
    }

    func requestPermission() async { await center.requestPermission() }

    func offer(profileID: String, name: String, count: Int, groupSize: Int, remainder: Bool) async {
        guard count > 0 else { clear(profileID: profileID); return }
        let size = max(1, groupSize)
        guard count >= size || remainder else { return }
        let shown = min(count, size)
        guard !requestedProfiles.contains(profileID), offered[profileID] != shown else { return }
        guard await center.isAuthorized() else { return }
        let identifier = Self.identifier(profileID)
        // Survive restarts without sending another banner for the same group.
        let existing = await center.requests().first { $0.identifier == identifier }
        if existing?.content.userInfo["count"] as? Int == shown {
            offered[profileID] = shown
            return
        }
        let content = UNMutableNotificationContent()
        content.title = String(localized: "Photo cleanup")
        content.subtitle = name
        content.body = String(localized: "\(shown) photos and videos uploaded to your cloud are waiting to be removed. Confirm cleanup.")
        content.sound = existing == nil ? .default : nil
        content.categoryIdentifier = Self.category
        content.threadIdentifier = identifier
        content.userInfo = [Self.profileKey: profileID, "count": shown]
        do {
            try await center.add(UNNotificationRequest(identifier: identifier, content: content, trigger: nil))
            offered[profileID] = shown
        } catch {
            // The persistent pending queue and its in-app button remain usable
            // if notifications are denied or delivery fails.
        }
    }

    func clear(profileID: String) {
        offered[profileID] = nil
        center.clear([Self.identifier(profileID)])
    }

    func requestCleanup(profileID: String) {
        guard !requestedProfiles.contains(profileID) else { return }
        requestedProfiles.append(profileID)
    }

    func consumeRequest(_ profileID: String) {
        requestedProfiles.removeAll { $0 == profileID }
    }

    func handleResponse(category: String, action: String, profileID: String?) {
        guard category == Self.category,
              action == UNNotificationDefaultActionIdentifier || action == Self.action,
              let profileID, !profileID.isEmpty else { return }
        requestCleanup(profileID: profileID)
    }

    nonisolated static func identifier(_ profileID: String) -> String { "photo-cleanup-\(profileID)" }
}

extension PhotoCleanupNotifications: UNUserNotificationCenterDelegate {
    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter,
                                           willPresent notification: UNNotification) async -> UNNotificationPresentationOptions {
        notification.request.content.categoryIdentifier == Self.category ? [.banner, .list, .sound] : []
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse) async {
        let content = response.notification.request.content
        await handleResponse(category: content.categoryIdentifier, action: response.actionIdentifier,
                             profileID: content.userInfo[Self.profileKey] as? String)
    }
}
