import Foundation
import XCTest
@testable import VoiceMint

/// Route recovery with a fake engine graph (real audio routes need a device):
/// a headset plugged in or out restarts a stopped engine once, and a failed
/// restart ends the session instead of leaving it open and silent.
final class AudioRouteRecoveryTests: XCTestCase {
    struct RestartFailed: Error {}

    final class FakeGraph: RestartableAudioGraph {
        var isRunning: Bool
        var restartWorks: Bool
        var runsAfterRestart = true
        var restarts = 0

        init(running: Bool, restartWorks: Bool = true) {
            isRunning = running
            self.restartWorks = restartWorks
        }

        func restart() throws {
            restarts += 1
            guard restartWorks else { throw RestartFailed() }
            isRunning = runsAfterRestart
        }
    }

    final class Recorder {
        var restarted = 0
        var lost: [Error] = []
        lazy var recovery = AudioRouteRecovery(onRestarted: { [unowned self] in self.restarted += 1 },
                                               onLost: { [unowned self] in self.lost.append($0) })
    }

    func testRunningEngineIsLeftAlone() {
        let r = Recorder()
        let graph = FakeGraph(running: true)
        XCTAssertEqual(r.recovery.configurationChanged(graph), .unchanged)
        XCTAssertEqual(graph.restarts, 0)
        XCTAssertEqual(r.restarted, 0)
        XCTAssertTrue(r.lost.isEmpty)
    }

    func testStoppedEngineIsRestartedOnce() {
        let r = Recorder()
        let graph = FakeGraph(running: false)
        XCTAssertEqual(r.recovery.configurationChanged(graph), .restarted)
        XCTAssertEqual(graph.restarts, 1)
        XCTAssertEqual(r.restarted, 1)
        XCTAssertTrue(r.lost.isEmpty)
        // The route-change notification for the same change finds it running.
        XCTAssertEqual(r.recovery.configurationChanged(graph), .unchanged)
        XCTAssertEqual(graph.restarts, 1)
    }

    func testFailedRestartLosesTheRouteWithoutRetrying() {
        let r = Recorder()
        let graph = FakeGraph(running: false, restartWorks: false)
        XCTAssertEqual(r.recovery.configurationChanged(graph), .lost)
        XCTAssertEqual(graph.restarts, 1)
        XCTAssertEqual(r.lost.count, 1)
        XCTAssertTrue(r.lost.first is RestartFailed)
        XCTAssertEqual(r.restarted, 0)
        // Later notifications do nothing: the session is already ending.
        XCTAssertEqual(r.recovery.configurationChanged(graph), .lost)
        XCTAssertEqual(graph.restarts, 1)
        XCTAssertEqual(r.lost.count, 1)
    }

    func testEngineThatStillDoesNotRunIsLost() {
        let r = Recorder()
        let graph = FakeGraph(running: false)
        graph.runsAfterRestart = false
        XCTAssertEqual(r.recovery.configurationChanged(graph), .lost)
        XCTAssertEqual(r.lost.count, 1)
        XCTAssertTrue(r.lost.first is AudioRouteError)
        XCTAssertEqual(r.restarted, 0)
    }

    func testEachHeadsetChangeGetsItsOwnRestart() {
        let r = Recorder()
        let graph = FakeGraph(running: false)
        XCTAssertEqual(r.recovery.configurationChanged(graph), .restarted) // plugged in
        graph.isRunning = false
        XCTAssertEqual(r.recovery.configurationChanged(graph), .restarted) // unplugged
        XCTAssertEqual(graph.restarts, 2)
        XCTAssertEqual(r.restarted, 2)
        XCTAssertTrue(r.lost.isEmpty)
    }
}
