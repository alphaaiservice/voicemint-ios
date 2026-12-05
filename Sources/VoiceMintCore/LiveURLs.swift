import Foundation

/// Rule C2 (protocol/MOBILE-PROTOCOL.md): where the live socket is. Vectors in urls.json.
public enum LiveURLs {
    public static let defaultBaseURL = "https://voicemint-api.alphaaiservice.com"

    private static let localHosts: Set<String> = ["localhost", "127.0.0.1", "::1", "[::1]", "10.0.2.2"]

    /// `https://host[/prefix]` + agent id -> `wss://host[/prefix]/api/v1/agents/{id}/live`, or nil when refused.
    public static func forAgent(baseURL: String, agentId: String) -> String? {
        guard !agentId.isEmpty, let c = components(baseURL), let host = c.host, !host.isEmpty else { return nil }
        let scheme: String
        switch c.scheme?.lowercased() {
        case "https", "wss": scheme = "wss"
        case "http", "ws":
            guard isLocal(host) else { return nil }
            scheme = "ws"
        default: return nil
        }
        var path = c.percentEncodedPath
        while path.hasSuffix("/") { path.removeLast() }
        let hostPart = host.contains(":") && !host.hasPrefix("[") ? "[\(host)]" : host
        let port = c.port.map { ":\($0)" } ?? ""
        return "\(scheme)://\(hostPart)\(port)\(path)/api/v1/agents/\(encodeSegment(agentId))/live"
    }

    /// A `ws_url` from the mint response is usable as is when wss:// (or ws:// to a local host).
    public static func isValidWsURL(_ wsURL: String) -> Bool {
        guard let c = components(wsURL), let host = c.host, !host.isEmpty else { return false }
        switch c.scheme?.lowercased() {
        case "wss": return true
        case "ws": return isLocal(host)
        default: return false
        }
    }

    /// Percent-encode everything but RFC 3986 unreserved characters.
    public static func encodeSegment(_ segment: String) -> String {
        var out = ""
        for b in segment.utf8 {
            switch b {
            case UInt8(ascii: "A")...UInt8(ascii: "Z"), UInt8(ascii: "a")...UInt8(ascii: "z"),
                 UInt8(ascii: "0")...UInt8(ascii: "9"), UInt8(ascii: "-"), UInt8(ascii: "."),
                 UInt8(ascii: "_"), UInt8(ascii: "~"):
                out.append(Character(UnicodeScalar(b)))
            default:
                out += String(format: "%%%02X", b)
            }
        }
        return out
    }

    private static func isLocal(_ host: String) -> Bool { localHosts.contains(host.lowercased()) }

    private static func components(_ value: String) -> URLComponents? {
        if value.trimmingCharacters(in: .whitespaces).isEmpty || value.contains(" ") { return nil }
        return URLComponents(string: value)
    }
}
