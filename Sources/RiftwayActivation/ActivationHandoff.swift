import AppKit

/// Lets the game just started come to the front.
///
/// macOS activates an app only when the active one yields to it. Wine asks for that with
/// a distributed notification before activating (winemac.drv,
/// `tryToActivateIgnoringOtherApps:`), which its own programs answer. Whoever starts the
/// game, Riftway or its shortcut app, is the active one then, so it has to answer too:
/// otherwise the game's window stays behind until its Dock icon is clicked.
///
/// Yielding does nothing unless this app is the active one, so a game never takes the
/// front from another app the player went to.
@MainActor
public final class ActivationHandoff {
    public nonisolated static let notification = Notification.Name("WineAppWillActivateNotification")
    /// A launcher can take a while to show its first window; later, a game must not take
    /// the front from a player who came back to Riftway.
    public nonisolated static let window: TimeInterval = 60

    private var armed: [String: Date] = [:]
    private let onHandoff: (String, pid_t) -> Void

    /// `onHandoff`: the bottle's prefix and the program's process, after yielding to it.
    public init(onHandoff: @escaping (String, pid_t) -> Void = { _, _ in }) {
        self.onHandoff = onHandoff
        // suspensionBehavior: macOS holds distributed notifications for some apps otherwise.
        let center = DistributedNotificationCenter.default()
        center.addObserver(self, selector: #selector(wineWillActivate), name: Self.notification, object: nil,
                           suspensionBehavior: .deliverImmediately)
    }

    /// Yields to the programs of this prefix from now on, for `window` seconds.
    public func expect(prefix: String) { armed[Self.key(prefix)] = Date() }

    /// Whether a request from `prefix` comes from a game started a moment ago.
    nonisolated static func accepts(prefix: String?, armed: [String: Date], now: Date) -> Bool {
        guard let prefix, !prefix.isEmpty, let start = armed[key(prefix)] else { return false }
        return now.timeIntervalSince(start) <= window
    }

    nonisolated static func key(_ prefix: String) -> String {
        URL(fileURLWithPath: prefix, isDirectory: true).resolvingSymlinksInPath().path
    }

    @objc private func wineWillActivate(_ note: Notification) {
        let prefix = note.userInfo?["ActivatingAppPrefix"] as? String
        guard NSApp.isActive, Self.accepts(prefix: prefix, armed: armed, now: Date()), let prefix,
              let pid = (note.userInfo?["ActivatingAppPID"] as? NSNumber)?.int32Value,
              let game = NSRunningApplication(processIdentifier: pid) else { return }
        NSApp.yieldActivation(to: game)
        // The notification is asynchronous: Wine may have tried before this yield.
        game.activate(from: .current, options: [])
        onHandoff(prefix, pid)
    }
}
