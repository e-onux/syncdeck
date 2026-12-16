import AuthenticationServices
import Foundation
import Observation
import UIKit

@MainActor
protocol OAuthBrowserSession: AnyObject {
    func start() -> Bool
    func cancel()
}

extension ASWebAuthenticationSession: OAuthBrowserSession {}

/// rclone validates the provider's loopback callback and logs "Got code".
/// Close the system sign-in session at that point, before the callback server
/// shuts down or token exchange / OneDrive's drive discovery finishes.
@MainActor
@Observable
final class OAuthBroker: NSObject {
    static let shared = OAuthBroker()

    typealias SessionFactory = (URL, @escaping () -> Void) -> any OAuthBrowserSession
    typealias URLResolver = (URL) async -> URL

    private(set) var authURL: URL?
    private(set) var failure: String?
    private var timer: Task<Void, Never>?
    private let timeout: Duration
    private var subscription: UUID?
    private var flowID: UUID?
    private var browserID: UUID?
    private var browser: (any OAuthBrowserSession)?
    private let sessionFactory: SessionFactory?
    private let resolveURL: URLResolver
    private let sendCancellation: (URL) -> Void

    init(timeout: Duration = .seconds(300), sessionFactory: SessionFactory? = nil,
         resolveURL: @escaping URLResolver = OAuthBroker.providerURL,
         sendCancellation: @escaping (URL) -> Void = { URLSession.shared.dataTask(with: $0).resume() }) {
        self.timeout = timeout
        self.sessionFactory = sessionFactory
        self.resolveURL = resolveURL
        self.sendCancellation = sendCancellation
        super.init()
    }

    @discardableResult
    func begin() -> Bool {
        guard subscription == nil else { return false }
        failure = nil
        authURL = nil
        let id = UUID()
        flowID = id
        subscription = EngineLog.shared.subscribe { [weak self] line in
            Task { @MainActor in self?.receive(line, flow: id) }
        }
        timer = Task { [weak self, timeout] in
            do { try await Task.sleep(for: timeout) } catch { return }
            guard self?.flowID == id else { return }
            self?.cancel(reason: "AUTH_TIMEOUT")
        }
        return true
    }

    func end() {
        timer?.cancel()
        timer = nil
        if let subscription { EngineLog.shared.unsubscribe(subscription) }
        subscription = nil
        flowID = nil
        closeBrowser()
    }

    /// Send refusal only while the engine is still waiting for the callback.
    func cancel(reason: String = "AUTH_CANCELLED") {
        guard flowID != nil, failure == nil else { return }
        failure = reason
        timer?.cancel()
        let target = authURL.flatMap(Self.cancellationURL)
        closeBrowser()
        if let target { sendCancellation(target) }
    }

    func receive(_ line: String, flow: UUID? = nil) {
        guard let current = flowID, flow == nil || flow == current else { return }
        if Self.receivedCode(line), authURL != nil {
            timer?.cancel()
            closeBrowser()
        } else if let url = Self.extractAuthURL(line), authURL == nil {
            // Cancellation can arrive before the engine prints its URL.
            if failure != nil {
                if let target = Self.cancellationURL(url) { sendCancellation(target) }
                return
            }
            authURL = url
            let id = UUID()
            browserID = id
            Task { @MainActor [weak self] in
                guard let self else { return }
                let signInURL = await self.resolveURL(url)
                guard self.flowID == current, self.browserID == id else { return }
                let cancelled: () -> Void = { [weak self] in
                    Task { @MainActor in
                        // Programmatic closure, or an old session's delayed
                        // completion, must not cancel a newer sign-in.
                        guard let self, self.browserID == id else { return }
                        self.cancel()
                    }
                }
                let session: any OAuthBrowserSession
                if let factory = self.sessionFactory {
                    session = factory(signInURL, cancelled)
                } else {
                    // The validated callback stays with rclone's loopback
                    // server; the engine's receipt signal completes this UI.
                    let authentication = ASWebAuthenticationSession(url: signInURL, callbackURLScheme: nil) { _, _ in cancelled() }
                    authentication.presentationContextProvider = self
                    session = authentication
                }
                self.browser = session
                if !session.start() { self.cancel() }
            }
        }
    }

    private func closeBrowser() {
        // Invalidate before cancel(), which can invoke its completion handler.
        browserID = nil
        authURL = nil
        let previous = browser
        browser = nil
        previous?.cancel()
    }

    nonisolated static func receivedCode(_ line: String) -> Bool {
        let text = line.trimmingCharacters(in: .whitespacesAndNewlines)
        return text == "Got code" || text.range(of: #"(?:^|\s)NOTICE\s*:\s*Got code$"#, options: .regularExpression) != nil
    }

    nonisolated static func extractAuthURL(_ line: String) -> URL? {
        guard let range = line.range(of: #"http://127\.0\.0\.1:53682/auth\?state=[A-Za-z0-9_\-]+(?=\s|$)"#, options: .regularExpression)
        else { return nil }
        return URL(string: String(line[range]))
    }

    nonisolated static func cancellationURL(_ url: URL) -> URL? {
        guard let state = URLComponents(url: url, resolvingAgainstBaseURL: false)?
            .queryItems?.first(where: { $0.name == "state" })?.value else { return nil }
        var components = URLComponents()
        components.scheme = "http"
        components.host = url.host
        components.port = url.port
        components.path = "/"
        components.queryItems = [
            URLQueryItem(name: "state", value: state),
            URLQueryItem(name: "error", value: "access_denied"),
            URLQueryItem(name: "error_description", value: "Cancelled in SyncDeck"),
        ]
        return components.url
    }

    /// Start on the provider's HTTPS page so the system consent prompt names
    /// the provider rather than 127.0.0.1. Don't follow the authorization URL.
    private static func providerURL(_ localURL: URL) async -> URL {
        final class NoRedirect: NSObject, URLSessionTaskDelegate {
            func urlSession(_ session: URLSession, task: URLSessionTask,
                            willPerformHTTPRedirection response: HTTPURLResponse,
                            newRequest request: URLRequest) async -> URLRequest? { nil }
        }
        do {
            let (_, response) = try await URLSession.shared.data(from: localURL, delegate: NoRedirect())
            if let response = response as? HTTPURLResponse, (300..<400).contains(response.statusCode),
               let location = response.value(forHTTPHeaderField: "Location"),
               let url = URL(string: location), url.scheme == "https" {
                return url
            }
        } catch {}
        return localURL
    }
}

extension OAuthBroker: ASWebAuthenticationPresentationContextProviding {
    func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        let scene = scenes.first { $0.activationState == .foregroundActive } ?? scenes.first
        return scene?.windows.first { $0.isKeyWindow } ?? ASPresentationAnchor()
    }
}
