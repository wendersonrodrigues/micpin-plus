import Foundation

// MARK: - Preferences

enum Prefs {
    private static let pausedKey = "paused"
    private static let languageKey = "language"
    private static let rulesKey = "rules"
    private static let reserveKey = "reserve"
    private static let blockedKey = "blocked"
    private static let lastManualKey = "lastManual"
    private static let overrideKey = "override"
    private static let hotKeyKey = "hotKey"
    private static let noticesKey = "notices"
    private static let volumesKey = "volumes"
    private static let stuckWarningKey = "warnsWhenStuck"
    private static let menuBarQualityKey = "showsQualityInMenuBar"
    private static let reconnectKey = "reconnects"

    static var isPaused: Bool {
        get { UserDefaults.standard.bool(forKey: pausedKey) }
        set { UserDefaults.standard.set(newValue, forKey: pausedKey) }
    }

    static var language: Language {
        get { UserDefaults.standard.string(forKey: languageKey).flatMap(Language.init) ?? .ptBR }
        set { UserDefaults.standard.set(newValue.rawValue, forKey: languageKey) }
    }

    static var showsNotices: Bool {
        get { UserDefaults.standard.object(forKey: noticesKey) as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: noticesKey) }
    }

    static var warnsWhenStuck: Bool {
        get { UserDefaults.standard.object(forKey: stuckWarningKey) as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: stuckWarningKey) }
    }

    static var showsQualityInMenuBar: Bool {
        get { UserDefaults.standard.object(forKey: menuBarQualityKey) as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: menuBarQualityKey) }
    }

    /// Off until asked for: it is the only thing that needs a permission.
    static var reconnects: Bool {
        get { UserDefaults.standard.bool(forKey: reconnectKey) }
        set { UserDefaults.standard.set(newValue, forKey: reconnectKey) }
    }

    /// Input volume by mic UID, as the user last set it here.
    static var volumes: [String: Float] {
        get { load(volumesKey) ?? [:] }
        set { store(newValue, volumesKey) }
    }

    static var rules: [Rule] {
        get { load(rulesKey) ?? [] }
        set { store(newValue, rulesKey) }
    }

    /// nil until the first run has filled it, which is not the same as the user
    /// having emptied it.
    static var reserve: [DeviceRef]? {
        get { load(reserveKey) }
        set { store(newValue, reserveKey) }
    }

    static var blocked: [DeviceRef] {
        get { load(blockedKey) ?? [] }
        set { store(newValue, blockedKey) }
    }

    static var lastManual: [String: DeviceRef] {
        get { load(lastManualKey) ?? [:] }
        set { store(newValue, lastManualKey) }
    }

    static var override: Override? {
        get { load(overrideKey) }
        set { store(newValue, overrideKey) }
    }

    /// Never set means the default; cleared by the user is stored as empty.
    static var hotKey: HotKey? {
        get { UserDefaults.standard.object(forKey: hotKeyKey) == nil ? .standard : load(hotKeyKey) }
        set {
            UserDefaults.standard.set(newValue.flatMap { try? JSONEncoder().encode($0) } ?? Data(),
                                      forKey: hotKeyKey)
        }
    }

    /// Writes back everything a user action can change.
    static func save(_ state: State) {
        isPaused = state.isPaused
        rules = state.rules
        reserve = state.reserve
        blocked = state.blocked
        lastManual = state.lastManual
        override = state.override
    }

    private static func load<T: Decodable>(_ key: String) -> T? {
        UserDefaults.standard.data(forKey: key).flatMap { try? JSONDecoder().decode(T.self, from: $0) }
    }

    private static func store<T: Encodable>(_ value: T?, _ key: String) {
        guard let value, let data = try? JSONEncoder().encode(value) else {
            UserDefaults.standard.removeObject(forKey: key)
            return
        }

        UserDefaults.standard.set(data, forKey: key)
    }
}
