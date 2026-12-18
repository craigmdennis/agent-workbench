import XCTest

@testable import Workbench

final class SettingsTests: XCTestCase {
    func testWebImagesLoadOnlyWhenTheSettingIsOn() throws {
        let web = try XCTUnwrap(URL(string: "https://example.com/a.png"))
        let file = URL(fileURLWithPath: "/tmp/a.png")
        XCTAssertTrue(MarkdownImageProvider(loadsWeb: true).allows(web))
        XCTAssertFalse(MarkdownImageProvider(loadsWeb: false).allows(web))
        XCTAssertTrue(MarkdownImageProvider(loadsWeb: false).allows(file))
        XCTAssertFalse(MarkdownImageProvider(loadsWeb: false).allows(nil))
    }

    func testASettingIsOnUntilTheUserTurnsItOff() {
        let key = "SettingsTests-\(UUID().uuidString)"
        defer { UserDefaults.standard.removeObject(forKey: key) }
        XCTAssertTrue(AppSettings.isOn(key))
        UserDefaults.standard.set(false, forKey: key)
        XCTAssertFalse(AppSettings.isOn(key))
    }

    func testASavedValueWinsOverTheDefault() {
        let key = "SettingsTests-\(UUID().uuidString)"
        defer { UserDefaults.standard.removeObject(forKey: key) }
        XCTAssertFalse(AppSettings.isOn(key, default: false))
        UserDefaults.standard.set(true, forKey: key)
        XCTAssertTrue(AppSettings.isOn(key, default: false))
    }
}
