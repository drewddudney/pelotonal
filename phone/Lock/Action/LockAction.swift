import Foundation
import ManagedSettings
import UserNotifications
import RideCore

/// The lock screen's buttons. The big one only ever closes ("Stay Locked" / "OK"), so a lock screen with a single
/// button can never start an unlock. The small one under it is the way in, by the bank as it is at the press:
///
/// - **"Use Now"** (time is banked). Since iOS 26.4 it opens a menu on the lock screen itself: the person's own
///   lengths (15 and 30 minutes until they change them) and "Other Amount…" (`UnlockChoices.menu`). A length opens
///   the apps here and now. Before 26.4 Apple's lock screen can't ask how long, so "Use Now" has Pelotonal send a
///   notification that can; "Other Amount…" sends the same one. Held, it offers the lengths
///   (`UnlockChoices.quick`); tapped, it opens Pelotonal on the picker, and the app does that unlocking
///   (`EarnedTimeStore.answerNotice`).
/// - **"Emergency Pass"** (nothing banked): opened here and now.
/// - **"Enter Sam’s Code"** (nothing banked, no pass left): leads to Pelotonal's code entry.
///   Since iOS 26.5 the lock screen opens Pelotonal itself; before that it sends a notification whose tap does
///   (`PartnerCodeAsk`). Nothing is spent here: the code is checked in the app.
///
/// Anything this doesn't recognise closes, like the big button: only a press it understands may spend.
final class LockAction: ShieldActionDelegate {
    override func handle(action: ShieldAction, for application: ApplicationToken, completionHandler: @escaping (ShieldActionResponse) -> Void) {
        respond(to: action, on: "app", done: completionHandler)
    }
    override func handle(action: ShieldAction, for webDomain: WebDomainToken, completionHandler: @escaping (ShieldActionResponse) -> Void) {
        respond(to: action, on: "site", done: completionHandler)
    }
    override func handle(action: ShieldAction, for category: ActivityCategoryToken, completionHandler: @escaping (ShieldActionResponse) -> Void) {
        respond(to: action, on: "category", done: completionHandler)
    }

