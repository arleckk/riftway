import AppKit
import RiftwayCore
import SwiftUI

/// Text in the app's language, for what SwiftUI does not look up by itself
/// (a `String` property, AppKit's menus and panels). The Spanish text in the
/// code is the key; app/Localization has the translations.
func tr(_ key: String.LocalizationValue) -> String { String(localized: key) }

/// The player's choice of language, kept where macOS keeps it (so System
/// Settings › Language & Region shows the same). macOS reads it when an app
/// starts, so a change waits until Riftway reopens.
enum AppLanguage: String, CaseIterable, Identifiable {
    case system, english = "en", spanish = "es"

    var id: Self { self }
    private static let key = "AppleLanguages"

    /// The choice Riftway started with.
    @MainActor static let atLaunch = current

    static var current: AppLanguage {
        // The app's own domain: UserDefaults.standard also answers with the system's list.
        guard let domain = Bundle.main.bundleIdentifier,
              let first = (UserDefaults.standard.persistentDomain(forName: domain)?[key] as? [String])?.first else { return .system }
        return AppLanguage(rawValue: String(first.prefix(2))) ?? .system
    }

    func choose() {
        if self == .system { UserDefaults.standard.removeObject(forKey: Self.key) } else { UserDefaults.standard.set([rawValue], forKey: Self.key) }
    }

    /// Each language by its own name, so it is found whatever the app speaks.
    var title: String {
        switch self {
        case .system: tr("El de macOS")
        case .english: "English"
        case .spanish: "Español"
        }
    }
}

struct LanguageSettings: View {
    let updates: UpdateModel
    let library: LibraryModel
    @State private var language = AppLanguage.current

    var body: some View {
        Section("Idioma") {
            Picker("Idioma de Riftway", selection: $language) {
                ForEach(AppLanguage.allCases) { Text(verbatim: $0.title).tag($0) }
            }
            .onChange(of: language) { language.choose() }
            if language != AppLanguage.atLaunch {
                LabeledContent {
                    Button("Reabrir ahora") { updates.relaunch() }.disabled(library.job != nil || !library.moving.isEmpty)
                } label: {
                    Text("El cambio se ve al volver a abrir Riftway.").font(.callout).foregroundStyle(.secondary)
                }
            }
        }
    }
}
