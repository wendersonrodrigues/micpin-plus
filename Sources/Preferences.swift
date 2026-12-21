import Foundation

// MARK: - Preferences

enum Prefs {
    private static let pinnedUIDKey = "pinnedInputUID"
    private static let pinnedNameKey = "pinnedInputName"
    private static let pausedKey = "paused"
    private static let languageKey = "language"

    static var pinnedUID: String? {
        get { UserDefaults.standard.string(forKey: pinnedUIDKey) }
        set { UserDefaults.standard.set(newValue, forKey: pinnedUIDKey) }
    }

    // Kept as a fallback: a receiver can come back with a different UID after a
    // firmware update or a different USB port, but the name stays the same.
    static var pinnedName: String? {
        get { UserDefaults.standard.string(forKey: pinnedNameKey) }
        set { UserDefaults.standard.set(newValue, forKey: pinnedNameKey) }
    }

    static var isPaused: Bool {
        get { UserDefaults.standard.bool(forKey: pausedKey) }
        set { UserDefaults.standard.set(newValue, forKey: pausedKey) }
    }

    static var language: Language {
        get { UserDefaults.standard.string(forKey: languageKey).flatMap(Language.init) ?? .ptBR }
        set { UserDefaults.standard.set(newValue.rawValue, forKey: languageKey) }
    }
}
