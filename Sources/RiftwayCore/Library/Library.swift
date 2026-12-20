import Foundation

/// A game in the library: one bottle, its programs and how to start it. Stored
/// in the bottle as `game.json`, next to `bottle.json` (runtime and options), so
/// a bottle folder carries everything about its game.
public struct Game: Codable, Sendable, Equatable, Identifiable {
    /// The bottle folder's name.
    public var id: String
    public var name: String
    public var publisher: String?
    /// What Play starts.
    public var primary: DiscoveredProgram?
    public var programs: [DiscoveredProgram]
    /// Schemes the bridge claims from macOS.
    public var schemes: [String]
    public var uninstall: UninstallEntry?
    public var drivers: [DriverEntry]
    /// The installer this game came from.
    public var installer: InstallerInfo?
    public var added: Date
    public var lastPlayed: Date?
    /// The bridge app, when one was made.
    public var bridge: String?
    /// What Play starts instead of `primary`, set by the player.
    public var customLaunch: CustomLaunch?
    /// Anti-cheats found in the bottle (nil in libraries from before M4).
    public var anticheat: [AntiCheatFinding]?
    /// A game a launcher installed in this bottle (Steam): Play goes through it.
    public var store: StoreLink?

    /// A Play button the player configured.
    public enum CustomLaunch: Codable, Sendable, Equatable {
        /// A link to one of the game's schemes (`dsropen:token;email;hash`),
        /// handed to the bottle as the website would. The link itself is in the
        /// secret store (`SecretStore`, account `secretAccount`), never here.
        case link(scheme: String)
        /// A program in the bottle with its own arguments.
        case command(path: String, arguments: String?)
    }

    /// The secret store account that holds this game's launch link.
    public var secretAccount: String { "game:" + id }

    public struct InstallerInfo: Codable, Sendable, Equatable {
        public var file: String
        public var product: String?
        public var version: String?
        public var signer: String?
        public var origin: [String]
    }

    public init(id: String, name: String, publisher: String? = nil, primary: DiscoveredProgram? = nil,
                programs: [DiscoveredProgram] = [], schemes: [String] = [], uninstall: UninstallEntry? = nil,
                drivers: [DriverEntry] = [], installer: InstallerInfo? = nil, added: Date = Date()) {
        self.id = id
        self.name = name
        self.publisher = publisher
        self.primary = primary
        self.programs = programs
        self.schemes = schemes
        self.uninstall = uninstall
        self.drivers = drivers
        self.installer = installer
        self.added = added
    }

    /// Takes in what a (re)discovery found. Programs and schemes are added,
    /// never removed; the primary program changes only if there was none.
    public mutating func merge(_ result: InstallResult) {
        for program in result.programs where !programs.contains(where: { $0.id == program.id }) { programs.append(program) }
        if primary == nil { primary = result.primary }
        for scheme in result.protocols.map(\.scheme) where !schemes.contains(scheme) { schemes.append(scheme) }
        if uninstall == nil {
            uninstall = result.uninstall.first { entry in
                guard let name = entry.displayName else { return false }
                return !name.lowercased().hasPrefix("wine ")
            }
        }
        for driver in result.drivers where !drivers.contains(driver) { drivers.append(driver) }
        var found = anticheat ?? []
        for finding in result.anticheat {
            if let i = found.firstIndex(where: { $0.vendor == finding.vendor }) {
                found[i].driver = found[i].driver || finding.driver
                found[i].protonModule = found[i].protonModule || finding.protonModule
            } else {
                found.append(finding)
            }
        }
        anticheat = found
    }
}

