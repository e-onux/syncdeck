import UserNotifications
import XCTest
@testable import SyncDeck

@MainActor
final class PhotoCleanupNotificationTests: XCTestCase {
    final class Center: CleanupNotificationCenter {
        var allowed = true
        var delivered: [UNNotificationRequest] = []
        var added: [UNNotificationRequest] = []
        func requestPermission() async {}
        func isAuthorized() async -> Bool { allowed }
        func requests() async -> [UNNotificationRequest] { delivered }
        func add(_ request: UNNotificationRequest) async throws {
            added.append(request)
            delivered.removeAll { $0.identifier == request.identifier }
            delivered.append(request)
        }
        func clear(_ identifiers: [String]) { delivered.removeAll { identifiers.contains($0.identifier) } }
    }

    func testThresholdAndSingleOutstandingReminder() async throws {
        let center = Center()
        let notifications = PhotoCleanupNotifications(center: center)
        await notifications.offer(profileID: "p", name: "Photos", count: 999, groupSize: 1000, remainder: false)
        XCTAssertTrue(center.added.isEmpty)
        await notifications.offer(profileID: "p", name: "Photos", count: 1000, groupSize: 1000, remainder: false)
        await notifications.offer(profileID: "p", name: "Photos", count: 2500, groupSize: 1000, remainder: false)
        XCTAssertEqual(center.added.count, 1)
        let request = try XCTUnwrap(center.added.first)
        XCTAssertEqual(request.content.userInfo["count"] as? Int, 1000)
        XCTAssertEqual(request.content.userInfo[PhotoCleanupNotifications.profileKey] as? String, "p")
        XCTAssertEqual(request.content.categoryIdentifier, PhotoCleanupNotifications.category)
        XCTAssertNil(request.trigger)
        let restarted = PhotoCleanupNotifications(center: center)
        await restarted.offer(profileID: "p", name: "Photos", count: 2500, groupSize: 1000, remainder: false)
        XCTAssertEqual(center.added.count, 1, "reopening the app must not repeat the same banner")
    }

    func testFinalRemainderAndEmptyQueueClearsReminder() async {
        let center = Center()
        let notifications = PhotoCleanupNotifications(center: center)
        await notifications.offer(profileID: "p", name: "Photos", count: 14, groupSize: 1000, remainder: true)
        XCTAssertEqual(center.added.first?.content.userInfo["count"] as? Int, 14)
        await notifications.offer(profileID: "p", name: "Photos", count: 0, groupSize: 1000, remainder: true)
        XCTAssertTrue(center.delivered.isEmpty)
    }

    func testDeniedPermissionDoesNotPreventLaterReminder() async {
        let center = Center()
        let notifications = PhotoCleanupNotifications(center: center)
        center.allowed = false
        await notifications.offer(profileID: "p", name: "Photos", count: 1000, groupSize: 1000, remainder: false)
        XCTAssertTrue(center.added.isEmpty)
        center.allowed = true
        await notifications.offer(profileID: "p", name: "Photos", count: 1000, groupSize: 1000, remainder: false)
        XCTAssertEqual(center.added.count, 1)
    }

    func testNotificationTapSurvivesColdStartAndDismissDoesNothing() {
        let notifications = PhotoCleanupNotifications(center: Center())
        notifications.handleResponse(category: PhotoCleanupNotifications.category,
                                     action: UNNotificationDismissActionIdentifier, profileID: "p")
        XCTAssertTrue(notifications.requestedProfiles.isEmpty)
        notifications.handleResponse(category: PhotoCleanupNotifications.category,
                                     action: UNNotificationDefaultActionIdentifier, profileID: "p")
        notifications.handleResponse(category: PhotoCleanupNotifications.category,
                                     action: PhotoCleanupNotifications.action, profileID: "p")
        XCTAssertEqual(notifications.requestedProfiles, ["p"], "duplicate taps must not launch two deletion requests")
        notifications.consumeRequest("p")
        XCTAssertTrue(notifications.requestedProfiles.isEmpty)
    }
}
