import SwiftUI
import UIKit
import XCTest
@testable import SyncDeck

/// Exercise a cold notification tap through the actual SwiftUI root. The
/// library and notification center are fakes, so no real photo can be deleted.
@MainActor
final class PhotoCleanupPresentationTests: XCTestCase {
    func testColdTapWaitsForStartupAndShowsReminderBeforeDeleting() async throws {
        let stateURL = FileManager.default.temporaryDirectory.appendingPathComponent("cleanup-ui-\(UUID()).json")
        defer { try? FileManager.default.removeItem(at: stateURL) }
        let store = AppStore(stateURL: stateURL)
        var profile = SyncProfile(name: "Photos")
        profile.source = .photos
        profile.photo = PhotoOptions(keepRecentDays: 0)
        store.upsert(profile)
        let library = PhotoBackupTests.FakeLibrary()
        library.add("verified", daysAgo: 60, files: ["safe.HEIC"])
        store.markUploaded(["verified"], profile: profile.id)
        store.setPendingDeletion(["verified"], profile: profile.id)
        let runner = SyncRunner(store: store)
        runner.photoLibrary = library
        let notifications = PhotoCleanupNotifications(center: PhotoCleanupNotificationTests.Center())
        runner.cleanupNotifications = notifications
        notifications.requestCleanup(profileID: profile.id)

        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let previous = scene.windows.first { $0.isKeyWindow }
        let window = UIWindow(windowScene: scene)
        let host = UIHostingController(rootView: RootView()
            .environment(store).environment(runner).environment(notifications)
            .environment(\.scenePhase, .active))
        window.rootViewController = host
        window.makeKeyAndVisible()
        defer { window.isHidden = true; previous?.makeKeyAndVisible() }

        try await Task.sleep(for: .milliseconds(200))
        XCTAssertNil(host.presentedViewController, "the tap must wait for engine startup")
        store.engineReady = true
        try await Task.sleep(for: SplashView.duration + .seconds(1))
        let alert = try XCTUnwrap(host.presentedViewController as? UIAlertController)
        XCTAssertEqual(alert.title, String(localized: "Confirm cleanup"))
        XCTAssertEqual(alert.message, String(localized: "An iOS confirmation will appear shortly. Remember to choose Delete in that alert."))
        XCTAssertEqual(library.deleteRequests, 0, "showing or tapping the notification must not bypass the reminder / system confirmation")
        XCTAssertEqual(store.pendingDeletion(profile.id), ["verified"])
        alert.dismiss(animated: false)
    }
}