/// A game and its bottle, as the library lists them.
public struct LibraryEntry: Sendable, Equatable, Identifiable {
    public var game: Game
    /// The bottle: prefix, `bottle.json`, logs, controller setup.
    public var root: URL
    /// The game's own files (`game.json`, its cover): the bottle itself, or
    /// `<bottle>/Games/<id>` for a game its launcher installed there.
    public var folder: URL
    public var record: BottleRecord
    /// The runtime the bottle uses, when it is installed.
    public var runtime: WineRuntime?
    /// The game's profile: the one the record names, or for a game its
    /// launcher installed, the profile for its store app ID.
    public var profile: GameProfile?
    /// The bottle's profile, which the bottle runs with: the game's, or for a
    /// game its launcher installed, the launcher's (Steam's webhelper
    /// arguments must reach Steam however it starts).
    public var bottleProfile: GameProfile? = nil
    /// Riftway's home, which holds the secret store wherever the bottle is.
    public var home: URL? = nil
    /// The profiles of the games the bottle's launcher installed and the
    /// library has: the bottle runs with their programs' settings too.
    public var storeProfiles: [GameProfile] = []

    public var id: String { game.id }

    public var compatibility: Compatibility { Compatibility(profile: profile, anticheat: game.anticheat ?? []) }

    /// Whether Play has something to start: a program, a launch link or a
    /// command, and the runtime it needs.
    public var canPlay: Bool {
        if game.store != nil { return runtime != nil }
        return !((game.primary == nil && game.customLaunch == nil)
          || (runtime == nil && (game.customLaunch != nil || game.primary?.windowsPath != nil)))
    }

    /// The profile changed since the bottle's registry and `dxmt.conf` were
    /// written; for the bottle's own game, also a profile of its launcher's
    /// games that is new or changed (it is written when the launcher closes).
    public var profileIsStale: Bool {
        if game.store != nil { return profile.map { record.storeProfiles?[$0.id] != $0.revision } ?? false }
        return profile.map { $0.revision != record.profileRevision } ?? false || storeProfilesAreStale
    }

    /// The launcher's games' profiles differ from those last written.
    public var storeProfilesAreStale: Bool { appliedStoreProfiles != (record.storeProfiles ?? [:]) }

    var appliedStoreProfiles: [String: Int] {
        Dictionary(storeProfiles.map { ($0.id, $0.revision) }, uniquingKeysWith: max)
    }

    /// The Riftway home's secret store (`<home>/Secrets`), also for a bottle on another disk.
    public var secrets: SecretStore {
        let home = home ?? root.deletingLastPathComponent().deletingLastPathComponent()
        return SecretStore(directory: home.appendingPathComponent("Secrets", isDirectory: true))
    }

    /// The location folder that holds the bottle.
    public var location: URL { root.deletingLastPathComponent() }

    public var setup: BottleSetup? {
        // A launcher's game's own profile is one of `storeProfiles`, never the bottle's.
        let bottle = bottleProfile ?? (game.store == nil ? profile : nil)
        var options = record.options
        if let dpi = options.appDPI { options.appDPI = (dpi.dpi, interfacePrograms) }
        return runtime.map { BottleSetup(runtime: $0, root: root, options: options, profile: bottle,
                                         runtimeVersion: record.runtimeVersion, storeProfiles: storeProfiles) }
    }

    /// The sizes the player can give the interface, as Windows' scaling.
    public static let interfaceDPIs = [96, 144, 192]

    /// The programs an interface size applies to: the list the player made, or
    /// else `defaultInterfacePrograms`. Wine gives the DPI only to the programs named.
    public var interfacePrograms: [String] {
        guard let programs = record.options.appDPI?.programs, !programs.isEmpty else { return defaultInterfacePrograms }
        // Up to 0.1.1 choosing a size saved the programs beside the primary one,
        // without the WebView2 ones: that list is still the default, not a choice.
        if let path = game.primary?.windowsPath, Set(programs.map { $0.lowercased() }) == Set(programsBeside(path).map { $0.lowercased() }) {
            return defaultInterfacePrograms
        }
        return programs
    }

    /// The programs the profile names (Steam's webhelper draws its window), or
    /// else the primary program's file and the programs beside it: a launcher
    /// often opens its window from another program of its folder (FF7FS's
    /// launcher starts PhoenixDown.exe). With Edge WebView2, also the programs
    /// of the subfolder that has it (PhoenixDownWeb/PhoenixDownWeb.exe) and
    /// Edge's own, which draws what is inside the window.
    public var defaultInterfacePrograms: [String] {
        if let named = (bottleProfile ?? profile)?.appDPI?.programs, !named.isEmpty { return named }
        guard let path = game.primary?.windowsPath else { return [] }
        let beside = programsBeside(path)
        var seen = Set<String>()
        return (beside + (beside.isEmpty ? [] : webViewPrograms(near: path))).filter { seen.insert($0.lowercased()).inserted }
    }

