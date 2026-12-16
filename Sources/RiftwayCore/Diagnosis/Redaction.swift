import Foundation

/// Takes out of a text what should not leave the Mac: the account's names, home
/// and disk paths, e-mails, addresses, links' contents and anything shaped like
/// a token or an account number (PRD-04 R3.2). When in doubt it hides.
public struct Redaction: Sendable {
    static let mark = "<…>"
    /// Literal texts to hide: the player's and the Mac's names.
    var names: [String]
    /// The game's own URL schemes (`dsropen`), whose links carry sessions.
    var schemes: [String]

    public init(schemes: [String] = []) {
        self.init(names: [NSUserName(), NSFullUserName(), ProcessInfo.processInfo.hostName]
            + NSFullUserName().split(separator: " ").map(String.init), schemes: schemes)
    }

    init(names: [String], schemes: [String]) {
        // Two letters would hide half of any text. Longest first: a full name before its parts.
        self.names = Set(names.filter { $0.count >= 3 }).sorted { $0.count > $1.count }
        self.schemes = schemes
    }

    public func apply(_ text: String) -> String {
        var text = text
        func hide(_ pattern: String, _ with: String) {
            text = text.replacingOccurrences(of: pattern, with: with, options: [.regularExpression, .caseInsensitive])
        }
        // Links first: the rest could leave them half hidden.
        hide(#"\b(https?|wss?|ftp)://(?:[^\s/@"'<>]*@)?([^\s/:?#"'<>]+)[^\s"'<>]*"#, "$1://$2/" + Self.mark)
        for scheme in schemes + ["steam"] {
            hide(#"\b("# + NSRegularExpression.escapedPattern(for: scheme) + #"):(?!\s)[^\s"'<>]+"#, "$1:" + Self.mark)
        }
        hide(#"[A-Z0-9._%+-]+@[A-Z0-9.-]+\.[A-Z]{2,}"#, Self.mark)
        hide(#"/Users/(?!Shared\b)[^/\s"']+"#, "/Users/" + Self.mark)
        hide(#"/Volumes/[^/"'\n]+"#, "/Volumes/" + Self.mark)
        hide(#"(\\+users\\+)(?!Public\b)[^\\/\s"']+"#, "$1" + Self.mark)
        hide(#"\b(authorization|cookie)(["']?\s*[:=]\s*)[^\n]+"#, "$1$2" + Self.mark)
        hide(#"\b(bearer\s+)\S+"#, "$1" + Self.mark)
        hide(#"\b([A-Z_-]*(?:token|ticket|password|passwd|pwd|secret|session(?:_?id|_?key)?|api[_-]?key|auth))(["']?\s*[:=]\s*)["']?[^\s"',;&]+"#,
             "$1$2" + Self.mark)
        hide(#"\b7656119\d{10}\b"#, Self.mark)
        hide(#"(?<![\d.])(?:\d{1,3}\.){3}\d{1,3}(?![\d.])"#, Self.mark)
        hide(#"\b(?:[0-9A-F]{2}:){5}[0-9A-F]{2}\b"#, Self.mark)
        // Long runs with letters and digits: keys, sessions, hashes. Addresses
        // in logs have 16 digits; GUIDs name Windows classes and stay.
        hide(#"(?<![A-Z0-9_+/=.\\-])(?![0-9A-F]{8}(?:-[0-9A-F]{4}){3}-[0-9A-F]{12}(?![A-Z0-9_+=-]))(?=[A-Z_+/=.-]*\d)(?=[\d_+/=.-]*[A-Z])[A-Z0-9_+=-]{24,}(?:\.[A-Z0-9_-]{10,})*(?![A-Z0-9_+=-]*\.(?:dll|exe|sys)\b)"#, Self.mark)
        for name in names {
            hide(#"(?<![A-Z0-9])"# + NSRegularExpression.escapedPattern(for: name) + #"(?![A-Z0-9])"#, Self.mark)
        }
        return text
    }
}
