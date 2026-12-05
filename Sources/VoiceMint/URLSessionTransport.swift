#if canImport(Darwin)
import Foundation
import VoiceMintCore

/// The live socket over `URLSessionWebSocketTask`. The token travels in the
/// subprotocol list (`voicemint.live`, `vm_lst_…`), never in the URL; a ping
/// every 20 s detects a dead network (protocol/MOBILE-PROTOCOL.md sections 2-3).
final class URLSessionTransport: NSObject, LiveTransport, URLSessionWebSocketDelegate {
    private let configuration: URLSessionConfiguration
    private var session: URLSession?
    private var task: URLSessionWebSocketTask?
    private weak var listener: TransportListener?
    private var pingTimer: DispatchSourceTimer?
    private let queue = DispatchQueue(label: "ai.voicemint.socket")
    private var reportedEnd = false

    init(configuration: URLSessionConfiguration = .default) {
        self.configuration = configuration
    }

    func connect(url: String, protocols: [String], listener: TransportListener) {
        self.listener = listener
        guard let u = URL(string: url) else {
            listener.onFailure(URLError(.badURL))
            return
        }
        let ops = OperationQueue()
        ops.underlyingQueue = queue
        ops.maxConcurrentOperationCount = 1
        let session = URLSession(configuration: configuration, delegate: self, delegateQueue: ops)
        let task = session.webSocketTask(with: u, protocols: protocols)
        task.maximumMessageSize = 4 * 1024 * 1024
        self.session = session
        self.task = task
        task.resume()
        receive(task)
    }

    func sendText(_ text: String) {
        task?.send(.string(text)) { _ in }
    }

    func sendBinary(_ data: Data) {
        task?.send(.data(data)) { _ in }
    }

    func close(code: Int) {
        queue.async { [self] in
            reportedEnd = true
            stopPings()
            task?.cancel(with: URLSessionWebSocketTask.CloseCode(rawValue: code) ?? .normalClosure, reason: nil)
            session?.finishTasksAndInvalidate() // breaks the session -> delegate cycle
            task = nil
            session = nil
        }
    }

    // MARK: receiving

    private func receive(_ task: URLSessionWebSocketTask) {
        task.receive { [weak self] result in
            guard let self else { return }
            switch result {
            case let .success(message):
                switch message {
                case let .string(text): self.listener?.onText(text)
                case let .data(data): self.listener?.onBinary(data)
                @unknown default: break
                }
                self.receive(task)
            case let .failure(error):
                self.queue.async {
                    // A server close arrives as a receive failure too: prefer its code.
                    if task.closeCode != .invalid {
                        self.reportClose(Int(task.closeCode.rawValue))
                    } else {
                        self.reportFailure(error)
                    }
                }
            }
        }
    }

    // MARK: URLSessionWebSocketDelegate (on `queue`)

    func urlSession(_ session: URLSession, webSocketTask: URLSessionWebSocketTask, didOpenWithProtocol protocol: String?) {
        listener?.onOpen()
        startPings(webSocketTask)
    }

    func urlSession(_ session: URLSession, webSocketTask: URLSessionWebSocketTask,
                    didCloseWith closeCode: URLSessionWebSocketTask.CloseCode, reason: Data?) {
        reportClose(Int(closeCode.rawValue))
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        if let error { reportFailure(error) }
    }

    private func reportClose(_ code: Int) {
        guard !reportedEnd else { return }
        reportedEnd = true
        stopPings()
        listener?.onClosed(code: code)
        session?.finishTasksAndInvalidate()
    }

    private func reportFailure(_ error: Error?) {
        guard !reportedEnd else { return }
        reportedEnd = true
        stopPings()
        listener?.onFailure(error)
        session?.invalidateAndCancel()
    }

    private func startPings(_ task: URLSessionWebSocketTask) {
        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now() + 20, repeating: 20)
        timer.setEventHandler { [weak self, weak task] in
            task?.sendPing { error in
                if let error { self?.queue.async { self?.reportFailure(error) } }
            }
        }
        timer.resume()
        pingTimer = timer
    }

    private func stopPings() {
        pingTimer?.cancel()
        pingTimer = nil
    }
}
#endif
