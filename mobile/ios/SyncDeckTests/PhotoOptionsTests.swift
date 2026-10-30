import XCTest
@testable import SyncDeck

@MainActor
final class PhotoOptionsTests: XCTestCase {
    func testExistingStateDefaultsToThousandWithoutLosingSettings() throws {
        let state = try JSONDecoder().decode(PersistedState.self, from: Data(#"{"backgroundSync":false,"theme":"dark"}"#.utf8))
        XCTAssertEqual(state.photoRemovalBatchSize, 1000)
        XCTAssertFalse(state.backgroundSync)
        XCTAssertEqual(state.theme, .dark)
    }

    func testGlobalSelectionSurvivesSaveAndReload() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("photo-settings-\(UUID()).json")
        defer { try? FileManager.default.removeItem(at: url) }
        let store = AppStore(stateURL: url)
        store.photoRemovalBatchSize = 250
        XCTAssertEqual(AppStore(stateURL: url).photoRemovalBatchSize, 250)
        XCTAssertEqual(PersistedState().photoRemovalBatchSize, 1000)
    }

    func testInvalidGroupSizeCannotDisableDeletionProgress() throws {
        let state = try JSONDecoder().decode(PersistedState.self, from: Data(#"{"photoRemovalBatchSize":0}"#.utf8))
        XCTAssertEqual(state.photoRemovalBatchSize, 1)
    }

    func testProfileScopedSelectionMigratesToGlobalSetting() throws {
        let data = Data(#"{"profiles":[{"id":"old","name":"photos","source":{"kind":"photos","path":""},"destination":{"kind":"remote","path":"backup:"},"mode":"copy","enabled":true,"extraArgs":"","intervalMinutes":0,"photo":{"includeVideos":false,"deleteAfterUpload":true,"keepRecentDays":90,"removalBatchSize":250}}]}"#.utf8)
        let state = try JSONDecoder().decode(PersistedState.self, from: data)
        XCTAssertEqual(state.photoRemovalBatchSize, 250)
        XCTAssertEqual(state.profiles.count, 1)
        XCTAssertEqual(state.profiles.first?.photo?.keepRecentDays, 90)
        XCTAssertEqual(state.profiles.first?.photo?.includeVideos, false)
    }
}
