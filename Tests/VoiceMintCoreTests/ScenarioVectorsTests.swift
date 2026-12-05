import Foundation
import XCTest
@testable import VoiceMintCore

/// Replays every scenario of protocol/test-vectors/scenarios.json against `SessionCore`.
final class ScenarioVectorsTests: XCTestCase {
    final class Harness: LiveTransport, AudioEngine {
        var log: [[String: JSONValue]] = []
        let permission: Bool
        let audioFails: Bool
        var core: SessionCore!

        init(token: String, wsURL: String, permission: Bool, audioFails: Bool) {
            self.permission = permission
            self.audioFails = audioFails
            core = SessionCore(token: token, wsURL: wsURL, transport: self, audio: self) { [unowned self] e in
                self.log.append(Self.eventJSON(e))
            }
        }

        func connect(url: String, protocols: [String], listener: TransportListener) {
            log.append(["effect": .string("connect"), "url": .string(url), "protocols": .array(protocols.map { .string($0) })])
        }
        func sendText(_ text: String) {
            let json = try! JSONDecoder().decode(JSONValue.self, from: Data(text.utf8))
            log.append(["effect": .string("send_text"), "json": json])
        }
        func sendBinary(_ data: Data) { log.append(["effect": .string("send_binary"), "hex": .string(Vectors.hex(data))]) }
        func close(code: Int) { log.append(["effect": .string("close"), "code": .number(Double(code))]) }

        func hasPermission() -> Bool { permission }
        func start(rateIn: Int, rateOut: Int, callbacks: AudioCallbacks) throws {
            log.append(["effect": .string("audio_start"), "rate_in": .number(Double(rateIn)), "rate_out": .number(Double(rateOut))])
            if audioFails { throw NSError(domain: "audio", code: 1) }
        }
        func play(_ pcm: Data, rate: Int) {
            log.append(["effect": .string("play"), "hex": .string(Vectors.hex(pcm)), "rate": .number(Double(rate))])
        }
        func flush() { log.append(["effect": .string("flush")]) }
        func stop() { log.append(["effect": .string("audio_stop")]) }

        static func eventJSON(_ e: VoiceMintEvent) -> [String: JSONValue] {
            switch e {
            case let .state(s): return ["event": .string("state"), "state": .string(s.rawValue)]
            case let .transcript(role, text, isFinal):
                return ["event": .string("transcript"), "role": .string(role.rawValue), "text": .string(text), "final": .bool(isFinal)]
            case let .agentAudioLevel(l): return ["event": .string("level"), "level": .number(l)]
            case let .error(err):
                return ["event": .string("error"), "kind": .string(err.kind.rawValue),
                        "message": err.message.map { .string($0) } ?? .null,
                        "close_code": err.closeCode.map { .number(Double($0)) } ?? .null]
            case let .end(r): return ["event": .string("end"), "reason": .string(r.rawValue)]
            }
        }
    }

    func testScenarios() throws {
        let v = try Vectors.load("scenarios.json")
        let defaults = v["defaults"]!.obj
        let scenarios = v["scenarios"]!.arr.map(\.obj)
        XCTAssertGreaterThanOrEqual(scenarios.count, 15)
        for s in scenarios {
            func opt(_ k: String) -> JSONValue { s[k] ?? defaults[k]! }
            let h = Harness(token: opt("token").str!, wsURL: opt("ws_url").str!,
                            permission: opt("permission").bool!, audioFails: opt("audio_start_fails").bool!)
            for (i, step) in s["steps"]!.arr.map(\.obj).enumerated() {
                h.log.removeAll()
                let what = step["do"]!.str!
                let place = "\(s["name"]!.str!) / step \(i) \(what)"
                switch what {
                case "start": h.core.start()
                case "stop": h.core.stop()
                case "mute": h.core.mute(step["value"]!.bool!)
                case "send_text": XCTAssertEqual(h.core.sendText(step["text"]!.str!), step["returns"]!.bool!, place)
                case "socket_open": h.core.onOpen()
                case "server_text": h.core.onText(step["frame"]!.str!)
                case "server_binary": h.core.onBinary(Vectors.hex(step["hex"]!.str!))
                case "socket_closed": h.core.onClosed(code: step["code"]!.int!)
                case "transport_failure": h.core.onFailure(nil)
                case "mic_frame": h.core.onMicFrame(Vectors.hex(step["hex"]!.str!))
                case "playback_idle": h.core.onPlaybackIdle()
                case "audio_interrupted": h.core.onInterrupted()
                default: XCTFail("unknown step \(place)")
                }
                assertLog(place, expected: step["expect"]!.arr.map(\.obj), actual: h.log)
            }
        }
    }

    private func assertLog(_ place: String, expected: [[String: JSONValue]], actual: [[String: JSONValue]]) {
        guard expected.count == actual.count else {
            return XCTFail("\(place)\nexpected \(expected)\n  actual \(actual)")
        }
        for (e, a) in zip(expected, actual) {
            for (key, value) in e {
                let got = a[key] ?? .null
                let ok = key == "level" ? abs((value.num ?? -1) - (got.num ?? -2)) < 1e-6 : value == got
                if !ok { XCTFail("\(place): \(key)\nexpected \(e)\n  actual \(a)") }
            }
            if e["event"]?.str != "error" {
                XCTAssertEqual(Set(e.keys), Set(a.keys), "\(place): keys")
            }
        }
    }
}
