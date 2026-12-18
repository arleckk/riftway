import Foundation

/// The log package (PRD-04 R3.2): the report, Riftway's own log and the
/// game's last session log, without personal data, in one zip the player
/// attaches to an issue or drops in a chat. It is written where the player
/// says and goes nowhere by itself.
public enum ReportBundle {
    /// Personal data is hidden this many lines at a time: the patterns run
    /// over the whole text, and a line at a time would take minutes.
    static let chunk = 2000

    /// A name for the package, with the moment it was made.
    public static func suggestedName(date: Date = Date()) -> String {
        let format = DateFormatter()
        format.locale = Locale(identifier: "en_US_POSIX")
        format.dateFormat = "yyyy-MM-dd-HHmm"
        return "Riftway-report-\(format.string(from: date)).zip"
    }

    /// The files that go in the package, by name.
    public static func files(report: ProblemReport, note: String, appLog: URL = Log.defaultURL) -> [(name: String, text: String)] {
        var files = [(name: "report.md", text: report.markdown(note: note))]
        if FileManager.default.fileExists(atPath: appLog.path) {
            files.append((appLog.lastPathComponent, text(of: SessionLog(url: appLog), redaction: report.redaction)))
        }
        if let session = report.sessionLog {
            files.append((session.url.lastPathComponent, text(of: session, redaction: report.redaction)))
        }
        return files
    }

    /// Writes the package as a zip at `destination`, replacing what is there.
    public static func write(report: ProblemReport, note: String, to destination: URL, appLog: URL = Log.defaultURL) throws {
        let fm = FileManager.default
        let staging = fm.temporaryDirectory.appendingPathComponent("riftway-report-\(UUID().uuidString)", isDirectory: true)
        let folder = staging.appendingPathComponent(destination.deletingPathExtension().lastPathComponent, isDirectory: true)
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: staging) }
        for file in files(report: report, note: note, appLog: appLog) {
            try Data(file.text.utf8).write(to: folder.appendingPathComponent(file.name))
        }
        let zip = staging.appendingPathComponent("package.zip")
        let status = try ProcessRunner.run(LaunchPlan(executable: "/usr/bin/ditto", arguments: ["-c", "-k", "--keepParent", folder.path, zip.path],
                                                      environment: [:], workingDirectory: staging.path),
                                           output: .discard, timeout: 300)
        guard status == 0 else { throw Failure.zip(status) }
        if fm.fileExists(atPath: destination.path) { try fm.removeItem(at: destination) }
        try fm.moveItem(at: zip, to: destination)
    }

    public enum Failure: Error, CustomStringConvertible {
        case zip(Int32)
        public var description: String {
            switch self { case .zip(let status): "ditto exited with \(status)" }
        }
    }

    /// A log without personal data; a long one keeps its start and its end.
    static func text(of log: SessionLog, redaction: Redaction) -> String {
        let parts = log.parts()
        func clean(_ lines: [String]) -> String {
            stride(from: 0, to: lines.count, by: chunk).map { start in
                redaction.apply(lines[start..<min(start + chunk, lines.count)].joined(separator: "\n"))
            }.joined(separator: "\n")
        }
        var text = clean(parts.start)
        if parts.omitted > 0 {
            text += "\n\n[… Riftway: \(parts.omitted.formatted(.byteCount(style: .file))) of the log left out here …]\n\n" + clean(parts.end)
        }
        return text + "\n"
    }
}
