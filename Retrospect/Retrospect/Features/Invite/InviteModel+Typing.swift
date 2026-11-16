//
//  InviteModel+Typing.swift
//  Changes 40 and 51 (F149, F156, F161): when a typed code is checked, kept out of the model's own file. The
//  checks in flight live in `InviteTypingState`, which only this extension changes.
//
import Foundation

/// What the typed code's checks have in flight.
struct InviteTypingState {
    /// The rest after 8 characters before they are checked.
    var settling: Task<Void, Never>?
    /// The last edit added more than one character and made a whole code (a paste).
    var pastedWhole = false
    /// An 8 the server already refused quietly: not sent again.
    var refusedShort: String?
    /// The checks, one at a time, in order.
    var typedChecks: Task<Void, Never>?
    var typedPending: (code: String, task: Task<Void, Never>)?
    var typedTickets = 0
    /// An answer belongs to one edit, even if the person later types the same characters again.
    var edits = 0
}

// MARK: A typed code

/// When a typed code is checked (change 51, F161), kept out of the class body.
extension InviteModel {
    /// Review finding 4: until the server mints 8-character codes (`INVITE_CODE_LENGTH=8`), every real code is
    /// 13, so a pause after 8 characters is never checked (each such check spent a counted guess). Flip this in
    /// the same release that comes before the server switch (see the switch checklist).
    static let shortCodesMintedDefault = false
    /// How long 8 typed characters rest before they are checked: long enough that someone typing an older,
    /// 13-character code straight through never triggers it (the founder's pace is 190 ms a key), short enough
    /// that a new code feels answered at once.
    static let settle: Duration = .milliseconds(600)
    /// The same rest when keys come seconds apart (VoiceOver, Switch Control).
    static let settleSlowKeys: Duration = .seconds(4)

    /// Whatever the field holds now, normalised onto the tiles. When the check runs (change 51, F161):
    /// - 13 characters: at once, as always.
    /// - 8 characters typed key by key: after a rest with no ninth character, and quietly: a "no" keeps the
    ///   tiles and never shakes, because these 8 may be the start of an older code.
    /// - 8 or 13 arriving in one edit (a paste): at once.
    /// - any other count: never.
    func setCode(_ raw: String) {
        guard phase == .typed, !codeLocked, !clearing else { return }
        let next = TicketCode.tiles(from: raw)
        guard next != tiles else { return }
        invalidateTypedCheck()
        typing.pastedWhole = next.count - tiles.count > 1 && TicketCode.isWhole(next)
        tiles = next
        if notice == .wrongCode || notice == .typeFailed || notice == .typeOffline || notice == .unconfirmed {
            notice = nil
        }
        typing.settling?.cancel()
        typing.settling = nil
        if next.count == TicketCode.longLength || typing.pastedWhole {
            enqueueCheck(next, quiet: false)
        } else if next.count == TicketCode.shortLength, shortCodesMinted {
            restThenCheck(next)
        }
    }

    /// #39 (F255): the system Paste button handed over a link or a code. Only what reads as a code (the link's
    /// `/i/<code>`, `retrospect://invite/<code>` or the bare code) goes in, as a whole paste: checked at once, by
    /// the same counted door as typing. Anything else is dropped and the tiles stay. Returns whether it went in.
    @discardableResult
    func paste(_ texts: [String]) -> Bool {
        guard phase == .typed, !codeLocked, !clearing,
              let code = texts.lazy.compactMap(Routing.Parser.pastedInviteCode).first else { return false }
        if !tiles.isEmpty, tiles != code {
            setCode("") // a part typed before: the paste replaces it, and counts as one whole paste
        }
        setCode(code)
        return true
    }

    /// The tiles as they are now are checked: joins the check already queued or running for them, else starts
    /// one. `insisted` (the keyboard's return key) makes an 8 answer like any whole code: a "no" shakes and clears.
    func submitTyped(insisted: Bool = false) async {
        guard phase == .typed, TicketCode.isWhole(tiles) else { return }
        if let pending = typing.typedPending, pending.code == tiles {
            await pending.task.value
            return
        }
        typing.settling?.cancel()
        typing.settling = nil
        await enqueueCheck(tiles, quiet: !insisted && isQuiet(tiles)).value
    }

    /// 8 characters typed key by key are answered quietly; a pasted 8 and every 13 are not.
    private func isQuiet(_ code: String) -> Bool {
        code.count == TicketCode.shortLength && !typing.pastedWhole
    }

    private func restThenCheck(_ code: String) {
        let rest = slowKeys ? Self.settleSlowKeys : Self.settle
        let edit = typing.edits
        typing.settling = Task { [weak self, sleep] in
            await sleep(rest)
            guard !Task.isCancelled, let self, typing.edits == edit, phase == .typed, tiles == code else { return }
            typing.settling = nil
            enqueueCheck(code, quiet: true)
        }
    }

    /// One check at a time, in order: `LiveInviteSource` reads its answer from shared state, so two checks
    /// must never overlap. An answer only counts while the tiles still hold the code it was for.
    @discardableResult
    private func enqueueCheck(_ code: String, quiet: Bool) -> Task<Void, Never> {
        let before = typing.typedChecks
        let edit = typing.edits
        typing.typedTickets += 1
        let ticket = typing.typedTickets
        let task = Task { [weak self] in
            await before?.value
            await self?.runCheck(code, quiet: quiet, edit: edit)
            guard let self, typing.typedTickets == ticket else { return }
            typing.typedPending = nil
            typing.typedChecks = nil
        }
        typing.typedChecks = task
        typing.typedPending = (code, task)
        return task
    }

    private func runCheck(_ code: String, quiet: Bool, edit: Int) async {
        // Enqueued work belongs to the edit that scheduled it, including while it waits behind a check.
        guard !Task.isCancelled, typing.edits == edit, phase == .typed, tiles == code, !clearing else { return }
        if quiet, typing.refusedShort == code {
            refuseQuietly(code)
            return
        }
        let ticket = await source.type(code: code)
        // The person typed on or left entry while the server thought; matching characters alone are not ownership.
        guard !Task.isCancelled, typing.edits == edit, phase == .typed, tiles == code else { return }
        if quiet, case .refused(_, .invalid) = ticket {
            refuseQuietly(code)
            return
        }
        await receive(ticket, access: .waitlisted, typed: true)
    }

    /// The server said no to 8 typed characters. They may be a wrong code, or the first 8 of an older one, so
    /// the words say it didn't work and nothing else happens: the tiles stay, a ninth character carries on.
    /// f216: signed out, the public door's "no" may only mean "can't confirm" (past the day's cap it says that for
    /// a right code too), so it is "unconfirmed" with "sign in to check it", never "that code didn't work".
    private func refuseQuietly(_ code: String) {
        typing.refusedShort = code
        if signedOut {
            notice = .unconfirmed
            unconfirmedCodes += 1
        } else {
            notice = .wrongCode
            quietRefusals += 1
        }
    }

    func invalidateTypedCheck() {
        typing.edits += 1
        typing.settling?.cancel()
        typing.settling = nil
        typing.typedChecks?.cancel()
        typing.typedPending = nil
        source.invalidateTypedCheck()
    }

    /// How many tiles the row shows: 8, or 13 once a ninth character is typed (an older code).
    var tileSlots: Int {
        clearingSlots ?? TicketCode.slots(for: shownTiles.count)
    }
}
