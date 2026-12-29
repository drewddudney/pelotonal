import SwiftUI
import RideCore

/// How long an accepted partner code opens the locked apps, picked on the code entry once the code works.
struct CodeTime {
    /// A code was accepted a moment ago and its length is still to be picked: the sheet opens on the picker.
    var waiting: Bool
    /// The most one code opens, in seconds (`PartnerCode.longest`).
    var most: Int
    /// The person's "Use Now" lengths, in minutes, as quick picks.
    var presets: [Int]
    /// The apps are already open: the time picked is added.
    var adding: Bool
    /// Opens the apps for that many seconds. False when the accepted code isn't waiting any more.
    var open: (Int) -> Bool
}

/// Typing a six-digit code from the partner's phone: to get in with nothing banked, or to approve a change that
/// weakens the lock. Says plainly why a code didn't work. To get in (`time`), an accepted code then asks how long it
/// opens the apps, and the sheet closes once that's picked.
struct CodeEntrySheet: View {
    let title: String
    /// What the code is for, above the field.
    let message: String
    /// The changes being approved, listed under the message.
    var changes: [String] = []
    let partner: Rider
    let submit: (String) -> PartnerCodeGate.Result
    /// Getting in: the length is picked after the code works. Nil for a change waiting for approval, which is made
    /// as soon as the code is accepted.
    var time: CodeTime? = nil
    @Environment(\.dismiss) private var dismiss
    @State private var code = ""
    @State private var problem: String?
    /// The code worked and the length is being picked.
    @State private var picking = false
    @FocusState private var focused: Bool
    @RowScale private var scale
    /// Half as high as a capital: where the dot before a line stands.
    @ScaledMetric(relativeTo: .body) private var middle: CGFloat = 6

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 22) {
                    if picking, let time {
                        choosing(time)
                    } else {
                        entry
                    }
                }
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, Gym.margin).padding(.top, 8).padding(.bottom, 24)
                .frame(maxWidth: .infinity)
                .animation(Motion.fade, value: problem)
                .animation(Motion.fade, value: picking)
            }
            .scrollBounceBehavior(.basedOnSize)
            .background(Theme.background)
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Gym.CloseSign { dismiss() }
                }
            }
        }
        .presentationDetents([.large])
        .sensoryFeedback(.success, trigger: picking) { _, now in now }
        .sensoryFeedback(.error, trigger: problem) { _, now in now != nil }
        .onAppear {
            // Back on the code entry within a few minutes of a code that worked: the picker, not the field.
            picking = time?.waiting ?? false
            focused = !picking
        }
    }

    // MARK: The code

    @ViewBuilder private var entry: some View {
        VStack(spacing: 12) {
            RiderAvatar(rider: partner, size: 72, ring: false)
            Text(message).font(.subheadline).foregroundStyle(Theme.soft)
        }
        if !changes.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                ForEach(changes, id: \.self) { change in
                    HStack(alignment: .firstTextBaseline, spacing: 10) {
                        Theme.Dot(color: Theme.secondary, size: 6 * scale).alignmentGuide(.firstTextBaseline) { $0[VerticalAlignment.center] + middle }
                        Text(change).font(.body.weight(.medium)).foregroundStyle(Theme.text)
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        Gym.CodeCells(code: $code, focused: $focused, digits: PartnerCode.digits, label: "\(partner.name)’s six-digit code", wrong: problem != nil)
            .onChange(of: code) { _, typed in
                let digits = String(typed.filter { $0.isASCII && $0.isNumber }.prefix(PartnerCode.digits))
                if digits != typed { code = digits }
                // The message about the last code stays until a new one is being typed (the field is
                // emptied after a code that didn't work).
                if !digits.isEmpty { problem = nil }
            }
        if let problem {
            Text(problem).font(.subheadline).foregroundStyle(Theme.red).transition(.opacity)
        }
        Button(action: send) { PillLabel("Use Code") }
            .buttonStyle(.filledPill)
            .disabled(code.count != PartnerCode.digits)
        Text("\(partner.name) finds it under Profile, Partner Code.\nEach code works once.")
            .font(.footnote).foregroundStyle(Theme.secondary)
    }

    // MARK: How long

    @ViewBuilder private func choosing(_ time: CodeTime) -> some View {
        HStack(spacing: 6) {
            Image(systemName: "checkmark.circle.fill").foregroundStyle(Theme.connected).accessibilityHidden(true)
            Text("\(partner.name)’s code worked").foregroundStyle(Theme.soft)
        }
        .font(.subheadline.weight(.semibold))
        Text(time.adding ? "How Much Longer?" : "How Long?").font(.title.bold()).foregroundStyle(Theme.text).accessibilityAddTraits(.isHeader)
        UnlockPicker(balance: time.most, presets: time.presets, adding: time.adding, purpose: .code) { seconds in
            if time.open(seconds) {
                dismiss()
            } else {
                // The code was accepted too long ago (or used already): back to the field for a new one.
                picking = false
                problem = "That code isn’t waiting anymore. Ask \(partner.name) to tap New Code, and type that one."
            }
        }
        Text("The code holds for \(Int(PartnerCode.grantLife / 60)) minutes.\nIf this closes, tap \(partner.name)’s Code again.")
            .font(.footnote).foregroundStyle(Theme.secondary)
    }

    private func send() {
        switch submit(code) {
        case .accepted:
            if time != nil {
                code = ""
                focused = false
                picking = true
            } else {
                dismiss()
            }
        case .wrong(let left):
            problem = "That isn’t the code on \(partner.name)’s iPhone right now.\n\(left) more \(left == 1 ? "try" : "tries")."
            code = ""
        case .used:
            problem = "That code was already used. Ask \(partner.name) to tap New Code for another one."
            code = ""
        case .blocked(let until):
            problem = "Too many wrong codes. Try again at \(until.formatted(date: .omitted, time: .shortened))."
            code = ""
        case .malformed:
            problem = "The code is six digits."
        }
    }
}
