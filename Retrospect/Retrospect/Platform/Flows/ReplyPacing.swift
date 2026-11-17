//
//  ReplyPacing.swift
//  A19 (perf audit, 16 Nov): when to ask a reply door again. The doors answer `upstream_timeout` while Retro is
//  still writing and say how soon to look (`retryAfterSeconds`: the seconds left of a send in flight, then at most
//  20 s). The app waits exactly that, never a fixed 20 s when the server said sooner, and never asks sooner than it
//  said. The asking is capped by time: a wait that would run past the door's budget ends it (the fixed line shows
//  until the next look), so a far-off hint (an hour of `rate_limited`) costs no more requests at all.
//
import Foundation

extension Flows {
    enum ReplyPacing {
        /// The wait when the server gave none (a dropped line, a bare timeout).
        static let fallback: Duration = .seconds(20)
        /// The shortest wait, whatever the server says.
        static let shortest: Duration = .seconds(1)
        /// However short the waits, one reply is never asked for more often than this in one run.
        static let mostAsks = 40

        /// How long to wait before ask number `asked + 1`; nil when the asking ends here.
        static func wait(after failure: Backend.Failure, asked: Int, waited: Duration, budget: Duration) -> Duration? {
            guard asked < mostAsks else { return nil }
            let wait = max(failure.retryAfter ?? fallback, shortest)
            return waited + wait <= budget ? wait : nil
        }
    }
}
