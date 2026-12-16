import XCTest
@testable import SyncDeck

@MainActor
final class OAuthBrokerTests: XCTestCase {
    final class Session: OAuthBrowserSession {
        var started = false
        var cancelled = false
        let completion: () -> Void
        init(completion: @escaping () -> Void) { self.completion = completion }
        func start() -> Bool { started = true; return true }
        func cancel() { cancelled = true; completion() }
    }

    private let local = URL(string: "http://127.0.0.1:53682/auth?state=valid_state-123")!
    private let provider = URL(string: "https://login.microsoftonline.com/authorize")!

    private func drainTasks() async {
        // Resolver and system completion hop onto the main actor.
        for _ in 0..<12 { await Task.yield() }
    }

    func testValidatedCallbackClosesBrowserBeforeConfigFinishes() async throws {
        var sessions: [Session] = []
        var cancellations: [URL] = []
        let broker = OAuthBroker(sessionFactory: { url, completion in
            XCTAssertEqual(url, self.provider)
            let session = Session(completion: completion)
            sessions.append(session)
            return session
        }, resolveURL: { _ in self.provider }, sendCancellation: { cancellations.append($0) })
        broker.begin()
        broker.receive("NOTICE: Please go to the following link: \(local)")
        await drainTasks()
        let session = try XCTUnwrap(sessions.first)
        XCTAssertTrue(session.started)
        broker.receive("2026/10/13 20:00:00 NOTICE: Got code")
        XCTAssertTrue(session.cancelled, "dismiss immediately, before token exchange / drive discovery")
        XCTAssertNil(broker.authURL)
        await drainTasks()
        XCTAssertTrue(cancellations.isEmpty, "programmatic dismissal must not cancel a successful login")
        broker.end()
    }

    func testUserCancelSendsRefusalWithOriginalStateOnlyOnce() async throws {
        var session: Session?
        var cancellations: [URL] = []
        let broker = OAuthBroker(sessionFactory: { _, completion in
            let created = Session(completion: completion)
            session = created
            return created
        }, resolveURL: { $0 }, sendCancellation: { cancellations.append($0) })
        broker.begin()
        broker.receive(local.absoluteString)
        await drainTasks()
        try XCTUnwrap(session).completion()
        await drainTasks()
        XCTAssertEqual(cancellations.count, 1)
        let url = try XCTUnwrap(cancellations.first)
        let components = try XCTUnwrap(URLComponents(url: url, resolvingAgainstBaseURL: false))
        XCTAssertEqual(components.path, "/")
        XCTAssertEqual(components.port, 53682)
        XCTAssertEqual(components.queryItems?.first { $0.name == "state" }?.value, "valid_state-123")
        XCTAssertEqual(components.queryItems?.first { $0.name == "error" }?.value, "access_denied")
        broker.cancel()
        await drainTasks()
        XCTAssertEqual(cancellations.count, 1)
        broker.end()
    }

    func testOldSessionCompletionCannotCancelNewSignIn() async throws {
        var sessions: [Session] = []
        var cancellations: [URL] = []
        let broker = OAuthBroker(sessionFactory: { _, completion in
            let session = Session(completion: completion)
            sessions.append(session)
            return session
        }, resolveURL: { $0 }, sendCancellation: { cancellations.append($0) })
        broker.begin()
        broker.begin() // duplicate begin must not replace the active flow
        broker.receive(local.absoluteString)
        await drainTasks()
        let old = try XCTUnwrap(sessions.first)
        broker.end()
        broker.begin()
        broker.receive("http://127.0.0.1:53682/auth?state=new_state")
        await drainTasks()
        old.completion()
        await drainTasks()
        XCTAssertEqual(sessions.count, 2)
        XCTAssertFalse(sessions[1].cancelled)
        XCTAssertEqual(broker.authURL?.query, "state=new_state")
        XCTAssertTrue(cancellations.isEmpty)
        broker.end()
    }

    func testEndingWhileResolvingDoesNotPresentStaleBrowser() async {
        var resume: CheckedContinuation<URL, Never>?
        var started = 0
        let broker = OAuthBroker(sessionFactory: { _, completion in
            started += 1
            return Session(completion: completion)
        }, resolveURL: { _ in await withCheckedContinuation { resume = $0 } }, sendCancellation: { _ in
            XCTFail("ending is not a user refusal")
        })
        broker.begin()
        broker.receive(local.absoluteString)
        await drainTasks()
        XCTAssertNotNil(resume)
        broker.end()
        resume?.resume(returning: provider)
        await drainTasks()
        XCTAssertEqual(started, 0)
    }

    func testOnlyEngineReceiptClosesSuccessfulSession() {
        XCTAssertTrue(OAuthBroker.receivedCode("Got code\n"))
        XCTAssertTrue(OAuthBroker.receivedCode("2026/10/13 20:00:00 NOTICE : Got code"))
        XCTAssertFalse(OAuthBroker.receivedCode("ERROR : invalid state; Got code"))
        XCTAssertFalse(OAuthBroker.receivedCode("Got code from unvalidated callback"))
        XCTAssertNil(OAuthBroker.extractAuthURL("https://example.com/auth?state=abc"))
    }
    func testTimeoutReservesPortUntilOwnerFinishes() async throws {
        var requests: [URL] = []
        let broker = OAuthBroker(timeout: .milliseconds(40), sessionFactory: { _, done in
            Session(completion: done)
        }, resolveURL: { $0 }, sendCancellation: { requests.append($0) })
        XCTAssertTrue(broker.begin())
        XCTAssertFalse(broker.begin())
        broker.receive(local.absoluteString)
        try await Task.sleep(for: .milliseconds(150))
        XCTAssertEqual(broker.failure, "AUTH_TIMEOUT")
        XCTAssertEqual(requests.count, 1)
        XCTAssertFalse(broker.begin())
        broker.end()
        XCTAssertTrue(broker.begin())
        XCTAssertNil(broker.failure)
        broker.cancel()
        broker.receive(local.absoluteString)
        XCTAssertEqual(requests.count, 2)
        XCTAssertNil(broker.authURL)
        broker.end()
    }

    func testTransientFailureDoesNotExpireSession() {
        for error in ["couldn't fetch token: no such host", "oauth2: cannot fetch token: HTTP 429",
                      "failed to get token: activityLimitReached", "throttledRequest"] {
            XCTAssertFalse(RcloneArgs.isAuthError(error))
            XCTAssertNotEqual(Friendly.error(error), Friendly.error("invalid_grant"))
        }
        XCTAssertTrue(RcloneArgs.isAuthError("OneDrive HTTP 401"))
        XCTAssertNil(OAuthBroker.extractAuthURL("http://127.0.0.1:1234/auth?state=bad"))
    }
}
