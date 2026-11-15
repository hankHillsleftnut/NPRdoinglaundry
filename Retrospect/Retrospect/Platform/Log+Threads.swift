import os

extension Platform.Log.SystemSink {
    /// The threads doors (24b, contract 02 §2b), kept apart so each switch stays small.
    func record(sentThreads path: Backend.PathTemplate, status: Int, ms: Int) {
        switch path {
        case .journalMessages: logger.info("request /v2/journal/messages: status \(status), \(ms) ms")
        case .threads: logger.info("request /v2/threads: status \(status), \(ms) ms")
        case .threadByID: logger.info("request /v2/threads/:id: status \(status), \(ms) ms")
        case .threadReply: logger.info("request /v2/threads/:id/messages/:mid/reply: status \(status), \(ms) ms")
        default: break
        }
    }

    func record(unknownCodeFromThreads path: Backend.PathTemplate) {
        switch path {
        case .journalMessages: logger.error("unknown error code from /v2/journal/messages")
        case .threads: logger.error("unknown error code from /v2/threads")
        case .threadByID: logger.error("unknown error code from /v2/threads/:id")
        case .threadReply: logger.error("unknown error code from /v2/threads/:id/messages/:mid/reply")
        default: break
        }
    }

    func record(replayedThreads path: Backend.PathTemplate) {
        switch path {
        case .journalMessages: logger.info("401 on /v2/journal/messages: refreshed and replayed once")
        case .threads: logger.info("401 on /v2/threads: refreshed and replayed once")
        case .threadByID: logger.info("401 on /v2/threads/:id: refreshed and replayed once")
        case .threadReply: logger.info("401 on /v2/threads/:id/messages/:mid/reply: refreshed and replayed once")
        default: break
        }
    }
}
