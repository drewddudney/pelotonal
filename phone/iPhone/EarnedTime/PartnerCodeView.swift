import SwiftUI
import CoreImage.CIFilterBuiltins
import RideCore

/// Partner Code (Profile → Partner Code): once the two iPhones are paired, the code that opens the *other* person's
/// phone, fresh every three minutes. This iPhone's own code is never shown here: it's on the partner's phone.
/// Needs no Screen Time entitlement, so it's in every build.
struct PartnerCodeView: View {
    @ObservedObject var earned: EarnedTimeStore
    @EnvironmentObject private var phone: PhoneStore
    /// Whose iPhone this is, picked before making a key (the bank's owner when the lock is set up here).
    @State private var mine: Rider?
    /// The key this iPhone just made, shown until the page closes so the other phone can scan it.
    @State private var made: PartnerInvite?
    @State private var scanning = false
    @State private var typing = false
    @State private var typed = ""
    @State private var problem: String?
    @State private var confirmingUnpair = false

    @ScaledMetric(relativeTo: .largeTitle) private var large: CGFloat = 62

    private var me: Rider { earned.pairingOwner(in: phone, choice: mine) }
    private var ownerFixed: Bool { earned.owner != nil }

    var body: some View {
        ScrollView {
            Gym.Column {
                if let pairing = earned.pairing {
                    if let made, made.key == pairing.key { invite(made, for: pairing.owner.partner.name) }
                    paired(pairing)
                } else if phone.members.count == 2, phone.members.contains(me), me.hasPartner {
                    unpaired
                } else {
                    Gym.Notice(title: "It Takes Two", detail: "Partner codes need two profiles on the same gym server.", mark: .key)
                }
                if earned.lockLeftOn {
                    Text("This iPhone’s app lock was turned on by a Pelotonal build that can lock apps. This build can’t lock or unlock them. If apps are still locked, install the lock build again and turn the lock off there, or switch off Pelotonal’s Screen Time access in Settings.")
                        .font(.footnote).foregroundStyle(Theme.secondary)
                }
            }
        }
        .background(Theme.background)
        .navigationTitle("Partner Code")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(isPresented: $scanning) { scanner }
        .task { await demo() }
    }

    // MARK: Paired

