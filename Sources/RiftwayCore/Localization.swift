import Foundation

/// The languages of what Core says to the player (errors, button names).
///
/// The text in the code is English and doubles as the key; `Core.strings` in
/// the app's `.lproj` folders has the translations. A program without those
/// files (the CLI, the tests) simply speaks English.
public enum Localization {
    /// The app, whose language choice (Settings, or System Settings › Language
    /// & Region) the games' bridge apps follow.
    static let appIdentifier = "com.riftway.app"
    static let table = "Core"

    static let bundle: Bundle = {
        let main = Bundle.main
        // A bridge app carries a copy of the translations, but macOS would give
        // it the system's language; the app's own choice comes first.
        guard main.url(forResource: ShimBundle.configName, withExtension: nil) != nil else { return main }
        return translations(in: main, for: CFPreferencesCopyAppValue("AppleLanguages" as CFString, appIdentifier as CFString) as? [String] ?? [])
    }()

    /// The `.lproj` of `bundle` that suits these languages, or the bundle itself.
    static func translations(in bundle: Bundle, for languages: [String]) -> Bundle {
        guard !languages.isEmpty, let language = Bundle.preferredLocalizations(from: bundle.localizations, forPreferences: languages).first,
              let path = bundle.path(forResource: language, ofType: "lproj") else { return bundle }
        return Bundle(path: path) ?? bundle
    }

    /// Copies the translations of this Riftway.app into a bridge app's resources.
    static func copyTranslations(into resources: URL, from app: URL? = Updater.appBundle) throws {
        guard let source = app?.appendingPathComponent("Contents/Resources", isDirectory: true) else { return }
        let fm = FileManager.default
        for name in (try? fm.contentsOfDirectory(atPath: source.path)) ?? [] where name.hasSuffix(".lproj") {
            let strings = source.appendingPathComponent("\(name)/\(table).strings")
            guard fm.fileExists(atPath: strings.path) else { continue }
            let folder = resources.appendingPathComponent(name, isDirectory: true)
            try fm.createDirectory(at: folder, withIntermediateDirectories: true)
            try fm.copyItem(at: strings, to: folder.appendingPathComponent("\(table).strings"))
        }
    }
}

/// Core's text in the player's language; the English text is the key.
func tr(_ key: String.LocalizationValue) -> String {
    String(localized: key, table: Localization.table, bundle: Localization.bundle)
}
