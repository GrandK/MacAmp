import Foundation
@testable import MacAmp

func l10nTests() {
    assertEqual(L10n.russianText["Play"], "Воспроизведение", "Russian for Play")
    assertEqual(L10n.russianText["Preferences..."], "Настройки...", "Russian for Preferences")
    assertEqual(L10n.shared.t("Play"), "Play", "English stays the Winamp text until Russian is chosen")
    assertEqual(L10n.shared.t("Not a menu"), "Not a menu", "Unknown text is left as written")
    print("✅ l10nTests passed")
}
