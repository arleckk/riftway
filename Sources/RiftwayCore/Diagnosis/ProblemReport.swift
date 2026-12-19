import Foundation

/// What a player sends when a game does not work (PRD-04 R3.2): the Mac, the
/// runtime, the game's settings, what the last log says and its errors. It is
/// shown before it goes anywhere, and nothing is sent by itself.
public struct ProblemReport: Sendable {
    /// The game it is about; nil for Riftway itself (the runtime, updates,
    /// installing).
    public var gameName: String?
    public var facts: [(label: String, value: String)]
    public var problems: [SessionProblem]
    /// The last session's errors, already without personal data.
    public var logLines: [String]
    /// The game's last session log, whole, for the log package.
    public var sessionLog: SessionLog?
    /// What hides personal data, in the report and in the log package.
    public let redaction: Redaction

    public static let newIssue = URL(string: "https://github.com/arleckk/riftway/issues/new")!
    /// GitHub refuses addresses past 8 KB.
    static let maximumURLLength = 7500

    public init(entry: LibraryEntry) {
        let game = entry.game
        let redaction = Redaction(schemes: game.schemes)
        let session = SessionLog.newest(in: entry.root)
        let lines = session?.lines() ?? []
        self.redaction = redaction
        sessionLog = session
        gameName = game.name
        problems = SessionLog.problems(in: lines)
        logLines = SessionLog.notable(lines).map(redaction.apply)

        let options = entry.setup?.effectiveOptions ?? entry.record.options
        var facts: [(String, String)] = Self.macFacts + [
            ("Runtime", entry.record.runtimeVersion + (entry.runtime == nil ? " (" + tr("not installed") + ")" : "")),
            (tr("Status in Riftway"), entry.compatibility.status.rawValue),
            (tr("Profile"), entry.profile.map { "\($0.id), r\($0.revision)" } ?? tr("none")),
        ]
        if let store = game.store { facts.append((tr("Store"), "\(store.store.rawValue) \(store.appID)")) }
        // Only the file's name: where it is could say whose it is.
        if let program = game.primary?.windowsPath?.split(separator: "\\").last { facts.append((tr("Program"), String(program))) }
        if !entry.compatibility.vendors.isEmpty {
            facts.append(("Anti-cheat", entry.compatibility.vendors.map(\.displayName).joined(separator: ", ")))
        }
        var changes: [String] = []
        if let choice = options.direct3D11 { changes.append("Direct3D 11: \(choice.rawValue)") }
        if let choice = options.openGL { changes.append("OpenGL: \(choice.rawValue)") }
        if let dpi = options.appDPI { changes.append("DPI \(dpi.dpi): " + dpi.programs.joined(separator: ", ")) }
        if let limit = options.frameRateLimit { changes.append("FPS: \(limit)") }
        if !options.dllOverrides.isEmpty { changes.append("DLL: " + RuntimeEnvironment.dllOverrides(options.dllOverrides)) }
        // Names only: a value could be anything.
        if !options.environment.isEmpty { changes.append(tr("variables") + ": " + options.environment.keys.sorted().joined(separator: ", ")) }
        if !changes.isEmpty { facts.append((tr("Settings"), changes.joined(separator: "; "))) }
        facts.append(("Log", Self.logStatus(session, diagnostics: entry.record.options.diagnostics)))
        self.facts = facts.map { ($0.0, redaction.apply($0.1)) }
        // As it is: 2.10.91.91 would pass for an address.
        if let version = game.installer?.version, !version.isEmpty { self.facts.append((tr("Game version"), version)) }
    }

    /// Riftway itself, with no game: when the runtime does not download, an
    /// installer fails or updates do not arrive.
    public init(home: RiftwayHome = .standard, games: Int) {
        let redaction = Redaction()
        self.redaction = redaction
        gameName = nil
        problems = []
        logLines = []
        sessionLog = nil
        let runtimes = home.installedRuntimes().map(\.version)
        facts = (Self.macFacts + [
            ("Runtimes", runtimes.isEmpty ? tr("none installed") : runtimes.joined(separator: ", ")),
            (tr("Games"), "\(games)"),
        ]).map { ($0.0, redaction.apply($0.1)) }
    }

    /// Which session log the package carries, or why there is none: who reads
    /// the package has to tell "nothing went wrong" from "nothing was written".
    static func logStatus(_ session: SessionLog?, diagnostics: Bool) -> String {
        if let session { return session.url.lastPathComponent }
        return diagnostics ? tr("none yet (diagnostic mode is on, but the game has not been opened since)")
                           : tr("none (diagnostic mode is off)")
    }

