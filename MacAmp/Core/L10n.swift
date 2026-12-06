import SwiftUI

/// English is the Winamp 2.95 text. Russian is chosen in Preferences ▸ Setup.
/// shortcut: strings built by interpolation stay English until they are split into templates.
public final class L10n: ObservableObject {
    public static let shared = L10n()
    public static let english = "en"
    public static let russian = "ru"

    public var code: String { PersistenceManager.shared.state.uiLanguage }

    @MainActor
    public func set(_ code: String) {
        guard code == Self.english || code == Self.russian, code != self.code else { return }
        PersistenceManager.shared.state.uiLanguage = code
        PersistenceManager.shared.saveSession()
        objectWillChange.send()
        MainMenuManager.shared.setupMenu()
        StatusBarManager.shared.rebuildMenu()
    }

    public func t(_ key: String) -> String {
        guard code == Self.russian, let value = Self.russianText[key] else { return key }
        return value
    }
}

/// A label that follows the language chosen in Preferences.
public struct L10nText: View {
    @ObservedObject private var lang = L10n.shared
    private let key: String

    public init(_ key: String) { self.key = key }

    public var body: some View { Text(lang.t(key)) }
}
