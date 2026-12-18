import AppKit
import Observation
import RiftwayCore

/// Update checks against the signed release feed (PRD-06 R5, R6, R9): at
/// most once a day when automatic checks are on, or from the menu. Profiles
/// install silently. A new app downloads in the background and goes in when
/// the player quits (or is offered in a sheet, if they turned that off); a
/// new runtime, hundreds of MB, is always offered.
@MainActor @Observable
final class UpdateModel {
    enum Phase: Equatable {
        case idle
        case checking
        /// Something to offer: the app, runtimes, or both.
        case available
        case installing(Item, version: String, size: Int64)
        case upToDate
        case failed(String)
    }

    enum Item: Hashable { case app, runtime }

    var phase: Phase = .idle
    /// How far each download is (0…1); at 1 it is being checked and unpacked.
    private(set) var progress: [Item: Double] = [:]
    var showsSheet = false
    private(set) var manifest: ReleaseManifest?
    let feedURL = Updater.configuredFeedURL
    private let log = Log()
    static let automaticKey = "automaticUpdateChecks"
    static let installsKey = "automaticUpdateInstalls"

    struct StagedApp: Equatable {
        let version: String
        let bundle: URL
    }

    /// A new version downloaded, checked and waiting for Riftway to quit.
    private(set) var ready: StagedApp?
    @ObservationIgnored private var staging: (version: String, task: Task<StagedApp, any Error>)?
    /// A version that failed its checks: it is not downloaded again by itself.
    @ObservationIgnored private var refused: String?
    @ObservationIgnored private var timer: Timer?
    /// The swap is under way: quitting must not start another.
    @ObservationIgnored private var isApplying = false
    /// A runtime download asked for before the feed was read: it starts when
    /// the check ends.
    @ObservationIgnored private var runtimeWanted: (() -> Void)?