    private func respond(to action: ShieldAction, on what: String, done: @escaping (ShieldActionResponse) -> Void) {
        if #available(iOS 26.4, *) {
            switch action {
            case .firstSecondarySubmenuItemPressed: return pick(0, on: what, done: done)
            case .secondSecondarySubmenuItemPressed: return pick(1, on: what, done: done)
            case .thirdSecondarySubmenuItemPressed: return pick(2, on: what, done: done)
            default: break
            }
        }
        guard action == .secondaryButtonPressed else {
            LockLog.note("press \(action == .primaryButtonPressed ? "big button" : "something unknown (\(action.rawValue))") on \(what): close")
            return done(.close)
        }
        let now = Date()
        guard let state = LockFile.load() else {
            LockLog.note("press small button on \(what): the bank can't be read; close")
            return done(.close)
        }
        switch LockScreen.resolve(.secondary, state.ledger, paired: state.paired, canNotify: state.canAsk, opensApp: Self.opensApp, now: now) {
        case .ask?:
            // With a menu on the button (iOS 26.4), a plain press isn't expected at all. If one comes anyway it
            // still sends the notification, so the button is never dead, but the screen isn't redrawn under an
            // open menu.
            var menuUp = false
            if #available(iOS 26.4, *) { menuUp = !state.lockScreen(now: now, picksHere: true).menu.isEmpty }
            ask(state, now: now, on: what, redraw: !menuUp, done: done)
        case .emergency?:
            var opened: EarnedTime.Window?
            var before: LockState?
            let result = LockFile.change { state in
                guard state.enabled, !state.ledger.isOpen(at: now) else { return }
                before = state
                opened = try? state.ledger.useEmergencyPass(now: now)
            }
            guard result.landed, let saved = result.state else { return done(.defer) }
            LockLog.note("press small button on \(what): emergency pass\(opened == nil ? " (not opened)" : ""); now \(LockLog.brief(saved, now: now))")
            guard opened != nil, let before else { return done(.defer) }
            done(ScreenTimeLock.apply(saved, before: before, now: now) ? .none : .defer)
        case .code?:
            askForCode(state, now: now, on: what, done: done)
        case .close?, .unlock?, nil:
            // Nothing left to offer since this lock screen was drawn: draw it again, and it comes back saying so.
            LockLog.note("press small button on \(what): redraw (nothing to offer now)")
            done(.defer)
        }
    }

    /// Whether the lock screen's button can open Pelotonal (`ShieldActionResponse.openParentalControlsApp`, iOS 26.5).
    private static var opensApp: Bool {
        if #available(iOS 26.5, *) { return true }
        return false
    }

    /// "Enter Sam’s Code": marks the press where Pelotonal will see it (`LockState.codeAsked`), then leads to the code
    /// entry. On iOS 26.5 and later the lock screen opens Pelotonal, which sees the mark as it comes forward; the
    /// notification is queued a few seconds out in case it didn't open (Apple documents nothing about how that
    /// response behaves, and no phone has shown it yet), and Pelotonal takes it back once it's open. Before 26.5 the
    /// notification goes at once and the lock screen is drawn again to say so; if it couldn't be sent, the screen
    /// stops offering the button and says to open Pelotonal, as "Use Now" does.
    private func askForCode(_ state: LockState, now: Date, on what: String, done: @escaping (ShieldActionResponse) -> Void) {
        let opens = Self.opensApp
        LockFile.mutate { $0.codeAsked = now }
        let center = UNUserNotificationCenter.current()
        center.getNotificationSettings { settings in
            let status = settings.authorizationStatus
            let allowed = status == .authorized || status == .provisional || status == .ephemeral
            let content = UNMutableNotificationContent()
            let ledger = state.ledger.rolled(now: now)
            content.title = PartnerCodeAsk.noticeTitle(ledger.owner)
            content.body = PartnerCodeAsk.noticeBody(ledger)
            content.categoryIdentifier = PartnerCodeAsk.category
            content.sound = .default
            let id = "\(PartnerCodeAsk.noticeID).\(Int(now.timeIntervalSince1970))"
            let trigger = opens ? UNTimeIntervalNotificationTrigger(timeInterval: PartnerCodeAsk.fallbackDelay, repeats: false) : nil
            center.getDeliveredNotifications { delivered in
                let old = delivered.map(\.request.identifier).filter { $0.hasPrefix(PartnerCodeAsk.noticeID) && $0 != id }
                if !old.isEmpty { center.removeDeliveredNotifications(withIdentifiers: old) }
                center.add(UNNotificationRequest(identifier: id, content: content, trigger: trigger)) { error in
                    let sent = allowed && error == nil
                    let answer = "notifications \(allowed ? "allowed" : "NOT allowed here (status \(status.rawValue))"); "
                        + (error.map { "request refused: \($0.localizedDescription)" } ?? "request taken")
                    if opens, #available(iOS 26.5, *) {
                        LockLog.note("press small button on \(what): partner code; opening Pelotonal, notification in \(Int(PartnerCodeAsk.fallbackDelay))s in case it doesn't open (\(answer)); now \(LockLog.brief(state, now: now))")
                        return done(.openParentalControlsApp)
                    }
                    if !sent { LockFile.mutate { $0.askFailed = true; $0.codeAsked = nil } }
                    LockLog.note("press small button on \(what): partner code; \(answer)"
                                 + (sent ? "" : "; the lock screen now sends him to Pelotonal for the code"))
                    done(.defer)
                }
            }
        }
    }

    /// A line of the small button's menu (iOS 26.4 and later): a length opens the apps for that long out of the
    /// bank, "Other Amount…" sends the notification. The line's place decides, by the bank as it is now
    /// (`LockScreen.resolve(menuItem:)`).
    private func pick(_ index: Int, on what: String, done: @escaping (ShieldActionResponse) -> Void) {
        let now = Date()
        var opened: EarnedTime.Window?
        var before: LockState?
        var wantsOther = false
        var did = "nothing banked now"
        let result = LockFile.change { state in
            guard state.enabled, !state.ledger.isOpen(at: now) else { return }
            before = state
            // The lengths changed since this menu may have been drawn, so its lines may not mean what they say:
            // draw it again, and the next press counts (`LockState.takeMenuPress`).
            guard state.takeMenuPress() else {
                did = "not acted on: the lengths changed, so the lock screen is drawn again"
                return
            }
            switch LockScreen.resolve(menuItem: index, state.ledger, now: now) {
            case .unlock(let seconds)?:
                opened = try? state.ledger.unlock(seconds: seconds, now: now)
                if opened != nil { state.asked = nil }
                did = "unlock \(seconds)s\(opened == nil ? " (not opened)" : "")"
            case .ask?:
                wantsOther = true
                did = "other amount"
            case .close?, .emergency?, .code?, nil:
                break
            }
        }
        guard result.landed, let saved = result.state else { return done(.defer) }
        LockLog.note("press menu line \(index + 1) on \(what): \(did); now \(LockLog.brief(saved, now: now))")
        if opened != nil, let before {
            // The wake-up for its end (by the clock, or the alarms that count its use), then lock screens down.
            return done(ScreenTimeLock.apply(saved, before: before, now: now) ? .none : .defer)
        }
        if wantsOther { return ask(saved, now: now, on: what, redraw: true, done: done) }
        done(.defer)
    }

    /// Sends the notification that asks how long, then (with `redraw`) redraws the lock screen: "Notification
    /// sent", or "open Pelotonal" when it couldn't be. Whether an extension may post for its app isn't something the
    /// simulator can show, so this trusts nothing: it sends even when the system says notifications aren't allowed
    /// here (the request costs nothing), and tells the lock screen it worked only when the system said they were
    /// and the request was taken. The diary gets both answers.
    private func ask(_ state: LockState, now: Date, on what: String, redraw: Bool, done: @escaping (ShieldActionResponse) -> Void) {
        let center = UNUserNotificationCenter.current()
        center.getNotificationSettings { settings in
            let status = settings.authorizationStatus
            let allowed = status == .authorized || status == .provisional || status == .ephemeral
            let content = UNMutableNotificationContent()
            content.title = UnlockChoices.noticeTitle
            content.body = UnlockChoices.noticeBody(state.ledger, now: now)
            let bank = state.ledger.rolled(now: now)
            content.categoryIdentifier = UnlockChoices.category(balance: bank.balance, presets: bank.settings.presetMinutes)
            content.sound = .default
            // A new request each time (the same one again might not show a banner), with the older ones cleared away.
            let id = "\(UnlockChoices.noticeID).\(Int(now.timeIntervalSince1970))"
            center.getDeliveredNotifications { delivered in
                let old = delivered.map(\.request.identifier).filter { $0.hasPrefix(UnlockChoices.noticeID) && $0 != id }
                if !old.isEmpty { center.removeDeliveredNotifications(withIdentifiers: old) }
                center.add(UNNotificationRequest(identifier: id, content: content, trigger: nil)) { error in
                    let sent = allowed && error == nil
                    LockFile.mutate {
                        $0.askFailed = sent ? nil : true
                        $0.asked = sent ? now : nil
                        // The lock screen is about to be drawn again, so its menu will be the current one.
                        if redraw { $0.menuChanged = nil }
                    }
                    LockLog.note("ask how long from \(what): notifications \(allowed ? "allowed" : "NOT allowed here (status \(status.rawValue))"); "
                                 + (error.map { "request refused: \($0.localizedDescription)" } ?? "request taken (\(content.categoryIdentifier))")
                                 + (sent ? "" : "; the lock screen now sends other amounts to Pelotonal"))
                    done(redraw ? .defer : .none)
                }
            }
        }
    }
}
