import Foundation

/// What a session's log says went wrong (PRD-04 R3.3). Only what Wine states
/// outright counts: a guess would send the player after the wrong thing.
public enum SessionProblem: Sendable, Hashable {
    /// `program` did not start because it needs libraries the bottle lacks.
    case missingLibraries(program: String, libraries: [String])
    /// A program imports Direct3D 12, which the runtime does not have.
    case needsDirect3D12(program: String)
    /// Windows kernel drivers (anti-cheat, copy protection) never load in Wine.
    case kernelDriver(String)
    /// A program crashed.
    case crash
}

/// A session's log in `<bottle>/logs`. A diagnostic session can write
/// gigabytes, so only its start and its end are read.
public struct SessionLog: Sendable, Equatable {
    public let url: URL
    static let startBytes = 4 << 20, endBytes = 2 << 20

    public init(url: URL) { self.url = url }

    /// The bottle's newest session log, if it was written to since `date`.
    public static func newest(in root: URL, since date: Date = .distantPast) -> SessionLog? {
        let folder = root.appendingPathComponent("logs", isDirectory: true)
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
        return files.filter { $0.lastPathComponent.hasPrefix("session-") && $0.pathExtension == "log" }
            .compactMap { file in (try? file.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate).map { (file, $0) } }
            .filter { $0.1 >= date }
            .max { $0.1 < $1.1 }
            .map { SessionLog(url: $0.0) }
    }

    /// The log's lines: all of them, or its start and its end.
    public func lines() -> [String] {
        let parts = parts()
        return parts.start + parts.end
    }

    /// The log's start and, when it is too long to read whole, its end and
    /// how many bytes were left out between them.
    public func parts() -> (start: [String], omitted: UInt64, end: [String]) {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return ([], 0, []) }
        defer { try? handle.close() }
        guard let size = try? handle.seekToEnd() else { return ([], 0, []) }
        func read(from offset: UInt64, count: Int) -> [String] {
            guard (try? handle.seek(toOffset: offset)) != nil, let data = try? handle.read(upToCount: count) else { return [] }
            return String(decoding: data, as: UTF8.self).split(whereSeparator: \.isNewline).map(String.init)
        }
        if size <= UInt64(Self.startBytes + Self.endBytes) { return (read(from: 0, count: Int(size)), 0, []) }
        // The cuts fall mid-line: those two pieces go.
        return (Array(read(from: 0, count: Self.startBytes).dropLast()), size - UInt64(Self.startBytes + Self.endBytes),
                Array(read(from: size - UInt64(Self.endBytes), count: Self.endBytes).dropFirst()))
    }

    public func problems() -> [SessionProblem] { Self.problems(in: lines()) }

    static func problems(in lines: [String]) -> [SessionProblem] {
        var missing: [String: [String]] = [:]
        var order: [String] = []
        var failed: Set<String> = []
        var drivers: [String] = []
        var crashed = false
        // The regular expressions only see the few lines that can match: a log has tens of thousands.
        for line in lines where line.utf8.count < 4096 && (line.contains("err:module:") || line.contains("err:ntoskrnl:") || line.contains("wine: Unhandled ")) {
            if let found = line.firstMatch(of: /err:module:import_dll Library (.+?) \(which is needed by L"(.+?)"\) not found/) {
                let program = fileName(String(found.2)), library = String(found.1)
                if missing[program] == nil { order.append(program) }
                if !(missing[program] ?? []).contains(library) { missing[program, default: []].append(library) }
            } else if let found = line.firstMatch(of: /err:module:loader_init Importing dlls for L"(.+?)" failed/) {
                failed.insert(fileName(String(found.1)))
            } else if let found = line.firstMatch(of: /err:ntoskrnl:ZwLoadDriver failed to create driver L"(.+?)"/) {
                // Wine's own drivers (winebth, without Bluetooth) are not the game's.
                let name = fileName(String(found.1))
                if !name.lowercased().hasPrefix("wine"), !drivers.contains(name) { drivers.append(name) }
            } else if line.contains("wine: Unhandled ") {
                crashed = true
            }
        }
        // A library can lack another one in turn (A.exe → B.dll → C.dll): what
        // the failed program misses includes what its own libraries miss.
        let libraries = order.filter { !$0.lowercased().hasSuffix(".exe") }.flatMap { missing[$0] ?? [] }
        var problems: [SessionProblem] = []
        for program in failed.sorted() {
            var names: [String] = []
            for name in (missing[program] ?? []) + (missing[program] == nil ? libraries : []) where !names.contains(name) { names.append(name) }
            if names.contains(where: { ["d3d12.dll", "d3d12core.dll"].contains($0.lowercased()) }) {
                problems.append(.needsDirect3D12(program: program))
            } else if !names.isEmpty {
                problems.append(.missingLibraries(program: program, libraries: names))
            }
        }
        problems += drivers.map(SessionProblem.kernelDriver)
        if crashed { problems.append(.crash) }
        return problems
    }

    /// The lines that help someone else: errors, warnings and crashes, without
    /// the timestamps and process ids that make equal ones differ, each once
    /// with how many times it came.
    public static func notable(_ lines: [String], limit: Int = 60) -> [String] {
        var counts: [String: Int] = [:]
        var order: [String] = []
        for line in lines where line.contains("err:") || line.contains("wine: ") || line.contains("warn:") {
            let text = String(line.replacing(/^[0-9]+\.[0-9]+:/, with: "").replacing(/^(?:[0-9a-f]{4,8}:)+/, with: "").prefix(300))
            if counts[text] == nil { order.append(text) }
            counts[text, default: 0] += 1
        }
        // The last ones are the closest to the failure.
        return order.suffix(limit).map { counts[$0]! > 1 ? "\($0)  (×\(counts[$0]!))" : $0 }
    }

    /// Wine's debug strings escape the backslash: `L"C:\\Games\\G.exe"`.
    private static func fileName(_ path: String) -> String {
        path.split(whereSeparator: { $0 == "\\" || $0 == "/" }).last.map(String.init) ?? path
    }
}