    /// A program's file name and those of the other programs in its folder.
    private func programsBeside(_ windowsPath: String) -> [String] {
        guard let file = windowsPath.split(whereSeparator: { $0 == "\\" || $0 == "/" }).last else { return [] }
        return [String(file)] + siblingPrograms(of: windowsPath)
    }

    /// The programs that draw a window with Edge WebView2, when the program's
    /// folder or one directly inside it carries WebView2's library.
    private func webViewPrograms(near windowsPath: String) -> [String] {
        let bottle = Bottle(name: id, prefix: root.appendingPathComponent("prefix").path, backend: .wine(wine: "/usr/bin/false"))
        let fm = FileManager.default
        guard let folder = bottle.unixURL(forWindowsPath: windowsPath)?.deletingLastPathComponent(),
              let names = try? fm.contentsOfDirectory(atPath: folder.path) else { return [] }
        let libraries: Set = ["webview2loader.dll", "microsoft.web.webview2.core.dll"]
        var found = names.contains { libraries.contains($0.lowercased()) }
        var programs: [String] = []
        for name in names.sorted() {
            guard let inside = try? fm.contentsOfDirectory(atPath: folder.appendingPathComponent(name).path),
                  inside.contains(where: { libraries.contains($0.lowercased()) }) else { continue }
            found = true
            programs += inside.filter { $0.lowercased().hasSuffix(".exe") && !$0.lowercased().hasPrefix("unins") }.sorted()
        }
        return found ? programs + ["msedgewebview2.exe"] : []
    }

    /// What the player can choose from for the interface size: the programs it
    /// applies to, the default ones, and the game's other programs.
    public var interfaceCandidates: [String] {
        let others = game.programs.compactMap { $0.windowsPath?.split(whereSeparator: { $0 == "\\" || $0 == "/" }).last }
        var seen = Set<String>()
        return (interfacePrograms + defaultInterfacePrograms + others.map(String.init))
            .filter { seen.insert($0.lowercased()).inserted }
    }

    /// The other `.exe` files in a program's folder, without uninstallers.
    func siblingPrograms(of windowsPath: String) -> [String] {
        let bottle = Bottle(name: id, prefix: root.appendingPathComponent("prefix").path, backend: .wine(wine: "/usr/bin/false"))
        guard let file = bottle.unixURL(forWindowsPath: windowsPath),
              let names = try? FileManager.default.contentsOfDirectory(atPath: file.deletingLastPathComponent().path)
        else { return [] }
        return names.filter {
            let name = $0.lowercased()
            return name.hasSuffix(".exe") && !name.hasPrefix("unins") && name != file.lastPathComponent.lowercased()
        }.sorted { $0.lowercased() < $1.lowercased() }
    }

    /// The programs Zink applies to: the player's list, or else `defaultOpenGLPrograms`.
    public var openGLPrograms: [String] {
        record.options.openGLPrograms.isEmpty ? defaultOpenGLPrograms : record.options.openGLPrograms
    }

