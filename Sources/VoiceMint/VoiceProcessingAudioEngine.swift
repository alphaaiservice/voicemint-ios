#if canImport(AVFoundation) && os(iOS)
import AVFoundation
import VoiceMintCore

/// Microphone + speaker for a live session (protocol/MOBILE-PROTOCOL.md section 4):
///
/// - `AVAudioSession` `.playAndRecord`, mode `.voiceChat`, `.defaultToSpeaker`
///   + `.allowBluetooth` (Bluetooth HFP headsets);
/// - `AVAudioEngine` with voice processing on the input node (Apple's echo
///   canceller, noise suppression, AGC); the agent plays through an
///   `AVAudioPlayerNode` on the same engine, so the canceller hears it;
/// - capture converted to PCM16 mono at the protocol rate with `AVAudioConverter`,
///   sent in 100 ms frames;
/// - `interruptionNotification` (phone call, Siri, another app) ends the session;
///   a media-services reset is an audio failure;
/// - a hardware configuration or route change (headset plugged in or out) that
///   stops the engine restarts it once at the new format; if that fails the
///   route is lost and the session ends (`audio-interrupted`), so the socket is
///   never left open with dead audio.
final class VoiceProcessingAudioEngine: AudioEngine {
    private let lock = NSLock()
    /// Teardown and route recovery, in order, off the session's thread.
    private let queue = DispatchQueue(label: "voicemint.audio", qos: .userInitiated)
    private var graph: Graph?
    private weak var callbacks: AudioCallbacks?
    private var observers: [NSObjectProtocol] = []
    private var pendingBuffers = 0
    private var generation = 0
    private var micBuffer = Data()

    func hasPermission() -> Bool {
        AVAudioSession.sharedInstance().recordPermission == .granted
    }

    func start(rateIn: Int, rateOut: Int, callbacks: AudioCallbacks) throws {
        self.callbacks = callbacks
        let session = AVAudioSession.sharedInstance()
        try session.setCategory(.playAndRecord, mode: .voiceChat, options: [.defaultToSpeaker, .allowBluetooth])
        try session.setPreferredIOBufferDuration(0.02)
        try session.setActive(true)

        let graph: Graph
        do {
            graph = try Graph(rateIn: rateIn, rateOut: rateOut) { [weak self] buffer, converter, wireFormat, frameBytes in
                self?.capture(buffer, converter: converter, wireFormat: wireFormat, frameBytes: frameBytes)
            }
            try graph.start()
        } catch {
            // stop() has no engine to tear down yet, so give the audio back to
            // other apps here; otherwise their playback stays paused.
            try? session.setActive(false, options: .notifyOthersOnDeactivation)
            throw error
        }

        lock.lock()
        self.graph = graph
        lock.unlock()
        observe(session, graph: graph)
    }

    func play(_ pcm: Data, rate: Int) {
        lock.lock()
        guard let graph else { lock.unlock(); return }
        let gen = generation
        pendingBuffers += 1
        lock.unlock()
        let samples = Pcm.toSamples(pcm)
        guard !samples.isEmpty,
              let buffer = AVAudioPCMBuffer(pcmFormat: graph.playFormat, frameCapacity: AVAudioFrameCount(samples.count)) else {
            finishedBuffer(gen)
            return
        }
        buffer.frameLength = AVAudioFrameCount(samples.count)
        let out = buffer.floatChannelData![0]
        for (i, s) in samples.enumerated() { out[i] = s < 0 ? Float(s) / 32768 : Float(s) / 32767 }
        graph.player.scheduleBuffer(buffer, completionCallbackType: .dataPlayedBack) { [weak self] _ in
            self?.finishedBuffer(gen)
        }
    }

    func flush() {
        lock.lock()
        generation += 1
        pendingBuffers = 0
        let player = graph?.player
        lock.unlock()
        player?.stop() // drops every scheduled buffer
        player?.play()
    }

    func stop() {
        lock.lock()
        let graph = self.graph
        self.graph = nil
        generation += 1
        pendingBuffers = 0
        micBuffer.removeAll()
        let observers = self.observers
        self.observers = []
        lock.unlock()
        observers.forEach(NotificationCenter.default.removeObserver)
        callbacks = nil
        guard let graph else { return }
        // Off the caller's thread: removeTap/stop may wait for an in-flight tap
        // callback, which may be waiting for the session's lock (held by our caller).
        // On the serial queue, so it runs after any route recovery in progress.
        queue.async {
            graph.shutdown()
            try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        }
    }

    // MARK: internals

    private func finishedBuffer(_ gen: Int) {
        lock.lock()
        guard gen == generation else { lock.unlock(); return }
        pendingBuffers = max(0, pendingBuffers - 1)
        let idle = pendingBuffers == 0
        lock.unlock()
        if idle { callbacks?.onPlaybackIdle() }
    }

