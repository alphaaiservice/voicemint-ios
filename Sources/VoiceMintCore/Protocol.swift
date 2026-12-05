import Foundation

/// The mobile protocol version this SDK implements (protocol/test-vectors/manifest.json).
public let voiceMintProtocolVersion = 1

public enum Speaker: String, Sendable {
    case user, agent
}

public enum SessionState: String, Sendable {
    case connecting, listening, speaking, ended, error
}

public enum ErrorKind: String, Sendable {
    case invalidToken = "invalid-token"
    case micDenied = "mic-denied"
    case audio
    case unauthenticated
    case noCredits = "no-credits"
    case forbidden
    case notFound = "not-found"
    case busy
    case connectionLost = "connection-lost"
    case connectFailed = "connect-failed"
    case server
}

public enum EndReason: String, Sendable {
    case user, server, error
    case audioInterrupted = "audio-interrupted"
}

/// What went wrong; `message` is the server's own explanation when it sent one.
public struct VoiceMintError: Error, Equatable, Sendable {
    public let kind: ErrorKind
    public let message: String?
    public let closeCode: Int?

    public init(kind: ErrorKind, message: String?, closeCode: Int?) {
        self.kind = kind
        self.message = message
        self.closeCode = closeCode
    }
}

/// Everything a session reports to the app, in order.
public enum VoiceMintEvent: Equatable, Sendable {
    case state(SessionState)
    case transcript(role: Speaker, text: String, isFinal: Bool)
    /// RMS of the agent audio, 0...1; 0 when the agent stops.
    case agentAudioLevel(Double)
    case error(VoiceMintError)
    case end(EndReason)
}

public enum ServerMessage: Equatable, Sendable {
    case ready(sessionId: String?, sampleRateIn: Int, sampleRateOut: Int)
    case interrupted
    case transcript(role: String, speaker: Speaker, text: String, isFinal: Bool, atSeconds: Double)
    case error(message: String)
    case unknown
}

/// The live voice wire format (protocol/MOBILE-PROTOCOL.md, rules C1, C3, C5).
public enum VoiceMintProtocol {
    public static let subprotocol = "voicemint.live"
    public static let tokenPrefix = "vm_lst_"
    public static let defaultRateIn = 16_000
    public static let defaultRateOut = 24_000

    public static let closeNormal = 1000
    public static let closeAbnormal = 1006
    public static let closeTryLater = 1013
    public static let closeUnauthorized = 4401
    public static let closeNoCredits = 4402
    public static let closeForbidden = 4403
    public static let closeNotFound = 4404
    public static let closeBusy = 4429

    /// C1: only a live-session token may be used on a device (never a vm_sk_ secret key).
    public static func isLiveToken(_ token: String) -> Bool {
        token.hasPrefix(tokenPrefix) && token.count > tokenPrefix.count
    }

    public static func subprotocols(token: String) -> [String] { [subprotocol, token] }

    /// C3: one server text frame; anything malformed is `.unknown`.
    public static func parseServerMessage(_ frame: String) -> ServerMessage {
        guard let data = frame.data(using: .utf8),
              let value = try? JSONDecoder().decode(JSONValue.self, from: data),
              case let .object(obj) = value,
              case let .string(type)? = obj["type"]
        else { return .unknown }
        switch type {
        case "ready":
            return .ready(
                sessionId: obj.string("session_id"),
                sampleRateIn: obj.positiveInt("sample_rate_in") ?? defaultRateIn,
                sampleRateOut: obj.positiveInt("sample_rate_out") ?? defaultRateOut
            )
        case "interrupted":
            return .interrupted
        case "transcript":
            let role = obj.string("role") ?? "persona"
            var isFinal = false
            if case .bool(true)? = obj["is_final"] { isFinal = true }
            return .transcript(
                role: role,
                speaker: speakerOf(role),
                text: obj.string("text") ?? "",
                isFinal: isFinal,
                atSeconds: obj.number("at_seconds") ?? 0
            )
        case "error":
            return .error(message: obj.string("message") ?? "")
        default:
            return .unknown
        }
    }

    /// `user`/`host` are the person; every other role is the agent.
    public static func speakerOf(_ role: String) -> Speaker {
        role == "user" || role == "host" ? .user : .agent
    }

    /// `{"type":"text","text":…}` for typed input, or nil when the trimmed text is empty.
    public static func textFrame(_ text: String) -> String? {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if t.isEmpty { return nil }
        return encode(["type": "text", "text": t])
    }

    public static let stopFrame: String = encode(["type": "stop"])

    /// C5: what a close means; nil for a normal end.
    public static func errorKindForClose(code: Int, wasLive: Bool, serverMessage: String?) -> ErrorKind? {
        let message = (serverMessage?.isEmpty ?? true) ? nil : serverMessage
        if let m = message?.lowercased(),
           ["credit", "insufficient", "balance", "payment required"].contains(where: { m.contains($0) }) {
            return .noCredits
        }
        switch code {
        case closeUnauthorized: return .unauthenticated
        case closeNoCredits: return .noCredits
        case closeForbidden: return .forbidden
        case closeNotFound: return .notFound
        case closeBusy, closeTryLater: return .busy
        default: break
        }
        if message != nil { return wasLive ? nil : .server }
        if code == closeNormal { return nil }
        return wasLive ? .connectionLost : .connectFailed
    }

    private static func encode(_ object: [String: String]) -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let data = (try? encoder.encode(object)) ?? Data("{}".utf8)
        return String(decoding: data, as: UTF8.self)
    }
}

/// A JSON value that keeps booleans, numbers and strings apart.
enum JSONValue: Decodable, Equatable {
    case null, bool(Bool), number(Double), string(String), array([JSONValue]), object([String: JSONValue])

    init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        if c.decodeNil() { self = .null }
        else if let b = try? c.decode(Bool.self) { self = .bool(b) }
        else if let d = try? c.decode(Double.self) { self = .number(d) }
        else if let s = try? c.decode(String.self) { self = .string(s) }
        else if let a = try? c.decode([JSONValue].self) { self = .array(a) }
        else { self = .object(try c.decode([String: JSONValue].self)) }
    }
}

extension Dictionary where Key == String, Value == JSONValue {
    func string(_ key: String) -> String? {
        if case let .string(s)? = self[key] { return s }
        return nil
    }

    func number(_ key: String) -> Double? {
        if case let .number(d)? = self[key] { return d }
        return nil
    }

    func positiveInt(_ key: String) -> Int? {
        guard let d = number(key), d > 0, d <= Double(Int32.max) else { return nil }
        return Int(d)
    }
}
