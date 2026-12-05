import Foundation
import XCTest
@testable import VoiceMintCore

final class ProtocolVectorsTests: XCTestCase {
    func testManifestIsProtocol1() throws {
        XCTAssertEqual(try Vectors.load("manifest.json")["protocol"]?.int, voiceMintProtocolVersion)
        XCTAssertEqual(voiceMintProtocolVersion, 1)
    }

    func testServerMessages() throws {
        let cases = try Vectors.load("server-messages.json")["cases"]!.arr
        XCTAssertGreaterThan(cases.count, 10)
        for c in cases.map(\.obj) {
            let name = c["name"]!.str!
            let e = c["expect"]!.obj
            let got = VoiceMintProtocol.parseServerMessage(c["frame"]!.str!)
            switch e["type"]!.str! {
            case "ready":
                XCTAssertEqual(got, .ready(sessionId: e["session_id"]!.str, sampleRateIn: e["sample_rate_in"]!.int!,
                                           sampleRateOut: e["sample_rate_out"]!.int!), name)
            case "interrupted":
                XCTAssertEqual(got, .interrupted, name)
            case "transcript":
                XCTAssertEqual(got, .transcript(role: e["role"]!.str!, speaker: Speaker(rawValue: e["speaker"]!.str!)!,
                                                text: e["text"]!.str!, isFinal: e["is_final"]!.bool!,
                                                atSeconds: e["at_seconds"]!.num!), name)
            case "error":
                XCTAssertEqual(got, .error(message: e["message"]!.str!), name)
            case "unknown":
                XCTAssertEqual(got, .unknown, name)
            default:
                XCTFail("unexpected type in \(name)")
            }
        }
    }

    func testClientMessages() throws {
        let v = try Vectors.load("client-messages.json")
        XCTAssertEqual(try parse(VoiceMintProtocol.stopFrame), v["stop"])
        for c in v["text"]!.arr.map(\.obj) {
            let frame = VoiceMintProtocol.textFrame(c["input"]!.str!)
            if c["expect"]!.isNull {
                XCTAssertNil(frame)
            } else {
                XCTAssertEqual(try parse(frame!), c["expect"], c["input"]!.str!)
            }
        }
    }

    func testCloseCodes() throws {
        for c in try Vectors.load("close-codes.json")["cases"]!.arr.map(\.obj) {
            let got = VoiceMintProtocol.errorKindForClose(code: c["code"]!.int!, wasLive: c["was_live"]!.bool!,
                                                          serverMessage: c["server_message"]!.str)
            XCTAssertEqual(got?.rawValue, c["expect"]!.str, "\(c)")
        }
    }

    func testURLs() throws {
        let v = try Vectors.load("urls.json")
        for c in v["cases"]!.arr.map(\.obj) {
            XCTAssertEqual(LiveURLs.forAgent(baseURL: c["base_url"]!.str!, agentId: c["agent_id"]!.str!),
                           c["expect"]!.str, "\(c)")
        }
        for c in v["ws_urls"]!.arr.map(\.obj) {
            XCTAssertEqual(LiveURLs.isValidWsURL(c["ws_url"]!.str!), c["valid"]!.bool!, "\(c)")
        }
    }

    func testTokens() {
        XCTAssertTrue(VoiceMintProtocol.isLiveToken("vm_lst_abc"))
        XCTAssertFalse(VoiceMintProtocol.isLiveToken("vm_sk_live_abc"))
        XCTAssertFalse(VoiceMintProtocol.isLiveToken("vm_lst_"))
        XCTAssertEqual(VoiceMintProtocol.subprotocols(token: "vm_lst_abc"), ["voicemint.live", "vm_lst_abc"])
    }

    func testPcm() throws {
        let v = try Vectors.load("pcm.json")
        for pair in v["float_to_pcm16"]!.obj["cases"]!.arr {
            let x = pair.arr[0].num!, y = pair.arr[1].int!
            XCTAssertEqual(Pcm.floatToPcm16(x), Int16(y), "\(x)")
        }
        let le = v["pcm16_le"]!.obj
        let samples = le["samples"]!.arr.map { Int16($0.int!) }
        XCTAssertEqual(Vectors.hex(Pcm.toBytes(samples)), le["hex"]!.str!)
        XCTAssertEqual(Pcm.toSamples(Vectors.hex(le["hex"]!.str!)), samples)
        for c in v["rms_level"]!.obj["cases"]!.arr.map(\.obj) {
            XCTAssertEqual(Pcm.rmsLevel(Vectors.hex(c["hex"]!.str!)), c["level"]!.num!, accuracy: 1e-9, "\(c)")
        }
        let ds = v["downsampler"]!.obj
        for c in ds["cases"]!.arr.map(\.obj) {
            let d = Downsampler(inRate: c["in_rate"]!.int!, outRate: c["out_rate"]!.int!, frameSamples: c["frame_samples"]!.int!)
            var frames: [[Int16]] = []
            for push in c["pushes"]!.arr { frames += d.push(push.arr.map { $0.num! }) }
            let expected = c["frames"]!.arr.map { $0.arr.map { Int16($0.int!) } }
            XCTAssertEqual(frames, expected, c["name"]!.str!)
            XCTAssertEqual(d.pending, c["pending"]!.int!, c["name"]!.str!)
        }
        let count = ds["count"]!.obj
        let d = Downsampler(inRate: count["in_rate"]!.int!, outRate: count["out_rate"]!.int!, frameSamples: count["frame_samples"]!.int!)
        var n = 0
        for _ in 0..<count["pushes"]!.int! { n += d.push([Double](repeating: 0, count: count["push_size"]!.int!)).count }
        XCTAssertEqual(n, count["frames"]!.int!)
        XCTAssertEqual(d.pending, count["pending"]!.int!)
    }

    private func parse(_ s: String) throws -> JSONValue {
        try JSONDecoder().decode(JSONValue.self, from: Data(s.utf8))
    }
}
