import Foundation
@_exported import VoiceMintCore

/// Delegate callbacks, on the main queue. All optional.
public protocol VoiceMintSessionDelegate: AnyObject {
    func voiceMintSession(_ session: VoiceMintSession, didChangeState state: SessionState)
    func voiceMintSession(_ session: VoiceMintSession, didReceiveTranscript text: String, role: Speaker, isFinal: Bool)
    func voiceMintSession(_ session: VoiceMintSession, agentAudioLevel level: Double)
    func voiceMintSession(_ session: VoiceMintSession, didFailWith error: VoiceMintError)
    func voiceMintSession(_ session: VoiceMintSession, didEndWith reason: EndReason)
}

public extension VoiceMintSessionDelegate {
    func voiceMintSession(_ session: VoiceMintSession, didChangeState state: SessionState) {}
    func voiceMintSession(_ session: VoiceMintSession, didReceiveTranscript text: String, role: Speaker, isFinal: Bool) {}
    func voiceMintSession(_ session: VoiceMintSession, agentAudioLevel level: Double) {}
    func voiceMintSession(_ session: VoiceMintSession, didFailWith error: VoiceMintError) {}
    func voiceMintSession(_ session: VoiceMintSession, didEndWith reason: EndReason) {}
}

public enum VoiceMintConfigError: Error, Equatable {
    /// `baseURL` must be https:// (http:// only for localhost), `agentId` non-empty, `wsURL` wss://.
    case invalidURL(String)
}

/// One voice conversation with a VoiceMint agent.
///
/// ```swift
/// let session = try VoiceMintSession(token: minted.token, agentId: agentId)
/// session.onState = { state in … }          // or a delegate, or `for await e in session.events()`
/// session.start()
/// …
/// session.stop()
/// ```
///
/// `token` is a single-use `vm_lst_…` live-session token your backend minted
/// less than 60 s ago. Never put a `vm_sk_…` secret key in an app: the session
/// refuses it. Ask for the microphone first (`VoiceMintPermissions`). A session
/// is used once; foreground only (v1).
public final class VoiceMintSession {
    public static let version = "0.1.0"

    // Closures, on the main queue.
    public var onState: ((SessionState) -> Void)?
    public var onTranscript: ((Speaker, String, Bool) -> Void)?
    public var onAgentAudioLevel: ((Double) -> Void)?
    public var onError: ((VoiceMintError) -> Void)?
    public var onEnd: ((EndReason) -> Void)?
    public weak var delegate: VoiceMintSessionDelegate?

    private var core: SessionCore!
    private let streamsLock = NSLock()
    private var continuations: [UUID: AsyncStream<VoiceMintEvent>.Continuation] = [:]
    private var finished = false

    /// For tests and custom platforms: inject the socket and the audio engine.
    public init(token: String, wsURL: String, transport: LiveTransport, audio: AudioEngine) {
        core = SessionCore(token: token, wsURL: wsURL, transport: transport, audio: audio) { [weak self] event in
            self?.dispatch(event)
        }
    }

    #if canImport(AVFoundation) && os(iOS)
    /// Socket `wss://…/api/v1/agents/{agentId}/live` on `baseURL` (default: production).
    public convenience init(token: String, agentId: String, baseURL: String = LiveURLs.defaultBaseURL,
                            configuration: URLSessionConfiguration = .default) throws {
        guard let url = LiveURLs.forAgent(baseURL: baseURL, agentId: agentId) else {
            throw VoiceMintConfigError.invalidURL(baseURL)
        }
        self.init(token: token, wsURL: url, transport: URLSessionTransport(configuration: configuration),
                  audio: VoiceProcessingAudioEngine())
    }

    /// From your backend's mint response: `ws_url` + `token`.
    public static func fromLiveSession(token: String, wsURL: String,
                                       configuration: URLSessionConfiguration = .default) throws -> VoiceMintSession {
        guard LiveURLs.isValidWsURL(wsURL) else { throw VoiceMintConfigError.invalidURL(wsURL) }
        return VoiceMintSession(token: token, wsURL: wsURL, transport: URLSessionTransport(configuration: configuration),
                                audio: VoiceProcessingAudioEngine())
    }
    #endif

    public var state: SessionState? { core.state }
    public var sessionId: String? { core.sessionId }
    public var isMuted: Bool { core.isMuted }

    /// Connect and start talking. Returns at once; follow the events. Only the first call counts.
    public func start() { core.start() }

    /// Hang up (sends `{"type":"stop"}`); safe any time, any number of times.
    public func stop() { core.stop() }

    /// Stop sending the microphone (the agent hears silence); the session stays open.
    public func mute(_ muted: Bool) { core.mute(muted) }

    /// Typed input while live; false when not sent (not live yet, or blank).
    @discardableResult
    public func sendText(_ text: String) -> Bool { core.sendText(text) }

    /// Every event from now on, in order; the stream finishes when the session ends.
    public func events() -> AsyncStream<VoiceMintEvent> {
        AsyncStream(bufferingPolicy: .bufferingNewest(1024)) { continuation in
            let id = UUID()
            streamsLock.lock()
            if finished {
                streamsLock.unlock()
                continuation.finish()
                return
            }
            continuations[id] = continuation
            streamsLock.unlock()
            continuation.onTermination = { [weak self] _ in
                guard let self else { return }
                self.streamsLock.lock()
                self.continuations[id] = nil
                self.streamsLock.unlock()
            }
        }
    }

    /// Start, then wait until the session ends; returns why.
    public func run() async -> EndReason {
        let stream = events()
        start()
        for await event in stream {
            if case let .end(reason) = event { return reason }
        }
        return .error
    }

    // MARK: delivery (called under the core's lock: hand off only)

    private func dispatch(_ event: VoiceMintEvent) {
        streamsLock.lock()
        let targets = Array(continuations.values)
        if case .end = event {
            finished = true
            continuations.removeAll()
        }
        streamsLock.unlock()
        for c in targets {
            c.yield(event)
            if case .end = event { c.finish() }
        }
        DispatchQueue.main.async { [weak self] in self?.deliver(event) }
    }

    private func deliver(_ event: VoiceMintEvent) {
        switch event {
        case let .state(s):
            onState?(s)
            delegate?.voiceMintSession(self, didChangeState: s)
        case let .transcript(role, text, isFinal):
            onTranscript?(role, text, isFinal)
            delegate?.voiceMintSession(self, didReceiveTranscript: text, role: role, isFinal: isFinal)
        case let .agentAudioLevel(level):
            onAgentAudioLevel?(level)
            delegate?.voiceMintSession(self, agentAudioLevel: level)
        case let .error(error):
            onError?(error)
            delegate?.voiceMintSession(self, didFailWith: error)
        case let .end(reason):
            onEnd?(reason)
            delegate?.voiceMintSession(self, didEndWith: reason)
        }
    }
}
