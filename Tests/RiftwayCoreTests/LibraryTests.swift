import Foundation
import Testing
@testable import RiftwayCore

/// A `.lnk` as Wine's IShellLink writes it: LinkInfo with an ANSI local base
/// path, then Unicode working directory, arguments and icon location.
func makeShortcut(target: String, workingDirectory: String? = nil, arguments: String? = nil, icon: String? = nil) -> Data {
    var data = Data()
    func u16(_ v: Int) { data += [UInt8(v & 0xFF), UInt8(v >> 8 & 0xFF)] }
    func u32(_ v: Int) { for i in 0..<4 { data.append(UInt8(v >> (8 * i) & 0xFF)) } }
    var flags = 0x2 | 0x80  // HasLinkInfo, IsUnicode
    if workingDirectory != nil { flags |= 0x10 }
    if arguments != nil { flags |= 0x20 }
    if icon != nil { flags |= 0x40 }
    u32(0x4C)
    data += ShellLink.clsid
    u32(flags)
    data += Data(count: 0x4C - data.count)  // attributes, times, size, icon index, show, hotkey, reserved
    // LinkInfo: header 0x1C bytes, VolumeID (minimal), LocalBasePath, CommonPathSuffix.
    let volume: [UInt8] = [0x11, 0, 0, 0, 3, 0, 0, 0, 0, 0, 0, 0, 0x10, 0, 0, 0, 0]
    let base = Array(target.utf8) + [0]
    let headerSize = 0x1C
    let volumeOffset = headerSize
    let baseOffset = volumeOffset + volume.count
    let suffixOffset = baseOffset + base.count
    let total = suffixOffset + 1
    u32(total); u32(headerSize); u32(1); u32(volumeOffset); u32(baseOffset); u32(0); u32(suffixOffset)
    data += volume
    data += base
    data.append(0)
    for value in [workingDirectory, arguments, icon] {
        guard let value else { continue }
        let units = Array(value.utf16)
        u16(units.count)
        for unit in units { u16(Int(unit)) }
    }
    u32(0)  // terminal block
    return data
}