    /// An Unreal game's own programs under the primary program's folder
    /// (`…/Binaries/Win64/*.exe`): a launcher often starts the game from there
    /// (FF7FS's starts Client/Game/Binaries/Win64/Game.exe) and keeps its own
    /// window on Wine's OpenGL. Without them, the primary program.
    public var defaultOpenGLPrograms: [String] {
        guard let path = game.primary?.windowsPath,
              let file = path.split(whereSeparator: { $0 == "\\" || $0 == "/" }).last else { return [] }
        var names: [String] = []
        let bottle = Bottle(name: id, prefix: root.appendingPathComponent("prefix").path, backend: .wine(wine: "/usr/bin/false"))
        if let primary = bottle.unixURL(forWindowsPath: path),
           let walker = FileManager.default.enumerator(at: primary.deletingLastPathComponent(), includingPropertiesForKeys: nil,
                                                       options: [.skipsHiddenFiles, .skipsPackageDescendants]) {
            for case let url as URL in walker {
                if walker.level > 5 { walker.skipDescendants(); continue }
                let name = url.lastPathComponent.lowercased()
                guard name.hasSuffix(".exe"), url.deletingLastPathComponent().path.lowercased().hasSuffix("/binaries/win64"),
                      !name.hasPrefix("unins"), !name.contains("crashreport"), !name.contains("server") else { continue }
                if !names.contains(where: { $0.lowercased() == name }) { names.append(url.lastPathComponent) }
            }
        }
        return names.isEmpty ? [String(file)] : names.sorted { $0.lowercased() < $1.lowercased() }
    }

    /// The interface's DPI without the player's choice: its profile's, or Wine's 96.
    public var profileInterfaceDPI: Int { (bottleProfile ?? profile)?.appDPI?.dpi ?? 96 }
}

/// Reads and writes the library: every `Bottles/<id>/game.json`.
public struct Library: Sendable {
    public var home: RiftwayHome
    public var profiles: ProfileStore

    public init(home: RiftwayHome = .standard, profiles: ProfileStore? = nil) {
        self.home = home
        self.profiles = profiles ?? .standard(home: home)
    }

    static let gameFile = "game.json"
    /// Games a launcher installed in a bottle: `<bottle>/Games/<id>/game.json`.
    public static let storeGamesFolder = "Games"
    /// Store games the player chose not to add (`<bottle>/Games/declined.json`).
    static let declinedFile = "declined.json"
    static let recordFile = "bottle.json"
    public static let baselineFile = "baseline.json"

    static var encoder: JSONEncoder {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        return encoder
    }

