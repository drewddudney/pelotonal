import UIKit
import ManagedSettings
import ManagedSettingsUI
import RideCore

/// The lock screen over a locked app or website, made to look like part of Pelotonal. Apple's lock screen is a fixed
/// template in the system's font, so what is ours is the picture, the words and the colours: the bank as a gauge in the
/// colours of what earned it
/// (`LockDial`), the bank as the title ("25 min banked"), what to do next under it, on black with the button in the
/// colour of the person whose bank it is. Always ours, never Apple's plain one: when the bank can't be read it says to
/// open Pelotonal.
final class LockShield: ShieldConfigurationDataSource {
    override func configuration(shielding application: Application) -> ShieldConfiguration { make() }
    override func configuration(shielding application: Application, in category: ActivityCategory) -> ShieldConfiguration { make() }
    override func configuration(shielding webDomain: WebDomain) -> ShieldConfiguration { make() }
    override func configuration(shielding webDomain: WebDomain, in category: ActivityCategory) -> ShieldConfiguration { make() }

    private func make() -> ShieldConfiguration {
        let state = LockFile.load()
        // Since iOS 26.4 the small button can open a menu, so the lengths are picked on the lock screen itself
        // (`UnlockChoices.menu`); before that it sends the notification that asks.
        var picksHere = false
        if #available(iOS 26.4, *) { picksHere = true }
        // Since iOS 26.5 the button can open Pelotonal, so "Enter Sam’s Code" needs no notification (`PartnerCodeAsk`).
        var opensApp = false
        if #available(iOS 26.5, *) { opensApp = true }
        let screen = state?.lockScreen(now: Date(), picksHere: picksHere, opensApp: opensApp) ?? LockScreen.unreadable
        // Read only: this extension can't write to the App Group (nothing it writes ever arrives on a phone), so
        // it keeps no diary and saves nothing about what it offered. The button extension judges a press afresh.
        // Theme.accent's rule (Person.swift): the colour exactly as chosen, letters on it black or white, white with nobody's.
        let person = state.map { PersonColor.legible($0.ledger.owner.color) } ?? PersonColor.white
        let button = Self.color(person)
        // If the gauge can't be drawn, the dumbbell this screen had before it.
        let icon = Self.picture(screen.dial) ?? UIImage(systemName: "dumbbell.fill")?.withTintColor(.white, renderingMode: .alwaysOriginal)
        let title = ShieldConfiguration.Label(text: screen.title, color: .white)
        let subtitle = ShieldConfiguration.Label(text: screen.subtitle, color: Self.color(0xC7C7CC))
        let primary = ShieldConfiguration.Label(text: screen.primary, color: Self.color(PersonColor.ink(on: person)))
        let secondary = screen.secondary.map { ShieldConfiguration.Label(text: $0, color: button) }
        if #available(iOS 26.4, *), !screen.menu.isEmpty {
            return ShieldConfiguration(backgroundBlurStyle: .systemChromeMaterialDark, backgroundColor: .black, icon: icon,
                                       title: title, subtitle: subtitle, primaryButtonLabel: primary, primaryButtonBackgroundColor: button,
                                       secondaryButtonLabel: secondary, secondaryButtonSubmenuItems: screen.menu)
        }
        return ShieldConfiguration(backgroundBlurStyle: .systemChromeMaterialDark, backgroundColor: .black, icon: icon,
                                   title: title, subtitle: subtitle, primaryButtonLabel: primary, primaryButtonBackgroundColor: button,
                                   secondaryButtonLabel: secondary)
    }

    private static func color(_ rgb: UInt32) -> UIColor {
        UIColor(red: CGFloat(rgb >> 16 & 255) / 255, green: CGFloat(rgb >> 8 & 255) / 255, blue: CGFloat(rgb & 255) / 255, alpha: 1)
    }

    // iOS can ask for the same lock screen several times while it is up, so the last picture is kept and handed back
    // for as long as the bank hasn't changed.
    private static let guardLast = NSLock()
    private static var last: (dial: LockDial, picture: UIImage)?

    /// The gauge as the lock screen's icon: 120 points square, the most the lock screen shows.
    private static func picture(_ dial: LockDial) -> UIImage? {
        guardLast.lock()
        defer { guardLast.unlock() }
        if let last, last.dial == dial { return last.picture }
        // League Gothic and Hanken Grotesk sit at the root of the app's bundle, two folders up from this extension
        // (RideCompanionLock.app/PlugIns/HomeGymLockShield.appex). No phone has yet shown whether a lock-screen
        // extension may read them there; if it can't, the gauge sets its figure in a condensed system face instead.
        let here = Bundle.main.bundleURL
        let app = here.deletingLastPathComponent().deletingLastPathComponent()
        guard let drawn = LockDialPicture.render(dial, scale: 3, fontFolders: [here, app]) else { return nil }
        // Sized in points, so it is exactly the 120 the lock screen allows and is sent as it is, not resampled.
        let picture = UIImage(cgImage: drawn, scale: CGFloat(drawn.width) / CGFloat(LockDialPicture.side), orientation: .up)
        last = (dial, picture)
        return picture
    }
}