@Suite struct ShellLinkTests {
    @Test func readsWineShortcuts() throws {
        let data = makeShortcut(target: #"C:\Games\Game\Game.exe"#, workingDirectory: #"C:\Games\Game"#, arguments: "-dx11",
                                icon: #"C:\Games\Game\Game.ico"#)
        let link = try ShellLink(data: data)
        #expect(link.target == #"C:\Games\Game\Game.exe"#)
        #expect(link.workingDirectory == #"C:\Games\Game"#)
        #expect(link.arguments == "-dx11")
        #expect(link.iconLocation == #"C:\Games\Game\Game.ico"#)
    }

    @Test func rejectsOtherFiles() {
        #expect(throws: ShellLink.ParseError.notAShortcut) { try ShellLink(data: Data("[InternetShortcut]\n".utf8)) }
        #expect(throws: ShellLink.ParseError.notAShortcut) { try ShellLink(data: Data()) }
    }
}

@Suite struct RegistryDwordTests {
    @Test func urlProtocolMarkerOfAnyType() {
        // Steam writes the marker as an empty REG_SZ in hex form.
        let steam = WineRegistry(text: #"""
        [Software\\Classes\\steam] 1
        @="URL:steam protocol"
        "URL Protocol"=hex(1):

        [Software\\Classes\\steam\\Shell\\Open\\Command] 1
        @="\"C:\\Program Files (x86)\\Steam\\steam.exe\" -- \"%1\""
        """#)
        #expect(steam.hasValue("url protocol", at: #"Software\Classes\steam"#))
        let found = URLProtocolRegistration.discover(system: nil, user: steam)
        #expect(found.map(\.scheme) == ["steam"])
        #expect(found.first?.windowsExecutable == #"C:\Program Files (x86)\Steam\steam.exe"#)
    }

    @Test func readsDwords() {
        let reg = WineRegistry(text: systemReg)
        #expect(reg.dword("Count", at: #"Software\Classes\other"#) == 1)
        #expect(reg.dword("Name", at: #"Software\Classes\other"#) == nil)
    }
}

/// A fake bottle: `<root>/prefix` with hives and files.
struct FakePrefix {
    let root: URL
    var prefix: URL { root.appendingPathComponent("prefix") }
    var driveC: URL { prefix.appendingPathComponent("drive_c") }

    init() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("riftway-test-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root.appendingPathComponent("prefix/drive_c/windows"), withIntermediateDirectories: true)
        try hives(system: "", user: "")
    }

    func hives(system: String, user: String) throws {
        try Data(("WINE REGISTRY Version 2\n\n[Software\\\\Microsoft\\\\Windows] 1\n" + system).utf8).write(to: prefix.appendingPathComponent("system.reg"))
        try Data(("WINE REGISTRY Version 2\n\n[Software\\\\Wine] 1\n" + user).utf8).write(to: prefix.appendingPathComponent("user.reg"))
    }

    func file(_ relative: String, _ data: Data) throws {
        let url = driveC.appendingPathComponent(relative)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: url)
    }

    func remove() { try? FileManager.default.removeItem(at: root) }
}

let installedSystemReg = #"""
[Software\\Classes\\gameopen] 1
"URL Protocol"=""

[Software\\Classes\\gameopen\\shell\\open\\command] 1
@="\"C:\\Games\\Game\\Launcher.exe\" \"%1\""

[Software\\Classes\\.gamesave] 1
@="GameSave"

[Software\\Wow6432Node\\Microsoft\\Windows\\CurrentVersion\\Uninstall\\Game] 1
"DisplayName"="The Game"
"Publisher"="Studio"
"UninstallString"="C:\\Games\\Game\\uninst.exe"

[System\\CurrentControlSet\\Services\\gamekd] 1
"ImagePath"="\\??\\C:\\Games\\Game\\gamekd.sys"
"Type"=dword:00000001

[System\\CurrentControlSet\\Services\\gamesvc] 1
"Type"=dword:00000010
"""#

@Suite struct DiscoveryTests {
    @Test func findsWhatAnInstallerLeft() throws {
        let fake = try FakePrefix()
        defer { fake.remove() }
        try fake.file("windows/system32/notepad.exe", Data(count: 10))
        try fake.file("users/crossover/AppData/Local/Temp/setup.tmp", Data(count: 10))
        let baseline = PrefixSnapshot.capture(prefix: fake.prefix)
        #expect(baseline.files.isEmpty)  // windows/ and Temp are not tracked

        try fake.hives(system: installedSystemReg, user: "")
        try fake.file("Games/Game/Game.exe", Data(count: 4000))
        try fake.file("Games/Game/Launcher.exe", Data(count: 2000))
        try fake.file("Games/Game/uninst.exe", Data(count: 9000))
        try fake.file("Games/Game/gamekd.sys", Data(count: 100))
        try fake.file("Games/Game/Site.url", Data("[InternetShortcut]\r\nURL=https://game.example/\r\n".utf8))
        let menu = "ProgramData/Microsoft/Windows/Start Menu/Programs/The Game/"
        try fake.file(menu + "The Game.lnk", makeShortcut(target: #"C:\Games\Game\Launcher.exe"#, arguments: "-launcher"))
        try fake.file(menu + "Uninstall.lnk", makeShortcut(target: #"C:\Games\Game\uninst.exe"#))
        try fake.file(menu + "Website.lnk", makeShortcut(target: #"C:\Games\Game\Site.url"#))
        try fake.file("users/crossover/Desktop/Game Direct.lnk", makeShortcut(target: #"C:\Games\Game\Game.exe"#))
        try fake.file("users/crossover/Desktop/Play Online.lnk", makeShortcut(target: #"C:\Games\Game\Site.url"#))

        let result = InstallDiscovery.discover(prefix: fake.prefix, baseline: baseline, product: "The Game")
        #expect(result.programs.map(\.name) == ["Game Direct", "Play Online", "The Game"])
        #expect(result.programs[1].target == .web(url: "https://game.example/"))
        #expect(result.primary?.name == "The Game")
        #expect(result.primary?.target == .executable(path: #"C:\Games\Game\Launcher.exe"#, arguments: "-launcher"))
        #expect(result.uninstall.map(\.displayName) == ["The Game"])
        #expect(result.protocols.map(\.scheme) == ["gameopen"])
        #expect(result.associations == [".gamesave"])
        #expect(result.drivers.map(\.name) == ["gamekd"])  // the .sys on disk is the same driver
        #expect(result.executables.first == #"C:\Games\Game\Game.exe"#)  // largest, uninstaller excluded
    }

    @Test func primaryFallsBackToTheLargestProgram() throws {
        let fake = try FakePrefix()
        defer { fake.remove() }
        let baseline = PrefixSnapshot.capture(prefix: fake.prefix)
        try fake.file("Games/Tool/small.exe", Data(count: 10))
        try fake.file("Games/Tool/Tool.exe", Data(count: 500))
        try fake.file("Games/Tool/vc_redist.x64.exe", Data(count: 5000))
        let result = InstallDiscovery.discover(prefix: fake.prefix, baseline: baseline, product: nil)
        #expect(result.programs.isEmpty)
        #expect(result.primary?.target == .executable(path: #"C:\Games\Tool\Tool.exe"#, arguments: nil))
        #expect(!result.isEmpty)
    }

    @Test func expandsShortcutVariables() throws {
        let fake = try FakePrefix()
        defer { fake.remove() }
        try FileManager.default.createDirectory(at: fake.driveC.appendingPathComponent("users/player"), withIntermediateDirectories: true)
        #expect(InstallDiscovery.expand(#"%ProgramFiles(x86)%\Game\Game.exe"#, driveC: fake.driveC) == #"C:\Program Files (x86)\Game\Game.exe"#)
        #expect(InstallDiscovery.expand(#"%APPDATA%\Game\Game.exe"#, driveC: fake.driveC) == #"C:\users\player\AppData\Roaming\Game\Game.exe"#)
    }
}

@Suite struct LibraryModelTests {
    @Test func mergeOnlyAdds() {
        let first = DiscoveredProgram(name: "Launcher", target: .executable(path: #"C:\G\L.exe"#, arguments: nil),
                                      workingDirectory: nil, iconLocation: nil, iconIndex: 0, shortcut: "a.lnk")
        let second = DiscoveredProgram(name: "Game", target: .executable(path: #"C:\G\G.exe"#, arguments: nil),
                                       workingDirectory: nil, iconLocation: nil, iconIndex: 0, shortcut: "b.lnk")
        var game = Game(id: "g", name: "G", primary: first, programs: [first], schemes: ["one"])
        var result = InstallResult()
        result.programs = [second]
        result.primary = second
        result.protocols = [URLProtocolRegistration(scheme: "two", command: #""C:\G\L.exe" "%1""#, hive: .machine)]
        result.uninstall = [UninstallEntry(key: "x", displayName: "Wine Gecko (32-bit)"), UninstallEntry(key: "g", displayName: "G")]
        game.merge(result)
        #expect(game.programs.map(\.name) == ["Launcher", "Game"])
        #expect(game.primary == first)  // the player's choice stays
        #expect(game.schemes == ["one", "two"])
        #expect(game.uninstall?.displayName == "G")  // Wine's own components are not the game
    }

    @Test func runtimesNewestFirstAndFreshBottleFolders() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("riftway-home-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let home = RiftwayHome(root: root, bridges: root.appendingPathComponent("Bridges"))
        for version in ["rw-0.1.9", "rw-0.1.10", "rw-0.1.2"] {
            let bin = home.runtimes.appendingPathComponent(version + "/bin")
            try FileManager.default.createDirectory(at: bin, withIntermediateDirectories: true)
            FileManager.default.createFile(atPath: bin.appendingPathComponent("wine").path, contents: Data(), attributes: [.posixPermissions: 0o755])
        }
        #expect(home.installedRuntimes().map(\.version) == ["rw-0.1.10", "rw-0.1.9", "rw-0.1.2"])
        let first = home.newBottleRoot(for: "Digimon SuperRumble")
        #expect(first.lastPathComponent == "digimon-superrumble")
        try FileManager.default.createDirectory(at: first, withIntermediateDirectories: true)
        #expect(home.newBottleRoot(for: "Digimon SuperRumble").lastPathComponent == "digimon-superrumble-2")
    }

    @Test func aBottleMovesToAnotherInstalledRuntime() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("riftway-move-\(UUID().uuidString)")
        defer { try? fm.removeItem(at: root) }
        let home = RiftwayHome(root: root, bridges: root.appendingPathComponent("Bridges"))
        for version in ["rw-0.1.16", "rw-0.1.17"] {
            let bin = home.runtimes.appendingPathComponent(version + "/bin")
            try fm.createDirectory(at: bin, withIntermediateDirectories: true)
            fm.createFile(atPath: bin.appendingPathComponent("wine").path, contents: Data(), attributes: [.posixPermissions: 0o755])
        }
        let library = Library(home: home)
        let bottle = home.bottles.appendingPathComponent("game")
        let devices = bottle.appendingPathComponent("prefix/dosdevices")
        try fm.createDirectory(at: devices, withIntermediateDirectories: true)
        let old = home.runtimes.appendingPathComponent("rw-0.1.16").path + "/share/wine"
        try fm.createSymbolicLink(atPath: devices.appendingPathComponent("r:").path, withDestinationPath: old)
        var options = GameOptions()
        options.diagnostics = true
        try library.save(Game(id: "game", name: "Game"), in: bottle)
        try library.save(BottleRecord(name: "Game", runtimeVersion: "rw-0.1.16", created: Date(), options: options), in: bottle)
        let entry = try #require(library.entry(at: bottle))

        #expect(throws: Library.RuntimeChangeError.notInstalled("rw-9")) { try library.move(entry, toRuntime: "rw-9") }
        #expect(library.current(entry)?.record.runtimeVersion == "rw-0.1.16")

        let moved = try library.move(entry, toRuntime: "rw-0.1.17")
        #expect(moved.record.runtimeVersion == "rw-0.1.17")
        #expect(moved.runtime?.root == home.runtimes.appendingPathComponent("rw-0.1.17").path)
        #expect(moved.record.options.diagnostics)  // the player's options stay
        #expect(try fm.destinationOfSymbolicLink(atPath: devices.appendingPathComponent("r:").path)
                == home.runtimes.appendingPathComponent("rw-0.1.17").path + "/share/wine")
    }

    @Test func bottlesFollowTheNewestReleaseAndUnusedRuntimesGo() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("riftway-follow-\(UUID().uuidString)")
        defer { try? fm.removeItem(at: root) }
        let home = RiftwayHome(root: root, bridges: root.appendingPathComponent("Bridges"))
        func install(_ version: String) throws {
            let bin = home.runtimes.appendingPathComponent(version + "/bin")
            try fm.createDirectory(at: bin, withIntermediateDirectories: true)
            fm.createFile(atPath: bin.appendingPathComponent("wine").path, contents: Data(), attributes: [.posixPermissions: 0o755])
        }
        for version in ["rw-0.1.14", "rw-0.1.16", "rw-0.1.17", "rw-0.1.18", "rw-0.1.19-spike", "rw-0.1.10"] { try install(version) }
        let library = Library(home: home)
        func bottle(_ id: String, on version: String, follows: Bool?) throws -> LibraryEntry {
            let folder = home.bottles.appendingPathComponent(id)
            try fm.createDirectory(at: folder.appendingPathComponent("prefix/dosdevices"), withIntermediateDirectories: true)
            try library.save(Game(id: id, name: id), in: folder)
            try library.save(BottleRecord(name: id, runtimeVersion: version, created: Date(), options: GameOptions(),
                                          followsNewestRuntime: follows), in: folder)
            return try #require(library.entry(at: folder))
        }
        let old = try bottle("old", on: "rw-0.1.14", follows: nil)
        let pinned = try bottle("pinned", on: "rw-0.1.16", follows: false)
        let following = try bottle("following", on: "rw-0.1.17", follows: true)
        let ahead = try bottle("ahead", on: "rw-0.1.19-spike", follows: true)

        // A test build is never the newest a bottle follows, nor moves one back.
        #expect(library.newestRuntime(for: following, undecided: false) == "rw-0.1.18")
        #expect(library.newestRuntime(for: ahead, undecided: false) == nil)
        #expect(library.newestRuntime(for: pinned, undecided: true) == nil)
        // A bottle from before the question follows the player's answer.
        #expect(library.newestRuntime(for: old, undecided: false) == nil)
        #expect(library.newestRuntime(for: old, undecided: true) == "rw-0.1.18")

        // Unused: not the newest two releases, not a test build, not one in use.
        #expect(library.unusedRuntimes() == ["rw-0.1.10"])
        let moved = try library.move(following, toRuntime: "rw-0.1.18")
        #expect(moved.record.followsNewestRuntime == true)
        #expect(library.unusedRuntimes() == ["rw-0.1.10"])  // rw-0.1.17 stays: the one to go back to
        #expect(try library.move(moved, toRuntime: "rw-0.1.17", followsNewest: false).record.followsNewestRuntime == false)

        // Records from 0.1.4 have no answer.
        let json = #"{"name":"g","runtimeVersion":"rw-0.1.14","created":"2026-12-01T00:00:00Z","options":{}}"#
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        #expect(try decoder.decode(BottleRecord.self, from: Data(json.utf8)).followsNewestRuntime == nil)
    }

    @Test func bridgeConfigReadsOlderFilesAndOnlyOpensWebPages() throws {
        let old = #"{"displayName":"G","bundleIdentifier":"com.riftway.shim.g","schemes":["g"],"bottle":{"name":"g","prefix":"/p","backend":{"wine":{"wine":"/w"}}}}"#
        var config = try JSONDecoder().decode(ShimConfig.self, from: Data(old.utf8))
        #expect(config.program == nil && config.webPage == nil && !config.wineLog)
        config.webPage = "https://game.example/"
        #expect(config.webPageURL?.host == "game.example")
        config.webPage = "file:///etc/passwd"
        #expect(config.webPageURL == nil)
        #expect(ShimBundle.infoPlist(for: ShimConfig(displayName: "G", bottle: config.bottle, schemes: []), hasIcon: false)["CFBundleURLTypes"] == nil)
    }

    @Test func diagnosticModeLogsWithoutCommandLines() {
        var options = GameOptions()
        options.diagnostics = true
        let env = RuntimeEnvironment.make(runtime: WineRuntime(root: "/RT"), bottleRoot: URL(fileURLWithPath: "/B"),
                                          prefix: URL(fileURLWithPath: "/B/prefix"), options: options)
        #expect(env["WINEDEBUG"] == RuntimeEnvironment.diagnosticChannels)
        #expect(!(env["WINEDEBUG"] ?? "").contains("relay") && !(env["WINEDEBUG"] ?? "").contains("process"))
        #expect(env["DXMT_LOG_PATH"] == nil)
    }
}

@Suite struct CustomLaunchTests {
    @Test func secretsArePrivateFiles() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("riftway-secrets-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = SecretStore(directory: directory)
        #expect(try store.read(account: "game:g") == nil)
        try store.save("dsropen:a;b;c", account: "game:g")
        try store.save("dsropen:d;e;f", account: "game:g")  // replaces
        #expect(try store.read(account: "game:g") == "dsropen:d;e;f")
        let file = store.file(for: "game:g")
        #expect(file.lastPathComponent == "game-g.link")
        #expect((try FileManager.default.attributesOfItem(atPath: file.path)[.posixPermissions] as? Int) == 0o600)
        #expect((try FileManager.default.attributesOfItem(atPath: directory.path)[.posixPermissions] as? Int) == 0o700)
        #expect(store.file(for: "../../x").lastPathComponent == "------x.link")
        try store.delete(account: "game:g")
        #expect(try store.read(account: "game:g") == nil)
    }

    @Test func rediscoveryKeepsChangesMadeDuringTheSession() throws {
        let fake = try FakePrefix()
        defer { fake.remove() }
        let home = RiftwayHome(root: fake.root.appendingPathComponent("home"), bridges: fake.root.appendingPathComponent("bridges"))
        let library = Library(home: home)
        let root = home.bottles.appendingPathComponent("g")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try FileManager.default.moveItem(at: fake.prefix, to: root.appendingPathComponent("prefix"))
        try PrefixSnapshot.capture(prefix: root.appendingPathComponent("prefix")).write(to: root.appendingPathComponent(Library.baselineFile))
        try library.save(BottleRecord(name: "G", runtimeVersion: "rw-1", created: Date(), options: GameOptions()), in: root)
        try library.save(Game(id: "g", name: "G", schemes: ["gameopen"]), in: root)
        let stale = try #require(library.entry(at: root))

        // While the game runs, the player changes what Play starts.
        var changed = stale.game
        changed.customLaunch = .command(path: #"C:\G\G.exe"#, arguments: "-flag")
        try library.save(changed, in: root)

        _ = try library.rediscover(stale)
        #expect(library.entry(at: root)?.game.customLaunch == .command(path: #"C:\G\G.exe"#, arguments: "-flag"))
    }

    @Test func theInterfaceSizeReachesTheProgramsBesideTheLauncher() throws {
        let fake = try FakePrefix()
        defer { fake.remove() }
        let home = RiftwayHome(root: fake.root.appendingPathComponent("home"), bridges: fake.root.appendingPathComponent("bridges"))
        let library = Library(home: home)
        let root = home.bottles.appendingPathComponent("g")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try FileManager.default.moveItem(at: fake.prefix, to: root.appendingPathComponent("prefix"))
        let folder = root.appendingPathComponent("prefix/drive_c/Games/G")
        try FileManager.default.createDirectory(at: folder.appendingPathComponent("Python"), withIntermediateDirectories: true)
        for file in ["g_launcher.exe", "Window.exe", "unins000.exe", "notes.txt", "Python/python.exe"] {
            FileManager.default.createFile(atPath: folder.appendingPathComponent(file).path, contents: Data())
        }
        try library.save(BottleRecord(name: "G", runtimeVersion: "rw-1", created: Date(), options: GameOptions()), in: root)
        try library.save(Game(id: "g", name: "G", primary: .executable(#"C:\Games\G\g_launcher.exe"#),
                              programs: [.executable(#"C:\Games\G\Python\python.exe"#)]), in: root)
        let entry = try #require(library.entry(at: root))
        // The launcher's own window comes from Window.exe; no uninstaller, no subfolders.
        #expect(entry.interfacePrograms == ["g_launcher.exe", "Window.exe"])
        #expect(entry.interfaceCandidates == ["g_launcher.exe", "Window.exe", "python.exe"])

        // The player's list is the one that counts, also without a program of the folder.
        var record = entry.record
        record.options.appDPI = (192, ["g_launcher.exe", "Other.exe"])
        try library.save(record, in: root)
        let chosen = try #require(library.entry(at: root))
        #expect(chosen.interfacePrograms == ["g_launcher.exe", "Other.exe"])
        #expect(chosen.interfaceCandidates == ["g_launcher.exe", "Other.exe", "Window.exe", "python.exe"])

        // A window drawn with Edge WebView2 from a subfolder: its program and Edge's
        // count too, also in a bottle whose size was chosen before (0.1.1 and older).
        let web = folder.appendingPathComponent("Web")
        try FileManager.default.createDirectory(at: web, withIntermediateDirectories: true)
        for file in ["Web.exe", "WebView2Loader.dll"] {
            FileManager.default.createFile(atPath: web.appendingPathComponent(file).path, contents: Data())
        }
        let wine = home.runtimes.appendingPathComponent("rw-1/bin")
        try FileManager.default.createDirectory(at: wine, withIntermediateDirectories: true)
        FileManager.default.createFile(atPath: wine.appendingPathComponent("wine").path, contents: Data(), attributes: [.posixPermissions: 0o755])
        let all = ["g_launcher.exe", "Window.exe", "Web.exe", "msedgewebview2.exe"]
        record.options.appDPI = (192, ["g_launcher.exe", "Window.exe"])
        try library.save(record, in: root)
        let old = try #require(library.entry(at: root))
        #expect(old.interfacePrograms == all)
        #expect(old.setup?.options.appDPI?.programs == all)
        record.options.appDPI = (192, ["g_launcher.exe"])
        try library.save(record, in: root)
        #expect(try #require(library.entry(at: root)).setup?.options.appDPI?.programs == ["g_launcher.exe"])
    }

    @Test func linksMustUseTheGamesSchemeAndCommandsRun() throws {
        let fake = try FakePrefix()
        defer { fake.remove() }
        let home = RiftwayHome(root: fake.root.appendingPathComponent("home"), bridges: fake.root.appendingPathComponent("bridges"))
        let library = Library(home: home)
        let root = home.bottles.appendingPathComponent("g")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try FileManager.default.moveItem(at: fake.prefix, to: root.appendingPathComponent("prefix"))
        let wine = home.runtimes.appendingPathComponent("rw-1/bin")
        try FileManager.default.createDirectory(at: wine, withIntermediateDirectories: true)
        FileManager.default.createFile(atPath: wine.appendingPathComponent("wine").path, contents: Data(), attributes: [.posixPermissions: 0o755])
        try library.save(BottleRecord(name: "G", runtimeVersion: "rw-1", created: Date(), options: GameOptions()), in: root)
        try library.save(Game(id: "g", name: "G", schemes: ["gameopen"]), in: root)
        let file = root.appendingPathComponent("prefix/drive_c/Games/G/G.exe")
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        FileManager.default.createFile(atPath: file.path, contents: Data())

        let entry = try #require(library.entry(at: root))
        #expect(throws: BridgeError.self) {
            _ = try GameLauncher.setCustomLaunch(.link(scheme: "gameopen"), link: "otherscheme:token", for: entry, library: library)
        }
        #expect(library.entry(at: root)?.game.customLaunch == nil)

        // A link mode with nothing remembered yet falls back to the primary
        // program (none here); a remembered link goes to the bottle as is.
        let launcher = root.appendingPathComponent("prefix/drive_c/Games/G/Launcher.exe")
        try FileManager.default.createDirectory(at: launcher.deletingLastPathComponent(), withIntermediateDirectories: true)
        FileManager.default.createFile(atPath: launcher.path, contents: Data())
        try Data(("WINE REGISTRY Version 2\n\n" + installedSystemReg.replacingOccurrences(of: "\\\\Games\\\\Game\\\\Launcher.exe",
                                                                                         with: "\\\\Games\\\\G\\\\Launcher.exe")).utf8)
            .write(to: root.appendingPathComponent("prefix/system.reg"))
        _ = try GameLauncher.setCustomLaunch(.link(scheme: "gameopen"), for: entry, library: library)
        #expect(throws: GameLauncher.Failure.noProgram) { try GameLauncher.action(for: library.entry(at: root)!) }
        try library.entry(at: root)!.secrets.save("gameopen:token;me@example.com", account: "game:g")
        guard case .wine(let linkPlan, _) = try GameLauncher.action(for: library.entry(at: root)!) else { Issue.record("expected wine"); return }
        #expect(linkPlan.arguments.last == "gameopen:token;me@example.com")
        #expect(FileManager.default.fileExists(atPath: home.root.appendingPathComponent("Secrets/game-g.link").path))

        // Uninstallers: a program of the bottle, or a Windows command through wine.
        var withUninstaller = library.entry(at: root)!.game
        withUninstaller.uninstall = UninstallEntry(key: "g", uninstallString: #""C:\Games\G\G.exe" /uninstall"#)
        try library.save(withUninstaller, in: root)
        let exePlan = try GameLauncher.uninstallPlan(for: library.entry(at: root)!)
        #expect(exePlan.arguments.first?.hasSuffix("drive_c/Games/G/G.exe") == true && exePlan.arguments.last == "/uninstall")
        withUninstaller.uninstall?.uninstallString = "MsiExec.exe /X{AA28AA7D-CA50-44EB-AF34-7F99E4662CF1}"
        try library.save(withUninstaller, in: root)
        let msiPlan = try GameLauncher.uninstallPlan(for: library.entry(at: root)!)
        #expect(msiPlan.executable.hasSuffix("/bin/wine") && msiPlan.arguments == ["MsiExec.exe", "/X{AA28AA7D-CA50-44EB-AF34-7F99E4662CF1}"])
        #expect(!GameLauncher.primaryIsMissing(library.entry(at: root)!))  // the custom link has no program to miss

        let game = try GameLauncher.setCustomLaunch(.command(path: #"C:\Games\G\G.exe"#, arguments: "-dx11 \"two words\""),
                                                    for: entry, library: library)
        #expect(game.customLaunch == .command(path: #"C:\Games\G\G.exe"#, arguments: "-dx11 \"two words\""))
        let updated = try #require(library.entry(at: root))
        guard case .wine(let plan, _) = try GameLauncher.action(for: updated) else { Issue.record("expected wine"); return }
        #expect(plan.arguments.suffix(2) == ["-dx11", "two words"])
        #expect(plan.arguments.first?.hasSuffix("drive_c/Games/G/G.exe") == true)
    }
}

@Suite struct PortableTests {
    @Test func copiesTheProgramsFolderButNeverTheUsersFolders() {
        let home = FileManager.default.homeDirectoryForCurrentUser
        let loose = home.appendingPathComponent("Downloads/tool.exe")
        #expect(Installation.portableSource(for: loose) == (loose, false))
        #expect(Installation.portableSource(for: home.appendingPathComponent("game.exe")).wholeFolder == false)
        #expect(Installation.portableSource(for: URL(fileURLWithPath: "/Volumes/USB/game.exe")).wholeFolder == false)
        let game = home.appendingPathComponent("Downloads/Cool Game/bin/game.exe")
        #expect(Installation.portableSource(for: game) == (game.deletingLastPathComponent(), true))
    }

    @Test func folderNamesAreWindowsSafe() {
        #expect(Installation.safeFolderName("Game: Remastered?") == "Game_ Remastered_")
        #expect(Installation.safeFolderName(" .. ") == "Program")
    }
}