    @ViewBuilder private func paired(_ pairing: PartnerPairing) -> some View {
        let partner = pairing.owner.partner
        VStack(spacing: 22) {
            TimelineView(.periodic(from: .now, by: 1)) { context in
                let showing = earned.showing
                let code = pairing.codeForPartner(at: context.date, showing: showing)
                let left = EarnedTime.clockText(showing.secondsLeft(at: context.date)), ahead = showing.isAhead(at: context.date)
                VStack(spacing: 22) {
                    // Whose iPhone it opens, in a ring that runs down to the next code.
                    ZStack {
                        Gym.Ring(fraction: showing.fraction(at: context.date), color: Theme.rider(partner), lineWidth: 7)
                        RiderAvatar(rider: partner, size: 118, ring: false)
                    }
                    .frame(width: 152, height: 152)
                    VStack(spacing: 2) {
                        Text("Opens \(partner.name)’s iPhone").font(.headline).foregroundStyle(Theme.soft)
                        Text(PartnerCode.spaced(code)).font(.system(size: large, weight: .bold)).monospacedDigit().foregroundStyle(Theme.text)
                            .lineLimit(1).minimumScaleFactor(0.5)
                            .contentTransition(.numericText())
                            .accessibilityLabel("Code for \(partner.name)’s iPhone: \(code.map(String.init).joined(separator: " "))")
                        Text(ahead ? "Shows for \(left) more" : "New code in \(left)").font(.subheadline).monospacedDigit().foregroundStyle(Theme.secondary)
                    }
                    newCode(showing, partner: partner.name, now: context.date)
                }
            }
            Text("Read it to \(partner.name) when asked. It opens \(partner.name)’s apps for up to \(PartnerCode.longestWords), or lets a change to the lock through.\nEach code works once.")
                .font(.footnote).foregroundStyle(Theme.secondary)
        }
        .multilineTextAlignment(.center)
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity)
        VStack(alignment: .leading, spacing: 0) {
            Gym.Row(.sign(.phone), "This iPhone", detail: "Its own code is on \(partner.name)’s, never here", words: "\(pairing.owner.name)’s", chevron: false)
            Gym.Row(.sign(.key), "Pairing Check", detail: "The same on both iPhones", figure: pairing.key.check, chevron: false, rule: false)
            Button { confirmingUnpair = true } label: {
                Text("Unpair").font(.body.weight(.semibold)).foregroundStyle(Theme.red).frame(maxWidth: .infinity)
            }
            .buttonStyle(.pill)
            .confirmationDialog("Unpair from \(partner.name)’s iPhone?", isPresented: $confirmingUnpair, titleVisibility: .visible) {
                Button("Unpair", role: .destructive) { made = nil; earned.unpair() }
            } message: {
                Text(earned.isOn ? "The lock is on, so this needs \(partner.name)’s code first." : "Neither phone’s codes will work for the other until you pair again.")
            }
            .padding(.top, 18)
            if earned.isOn {
                Text("Needs \(partner.name)’s code while the lock is on.").font(.footnote).foregroundStyle(Theme.secondary)
                    .multilineTextAlignment(.center).frame(maxWidth: .infinity).padding(.top, 10)
            }
        }
    }

    /// New Code: the next code at once, for when the one showing was just used. The other iPhone takes codes only a few
    /// steps ahead of its clock, so at that limit the button waits for the clock to move on.
    private func newCode(_ showing: PartnerCodeShowing, partner: String, now: Date) -> some View {
        let wait = showing.secondsUntilNew(at: now)
        return Button {
            withAnimation(Motion.fade) { _ = earned.newCode() }
        } label: {
            PillLabel(wait == 0 ? "New Code" : "New Code in \(EarnedTime.clockText(wait))", systemImage: "arrow.clockwise").monospacedDigit()
        }
        .buttonStyle(.pill)
        .disabled(wait > 0)
        .accessibilityHint("Shows the next code for \(partner)’s iPhone now")
    }

    /// The key just made here, for the other iPhone to scan or type.
    private func invite(_ invite: PartnerInvite, for partner: String) -> some View {
        VStack(spacing: 18) {
            VStack(spacing: 6) {
                Text("Pair \(partner)’s iPhone").font(.title.bold()).foregroundStyle(Theme.text).accessibilityAddTraits(.isHeader)
                Text("On it, open Profile, Partner Code, and scan this.").font(.subheadline).foregroundStyle(Theme.secondary)
            }
            if let image = Self.qr(invite.qrPayload) {
                Image(uiImage: image).interpolation(.none).resizable().scaledToFit()
                    .frame(width: 216, height: 216)
                    .padding(16)
                    .background(Color.white, in: .rect(cornerRadius: 24, style: .continuous))
                    .accessibilityLabel("Pairing key as a QR code")
            }
            Text(invite.text).font(.body.weight(.semibold)).monospaced().foregroundStyle(Theme.text)
                .lineLimit(1).minimumScaleFactor(0.6)
                .textSelection(.enabled)
            Text("Or type the 20 characters there.\nThe key is gone from here once you leave this page.")
                .font(.footnote).foregroundStyle(Theme.secondary)
        }
        .multilineTextAlignment(.center)
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity)
    }

    // MARK: Not paired

    @ViewBuilder private var unpaired: some View {
        let partner = me.partner
        VStack(spacing: 22) {
            HStack(spacing: -16) {
                RiderAvatar(rider: me, size: 112, ring: false)
                Gym.Mark(.key, size: 28, grows: false).foregroundStyle(Theme.text).frame(width: 60, height: 60)
                    .background(Theme.card, in: .circle).overlay { Circle().strokeBorder(Theme.background, lineWidth: 5).padding(-5) }
                    .zIndex(1)
                RiderAvatar(rider: partner, size: 112, ring: false)
            }
            .padding(.top, 8)
            VStack(spacing: 8) {
                Text("Pair Your iPhones").font(.title.bold()).foregroundStyle(Theme.text).accessibilityAddTraits(.isHeader)
                Text("Each one shows the code that opens the other, for when nothing is banked.")
                    .font(.subheadline).foregroundStyle(Theme.secondary)
            }
            if ownerFixed {
                Text("This is \(me.name)’s iPhone.").font(.subheadline).foregroundStyle(Theme.soft)
            } else {
                let words = Text("This iPhone is").font(.body).foregroundStyle(Theme.text).fixedSize()
                let whose = Gym.Segments(options: phone.members.map { (value: $0, title: "\($0.name)’s") },
                                         selection: Binding(get: { me }, set: { mine = $0 }))
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 14) { words; whose }
                    VStack(spacing: 10) { words; whose }
                }
            }
            VStack(spacing: 10) {
                Button {
                    guard let invite = PartnerInvite.make(from: me) else {
                        problem = "Couldn’t make a pairing key. Check both profiles and try again."
                        return
                    }
                    made = invite
                    earned.pair(making: invite)
                } label: { PillLabel("Make a Key", systemImage: "qrcode") }
                    .buttonStyle(PillStyle(filled: !typing))
                Button { problem = nil; scanning = true } label: { PillLabel("Scan \(partner.name)’s Key", systemImage: "qrcode.viewfinder") }
                    .buttonStyle(.pill)
                Button { problem = nil; withAnimation(Motion.fade) { typing.toggle() } } label: { PillLabel("Type \(partner.name)’s Key", systemImage: "keyboard") }
                    .buttonStyle(.pill)
                if typing {
                    TextField("XXXXX-XXXXX-XXXXX-XXXXX", text: $typed)
                        .font(.body.weight(.medium)).monospaced().multilineTextAlignment(.center)
                        .textInputAutocapitalization(.characters).autocorrectionDisabled()
                        .foregroundStyle(Theme.text)
                        .fieldShape()
                        .onSubmit(joinTyped)
                        .padding(.top, 8)
                    Button(action: joinTyped) { PillLabel("Pair") }.buttonStyle(.filledPill)
                }
                if let problem { Text(problem).font(.subheadline).foregroundStyle(Theme.red).padding(.top, 4) }
            }
            Text("Make the key on one iPhone,\nthen scan or type it on the other.")
                .font(.footnote).foregroundStyle(Theme.secondary)
        }
        .multilineTextAlignment(.center)
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity)
    }

    private func joinTyped() {
        guard let invite = PartnerInvite(text: typed, members: phone.members) else {
            problem = "That key doesn’t check out. Compare it with the other iPhone: 20 letters and digits."
            return
        }
        join(invite)
    }

    private func join(_ invite: PartnerInvite) {
        if let trouble = earned.problem(with: invite) { problem = trouble; return }
        earned.pair(joining: invite)
        typed = ""; typing = false; problem = nil
    }

    private var scanner: some View {
        NavigationStack {
            ScanPairingView { payload in
                guard let invite = PartnerInvite(qrPayload: payload, members: phone.members) else { return false }
                scanning = false
                join(invite)
                return true
            }
            .navigationTitle("Scan the Key")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Gym.CloseSign { scanning = false }
                }
            }
        }
    }

    private static func qr(_ payload: String) -> UIImage? {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(payload.utf8)
        filter.correctionLevel = "M"
        guard let output = filter.outputImage?.transformed(by: CGAffineTransform(scaleX: 8, y: 8)),
              let image = CIContext().createCGImage(output, from: output.extent) else { return nil }
        return UIImage(cgImage: image)
    }

    /// `-demoPartner made` (preview build): shows the page just after making a key.
    private func demo() async {
        #if PREVIEW
        if Demo.value("demoPartner") == "made", let pairing = earned.pairing { made = PartnerInvite(key: pairing.key, from: pairing.owner) }
        #endif
    }
}

