import Foundation

/// The socket, as the session needs it (URLSessionWebSocketTask on iOS, a fake in tests).
public protocol LiveTransport: AnyObject {
    /// Open the socket; report through `listener` (any thread). Hold the listener weakly.
    func connect(url: String, protocols: [String], listener: TransportListener)
    func sendText(_ text: String)
    func sendBinary(_ data: Data)
    func close(code: Int)
}

public protocol TransportListener: AnyObject {
    func onOpen()
    func onText(_ text: String)
    func onBinary(_ data: Data)
    /// The server closed the socket with `code`.
    func onClosed(code: Int)
    /// The network failed (no close code: treated as 1006).
    func onFailure(_ error: Error?)
}

/// Microphone + speaker (AVAudioEngine on iOS, a fake in tests).
public protocol AudioEngine: AnyObject {
    func hasPermission() -> Bool
    /// Start capture at `rateIn` and playback at `rateOut`; throw when the device refuses.
    /// Hold `callbacks` weakly.
    func start(rateIn: Int, rateOut: Int, callbacks: AudioCallbacks) throws
    func play(_ pcm: Data, rate: Int)
    /// Drop all queued playback now (barge-in).
    func flush()
    /// Release everything; safe any number of times, also before `start`. Must not block on callbacks.
    func stop()
}

public protocol AudioCallbacks: AnyObject {
    /// One PCM16 LE frame at the start's `rateIn`.
    func onMicFrame(_ pcm: Data)
    /// The playback queue drained.
    func onPlaybackIdle()
    /// The OS took the audio (incoming call, Siri, another app).
    func onInterrupted()
    /// The audio engine died mid-session.
    func onAudioFailure(_ error: Error?)
}

/// The session state machine (protocol/MOBILE-PROTOCOL.md rule C4), platform-free:
/// socket and audio injected, events to `sink` (called with the lock held: hand
/// off, never call back into the session). Every entry point is thread-safe.
/// Scenario vectors: protocol/test-vectors/scenarios.json.
public final class SessionCore: TransportListener, AudioCallbacks {
    private let token: String
    private let wsURL: String
    private let transport: LiveTransport
    private let audio: AudioEngine
    private let sink: (VoiceMintEvent) -> Void
    private let lock = NSRecursiveLock()

    private var started = false
    private var done = false
    private var live = false
    private var muted = false
    private var socketCreated = false
    private var socketOpen = false
    private var remoteClosed = false
    private var serverMessage: String?
    private var rateOut = VoiceMintProtocol.defaultRateOut
    private var _state: SessionState?
    private var _sessionId: String?

    public init(token: String, wsURL: String, transport: LiveTransport, audio: AudioEngine,
                sink: @escaping (VoiceMintEvent) -> Void) {
        self.token = token
        self.wsURL = wsURL
        self.transport = transport
        self.audio = audio
        self.sink = sink
    }

    public var state: SessionState? { locked { _state } }
    public var sessionId: String? { locked { _sessionId } }
    public var isMuted: Bool { locked { muted } }

    public func start() {
        locked {
            if started || done { return }
            started = true
            setState(.connecting)
            if !VoiceMintProtocol.isLiveToken(token) {
                return fail(VoiceMintError(kind: .invalidToken, message: nil, closeCode: nil), local: true)
            }
            if !audio.hasPermission() {
                return fail(VoiceMintError(kind: .micDenied, message: nil, closeCode: nil), local: true)
            }
            socketCreated = true
            transport.connect(url: wsURL, protocols: VoiceMintProtocol.subprotocols(token: token), listener: self)
        }
    }

    public func stop() { locked { endLocally(.user) } }

    public func mute(_ value: Bool) { locked { muted = value } }

    /// Typed input; true when it was sent.
    @discardableResult
    public func sendText(_ text: String) -> Bool {
        locked {
            guard live, !done, socketOpen, let frame = VoiceMintProtocol.textFrame(text) else { return false }
            transport.sendText(frame)
            return true
        }
    }

    // MARK: socket

    public func onOpen() {
        locked { if !done { socketOpen = true } }
    }

    public func onText(_ text: String) {
        locked {
            if done { return }
            switch VoiceMintProtocol.parseServerMessage(text) {
            case let .ready(sessionId, rateIn, out):
                if live { return }
                rateOut = out
                _sessionId = sessionId
                do {
                    try audio.start(rateIn: rateIn, rateOut: out, callbacks: self)
                } catch {
                    return fail(VoiceMintError(kind: .audio, message: "\(error)", closeCode: nil), local: true)
                }
                live = true
                setState(.listening)
            case .interrupted:
                audio.flush()
                quiet()
            case let .transcript(_, speaker, text, isFinal, _):
                if text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return }
                sink(.transcript(role: speaker, text: text, isFinal: isFinal))
            case let .error(message):
                serverMessage = message.isEmpty ? nil : message
            case .unknown:
                break
            }
        }
    }

    public func onBinary(_ data: Data) {
        locked {
            if done || !live || data.isEmpty { return }
            audio.play(data, rate: rateOut)
            if _state == .listening { setState(.speaking) }
            sink(.agentAudioLevel(Pcm.rmsLevel(data)))
        }
    }

    public func onClosed(code: Int) { locked { endRemotely(code: code) } }

    public func onFailure(_ error: Error?) { locked { endRemotely(code: VoiceMintProtocol.closeAbnormal) } }

    // MARK: audio

    public func onMicFrame(_ pcm: Data) {
        locked {
            if done || !live || muted || !socketOpen || pcm.isEmpty { return }
            transport.sendBinary(pcm)
        }
    }

    public func onPlaybackIdle() { locked { if !done { quiet() } } }

    public func onInterrupted() { locked { endLocally(.audioInterrupted) } }

    public func onAudioFailure(_ error: Error?) {
        locked {
            if done { return }
            fail(VoiceMintError(kind: .audio, message: error.map { "\($0)" }, closeCode: nil), local: true)
        }
    }

    // MARK: internals

    private func locked<T>(_ body: () -> T) -> T {
        lock.lock()
        defer { lock.unlock() }
        return body()
    }

    /// speaking -> listening, with level 0.
    private func quiet() {
        guard _state == .speaking else { return }
        setState(.listening)
        sink(.agentAudioLevel(0))
    }

    private func endLocally(_ reason: EndReason) {
        if done { return }
        teardown(local: true)
        setState(.ended)
        sink(.end(reason))
    }

    private func endRemotely(code: Int) {
        if done || !socketCreated { return }
        remoteClosed = true
        socketOpen = false
        if let kind = VoiceMintProtocol.errorKindForClose(code: code, wasLive: live, serverMessage: serverMessage) {
            return fail(VoiceMintError(kind: kind, message: serverMessage, closeCode: code), local: false)
        }
        teardown(local: false)
        setState(.ended)
        sink(.end(.server))
    }

    private func fail(_ error: VoiceMintError, local: Bool) {
        if done { return }
        teardown(local: local)
        sink(.error(error))
        setState(.error)
        sink(.end(.error))
    }

    /// Local: say stop if the socket is open. Always stop audio; close unless the server already did.
    private func teardown(local: Bool) {
        done = true
        live = false
        if local && socketOpen && !remoteClosed { transport.sendText(VoiceMintProtocol.stopFrame) }
        audio.stop()
        if socketCreated && !remoteClosed { transport.close(code: VoiceMintProtocol.closeNormal) }
        socketOpen = false
    }

    private func setState(_ next: SessionState) {
        if _state == next { return }
        _state = next
        sink(.state(next))
    }
}
