import XCTest
@testable import Calyx

@MainActor
final class PaneAppearanceSettingsTests: XCTestCase {

    private var suiteName: String!

    override func setUp() {
        super.setUp()
        suiteName = "com.calyx.tests.PaneAppearanceSettingsTests-\(UUID().uuidString)"
        PaneAppearanceSettings._testUseSuite(named: suiteName)
    }

    override func tearDown() {
        PaneAppearanceSettings._testTeardownSuite(named: suiteName)
        super.tearDown()
    }

    func test_key() {
        XCTAssertEqual(PaneAppearanceSettings.paneCardsKey, "calyx.appearance.paneCards")
    }

    func test_defaultsToEnabled_andCardsLayout() {
        assertStandardDefaultsUntouched(key: PaneAppearanceSettings.paneCardsKey) { _ in
            XCTAssertTrue(PaneAppearanceSettings.paneCardsEnabled)
            XCTAssertEqual(PaneAppearanceSettings.layoutStyle, .cards)
        }
    }

    func test_disabling_switchesToLines_andPersistsInSuite() {
        assertStandardDefaultsUntouched(key: PaneAppearanceSettings.paneCardsKey) { _ in
            PaneAppearanceSettings.paneCardsEnabled = false
            XCTAssertFalse(PaneAppearanceSettings.paneCardsEnabled)
            XCTAssertEqual(PaneAppearanceSettings.layoutStyle, .lines)
            XCTAssertEqual(UserDefaults(suiteName: suiteName)?.object(forKey: PaneAppearanceSettings.paneCardsKey) as? Bool, false)

            PaneAppearanceSettings.paneCardsEnabled = true
            XCTAssertTrue(PaneAppearanceSettings.paneCardsEnabled)
            XCTAssertEqual(PaneAppearanceSettings.layoutStyle, .cards)
        }
    }

    func test_setter_postsChangedNotificationWithKey() {
        var receivedKeys: [String] = []
        let token = NotificationCenter.default.addObserver(
            forName: .paneAppearanceSettingChanged, object: nil, queue: nil
        ) { note in
            if let key = note.userInfo?[PaneAppearanceSettings.changedKeyUserInfoKey] as? String {
                receivedKeys.append(key)
            }
        }
        defer { NotificationCenter.default.removeObserver(token) }

        PaneAppearanceSettings.paneCardsEnabled = false

        XCTAssertEqual(receivedKeys, [PaneAppearanceSettings.paneCardsKey])
    }
}