    static var macFacts: [(String, String)] {
        [("Riftway", Riftway.version),
         ("Mac", "\(chip), \(ProcessInfo.processInfo.physicalMemory >> 30) GB"),
         ("macOS", systemVersion)]
    }

    /// The report as Markdown. `note` is the player's own description.
    public func markdown(note: String = "", logLimit: Int = .max) -> String {
        let note = note.trimmingCharacters(in: .whitespacesAndNewlines)
        var text = "### " + tr("What happened") + "\n\n" + (note.isEmpty ? "_" + tr("Not described") + "_" : note) + "\n\n"
        text += "### " + tr("Details") + "\n\n"
        let details = (gameName.map { [(tr("Game"), $0)] } ?? []) + facts
        text += details.map { "- **\($0.0):** \($0.1)" }.joined(separator: "\n") + "\n"
        if !problems.isEmpty {
            text += "\n### " + tr("What the log says") + "\n\n" + problems.map { "- " + $0.summary }.joined(separator: "\n") + "\n"
        }
        let shown = logLines.suffix(logLimit)
        if !shown.isEmpty {
            text += "\n### " + tr("Errors in the last log") + "\n\n```text\n" + shown.joined(separator: "\n") + "\n```\n"
        }
        return text
    }

    /// GitHub's new-issue page with the report filled in; the player reads it
    /// there and sends it, or not. It drops the oldest log lines until it fits.
    public func issueURL(note: String = "") -> URL {
        var limit = logLines.count
        while true {
            let url = Self.url(title: title, body: markdown(note: note, logLimit: limit))
            if url.absoluteString.utf8.count <= Self.maximumURLLength { return url }
            if limit == 0 { break }
            limit = limit > 8 ? limit * 3 / 4 : limit - 1
        }
        // A very long description: it goes by the clipboard instead.
        return Self.url(title: title, body: tr("Paste the report here."))
    }

    private var title: String { (gameName ?? "Riftway") + ": " }

    private static func url(title: String, body: String) -> URL {
        var parts = URLComponents(url: newIssue, resolvingAgainstBaseURL: false)!
        // `+` is legal in a query, and GitHub would read it as a space.
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~")
        func encoded(_ text: String) -> String { text.addingPercentEncoding(withAllowedCharacters: allowed) ?? "" }
        parts.percentEncodedQuery = "title=" + encoded(title) + "&body=" + encoded(body)
        return parts.url!
    }

    static var systemVersion: String {
        let version = ProcessInfo.processInfo.operatingSystemVersion
        return "\(version.majorVersion).\(version.minorVersion)" + (version.patchVersion > 0 ? ".\(version.patchVersion)" : "")
    }

    static var chip: String {
        var size = 0
        guard sysctlbyname("machdep.cpu.brand_string", nil, &size, nil, 0) == 0, size > 0 else { return "?" }
        var bytes = [UInt8](repeating: 0, count: size)
        guard sysctlbyname("machdep.cpu.brand_string", &bytes, &size, nil, 0) == 0 else { return "?" }
        return String(decoding: bytes.prefix { $0 != 0 }, as: UTF8.self)
    }
}

extension SessionProblem {
    /// What happened, in one sentence.
    public var summary: String {
        switch self {
        case .missingLibraries(let program, let libraries):
            tr("\(program) could not start: it is missing \(libraries.joined(separator: ", ")).")
        case .needsDirect3D12(let program):
            tr("\(program) needs Direct3D 12, which Riftway does not support yet.")
        case .kernelDriver(let name):
            tr("It tried to load the Windows kernel driver \(name), which cannot work on a Mac.")
        case .crash:
            tr("A program of the game crashed.")
        }
    }

    /// What the player can try, if anything.
    public var advice: String? {
        switch self {
        case .missingLibraries:
            tr("Check that the whole game was copied or installed, with the files next to the program. If it asks for a Microsoft package (Visual C++, .NET), install it in the same game.")
        case .needsDirect3D12:
            tr("If the game has a Direct3D 11 mode (many start with -dx11), choose it in Set Up Play, under Advanced.")
        case .kernelDriver:
            tr("It is usually an anti-cheat or copy protection. Riftway does not try to get around them.")
        case .crash:
            nil
        }
    }
}