    private func capture(_ buffer: AVAudioPCMBuffer, converter: AVAudioConverter, wireFormat: AVAudioFormat, frameBytes: Int) {
        let ratio = wireFormat.sampleRate / buffer.format.sampleRate
        let capacity = AVAudioFrameCount(Double(buffer.frameLength) * ratio) + 32
        guard let out = AVAudioPCMBuffer(pcmFormat: wireFormat, frameCapacity: capacity) else { return }
        var fed = false
        var error: NSError?
        converter.convert(to: out, error: &error) { _, status in
            if fed {
                status.pointee = .noDataNow
                return nil
            }
            fed = true
            status.pointee = .haveData
            return buffer
        }
        if error != nil || out.frameLength == 0 { return }
        let bytes = Data(bytes: out.int16ChannelData![0], count: Int(out.frameLength) * 2)
        lock.lock()
        micBuffer.append(bytes)
        var frames: [Data] = []
        while micBuffer.count >= frameBytes {
            frames.append(micBuffer.prefix(frameBytes))
            micBuffer.removeFirst(frameBytes)
        }
        lock.unlock()
        for f in frames { callbacks?.onMicFrame(Data(f)) }
    }

    /// The engine was restarted: whatever was scheduled on the player is gone.
    private func playbackDropped() {
        lock.lock()
        generation += 1
        pendingBuffers = 0
        lock.unlock()
        callbacks?.onPlaybackIdle()
    }

    private func isCurrent(_ graph: Graph) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return self.graph === graph
    }

    private func recover(_ graph: Graph, with recovery: AudioRouteRecovery) {
        queue.async { [weak self] in
            guard let self, self.isCurrent(graph) else { return }
            recovery.configurationChanged(graph)
        }
    }

    private func observe(_ session: AVAudioSession, graph: Graph) {
        let center = NotificationCenter.default
        let interruption = center.addObserver(forName: AVAudioSession.interruptionNotification, object: session,
                                              queue: nil) { [weak self] note in
            guard let raw = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt,
                  AVAudioSession.InterruptionType(rawValue: raw) == .began else { return }
            self?.callbacks?.onInterrupted()
        }
        let reset = center.addObserver(forName: AVAudioSession.mediaServicesWereResetNotification, object: session,
                                       queue: nil) { [weak self] _ in
            self?.callbacks?.onAudioFailure(VoiceMintAudioError.mediaServicesReset)
        }
        let recovery = AudioRouteRecovery(
            onRestarted: { [weak self] in self?.playbackDropped() },
            // Route lost: end the session like an OS interruption (protocol section 5).
            onLost: { [weak self] _ in self?.callbacks?.onInterrupted() }
        )
        // The engine stops itself when the hardware format changes (headset in or out).
        let configuration = center.addObserver(forName: .AVAudioEngineConfigurationChange, object: graph.engine,
                                               queue: nil) { [weak self] _ in
            self?.recover(graph, with: recovery)
        }
        // A route change can stop the engine as well; a running engine is left alone.
        let route = center.addObserver(forName: AVAudioSession.routeChangeNotification, object: session,
                                       queue: nil) { [weak self] _ in
            self?.recover(graph, with: recovery)
        }
        lock.lock()
        observers = [interruption, reset, configuration, route]
        lock.unlock()
    }
}

/// One engine with the voice-processing input tapped and a player node for the agent.
private final class Graph: RestartableAudioGraph {
    typealias Capture = (AVAudioPCMBuffer, AVAudioConverter, AVAudioFormat, Int) -> Void

    let engine = AVAudioEngine()
    let player = AVAudioPlayerNode()
    let playFormat: AVAudioFormat
    private let wireFormat: AVAudioFormat
    private let frameBytes: Int
    private let onCapture: Capture

    init(rateIn: Int, rateOut: Int, onCapture: @escaping Capture) throws {
        guard let playFormat = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: Double(rateOut),
                                             channels: 1, interleaved: false),
              let wireFormat = AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: Double(rateIn),
                                             channels: 1, interleaved: true) else {
            throw VoiceMintAudioError.unsupportedFormat
        }
        self.playFormat = playFormat
        self.wireFormat = wireFormat
        self.frameBytes = rateIn / 10 * 2 // 100 ms
        self.onCapture = onCapture
        try engine.inputNode.setVoiceProcessingEnabled(true)
        engine.attach(player)
        engine.connect(player, to: engine.mainMixerNode, format: playFormat)
    }

    var isRunning: Bool { engine.isRunning }

    /// Tap the microphone at the hardware's current format, then start.
    func start() throws {
        let input = engine.inputNode
        let inFormat = input.outputFormat(forBus: 0)
        // No input (sample rate 0) or no converter: installing the tap would raise.
        guard inFormat.sampleRate > 0, inFormat.channelCount > 0,
              let converter = AVAudioConverter(from: inFormat, to: wireFormat) else {
            throw VoiceMintAudioError.unsupportedFormat
        }
        let wireFormat = self.wireFormat
        let frameBytes = self.frameBytes
        let onCapture = self.onCapture
        input.installTap(onBus: 0, bufferSize: AVAudioFrameCount(inFormat.sampleRate / 10), format: inFormat) {
            buffer, _ in
            onCapture(buffer, converter, wireFormat, frameBytes)
        }
        engine.prepare()
        do {
            try engine.start()
        } catch {
            input.removeTap(onBus: 0)
            throw error
        }
        player.play()
    }

    func restart() throws {
        shutdown()
        try start()
    }

    func shutdown() {
        engine.inputNode.removeTap(onBus: 0)
        player.stop()
        engine.stop()
    }
}

enum VoiceMintAudioError: Error, CustomStringConvertible {
    case unsupportedFormat
    case mediaServicesReset

    var description: String {
        switch self {
        case .unsupportedFormat: return "The device does not support the audio format."
        case .mediaServicesReset: return "The system audio services were reset."
        }
    }
}
#endif
