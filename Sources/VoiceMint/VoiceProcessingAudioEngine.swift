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
///   a media-services reset is an audio failure.
final class VoiceProcessingAudioEngine: AudioEngine {
    private let lock = NSLock()
    private var engine: AVAudioEngine?
    private var player: AVAudioPlayerNode?
    private var playFormat: AVAudioFormat?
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

        let engine = AVAudioEngine()
        let input = engine.inputNode
        try input.setVoiceProcessingEnabled(true)

        let player = AVAudioPlayerNode()
        guard let playFormat = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: Double(rateOut),
                                             channels: 1, interleaved: false) else {
            throw VoiceMintAudioError.unsupportedFormat
        }
        engine.attach(player)
        engine.connect(player, to: engine.mainMixerNode, format: playFormat)

        let inFormat = input.outputFormat(forBus: 0)
        guard inFormat.sampleRate > 0,
              let wireFormat = AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: Double(rateIn),
                                             channels: 1, interleaved: true),
              let converter = AVAudioConverter(from: inFormat, to: wireFormat) else {
            throw VoiceMintAudioError.unsupportedFormat
        }
        let frameBytes = rateIn / 10 * 2 // 100 ms
        input.installTap(onBus: 0, bufferSize: AVAudioFrameCount(inFormat.sampleRate / 10), format: inFormat) {
            [weak self] buffer, _ in
            self?.capture(buffer, converter: converter, wireFormat: wireFormat, frameBytes: frameBytes)
        }

        engine.prepare()
        do {
            try engine.start()
        } catch {
            input.removeTap(onBus: 0)
            throw error
        }
        player.play()

        lock.lock()
        self.engine = engine
        self.player = player
        self.playFormat = playFormat
        lock.unlock()
        observe(session)
    }

    func play(_ pcm: Data, rate: Int) {
        lock.lock()
        guard let player, let playFormat else { lock.unlock(); return }
        let gen = generation
        pendingBuffers += 1
        lock.unlock()
        let samples = Pcm.toSamples(pcm)
        guard !samples.isEmpty,
              let buffer = AVAudioPCMBuffer(pcmFormat: playFormat, frameCapacity: AVAudioFrameCount(samples.count)) else {
            finishedBuffer(gen)
            return
        }
        buffer.frameLength = AVAudioFrameCount(samples.count)
        let out = buffer.floatChannelData![0]
        for (i, s) in samples.enumerated() { out[i] = s < 0 ? Float(s) / 32768 : Float(s) / 32767 }
        player.scheduleBuffer(buffer, completionCallbackType: .dataPlayedBack) { [weak self] _ in
            self?.finishedBuffer(gen)
        }
    }

    func flush() {
        lock.lock()
        generation += 1
        pendingBuffers = 0
        let player = self.player
        lock.unlock()
        player?.stop() // drops every scheduled buffer
        player?.play()
    }

    func stop() {
        lock.lock()
        let engine = self.engine
        let player = self.player
        self.engine = nil
        self.player = nil
        playFormat = nil
        generation += 1
        pendingBuffers = 0
        micBuffer.removeAll()
        let observers = self.observers
        self.observers = []
        lock.unlock()
        observers.forEach(NotificationCenter.default.removeObserver)
        callbacks = nil
        guard let engine else { return }
        // Off the caller's thread: removeTap/stop may wait for an in-flight tap
        // callback, which may be waiting for the session's lock (held by our caller).
        DispatchQueue.global(qos: .userInitiated).async {
            engine.inputNode.removeTap(onBus: 0)
            player?.stop()
            engine.stop()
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

    private func observe(_ session: AVAudioSession) {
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
        lock.lock()
        observers = [interruption, reset]
        lock.unlock()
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
