import XCTest
@testable import SyncDeck

@MainActor
final class OneDriveStateIntegrationTests: XCTestCase {
    func testVerifiedDriveCanFinishPinnedEngineStateWithoutNewSignIn() async throws {
        RcloneEngine.shared.start(configPath: Paths.rcloneConfig.path)
        let name = "it-onedrive-state-\(UUID().uuidString.prefix(8))"
        let token = #"{"access_token":"test-only-not-a-real-token","token_type":"Bearer","expiry":"2099-01-01T00:00:00Z"}"#
        let out = try await RcloneEngine.shared.call("config/create", [
            "name": name, "type": "onedrive",
            "parameters": ["token": token, "drive_id": "old-drive", "drive_type": "personal"],
            "opt": ["nonInteractive": true, "state": "driveid_final_end", "result": "true"],
        ])
        XCTAssertNil(RemoteService.parseQuestion(out))
        defer { Task { try? await RemoteService.delete(name) } }
        let settings = try await RcloneEngine.shared.call("config/update", [
            "name": name, "parameters": ["config_refresh_token": "false"],
            "opt": ["nonInteractive": true],
        ])
        let question = try XCTUnwrap(RemoteService.parseQuestion(settings))
        XCTAssertEqual(question.option.name, "config_type")
        let retry = try await RemoteService.settle(name: name, question) { _ in
            throw URLError(.notConnectedToInternet)
        }
        XCTAssertEqual(retry?.error, "NETWORK_UNAVAILABLE")
        XCTAssertEqual(retry?.hasOption, false)
        let unchanged = await RemoteService.configSection(name)
        XCTAssertEqual(unchanged["drive_id"], "old-drive")
        let finish = try await RemoteService.settle(name: name, question) { _ in
            OneDriveSetup.Drive(id: "verified-drive", type: "personal")
        }
        XCTAssertNil(finish)
        let saved = await RemoteService.configSection(name)
        XCTAssertEqual(saved["drive_id"], "verified-drive")
        XCTAssertEqual(saved["drive_type"], "personal")
        XCTAssertEqual(saved["token"], token, "the existing sign-in must be preserved")
    }
}
