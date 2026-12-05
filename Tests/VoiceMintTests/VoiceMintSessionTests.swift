import Foundation
import XCTest
@testable import VoiceMint

/// The public wrapper with a fake socket and audio: the async event stream
/// sees the core's events in order and finishes at the end.
final class VoiceMintSessionTests: XCTestCase {
    final class FakeSocket: LiveTransport {
        weak var listener: TransportListener?
        var sent: [String] = []
        func connect(url: String, protocols: [String], listener: TransportListener) { self.listener = listener }
        func sendText(_ text: String) { sent.append(text) }
        func sendBinary(_ data: Data) {}
        func close(code: Int) {}
    }

    final class FakeAudio: AudioEngine {
        func hasPermission() -> Bool { true }
        func start(rateIn: Int, rateOut: Int, callbacks: AudioCallbacks) throws {}
        func play(_ pcm: Data, rate: Int) {}
        func flush() {}
        func stop() {}
    }

    func testEventStreamFollowsTheSession() async {
        let socket = FakeSocket()
        let session = VoiceMintSession(token: "vm_lst_x", wsURL: "wss://api.example.com/api/v1/agents/a/live",
                                       transport: socket, audio: FakeAudio())
        let stream = session.events()
        session.start()
        socket.listener?.onOpen()
        socket.listener?.onText(#"{"type":"ready"}"#)
        socket.listener?.onText(#"{"type":"transcript","role":"persona","text":"Hello","is_final":true}"#)
        XCTAssertTrue(session.sendText("hi"))
        session.stop()

        var events: [VoiceMintEvent] = []
        for await e in stream { events.append(e) }
        XCTAssertEqual(events, [
            .state(.connecting), .state(.listening),
            .transcript(role: .agent, text: "Hello", isFinal: true),
            .state(.ended), .end(.user),
        ])
        XCTAssertEqual(socket.sent, [#"{"text":"hi","type":"text"}"#, #"{"type":"stop"}"#])
        // A stream asked for after the end finishes at once.
        var late = 0
        for await _ in session.events() { late += 1 }
        XCTAssertEqual(late, 0)
    }

    func testSecretKeyIsRefused() async {
        let session = VoiceMintSession(token: "vm_sk_live_x", wsURL: "wss://api.example.com/api/v1/agents/a/live",
                                       transport: FakeSocket(), audio: FakeAudio())
        let reason = await session.run()
        XCTAssertEqual(reason, .error)
    }
}
