import Foundation
@testable import VoiceMintCore

/// Loads protocol/test-vectors (relative to this file: no bundled copy that could drift).
enum Vectors {
    static let dir: URL = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent() // VoiceMintCoreTests
        .deletingLastPathComponent() // Tests
        .deletingLastPathComponent() // package root
        .appendingPathComponent("protocol/test-vectors")

    static func load(_ name: String) throws -> [String: JSONValue] {
        let data = try Data(contentsOf: dir.appendingPathComponent(name))
        guard case let .object(o) = try JSONDecoder().decode(JSONValue.self, from: data) else {
            throw NSError(domain: "vectors", code: 1)
        }
        return o
    }

    static func hex(_ s: String) -> Data {
        var out = Data()
        var i = s.startIndex
        while i < s.endIndex {
            let j = s.index(i, offsetBy: 2)
            out.append(UInt8(s[i..<j], radix: 16)!)
            i = j
        }
        return out
    }

    static func hex(_ d: Data) -> String { d.map { String(format: "%02x", $0) }.joined() }
}

extension JSONValue {
    var str: String? { if case let .string(s) = self { return s }; return nil }
    var num: Double? { if case let .number(d) = self { return d }; return nil }
    var int: Int? { num.map { Int($0) } }
    var bool: Bool? { if case let .bool(b) = self { return b }; return nil }
    var arr: [JSONValue] { if case let .array(a) = self { return a }; return [] }
    var obj: [String: JSONValue] { if case let .object(o) = self { return o }; return [:] }
    var isNull: Bool { self == .null }
}
