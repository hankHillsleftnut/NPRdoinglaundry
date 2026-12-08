//
//  DemoVoiceSocket.swift
//  Retro Demo (DEBUG only): one WebSocket to OpenAI, for GPT-Live (`/v1/live/sessions`) or Realtime
//  (`/v1/realtime`). JSON goes out; every message comes back as raw bytes for the session to read on the
//  main actor. Adapted from the F376 Voice Lab socket. The key is only ever in the request header.
//
#if DEBUG
import Foundation

final class DemoVoiceSocket: NSObject, URLSessionWebSocketDelegate, @unchecked Sendable {
    typealias MessageHandler = @Sendable (Data) -> Void
    /// The socket ended; the text says why in plain words (a close code or a network error, never the key).
    typealias CloseHandler = @Sendable (_ reason: String, _ httpStatus: Int?) -> Void

    private let lock = NSLock()
    private var task: URLSessionWebSocketTask?
    private var session: URLSession?
    private var closed = false
    private var onClose: CloseHandler?
    private var onOpen: (@Sendable () -> Void)?

    func connect(url: URL, key: String, onOpen: @escaping @Sendable () -> Void, onMessage: @escaping MessageHandler, onClose: @escaping CloseHandler) {
        var request = URLRequest(url: url)
        request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        request.timeoutInterval = 15
        let session = URLSession(configuration: .ephemeral, delegate: self, delegateQueue: nil)
        let task = session.webSocketTask(with: request)
        task.maximumMessageSize = 16 * 1024 * 1024
        lock.lock()
        self.session = session
        self.task = task
        self.onClose = onClose
        self.onOpen = onOpen
        closed = false
        lock.unlock()
        task.resume()
        receive(on: task, onMessage: onMessage)
    }

    private func receive(on task: URLSessionWebSocketTask, onMessage: @escaping MessageHandler) {
        task.receive { [weak self] result in
            guard let self else { return }
            switch result {
            case let .success(message):
                switch message {
                case let .string(text): onMessage(Data(text.utf8))
                case let .data(data): onMessage(data)
                @unknown default: break
                }
                self.receive(on: task, onMessage: onMessage)
            case let .failure(error):
                let status = (task.response as? HTTPURLResponse)?.statusCode
                self.finish(Self.describe(error, status: status), status: status == 101 ? nil : status)
            }
        }
    }

    func send(_ object: [String: Any]) {
        guard let data = try? JSONSerialization.data(withJSONObject: object), let text = String(data: data, encoding: .utf8) else { return }
        lock.lock()
        let task = closed ? nil : task
        lock.unlock()
        task?.send(.string(text)) { _ in }
    }

    func close() {
        lock.lock()
        let task = task
        let session = session
        closed = true
        onClose = nil
        onOpen = nil
        self.task = nil
        self.session = nil
        lock.unlock()
        task?.cancel(with: .normalClosure, reason: nil)
        session?.invalidateAndCancel()
    }

    private func finish(_ reason: String, status: Int?) {
        lock.lock()
        let handler = closed ? nil : onClose
        closed = true
        onClose = nil
        lock.unlock()
        handler?(reason, status)
    }

    func urlSession(_: URLSession, webSocketTask _: URLSessionWebSocketTask, didOpenWithProtocol _: String?) {
        lock.lock()
        let handler = onOpen
        onOpen = nil
        lock.unlock()
        handler?()
    }

    func urlSession(_: URLSession, webSocketTask _: URLSessionWebSocketTask, didCloseWith closeCode: URLSessionWebSocketTask.CloseCode, reason: Data?) {
        let said = reason.flatMap { String(data: $0, encoding: .utf8) } ?? ""
        finish("the connection closed (\(closeCode.rawValue))\(said.isEmpty ? "" : ": \(said.prefix(160))")", status: nil)
    }

    private static func describe(_ error: any Error, status: Int?) -> String {
        if let status, status != 101 {
            return "openai refused the connection (http \(status))"
        }
        return "the connection dropped (\((error as NSError).localizedDescription))"
    }
}
#endif
