import AppKit
import RiftwayCore
import SwiftUI

/// AppKit owns the lifecycle so document opens from Finder and the Dock arrive
/// in `application(_:open:)` and never spawn extra SwiftUI windows.
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    let model = AppModel()
    let library = LibraryModel()
    let updates = UpdateModel()
    let controllers = ControllerStatus()
    let pad = PadNavigation()
    private var playingMenu: PlayingMenu?
    private var couch: CouchMode?
    private var window: NSWindow?
    private var settingsWindow: NSWindow?
    /// Files that arrive before the window exists (a cold launch from Finder).
    private var early: [URL] = []
    private var launched = false

    func applicationWillFinishLaunching(_ notification: Notification) {
        NSApp.mainMenu = makeMenu()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        let size = NSSize(width: 1040, height: 680), minimum = NSSize(width: 760, height: 480)
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: size),
                              styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                              backing: .buffered, defer: false)
        window.title = "Riftway"
        window.toolbarStyle = .unified
        window.contentMinSize = minimum
        let host = NSHostingController(rootView: LibraryView(model: model, library: library, updates: updates, controllers: controllers, pad: pad)
            .frame(minWidth: minimum.width, minHeight: minimum.height))
        // The window keeps its own size; the library's grid has no ideal width
        // and would shrink it to a sliver.
        host.sizingOptions = []
        // The sidebar's toolbar (Install, search) and each page's title.
        host.sceneBridgingOptions = [.toolbars, .title]
        window.contentViewController = host
        window.setContentSize(size)
        // A new name: the sidebar window wants more room than the old grid's.
        window.setFrameAutosaveName("Main.v2")
        if !window.setFrameUsingName("Main.v2") || window.frame.width < minimum.width || window.frame.height < minimum.height {
            window.setContentSize(size)
            window.center()
        }
        window.isReleasedWhenClosed = false
        _ = AppLanguage.atLaunch
        window.makeKeyAndOrderFront(nil)
        self.window = window
        launched = true
        model.start()
        if !early.isEmpty { model.open(early); early = [] }
        library.rebuildBridgesAfterUpdate()
        updates.start()
        controllers.start()
        let menu = PlayingMenu(library: library, controllers: controllers) { [weak self] in self?.showMain() }
        menu.start()
        playingMenu = menu
        let couch = CouchMode(library: library, controllers: controllers) { [weak self] entry in
            self?.library.requestedPage = entry.id
            self?.showMain()
        }
        self.couch = couch
        pad.window = window
        pad.isPaused = { couch.isOpen }
        pad.openCouchMode = { couch.open() }
        pad.start()
    }

    /// A version downloaded in the background goes in when the player quits.
    func applicationWillTerminate(_ notification: Notification) { updates.installOnQuit() }

    func application(_ application: NSApplication, open urls: [URL]) {
        if launched { model.open(urls); showMain() } else { early.append(contentsOf: urls) }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        if !hasVisibleWindows { showMain() }
        return true
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    @objc func showMain() {
        window?.makeKeyAndOrderFront(nil)
        NSApp.activate()
    }

    @objc func openDocument(_ sender: Any?) {
        showMain()
        model.chooseFiles()
    }

    @objc func showLaunchers(_ sender: Any?) {
        showMain()
        model.requestedSection = .launchers
    }

    @objc func chooseRuntime(_ sender: Any?) {
        showMain()
        library.chooseRuntime()
    }

    @objc func showSettings(_ sender: Any?) {
        if settingsWindow == nil {
            let controller = NSHostingController(rootView: SettingsView(updates: updates, library: library))
            let window = NSWindow(contentViewController: controller)
            window.title = tr("Ajustes")
            window.styleMask = [.titled, .closable]
            window.isReleasedWhenClosed = false
            window.center()
            settingsWindow = window
        }
        settingsWindow?.makeKeyAndOrderFront(nil)
        NSApp.activate()
    }

    @objc func toggleCouchMode(_ sender: Any?) {
        guard let couch else { return }
        couch.isOpen ? couch.close() : couch.open()
    }

    @objc func checkForUpdates(_ sender: Any?) {
        showMain()
        updates.check(manual: true)
    }

    @objc func reportProblem(_ sender: Any?) {
        showMain()
        library.reportsProblem = true
    }

    @objc func showLogs(_ sender: Any?) {
        try? FileManager.default.createDirectory(at: Log.directory, withIntermediateDirectories: true)
        NSWorkspace.shared.open(Log.directory)
    }

    @objc func showAbout(_ sender: Any?) {
        NSApp.orderFrontStandardAboutPanel(options: [.credits: SystemRequirements.credits(runtime: library.runtimes.first?.runtime)])
        NSApp.activate()
    }

    private func makeMenu() -> NSMenu {
        let main = NSMenu()
        let appItem = NSMenuItem()
        let app = NSMenu()
        app.addItem(withTitle: tr("Acerca de Riftway"), action: #selector(showAbout(_:)), keyEquivalent: "")
        app.addItem(withTitle: tr("Buscar actualizaciones…"), action: #selector(checkForUpdates(_:)), keyEquivalent: "")
        app.addItem(.separator())
        app.addItem(withTitle: tr("Ajustes…"), action: #selector(showSettings(_:)), keyEquivalent: ",")
        app.addItem(.separator())
        app.addItem(withTitle: tr("Ocultar Riftway"), action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        app.addItem(withTitle: tr("Salir de Riftway"), action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        appItem.submenu = app
        main.addItem(appItem)

        let fileItem = NSMenuItem()
        let file = NSMenu(title: tr("Archivo"))
        file.addItem(withTitle: tr("Abrir instalador…"), action: #selector(openDocument(_:)), keyEquivalent: "o")
        file.addItem(withTitle: tr("Instalar un launcher…"), action: #selector(showLaunchers(_:)), keyEquivalent: "")
        file.addItem(withTitle: tr("Instalar runtime…"), action: #selector(chooseRuntime(_:)), keyEquivalent: "")
        file.addItem(withTitle: tr("Cerrar ventana"), action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        fileItem.submenu = file
        main.addItem(fileItem)

        let windowItem = NSMenuItem()
        let windows = NSMenu(title: tr("Ventana"))
        windows.addItem(withTitle: tr("Minimizar"), action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
        windows.addItem(withTitle: "Riftway", action: #selector(showMain), keyEquivalent: "0")
        windowItem.submenu = windows
        main.addItem(windowItem)
        NSApp.windowsMenu = windows

        let helpItem = NSMenuItem()
        let help = NSMenu(title: tr("Ayuda"))
        help.addItem(withTitle: tr("Reportar un problema…"), action: #selector(reportProblem(_:)), keyEquivalent: "")
        help.addItem(withTitle: tr("Mostrar los logs de Riftway"), action: #selector(showLogs(_:)), keyEquivalent: "")
        helpItem.submenu = help
        main.addItem(helpItem)
        NSApp.helpMenu = help
        return main
    }
}

/// Developer aid: `Riftway --render-analysis <file> <out.png>` draws the analysis
/// sheet for a file to a PNG, without a window or screen-recording permission.
@MainActor
func renderAnalysis(_ file: String, to output: String) -> Int32 {
    let url = URL(fileURLWithPath: file)
    let report = InstallerAnalyzer.analyze(url)
    let profiles = ProfileStore.standard()
    var pending = PendingFile(url: url, report: report)
    pending.profile = profiles.match(ProfileQuery(report: report, hash: profiles.usesHashes))
    return snapshot(AnyView(AnalysisView(file: pending, remaining: 0, canInstall: true, close: {}, install: { _ in })), to: output)
}

/// Developer aid: `Riftway --render-library <out.png>` draws the main window on
/// the library of $RIFTWAY_HOME (`--render-page <library|playing|launchers|runtimes> <out.png>`
/// on another section; with $RIFTWAY_RENDER_PAD=1, as the controller leaves it:
/// the first cover focused and the hints), and `--render-install <bottle> <out.png>` the result
/// screen for an installed bottle (its discovery against its baseline).
@MainActor
func renderLibrary(to output: String, installedBottle: String? = nil, page: SidebarItem = .library) -> Int32 {
    let library = LibraryModel()
    library.reload()
    let view: AnyView
    if let installedBottle {
        let root = URL(fileURLWithPath: installedBottle, isDirectory: true)
        guard let runtime = library.runtimes.first,
              let baseline = try? PrefixSnapshot.read(from: root.appendingPathComponent(Library.baselineFile)) else { return 1 }
        let report = InstallerAnalyzer.analyze(URL(fileURLWithPath: "/dev/null"))
        let job = InstallJob(installation: Installation(report: report, name: "Digimon SuperRumble", runtime: runtime))
        job.result = InstallDiscovery.discover(prefix: root.appendingPathComponent("prefix"), baseline: baseline, product: "Digimon SuperRumble")
        job.primaryID = job.result.primary?.id
        job.schemes = Set(job.result.protocols.map(\.scheme))
        job.phase = .result
        view = AnyView(InstallView(job: job, library: library))
    } else {
        let pad = PadNavigation()
        if ProcessInfo.processInfo.environment["RIFTWAY_RENDER_PAD"] == "1" { pad.showForRender(focused: library.entries.first?.id) }
        view = AnyView(LibraryView(model: AppModel(), library: library, updates: UpdateModel(), controllers: ControllerStatus(), pad: pad, item: page)
            .frame(width: 1040, height: 680))
    }
    return snapshot(view, to: output)
}

/// Developer aid: `Riftway --render-game <game id> <summary|controls|compatibility|advanced> <out.png>`
/// draws a game's page on one tab.
@MainActor
func renderGame(_ id: String, tab: String, to output: String) -> Int32 {
    let library = LibraryModel()
    library.reload()
    guard library.entries.contains(where: { $0.id == id }) else { return 1 }
    let tabs: [String: GamePage.Tab] = ["summary": .summary, "controls": .controls, "compatibility": .compatibility, "advanced": .advanced]
    let page = NavigationStack { GamePage(id: id, library: library, close: {}, tab: tabs[tab] ?? .summary).background(Theme.canvas) }
    return snapshot(AnyView(page.frame(width: 840, height: 680)), to: output)
}

/// Draws a view with its AppKit controls (ImageRenderer leaves them out) in an
/// offscreen window, without screen-recording permission.
/// `RIFTWAY_RENDER_APPEARANCE=dark` (or `light`) picks the appearance.
@MainActor
func snapshot(_ view: AnyView, to output: String) -> Int32 {
    let host = NSHostingView(rootView: view.background(Color(nsColor: .windowBackgroundColor)))
    let size = host.fittingSize
    host.frame = NSRect(origin: .zero, size: NSSize(width: max(size.width, 100), height: max(size.height, 100)))
    let window = NSWindow(contentRect: host.frame, styleMask: [.borderless], backing: .buffered, defer: false)
    switch ProcessInfo.processInfo.environment["RIFTWAY_RENDER_APPEARANCE"] {
    case "dark": window.appearance = NSAppearance(named: .darkAqua)
    case "light": window.appearance = NSAppearance(named: .aqua)
    default: break
    }
    window.contentView = host
    host.layoutSubtreeIfNeeded()
    // Long enough for the library's icons and covers to load.
    RunLoop.main.run(until: Date().addingTimeInterval(1))
    guard let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { return 1 }
    host.cacheDisplay(in: host.bounds, to: rep)
    guard let png = rep.representation(using: .png, properties: [:]), (try? png.write(to: URL(fileURLWithPath: output))) != nil else { return 1 }
    return 0
}

let arguments = CommandLine.arguments
if let index = arguments.firstIndex(of: "--render-library"), arguments.count > index + 1 {
    exit(MainActor.assumeIsolated { renderLibrary(to: arguments[index + 1]) })
}
if let index = arguments.firstIndex(of: "--render-page"), arguments.count > index + 2 {
    let pages: [String: SidebarItem] = ["library": .library, "playing": .playing, "launchers": .launchers, "runtimes": .runtimes]
    exit(MainActor.assumeIsolated { renderLibrary(to: arguments[index + 2], page: pages[arguments[index + 1]] ?? .library) })
}
if let index = arguments.firstIndex(of: "--render-settings"), arguments.count > index + 1 {
    // `--render-settings <out.png>`: the Settings window on $RIFTWAY_HOME.
    exit(MainActor.assumeIsolated {
        let library = LibraryModel()
        library.reload()
        return snapshot(AnyView(SettingsView(updates: UpdateModel(), library: library)), to: arguments[index + 1])
    })
}
if let index = arguments.firstIndex(of: "--render-game"), arguments.count > index + 3 {
    exit(MainActor.assumeIsolated { renderGame(arguments[index + 1], tab: arguments[index + 2], to: arguments[index + 3]) })
}
if let index = arguments.firstIndex(of: "--render-trouble"), arguments.count > index + 3 {
    // `--render-trouble <game id> <page.png> <report.png>`: what its last log says, on its page, and the report.
    // With --play, it first opens the game (--diagnose: to diagnose it) and waits for it to close.
    exit(MainActor.assumeIsolated {
        let library = LibraryModel()
        library.reload()
        guard let entry = library.entries.first(where: { $0.id == arguments[index + 1] }) else { return 1 }
        if arguments.contains("--play") {
            library.startWatching()
            library.play(entry, diagnosing: arguments.contains("--diagnose"))
            let deadline = Date().addingTimeInterval(120)
            while library.troubles[entry.id] == nil, Date() < deadline { RunLoop.main.run(until: Date().addingTimeInterval(0.2)) }
        } else {
            library.showTroubleForRender(entry)
        }
        let page = NavigationStack { GamePage(id: entry.id, library: library, close: {}, tab: .compatibility).background(Theme.canvas) }
        let status = snapshot(AnyView(page.frame(width: 840, height: 900)), to: arguments[index + 2])
        return status + snapshot(AnyView(ProblemReportView(entry: entry, report: ProblemReport(entry: entry))), to: arguments[index + 3])
    })
}
if let index = arguments.firstIndex(of: "--render-couch"), arguments.count > index + 1 {
    // `--render-couch <out.png> [options]`: the couch mode at 1600×900, with its options open.
    exit(MainActor.assumeIsolated {
        let library = LibraryModel()
        library.reload()
        let couch = CouchMode(library: library, controllers: ControllerStatus()) { _ in }
        if arguments.count > index + 2, arguments[index + 2] == "options" { couch.showOptionsForRender() }
        return snapshot(AnyView(CouchView(mode: couch).frame(width: 1600, height: 900)), to: arguments[index + 1])
    })
}
if let index = arguments.firstIndex(of: "--render-play-settings"), arguments.count > index + 2 {
    exit(MainActor.assumeIsolated {
        let library = LibraryModel()
        library.reload()
        guard let entry = library.entries.first(where: { $0.id == arguments[index + 1] }) else { return 1 }
        return snapshot(AnyView(PlaySettingsView(entry: entry, library: library)), to: arguments[index + 2])
    })
}
if let index = arguments.firstIndex(of: "--render-install"), arguments.count > index + 2 {
    exit(MainActor.assumeIsolated { renderLibrary(to: arguments[index + 2], installedBottle: arguments[index + 1]) })
}
if let index = arguments.firstIndex(of: "--render-controller"), arguments.count > index + 2 {
    exit(MainActor.assumeIsolated {
        let library = LibraryModel()
        library.reload()
        guard let entry = library.entries.first(where: { $0.id == arguments[index + 1] }) else { return 1 }
        return snapshot(AnyView(ControllerEditorView(entry: entry, library: library)), to: arguments[index + 2])
    })
}
if let index = arguments.firstIndex(of: "--render-settings"), arguments.count > index + 1 {
    exit(MainActor.assumeIsolated { snapshot(AnyView(SettingsView(updates: UpdateModel(), library: LibraryModel())), to: arguments[index + 1]) })
}
if let index = arguments.firstIndex(of: "--render-updates"), arguments.count > index + 1 {
    // Checks $RIFTWAY_FEED_URL and draws the update sheet; with --downloading,
    // once a third of the feed's newest runtime is down.
    exit(MainActor.assumeIsolated {
        let updates = UpdateModel()
        updates.check(manual: true)
        let deadline = Date().addingTimeInterval(30)
        while updates.phase == .checking, Date() < deadline { RunLoop.main.run(until: Date().addingTimeInterval(0.1)) }
        if arguments.contains("--downloading"), let runtime = updates.newRuntimes.first {
            updates.installRuntime(runtime) {}
            let deadline = Date().addingTimeInterval(300)
            while (updates.progress[.runtime] ?? 1) < 0.33, Date() < deadline { RunLoop.main.run(until: Date().addingTimeInterval(0.05)) }
        }
        return snapshot(AnyView(UpdateView(updates: updates, library: LibraryModel())), to: arguments[index + 1])
    })
}
if let index = arguments.firstIndex(of: "--render-analysis"), arguments.count > index + 2 {
    exit(MainActor.assumeIsolated { renderAnalysis(arguments[index + 1], to: arguments[index + 2]) })
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.regular)
app.run()
