import XCTest
@testable import SyncDeck

final class OneDriveSetupTests: XCTestCase {
    private var settings: [String: String] {
        ["type": "onedrive", "token": #"{"access_token":"test-only","token_type":"Bearer"}"#]
    }
    private func response(_ request: URLRequest, _ object: [String: Any], status: Int = 200) throws -> (Data, HTTPURLResponse) {
        (try JSONSerialization.data(withJSONObject: object), HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil)!)
    }

    func testRootDriveIdentityIsVerifiedBeforeUse() async throws {
        var paths: [String] = []
        let result = try await OneDriveSetup.resolve(settings: settings) { request in
            XCTAssertEqual(request.url?.host, "graph.microsoft.com")
            XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer test-only")
            let path = request.url!.path
            paths.append(path)
            if path == "/v1.0/me/drive" { return try self.response(request, ["id": "b!alias", "driveType": "personal"]) }
            return try self.response(request, ["id": "root-item", "parentReference": ["driveId": "actual-drive", "driveType": "personal"]])
        }
        XCTAssertEqual(result, .init(id: "actual-drive", type: "personal"))
        XCTAssertEqual(paths, ["/v1.0/me/drive", "/v1.0/me/drive/root", "/v1.0/drives/actual-drive/root"])
    }

    func testBrokenPersonalAliasFallsBackOnlyToVerifiedSameRoot() async throws {
        let rootID = "0123456789ABCDEF!101"
        let drive = try await OneDriveSetup.resolve(settings: settings) { request in
            switch request.url!.path {
            case "/v1.0/me/drive": return try self.response(request, ["id": "b!broken", "driveType": "personal"])
            case "/v1.0/drives/b!broken/root": return try self.response(request, ["error": "ObjectHandle is invalid"], status: 400)
            default: return try self.response(request, ["id": rootID, "parentReference": ["driveId": "b!broken", "driveType": "personal"]])
            }
        }
        XCTAssertEqual(drive.id, "0123456789ABCDEF")
    }

    func testDifferentRootIsNeverAccepted() async throws {
        do {
            _ = try await OneDriveSetup.resolve(settings: settings) { request in
                if request.url!.path == "/v1.0/me/drive" { return try self.response(request, ["id": "drive", "driveType": "business"]) }
                return try self.response(request, ["id": request.url!.path.contains("/drives/") ? "other-root" : "main-root",
                                                   "parentReference": ["driveId": "drive"]])
            }
            XCTFail("a different root must never be saved")
        } catch { XCTAssertTrue(error is URLError) }
    }

    func testRejectedTokenDoesNotBecomeSuccessfulSetup() async {
        do {
            _ = try await OneDriveSetup.resolve(settings: settings) { request in
                try self.response(request, ["error": "unauthorized"], status: 401)
            }
            XCTFail("401 must remain an error")
        } catch {
            XCTAssertEqual((error as? EngineError)?.status, 401)
            XCTAssertFalse(error.localizedDescription.contains("test-only"))
        }
    }

    func testUnsupportedRegionCannotReceiveCredentials() async {
        var values = settings
        values["region"] = "https://untrusted.example"
        do {
            _ = try await OneDriveSetup.resolve(settings: values) { _ in
                XCTFail("must not send credentials to a host from configuration")
                throw URLError(.badURL)
            }
            XCTFail("invalid region")
        } catch {}
    }

    func testRequiredDriveIDRejectsEmptyAnswer() throws {
        let question = try XCTUnwrap(RemoteService.parseQuestion([
            "State": "driveid_end", "Option": ["Name": "config_driveid_fixed", "Required": true, "Type": "string"],
        ]))
        XCTAssertFalse(question.accepts(""))
        XCTAssertFalse(question.accepts("   "))
        XCTAssertTrue(question.accepts("0123456789ABCDEF"))
    }
}
