import SwiftUI

struct RootView: View {
    @Environment(AppStore.self) private var store
    @Environment(SyncRunner.self) private var runner
    @Environment(PhotoCleanupNotifications.self) private var cleanup
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var tab: Tab = .profiles
    @State private var splash = true
    @State private var cleanupPrompt: CleanupPrompt?
    @State private var cleanupError: String?

    private struct CleanupPrompt { let profileID: String; let count: Int }

    enum Tab: Hashable { case profiles, clients, settings }

    var body: some View {
        content
            .overlay {
                if splash {
                    SplashView().transition(.opacity)
                }
            }
            .task(id: "\(store.engineReady)-\(splash)-\(scenePhase == .active)-\(cleanup.requestedProfiles.first ?? "")-\(cleanup.isCleaning)") {
                guard store.engineReady, !splash, scenePhase == .active, !cleanup.isCleaning,
                      cleanupPrompt == nil, let id = cleanup.requestedProfiles.first else { return }
                let items = await runner.pendingPhotoRemovalItems(profileID: id)
                guard !Task.isCancelled else { return }
                tab = .profiles
                cleanupPrompt = CleanupPrompt(profileID: id, count: min(items.count, store.photoRemovalBatchSize))
            }
            .alert("Confirm cleanup", isPresented: Binding(
                get: { cleanupPrompt != nil },
                set: { shown in
                    if !shown, let prompt = cleanupPrompt {
                        cleanup.consumeRequest(prompt.profileID)
                        cleanupPrompt = nil
                    }
                }
            ), presenting: cleanupPrompt) { prompt in
                if prompt.count > 0 {
                    Button("Continue", role: .destructive) {
                        cleanup.consumeRequest(prompt.profileID)
                        cleanup.isCleaning = true
                        Task {
                            // Let this reminder close before PhotoKit presents
                            // the actual system deletion confirmation.
                            try? await Task.sleep(for: .milliseconds(350))
                            do { _ = try await runner.removeBackedUpPhotos(profileID: prompt.profileID, limit: prompt.count) }
                            catch { cleanupError = error.localizedDescription }
                            cleanup.isCleaning = false
                        }
                    }
                    Button("Cancel", role: .cancel) {}
                } else {
                    Button("OK") { cleanup.clear(profileID: prompt.profileID) }
                }
            } message: { prompt in
                if prompt.count > 0 {
                    Text("An iOS confirmation will appear shortly. Remember to choose Delete in that alert.")
                } else {
                    Text("There are no backed-up items waiting for cleanup.")
                }
            }
            .alert("Cleanup could not be completed", isPresented: Binding(
                get: { cleanupError != nil }, set: { if !$0 { cleanupError = nil } }
            )) { Button("OK", role: .cancel) {} } message: { Text(cleanupError ?? "") }
            .task {
                // Play the animation through, then wait (briefly) for the engine
                // so the app does not open on the "starting" placeholder.
                try? await Task.sleep(for: reduceMotion ? .milliseconds(600) : SplashView.duration)
                for _ in 0..<40 where !store.engineReady {
                    try? await Task.sleep(for: .milliseconds(100))
                }
                withAnimation(.easeOut(duration: 0.35)) { splash = false }
            }
    }

    private var content: some View {
        Group {
            if store.engineReady {
                TabView(selection: $tab) {
                    ProfilesView()
                        .tabItem { Label("Profiles", systemImage: "arrow.triangle.2.circlepath") }
                        .tag(Tab.profiles)
                    ClientsView()
                        .tabItem { Label("Clients", systemImage: "cloud") }
                        .badge(store.authAlerts.isEmpty ? 0 : store.authAlerts.count)
                        .tag(Tab.clients)
                    SettingsView()
                        .tabItem { Label("Settings", systemImage: "gearshape") }
                        .tag(Tab.settings)
                }
            } else {
                EngineStartingView()
            }
        }
    }
}

private struct EngineStartingView: View {
    @State private var waited = false

    var body: some View {
        VStack(spacing: 16) {
            if waited {
                Image(systemName: "exclamationmark.triangle")
                    .font(.largeTitle)
                    .foregroundStyle(.orange)
                Text("SyncDeck engine is not running")
                    .font(.headline)
                Text("The bundled sync engine could not be started. Reinstall SyncDeck or rebuild it with the engine included.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            } else {
                ProgressView()
                Text("Starting engine…")
                    .foregroundStyle(.secondary)
            }
        }
        .padding(32)
        .task {
            try? await Task.sleep(for: .seconds(8))
            waited = true
        }
    }
}