    static var decoder: JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }

    /// The games in every location whose disk is connected. A bottle id seen
    /// twice (a copy on another disk) is listed once, from the first folder.
    public func entries() -> [LibraryEntry] {
        var seen = Set<String>()
        var found: [String: [String: String]] = [:]
        var result: [LibraryEntry] = []
        for folder in home.bottleFolders {
            guard let names = try? FileManager.default.contentsOfDirectory(atPath: folder.path) else { continue }
            for name in names.sorted() where !name.hasPrefix(".") {
                let root = folder.appendingPathComponent(name, isDirectory: true)
                guard let main = entry(at: root), seen.insert(main.id).inserted else { continue }
                found[folder.standardizedFileURL.path, default: [:]][main.id] = main.game.name
                result += [main] + storeEntries(in: root)
            }
        }
        rememberGames(found)
        return result.sorted { ($0.game.lastPlayed ?? $0.game.added) > ($1.game.lastPlayed ?? $1.game.added) }
    }

    /// Keeps the games of each connected folder in `locations.json`, for when
    /// its disk is not.
    private func rememberGames(_ found: [String: [String: String]]) {
        var locations = home.locations()
        let before = locations
        for i in locations.folders.indices where BottleLocations.isAvailable(locations.folders[i].url) {
            locations.folders[i].games = found[locations.folders[i].path] ?? [:]
        }
        if locations != before { try? home.saveLocations(locations) }
    }

    /// The added folders whose disk is disconnected, with the games last seen there.
    public func disconnectedFolders() -> [BottleLocations.Folder] {
        home.locations().folders.filter { !$0.games.isEmpty && !BottleLocations.isAvailable($0.url) }
    }

    /// The bottle's own game (`<bottle>/game.json`), or with `folder` one of
    /// the games its launcher installed there.
    public func entry(at root: URL, folder: URL? = nil) -> LibraryEntry? {
        let folder = folder ?? root
        guard let gameData = try? Data(contentsOf: folder.appendingPathComponent(Self.gameFile)),
              let game = try? Self.decoder.decode(Game.self, from: gameData),
              let recordData = try? Data(contentsOf: root.appendingPathComponent(Self.recordFile)),
              let record = try? Self.decoder.decode(BottleRecord.self, from: recordData)
        else { return nil }
        // A store game is not the launcher: the bottle's profile is the launcher's.
        let bottleProfile = record.profile.flatMap(profiles.profile(id:))
        return LibraryEntry(game: game, root: root, folder: folder, record: record,
                            runtime: home.runtime(version: record.runtimeVersion)?.runtime,
                            profile: game.store == nil ? bottleProfile : profiles.storeProfile(for: game.store!), bottleProfile: bottleProfile,
                            home: home.root, storeProfiles: storeProfiles(in: root))
    }

    /// The entry as saved now (it may have changed since `entry` was read).
    public func current(_ entry: LibraryEntry) -> LibraryEntry? {
        self.entry(at: entry.root, folder: entry.folder)
    }

    public func save(_ game: Game, in folder: URL) throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Self.encoder.encode(game).write(to: folder.appendingPathComponent(Self.gameFile), options: .atomic)
    }

    // MARK: Games a launcher installed (PRD-04 R1.6)

    /// The profiles of the launcher's games in the library, from their
    /// `game.json` alone (reading whole entries would come back here).
    func storeProfiles(in root: URL) -> [GameProfile] {
        let games = root.appendingPathComponent(Self.storeGamesFolder, isDirectory: true)
        guard let names = try? FileManager.default.contentsOfDirectory(atPath: games.path) else { return [] }
        return names.sorted().compactMap { name in
            guard let data = try? Data(contentsOf: games.appendingPathComponent(name).appendingPathComponent(Self.gameFile)),
                  let link = (try? Self.decoder.decode(Game.self, from: data))?.store else { return nil }
            return profiles.storeProfile(for: link)
        }
    }

    func storeEntries(in root: URL) -> [LibraryEntry] {
        let games = root.appendingPathComponent(Self.storeGamesFolder, isDirectory: true)
        guard let names = try? FileManager.default.contentsOfDirectory(atPath: games.path) else { return [] }
        return names.sorted().compactMap { name in
            let folder = games.appendingPathComponent(name, isDirectory: true)
            guard let entry = entry(at: root, folder: folder), entry.game.store != nil else { return nil }
            return entry
        }
    }

    /// The games the bottle's launcher has installed that are neither in the
    /// library nor declined: what Riftway offers to add.
    public func offeredStoreGames(in launcher: LibraryEntry) -> [InstalledStoreGame] {
        guard launcher.game.store == nil else { return [] }
        let prefix = launcher.root.appendingPathComponent("prefix")
        guard SteamLibrary.isSteamBottle(prefix: prefix) else { return [] }
        let linked = Set(storeEntries(in: launcher.root).compactMap { $0.game.store?.gameID })
        let declined = declinedStoreGames(in: launcher.root)
        return SteamLibrary.installed(prefix: prefix).filter { !linked.contains($0.id) && !declined.contains($0.id) }
    }

    /// Every game the launcher has installed, added or not (for the launcher's page).
    public func installedStoreGames(in launcher: LibraryEntry) -> [InstalledStoreGame] {
        let prefix = launcher.root.appendingPathComponent("prefix")
        guard launcher.game.store == nil, SteamLibrary.isSteamBottle(prefix: prefix) else { return [] }
        return SteamLibrary.installed(prefix: prefix)
    }

    /// Adds a game its launcher installed: its own entry in the bottle, the
    /// launcher's cover, its program (for the icon) and its anti-cheats.
    @discardableResult
    public func addStoreGame(_ installed: InstalledStoreGame, launcher: LibraryEntry) throws -> LibraryEntry {
        let folder = launcher.root.appendingPathComponent(Self.storeGamesFolder, isDirectory: true)
            .appendingPathComponent(installed.id, isDirectory: true)
        let prefix = launcher.root.appendingPathComponent("prefix")
        var game = Game(id: installed.id, name: installed.name, publisher: nil)
        game.store = installed.link
        if let program = SteamLibrary.mainProgram(installed.link, prefix: prefix) {
            game.primary = DiscoveredProgram(name: installed.name, target: .executable(path: program, arguments: nil))
            game.programs = [game.primary!]
        }
        if let folder = SteamLibrary.bottle(prefix).unixURL(forWindowsPath: installed.link.installDir),
           let walker = FileManager.default.enumerator(atPath: folder.path) {
            var files: [String] = []
            while let file = walker.nextObject() as? String { files.append(file) }
            game.anticheat = AntiCheatDetector.scan(files: files)
        }
        try save(game, in: folder)
        if let cover = installed.cover, let data = try? Data(contentsOf: cover) { try? CoverArt.set(data, in: folder) }
        var declined = declinedStoreGames(in: launcher.root)
        if declined.remove(installed.id) != nil { try writeDeclined(declined, in: launcher.root) }
        guard let entry = entry(at: launcher.root, folder: folder) else { throw CocoaError(.fileReadCorruptFile) }
        return entry
    }

    /// "Not now": Riftway does not offer the game again (the launcher's page still lists it).
    public func declineStoreGames(_ games: [InstalledStoreGame], launcher: LibraryEntry) throws {
        try writeDeclined(declinedStoreGames(in: launcher.root).union(games.map(\.id)), in: launcher.root)
    }

    /// Store games the launcher uninstalled: their library folder is there
    /// but their manifest is not (a disconnected drive removes nothing).
    public func uninstalledStoreGames(in launcher: LibraryEntry) -> [LibraryEntry] {
        let prefix = launcher.root.appendingPathComponent("prefix")
        guard launcher.game.store == nil, SteamLibrary.isSteamBottle(prefix: prefix) else { return [] }
        let installed = Set(SteamLibrary.installed(prefix: prefix).map(\.id))
        return storeEntries(in: launcher.root).filter { entry in
            guard let store = entry.game.store, !installed.contains(entry.id) else { return false }
            return SteamLibrary.libraryIsPresent(for: store, prefix: prefix)
        }
    }

    func declinedStoreGames(in root: URL) -> Set<String> {
        let file = root.appendingPathComponent(Self.storeGamesFolder).appendingPathComponent(Self.declinedFile)
        guard let data = try? Data(contentsOf: file), let ids = try? JSONDecoder().decode([String].self, from: data) else { return [] }
        return Set(ids)
    }

    private func writeDeclined(_ ids: Set<String>, in root: URL) throws {
        let folder = root.appendingPathComponent(Self.storeGamesFolder, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Self.encoder.encode(ids.sorted()).write(to: folder.appendingPathComponent(Self.declinedFile), options: .atomic)
    }

    public func save(_ record: BottleRecord, in root: URL) throws {
        try Self.encoder.encode(record).write(to: root.appendingPathComponent(Self.recordFile), options: .atomic)
    }

    public enum RuntimeChangeError: Error, CustomStringConvertible, Equatable {
        case notInstalled(String)
        public var description: String {
            switch self {
            case .notInstalled(let version): tr("Runtime \(version) is not installed")
            }
        }
    }

    /// Moves the bottle to another installed runtime: its record names it and
    /// `R:` points at its shared data. A launcher's games move with it (one
    /// bottle). The bottle's programs must be closed; Wine updates the prefix
    /// itself the next time it starts. Returns the entry on the new runtime;
    /// its settings and bridges still name the old one until rewritten.
    /// `followsNewest`, when given, also sets whether the bottle keeps moving
    /// to newer runtimes.
    @discardableResult
    public func move(_ entry: LibraryEntry, toRuntime version: String, followsNewest: Bool? = nil) throws -> LibraryEntry {
        guard let installed = home.runtime(version: version) else { throw RuntimeChangeError.notInstalled(version) }
        var record = current(entry)?.record ?? entry.record
        record.runtimeVersion = version
        if let followsNewest { record.followsNewestRuntime = followsNewest }
        try BottleSetup(runtime: installed.runtime, root: entry.root, options: record.options, runtimeVersion: version).isolate()
        try save(record, in: entry.root)
        return current(entry) ?? entry
    }

    /// The newest installed release runtime a bottle that follows it should move to, or
    /// nil: it stays (pinned, or already there). Never an older one: a runtime
    /// installed by hand with a lower version does not move anything back.
    /// `undecided`: what a bottle from before the question follows.
    public func newestRuntime(for entry: LibraryEntry, undecided: Bool) -> String? {
        guard entry.record.followsNewestRuntime ?? undecided,
              let newest = releasedRuntimes().first,
              newest.compare(entry.record.runtimeVersion, options: .numeric) == .orderedDescending
        else { return nil }
        return newest
    }

    /// Installed runtimes no bottle uses, to delete: never the newest or the
    /// one before it (a game moved to the newest can go back), never one the
    /// player named otherwise than `rw-X.Y.Z`, and none at all while a
    /// location is disconnected, whose bottles may use any of them.
    public func unusedRuntimes(entries: [LibraryEntry]? = nil, disconnected: [BottleLocations.Folder]? = nil) -> [String] {
        guard (disconnected ?? disconnectedFolders()).isEmpty else { return [] }
        let used = Set((entries ?? self.entries()).map(\.record.runtimeVersion))
        return releasedRuntimes().dropFirst(2).filter { !used.contains($0) }
    }

    /// Installed runtimes named as releases are (`rw-X.Y.Z`), newest first: a
    /// test build (`rw-0.1.11-spike`) is never what bottles follow.
    func releasedRuntimes() -> [String] {
        home.installedRuntimes().map(\.version).filter { $0.wholeMatch(of: /rw-\d+\.\d+\.\d+/) != nil }
    }

    /// Discovers what the bottle gained since its baseline and records it in
    /// the game (PRD-01 R5.2: after every session, launchers install more).
    /// Returns the updated game and the schemes that are new to it.
    public func rediscover(_ entry: LibraryEntry) throws -> (Game, newSchemes: [String]) {
        let baseline = try PrefixSnapshot.read(from: entry.root.appendingPathComponent(Self.baselineFile))
        let result = InstallDiscovery.discover(prefix: entry.root.appendingPathComponent("prefix"), baseline: baseline,
                                               product: entry.game.installer?.product ?? entry.game.name)
        // The game as saved now, not as `entry` read it when the session
        // started: what Play starts may have changed meanwhile.
        var game = current(entry)?.game ?? entry.game
        let before = Set(game.schemes)
        game.merge(result)
        try save(game, in: entry.folder)
        return (game, game.schemes.filter { !before.contains($0) })
    }

    /// Sets the game's profile (nil: none) and writes it to the bottle: its
    /// registry values, per-program overrides and `dxmt.conf`. A profile's
    /// `play_link` becomes what Play starts, unless the player chose already.
    /// The bottle's programs must be closed. Returns the updated entry.
    @discardableResult
    public func apply(_ profile: GameProfile?, to entry: LibraryEntry) throws -> LibraryEntry {
        // A launcher's game: its profile is written with the launcher's bottle.
        if entry.game.store != nil {
            guard let launcher = self.entry(at: entry.root) else { return entry }
            try apply(launcher.profile, to: launcher)
            return current(entry) ?? entry
        }
        var entry = entry
        entry.profile = profile
        entry.record.profile = profile?.id
        entry.record.profileRevision = profile?.revision
        entry.record.storeProfiles = entry.storeProfiles.isEmpty ? nil : entry.appliedStoreProfiles
        if let setup = entry.setup { try setup.applySettings() }
        try save(entry.record, in: entry.root)
        if let scheme = profile?.playLink, entry.game.customLaunch == nil, entry.game.schemes.contains(scheme) {
            entry.game.customLaunch = .link(scheme: scheme)
            try save(entry.game, in: entry.root)
        }
        return entry
    }

    /// After a session or an install: finds a profile for a game without one
    /// (launchers add programs a profile matches on) and writes a profile that
    /// changed since the bottle last applied it. Returns the updated entry
    /// when something changed.
    public func updateProfile(_ entry: LibraryEntry) throws -> LibraryEntry? {
        if entry.record.profile == nil, let found = profiles.match(ProfileQuery(game: entry.game)) {
            return try apply(found, to: entry)
        }
        if entry.profileIsStale, entry.runtime != nil { return try apply(entry.profile, to: entry) }
        return nil
    }
}