/// The camera, looking for a Pelotonal pairing QR code. Anything else it sees is ignored with a line saying so.
private struct ScanPairingView: View {
    /// Returns whether the QR code was a pairing key.
    let found: (String) -> Bool
    @StateObject private var camera = CameraAccess()
    @State private var wrong = false

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            switch camera.state {
            case .allowed:
                QRScannerView { payload in if !found(payload) { wrong = true } }
                    .clipShape(.rect(cornerRadius: 24, style: .continuous))
                Text(wrong ? "That QR code isn’t a Pelotonal pairing key. Point at the one on the other iPhone’s Partner Code page."
                           : "Point at the QR code on the other iPhone’s Partner Code page.")
                    .font(.subheadline).foregroundStyle(wrong ? Theme.red : Theme.secondary).fixedSize(horizontal: false, vertical: true)
            case .denied:
                Gym.Notice(title: "No Camera Access", detail: "Allow it in Settings → Apps → Pelotonal, or go back and type the key.", mark: .camera)
            case .unavailable:
                Gym.Notice(title: "No Camera Here", detail: "Go back and type the key instead.", mark: .camera)
            case .unknown:
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            Spacer(minLength: 0)
        }
        .padding(Gym.margin)
        .background(Theme.background.ignoresSafeArea())
        .task { await camera.check() }
    }
}
