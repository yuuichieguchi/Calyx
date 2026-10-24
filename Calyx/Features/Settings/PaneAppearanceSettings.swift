import Foundation

struct PaneAppearanceSettings: Sendable {

    static let paneCardsKey = "calyx.appearance.paneCards"
    static let changedKeyUserInfoKey = "key"

    private static let settingsStore = SettingsStore()

    static func _testUseSuite(named name: String) {
        settingsStore.testUseSuite(named: name)
    }

    static func _testTeardownSuite(named name: String) {
        settingsStore.testTeardownSuite(named: name)
    }

    private static var store: UserDefaults {
        settingsStore.store
    }

    static var paneCardsEnabled: Bool {
        get { store.object(forKey: paneCardsKey) as? Bool ?? true }
        set {
            store.set(newValue, forKey: paneCardsKey)
            postChanged(key: paneCardsKey)
        }
    }

    static var layoutStyle: PaneLayoutStyle {
        paneCardsEnabled ? .cards : .lines
    }

    private static func postChanged(key: String) {
        NotificationCenter.default.post(name: .paneAppearanceSettingChanged, object: nil,
                                        userInfo: [changedKeyUserInfoKey: key])
    }
}
