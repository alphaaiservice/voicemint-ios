import Foundation

/// PCM16 little-endian mono helpers (protocol/MOBILE-PROTOCOL.md section 4, vectors in pcm.json).
public enum Pcm {
    /// Clamp to [-1, 1]; negative x 32768, positive x 32767; nearest, ties away from zero.
    public static func floatToPcm16(_ sample: Double) -> Int16 {
        let s = sample.isNaN ? 0 : min(1, max(-1, sample))
        let q = s < 0 ? s * 32768 : s * 32767
        let r = q < 0 ? -((-q + 0.5).rounded(.down)) : (q + 0.5).rounded(.down)
        return Int16(r)
    }

    public static func toBytes(_ samples: [Int16]) -> Data {
        var out = Data(capacity: samples.count * 2)
        for s in samples {
            let v = UInt16(bitPattern: s)
            out.append(UInt8(v & 0xff))
            out.append(UInt8(v >> 8))
        }
        return out
    }

    /// Whole samples only: a trailing odd byte is ignored.
    public static func toSamples(_ data: Data) -> [Int16] {
        let bytes = [UInt8](data)
        var out = [Int16]()
        out.reserveCapacity(bytes.count / 2)
        var i = 0
        while i + 1 < bytes.count {
            out.append(Int16(bitPattern: UInt16(bytes[i]) | (UInt16(bytes[i + 1]) << 8)))
            i += 2
        }
        return out
    }

    /// RMS of the chunk / 32768, 0...1 (0 for an empty chunk).
    public static func rmsLevel(_ data: Data) -> Double {
        let samples = toSamples(data)
        if samples.isEmpty { return 0 }
        var sum = 0.0
        for s in samples {
            let v = Double(s)
            sum += v * v
        }
        return min(1, max(0, (sum / Double(samples.count)).squareRoot() / 32768))
    }
}

/// Device-rate audio -> PCM16 frames at `outRate` with a box filter; the
/// fractional position carries across calls, so 44.1 kHz in gives exactly
/// 16 000 samples a second (pcm.json "downsampler").
public final class Downsampler {
    private let ratio: Double
    private let frameSamples: Int
    private var frame: [Int16]
    private var pos = 0.0
    private var next: Double
    private var sum = 0.0
    private var count = 0

    public init(inRate: Int, outRate: Int, frameSamples: Int) {
        ratio = max(1, Double(inRate) / Double(outRate))
        self.frameSamples = frameSamples
        next = ratio
        frame = []
        frame.reserveCapacity(frameSamples)
    }

    /// Samples of the frame being filled.
    public var pending: Int { frame.count }

    public func push(_ input: [Double]) -> [[Int16]] {
        var done: [[Int16]] = []
        for x in input { step(x, &done) }
        return done
    }

    public func push(_ input: UnsafeBufferPointer<Float>) -> [[Int16]] {
        var done: [[Int16]] = []
        for x in input { step(Double(x), &done) }
        return done
    }

    private func step(_ x: Double, _ done: inout [[Int16]]) {
        sum += x
        count += 1
        pos += 1
        if pos >= next {
            next += ratio
            let s = sum / Double(count)
            sum = 0
            count = 0
            frame.append(Pcm.floatToPcm16(s))
            if frame.count == frameSamples {
                done.append(frame)
                frame = []
                frame.reserveCapacity(frameSamples)
            }
        }
        if pos > 1e7 {
            pos -= 1e7
            next -= 1e7
        }
    }
}
