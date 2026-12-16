import Foundation
import Testing
@testable import RiftwayCore

@Suite struct ProblemReportTests {
    @Test func theLogSaysWhyAProgramDidNotStart() {
        let lines = [
            #"1.1:0028:002c:err:module:import_dll Library SDL2.dll (which is needed by L"C:\\Games\\G\\Game.exe") not found"#,
            #"1.1:0028:002c:err:module:import_dll Library SDL2.dll (which is needed by L"C:\\Games\\G\\Game.exe") not found"#,
            #"1.2:0028:002c:err:module:loader_init Importing dlls for L"C:\\Games\\G\\Game.exe" failed, status c0000135"#,
            // A library's library; its program never says it failed: not a cause.
            #"1.3:0030:0034:err:module:import_dll Library extra.dll (which is needed by L"C:\\Games\\G\\plugin.dll") not found"#,
            #"1.4:0040:0044:err:module:import_dll Library d3d12.dll (which is needed by L"C:\\Games\\G\\New.exe") not found"#,
            #"1.4:0040:0044:err:module:loader_init Importing dlls for L"C:\\Games\\G\\New.exe" failed, status c0000135"#,
            #"err:ntoskrnl:ZwLoadDriver failed to create driver L"\\Registry\\Machine\\System\\CurrentControlSet\\Services\\winebth": c00000e5"#,
            #"err:ntoskrnl:ZwLoadDriver failed to create driver L"\\Registry\\Machine\\System\\CurrentControlSet\\Services\\vgk": c0000142"#,
            "wine: Unhandled page fault on read access to 0000000000000000 at address 0000000140001000 (thread 0024), starting debugger...",
        ]
        #expect(SessionLog.problems(in: lines) == [
            .missingLibraries(program: "Game.exe", libraries: ["SDL2.dll"]), .needsDirect3D12(program: "New.exe"), .kernelDriver("vgk"), .crash,
        ])
        #expect(SessionLog.problems(in: ["trace:loaddll:build_module Loaded L\"C:\\\\a.dll\""]).isEmpty)
        let notable = SessionLog.notable(lines)
        #expect(notable.first?.hasSuffix("not found  (×2)") == true)
        #expect(notable.first?.hasPrefix("err:module:import_dll Library SDL2.dll") == true)
    }

    @Test func aHugeLogIsReadByItsEnds() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("riftway-log-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root.appendingPathComponent("logs"), withIntermediateDirectories: true)
        #expect(SessionLog.newest(in: root) == nil)
        let file = root.appendingPathComponent("logs/session-2026-12-16T10-00-00Z.log")
        try Data(("first\n" + String(repeating: "middle of the log\n", count: 600_000) + "last\n").utf8).write(to: file)
        let log = try #require(SessionLog.newest(in: root))
        let lines = log.lines()
        #expect(lines.first == "first" && lines.last == "last")
        #expect(lines.count < 400_000)
        #expect(lines.allSatisfy { ["first", "middle of the log", "last"].contains($0) })
        #expect(SessionLog.newest(in: root, since: Date().addingTimeInterval(60)) == nil)
    }

    @Test func personalDataDoesNotLeave() {
        let redaction = Redaction(names: ["jdoe", "Jane Doe", "Jane", "Doe", "janes-mac.local"], schemes: ["dsropen"])
        let secrets = [
            "/Users/jdoe/Library/x", #"C:\\users\\jdoe\\AppData"#, "/Volumes/Jane Disk/Bottles", "mail jane.roe@example.com now",
            "dsropen:eyJhbGciOi/abc?x=1", "https://user:pw@example.com/login?token=abcdef", "steam://run/123/extra",
            "token=abc123", "Authorization: Bearer abc.def", "password: hunter2", "id 76561198000000001", "from 192.168.1.20:80",
            "a1:b2:c3:d4:e5:f6", "key 9f86d081884c7d659a2feaa0c55ad015a3bf4f1b", "eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJzdWIiOiIxMjM0NTY3ODkwIn0.dozjgNryP4J3jVmN",
            "Jane Doe on janes-mac.local",
        ]
        let gone = ["jdoe", "jane", "doe", "example.com/login", "jane.roe", "eyJ", "abc", "hunter2", "76561198", "192.168", "a1:b2", "9f86", "123/extra", "pw@", "dozj"]
        for secret in secrets {
            let shown = redaction.apply(secret)
            #expect(shown.contains(Redaction.mark), "\(shown)")
            for word in gone { #expect(!shown.lowercased().contains(word.lowercased()), "\(word) in \(shown)") }
        }
        // What diagnoses a game stays.
        for line in [#"err:module:import_dll Library api-ms-win-crt-runtime-l1-1-0.dll (which is needed by L"C:\\Games\\G\\Game.exe") not found"#,
                     "err:ole:com_get_class_object class {1b1cad8c-2dab-11d2-b604-00104b703efd} not registered",
                     "wine: Unhandled page fault at address 0000000140001000 (thread 0024)", "159.0.4402.55x"] {
            #expect(redaction.apply(line) == line)
        }
    }

    @Test func theReportFitsInAnIssueAddress() throws {
        let home = FileManager.default.temporaryDirectory.appendingPathComponent("riftway-report-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: home) }
        let root = home.appendingPathComponent("Bottles/g")
        try FileManager.default.createDirectory(at: root.appendingPathComponent("logs"), withIntermediateDirectories: true)
        try Data((0..<200).map { "err:module:thing number \($0) failed & stopped + \(NSHomeDirectory())/x\n" }.joined().utf8)
            .write(to: root.appendingPathComponent("logs/session-a.log"))
        var options = GameOptions()
        options.environment = ["GAME_KEY": "hidden-value"]
        let entry = LibraryEntry(game: Game(id: "g", name: "G & H", primary: .executable(#"C:\Secret Folder\Game.exe"#)), root: root, folder: root,
                                 record: BottleRecord(name: "G", runtimeVersion: "rw-1", created: Date(), options: options))
        let report = ProblemReport(entry: entry)
        let text = report.markdown(note: "It closes")
        #expect(text.contains("It closes") && text.contains("Game.exe") && text.contains("GAME_KEY") && text.contains("number 199"))
        #expect(!text.contains("hidden-value") && !text.contains("Secret Folder") && !text.contains(NSHomeDirectory()))

        let url = report.issueURL(note: "It closes + more & more")
        #expect(url.absoluteString.utf8.count <= ProblemReport.maximumURLLength)
        #expect(url.absoluteString.hasPrefix("https://github.com/arleckk/riftway/issues/new?title=G%20%26%20H"))
        let body = try #require(URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "body" }?.value)
        #expect(body.contains("It closes + more & more") && body.contains("number 199"))
        let long = report.issueURL(note: String(repeating: "ñ", count: 5000))
        #expect(long.absoluteString.utf8.count <= ProblemReport.maximumURLLength)
    }
}
