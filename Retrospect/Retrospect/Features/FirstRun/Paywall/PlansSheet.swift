//
//  PlansSheet.swift
//  PW.everyone (contract 01 §8): the plans, risen over what the person was doing, when something they just did
//  needs a plan (a reply from retro, an answer from You). It is the paywall page itself (`PaywallPage`, same model,
//  same plans, same restore) without the tease's mini player: a headline that says what a plan is for, a line
//  that says their words are still here, and a close button. It is a sheet at the full detent on the design
//  system's host, so it can be pulled down or closed; nothing here is a gate. A confirmed plan (bought or
//  restored) closes it and asks again for what was refused (`Flows.PlanGate.unlocked`).
//
import SwiftUI

/// One visit of the plans over a page: a fresh model each time they rise.
struct PlansSheet: View {
    let paywall: any Flows.Paywall
    let reason: Flows.PlanGate.Reason
    let gate: Flows.PlanGate
    @State private var model: PaywallModel?

    var body: some View {
        if let model {
            PaywallPage(model: model, style: .over(reason), close: { gate.close() })
        } else {
            Color.clear
                .onAppear {
                    model = PaywallModel(paywall: paywall) { exit in
                        Self.settle(exit, on: gate)
                    }
                }
        }
    }

    /// What leaving the page means over someone's work: a confirmed plan asks again for what was refused; plans
    /// that couldn't be loaded just close (there is nothing to carry on to: they are already where they were).
    static func settle(_ exit: PaywallModel.Exit, on gate: Flows.PlanGate) {
        switch exit {
        case .subscribed, .restored: gate.unlocked()
        case .plansUnavailable: gate.close()
        }
    }
}

private struct PlansOverPage: ViewModifier {
    let reason: Flows.PlanGate.Reason
    let paywall: (any Flows.Paywall)?
    @Environment(\.planGate) private var gate

    func body(content: Content) -> some View {
        content
            // a sibling request, so it never nests another sheet's (as the You page's node sheet does)
            .background {
                Color.clear.rSheet(isPresented: shown, detent: .full) {
                    if let gate, let paywall {
                        PlansSheet(paywall: paywall, reason: reason, gate: gate)
                    }
                }
            }
    }

    /// Up only for this page's own reason, so two pages never ask for the same sheet.
    private var shown: Binding<Bool> {
        Binding(get: { gate?.raised == reason && paywall != nil }, set: { isShown in
            if !isShown {
                gate?.close()
            }
        })
    }
}

extension View {
    /// The plans rise over this page when the gate is raised for `reason` (PW.everyone). With no gate in the
    /// environment or no paywall (signed out, a sample page) nothing ever rises.
    func plansSheet(for reason: Flows.PlanGate.Reason, paywall: (any Flows.Paywall)?) -> some View {
        modifier(PlansOverPage(reason: reason, paywall: paywall))
    }
}
