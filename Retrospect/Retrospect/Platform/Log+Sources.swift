import os

extension Platform.Log.SystemSink {
    /// The sources' and knows-you's doors (CN.google), kept apart so each switch stays small. The entitlement door
    /// (contract 01 §8) has its fixed lines here too: the door and its status, never a purchase.
    func record(sentSources path: Backend.PathTemplate, status: Int, ms: Int) {
        switch path {
        case .sources: logger.info("request /v2/sources: status \(status), \(ms) ms")
        case .sourceConnect: logger.info("request /v2/sources/:id/connect: status \(status), \(ms) ms")
        case .knowsYou: logger.info("request /v2/knows-you: status \(status), \(ms) ms")
        case .sourceConnected: logger.info("request /v2/sources/:id/connected: status \(status), \(ms) ms")
        case .sourceBatches: logger.info("request /v2/sources/:id/batches: status \(status), \(ms) ms")
        case .entitlement: logger.info("request /v2/entitlement: status \(status), \(ms) ms")
        default: break
        }
    }

    func record(unknownCodeFromSources path: Backend.PathTemplate) {
        switch path {
        case .sources: logger.error("unknown error code from /v2/sources")
        case .sourceConnect: logger.error("unknown error code from /v2/sources/:id/connect")
        case .knowsYou: logger.error("unknown error code from /v2/knows-you")
        case .sourceConnected: logger.error("unknown error code from /v2/sources/:id/connected")
        case .sourceBatches: logger.error("unknown error code from /v2/sources/:id/batches")
        case .entitlement: logger.error("unknown error code from /v2/entitlement")
        default: break
        }
    }

    func record(replayedSources path: Backend.PathTemplate) {
        switch path {
        case .sources: logger.info("401 on /v2/sources: refreshed and replayed once")
        case .sourceConnect: logger.info("401 on /v2/sources/:id/connect: refreshed and replayed once")
        case .knowsYou: logger.info("401 on /v2/knows-you: refreshed and replayed once")
        case .sourceConnected: logger.info("401 on /v2/sources/:id/connected: refreshed and replayed once")
        case .sourceBatches: logger.info("401 on /v2/sources/:id/batches: refreshed and replayed once")
        case .entitlement: logger.info("401 on /v2/entitlement: refreshed and replayed once")
        default: break
        }
    }
}
