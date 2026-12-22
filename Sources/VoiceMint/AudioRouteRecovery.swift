import Foundation

/// The audio graph as route recovery sees it (the AVAudioEngine graph on iOS,
/// a fake in tests).
protocol RestartableAudioGraph: AnyObject {
    var isRunning: Bool { get }
    /// Rewire the graph for the current hardware format and start it again.
    func restart() throws
}

/// What to do when the audio hardware configuration changes mid-session: a
/// wired or Bluetooth headset plugged in or out, or another route change.
/// AVAudioEngine stops itself on such a change. A stopped engine with the
/// socket still open would be a silent session that is still billed, so:
///
/// - the engine is still running: nothing to do;
/// - the engine stopped: restart it, once per change;
/// - the restart failed (or the engine still does not run): the route is
///   lost and the session must end (`onLost`, reason `audio-interrupted`,
///   protocol/MOBILE-PROTOCOL.md section 5).
///
/// After `onLost`, later changes are ignored. Call from one serial queue.
final class AudioRouteRecovery {
    enum Outcome: Equatable {
        case unchanged, restarted, lost
    }

    private let onRestarted: () -> Void
    private let onLost: (Error) -> Void
    private var lost = false

    /// `onRestarted`: the engine runs again (audio queued for playback was dropped).
    /// `onLost`: the engine could not be restarted; end the session.
    init(onRestarted: @escaping () -> Void, onLost: @escaping (Error) -> Void) {
        self.onRestarted = onRestarted
        self.onLost = onLost
    }

    @discardableResult
    func configurationChanged(_ graph: RestartableAudioGraph) -> Outcome {
        if lost { return .lost }
        if graph.isRunning { return .unchanged }
        do {
            try graph.restart()
        } catch {
            return lose(error)
        }
        guard graph.isRunning else { return lose(AudioRouteError.notRunningAfterRestart) }
        onRestarted()
        return .restarted
    }

    private func lose(_ error: Error) -> Outcome {
        lost = true
        onLost(error)
        return .lost
    }
}

enum AudioRouteError: Error, CustomStringConvertible {
    case notRunningAfterRestart

    var description: String {
        switch self {
        case .notRunningAfterRestart: return "The audio engine did not run after the audio route changed."
        }
    }
}
