import Foundation
import Testing
@testable import RiftwayCore

struct LocalizationTests {
    @Test func bridgesCarryTheTranslationsAndFollowTheAppsLanguage() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("riftway-l10n-\(UUID().uuidString)", isDirectory: true)
        defer { try? fm.removeItem(at: root) }
        let app = root.appendingPathComponent("Riftway.app"), bridge = root.appendingPathComponent("Game.app")
        for (language, text) in [("en", "Space"), ("es", "Espacio")] {
            let folder = app.appendingPathComponent("Contents/Resources/\(language).lproj", isDirectory: true)
            try fm.createDirectory(at: folder, withIntermediateDirectories: true)
            try Data("\"Space\" = \"\(text)\";\n".utf8).write(to: folder.appendingPathComponent("Core.strings"))
            try Data("\"a\" = \"b\";\n".utf8).write(to: folder.appendingPathComponent("Localizable.strings"))
        }
        let resources = bridge.appendingPathComponent("Contents/Resources", isDirectory: true)
        try fm.createDirectory(at: resources, withIntermediateDirectories: true)
        let plist = try PropertyListSerialization.data(fromPropertyList: ["CFBundleIdentifier": "test.bridge", "CFBundleDevelopmentRegion": "en"],
                                                       format: .xml, options: 0)
        try plist.write(to: bridge.appendingPathComponent("Contents/Info.plist"))
        try Localization.copyTranslations(into: resources, from: app)
        #expect(!fm.fileExists(atPath: resources.appendingPathComponent("es.lproj/Localizable.strings").path))

        let bundle = try #require(Bundle(url: bridge))
        func space(_ languages: [String]) -> String {
            Localization.translations(in: bundle, for: languages).localizedString(forKey: "Space", value: nil, table: "Core")
        }
        #expect(space(["es-MX", "en"]) == "Espacio")
        #expect(space(["en-US"]) == "Space")
        #expect(space(["fr-FR"]) == "Space")
    }

    /// The CLI has no translations: it speaks English whatever the Mac does.
    @Test func withoutTranslationsTheTextIsTheKey() {
        #expect(KeyCodes.displayName("SPACE") == "Space")
        #expect(Updater.Failure.notNewer("0.1.0").description == "Version 0.1.0 is not newer than this one")
    }

    @Test func releaseNotesFollowTheLanguage() throws {
        func app(_ notes: String) throws -> ReleaseManifest.AppRelease {
            let json = #"{"version":"1","build":1,"minimum_macos":"26.0","download":{"url":"a","sha256":"b","size":1}"# + notes + "}"
            return try JSONDecoder().decode(ReleaseManifest.AppRelease.self, from: Data(json.utf8))
        }
        let both = try app(#","notes":"Hola","notes_en":"Hi""#)
        #expect(both.notes(for: "es") == "Hola")
        #expect(both.notes(for: "en") == "Hi")
        #expect(try app(#","notes":"Hola""#).notes(for: "en") == "Hola")
        #expect(try app("").notes(for: "en") == nil)
    }
}
