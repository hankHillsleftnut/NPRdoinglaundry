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
        /// The most asks one reply can get inside `budget`: one, then one more after each wait, and no wait is
        /// under `shortest`. It follows from the budget (PR #420 L1: a fixed 40 gave up after about 40 s of 1 s
        /// hints, long before a 300 s reply), so the count can never end the asking before the time does.
        static func mostAsks(within budget: Duration) -> Int {
            Int(budget / shortest) + 1
        }

        /// How long to wait before ask number `asked + 1`; nil when the asking ends here.
        static func wait(after failure: Backend.Failure, asked: Int, waited: Duration, budget: Duration) -> Duration? {
            guard asked < mostAsks(within: budget) else { return nil }
            let wait = max(failure.retryAfter ?? fallback, shortest)
            return waited + wait <= budget ? wait : nil
        }
    }
}