    /// Checks run only when a release location is configured; the player can
    /// turn automatic checks off (the only connections Riftway makes, R9).
    var automatic: Bool {
        get { UserDefaults.standard.object(forKey: Self.automaticKey) as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: Self.automaticKey) }
    }

    /// Whether new versions download and install by themselves.
    var installsAutomatically: Bool {
        get { UserDefaults.standard.object(forKey: Self.installsKey) as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: Self.installsKey) }
    }

    var updater: Updater? { feedURL.map { Updater(feedURL: $0) } }

    var newApp: ReleaseManifest.AppRelease? {
        guard let app = manifest?.app, VersionNumber.isNewer(app.version, than: Riftway.version),
              VersionNumber.macOS(meets: app.minimumMacOS) else { return nil }
        return app
    }

    var newRuntimes: [ReleaseManifest.RuntimeRelease] {
        guard let manifest, let updater else { return [] }
        return updater.newRuntimes(in: manifest)
    }

    var lastCheck: Date? { updater?.state.lastCheck }

    /// Riftway can stay open for days: look every hour whether a check is due.
    func start() {
        checkIfDue()
        timer = Timer.scheduledTimer(withTimeInterval: 3600, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.checkIfDue() }
        }
    }

    func checkIfDue() {
        guard automatic, let updater else { return }
        if updater.isCheckDue { check(manual: false) } else { downloadInBackground() }
    }

    func check(manual: Bool) {
        guard let updater else {
            if manual { phase = .failed(tr("Esta versión de Riftway no tiene configurado dónde buscar actualizaciones.")); showsSheet = true }
            return
        }
        if phase == .checking { return }
        if case .installing = phase { return }
        phase = .checking
        if manual { showsSheet = true }
        Task {
            do {
                let manifest = try await updater.check()
                self.manifest = manifest
                let count = try await Task.detached { try updater.install(profiles: manifest.profiles) }.value
                log.write("update: feed of \(manifest.generated), \(count) profiles" + (manifest.app.map { ", app \($0.version)" } ?? ""))
                if let done = runtimeWanted {
                    runtimeWanted = nil
                    if let release = newRuntimes.first {
                        installRuntime(release, then: done)
                    } else {
                        phase = .failed(tr("No hay un runtime nuevo para esta Mac en las versiones publicadas."))
                    }
                    return
                }
                if newApp != nil || !newRuntimes.isEmpty {
                    phase = .available
                    let silent = newApp == nil || (installsAutomatically && Updater.canReplaceApp)
                    if !newRuntimes.isEmpty || !silent { showsSheet = true }
                    downloadInBackground()
                } else {
                    phase = .upToDate
                }
            } catch Updater.Failure.download(_, status: 404) {
                runtimeWanted = nil
                // The feed's address has no release yet.
                log.write("update: no release published yet")
                phase = .failed(tr("Todavía no hay versiones publicadas."))
            } catch {
                runtimeWanted = nil
                log.write("update: check failed: \(error)")
                phase = .failed("\(error)")
            }
        }
    }

    /// Downloads and checks the new app without interrupting the player. A
    /// failed download is tried again later; a download that fails its checks is
    /// shown once and left alone.
    private func downloadInBackground() {
        guard automatic, installsAutomatically, Updater.canReplaceApp, let release = newApp, let current = Updater.appBundle,
              ready?.version != release.version, refused != release.version, staging == nil else { return }
        Task {
            do {
                _ = try await stage(release, replacing: current)
                log.write("update: Riftway \(release.version) ready; it goes in when Riftway quits")
            } catch {
                log.write("update: could not prepare Riftway \(release.version): \(error)")
                guard let failure = error as? Updater.Failure else { return }
                if case .download = failure { return }
                refused = release.version
                phase = .failed("\(error)")
                showsSheet = true
            }
        }
    }

    /// One download per version, whoever asks for it first.
    private func stage(_ release: ReleaseManifest.AppRelease, replacing current: URL) async throws -> StagedApp {
        if let ready, ready.version == release.version, isIntact(ready) { return ready }
        if let staging, staging.version == release.version { return try await staging.task.value }
        guard let updater else { throw CancellationError() }
        let report = follow(.app)
        let task = Task { StagedApp(version: release.version, bundle: try await updater.stage(app: release, replacing: current, progress: report)) }
        staging = (release.version, task)
        defer { staging = nil; progress[.app] = nil }
        let staged = try await task.value
        if let ready { try? FileManager.default.removeItem(at: ready.bundle.deletingLastPathComponent()) }
        ready = staged
        return staged
    }

    /// Starts an item's progress at 0 and returns what keeps it up to date.
    private func follow(_ item: Item) -> @Sendable (Double) -> Void {
        progress[item] = 0
        return { [weak self] fraction in
            Task { @MainActor in
                // Late or out of order: never backwards, nor after it ended.
                if let self, let known = self.progress[item], fraction > known { self.progress[item] = fraction }
            }
        }
    }

    /// The staged app waits in a temporary folder, which macOS can clean up.
    private func isIntact(_ staged: StagedApp) -> Bool {
        guard let current = Updater.appBundle else { return false }
        return (try? Updater.check(staged: staged.bundle, against: current, version: staged.version)) != nil
    }

    /// Starts the staged app's helper, which swaps the bundles once this process
    /// is gone. Nothing changes if any step fails.
    private func apply(_ staged: StagedApp, reopen: Bool) throws {
        guard let current = Updater.appBundle else { return }
        try Updater.launchApply(staged: staged.bundle, target: current, open: reopen)
        isApplying = true
        log.write("update: quitting to install Riftway \(staged.version)")
    }

    /// The player quit: the version that was waiting goes in, without reopening.
    func installOnQuit() {
        guard !isApplying, let ready, installsAutomatically else { return }
        guard isIntact(ready) else { return log.write("update: the staged Riftway \(ready.version) is gone; it will be downloaded again") }
        do { try apply(ready, reopen: false) } catch { log.write("update: could not install Riftway \(ready.version): \(error)") }
    }

    /// Quits and opens Riftway again, through the update if one is waiting.
    func relaunch() {
        guard let current = Updater.appBundle else { return }
        do {
            if let ready, isIntact(ready) {
                try apply(ready, reopen: true)
            } else {
                let process = Process()
                process.executableURL = URL(fileURLWithPath: "/bin/sh")
                process.arguments = ["-c", "while kill -0 \"$0\" 2>/dev/null; do sleep 0.2; done; exec /usr/bin/open \"$1\"",
                                     String(ProcessInfo.processInfo.processIdentifier), current.path]
                try process.run()
                isApplying = true
            }
            quit()
        } catch {
            phase = .failed("\(error)")
            showsSheet = true
        }
    }

    /// macOS refuses to quit an app while one of its sheets is open, and the
    /// install button is in one.
    private func quit() {
        showsSheet = false
        for window in NSApp.windows { window.preventsApplicationTerminationWhenModal = false }
        NSApp.terminate(nil)
    }

    /// The sheet's button: download if needed, then quit, swap and reopen.
    func installApp(_ release: ReleaseManifest.AppRelease) {
        guard let current = Updater.appBundle else {
            phase = .failed(tr("Riftway no está corriendo desde su app (Riftway.app); actualízalo compilando desde el código."))
            return
        }
        phase = .installing(.app, version: release.version, size: release.download.size)
        Task {
            do {
                try apply(try await stage(release, replacing: current), reopen: true)
                quit()
            } catch {
                phase = .failed("\(error)")
            }
        }
    }

    /// The library's and the Runtimes page's button when there is no runtime:
    /// downloads the newest one, reading the feed first if it was not read
    /// (or the automatic check was turned off). Progress shows in the sheet.
    func downloadRuntime(then done: @escaping () -> Void) {
        showsSheet = true
        if case .installing = phase { return }
        if phase != .checking, let release = newRuntimes.first {
            installRuntime(release, then: done)
            return
        }
        runtimeWanted = done
        check(manual: true)
    }

    /// "Descargar runtime", with its size once the feed was read.
    var downloadRuntimeTitle: String {
        guard let release = newRuntimes.first else { return tr("Descargar runtime") }
        return tr("Descargar runtime (\(release.download.size.formatted(.byteCount(style: .file))))")
    }

    var isInstallingRuntime: Bool {
        if case .installing(.runtime, _, _) = phase { return true }
        return false
    }

    func installRuntime(_ release: ReleaseManifest.RuntimeRelease, then done: @escaping () -> Void) {
        guard let updater else { return }
        phase = .installing(.runtime, version: release.version, size: release.download.size)
        let report = follow(.runtime)
        Task {
            defer { progress[.runtime] = nil }
            do {
                _ = try await updater.install(runtime: release, progress: report)
                log.write("update: runtime \(release.version) installed")
                done()
                phase = newApp != nil || !newRuntimes.isEmpty ? .available : .upToDate
            } catch {
                phase = .failed("\(error)")
            }
        }
    }
}
