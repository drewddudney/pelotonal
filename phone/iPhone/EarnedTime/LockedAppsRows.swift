import SwiftUI
import RideCore
#if APPLOCK
import FamilyControls
import ManagedSettings
#endif

/// The two rows that open Apple's picker: what's locked, and what always stays open. In the lock build they show the
/// picked apps' own icons (drawn by Apple; Pelotonal never learns which apps they are). Picking is free when it adds to
/// the lock; removing a locked app or adding an always-open one goes through the partner's code. Under them, the row
/// that walks through the optional Siri shortcut.
struct LockedAppsRows: View {
    // Rows for a List section; see `body`.
    @ObservedObject var earned: EarnedTimeStore
    @State private var showingShortcut = Demo.flag("-demoShortcut")
    #if APPLOCK
    @State private var pickingLocked = false
    @State private var pickingOpen = false
    @State private var draft = FamilyActivitySelection()
    #endif

    var body: some View {
        // Separate rows, so a List draws each with its own separator (the Screen Time tab's Lock section).
        #if APPLOCK
        let selection = earned.selection
        Button {
            draft = selection.locked
            pickingLocked = true
        } label: {
            Gym.Row(.symbol("app.badge.checkmark"), "Locked Apps", detail: earned.locked.isEmpty ? "Apps, whole categories or websites" : earned.locked.summary,
                    words: earned.locked.isEmpty ? "Choose" : nil, inList: true)
        }
        .buttonStyle(.plain)
        .familyActivityPicker(headerText: "Lock these", footerText: "Leave Phone and Messages out, so you two can always reach each other.",
                              isPresented: $pickingLocked, selection: $draft)
        .onChange(of: pickingLocked) { _, open in
            guard !open, draft != selection.locked else { return }
            var next = selection
            next.locked = draft
            earned.change(selection: next)
        }
        if !earned.locked.isEmpty {
            icons(apps: selection.locked.applicationTokens, categories: selection.locked.categoryTokens, sites: selection.locked.webDomainTokens)
        }
        if selection.locked.applicationTokens.count > LockSelection.mostApps {
            Text("Apple locks at most \(LockSelection.mostApps) apps picked one by one. Pick whole categories to lock more.")
                .font(.footnote).foregroundStyle(Theme.secondary)
        }
        Button {
            draft = selection.alwaysOpen
            pickingOpen = true
        } label: {
            alwaysOpen
        }
        .buttonStyle(.plain)
        .familyActivityPicker(headerText: "Always open", footerText: "These stay open even when their whole category is locked.",
                              isPresented: $pickingOpen, selection: $draft)
        .onChange(of: pickingOpen) { _, open in
            guard !open, draft != selection.alwaysOpen else { return }
            var next = selection
            next.alwaysOpen = draft
            earned.change(selection: next)
        }
        shortcutRow
        #elseif PREVIEW
        Gym.Row(.symbol("app.badge.checkmark"), "Locked Apps", detail: earned.locked.summary, inList: true)
        alwaysOpen
        shortcutRow
        #else
        EmptyView()
        #endif
    }

    private var alwaysOpen: some View {
        Gym.Row(.symbol("phone"), "Always Open", detail: "Add Phone and Messages. Locked categories skip these.",
                words: earned.alwaysOpen.isEmpty ? "None" : "\(earned.alwaysOpen.count)", inList: true)
    }

    /// An extra for locking the moment an app is left, and says it is optional: an unlock counts only time spent in the
    /// apps already.
    private var shortcutRow: some View {
        let counting = earned.ledger?.settings.countsUse ?? true
        return Button { showingShortcut = true } label: {
            Gym.Row(.symbol("wand.and.stars"), "Siri Shortcut (Optional)",
                    detail: counting ? "Not needed. It locks your apps again the moment you leave one"
                                     : "Stops the clock when you leave a locked app, and gives back what you didn’t use", inList: true)
        }
        .buttonStyle(.plain)
        .sheet(isPresented: $showingShortcut) { ShortcutGuideSheet(countsUse: counting) }
    }

    #if APPLOCK
    /// The picked things as Apple draws them: app and website icons, category names.
    private func icons(apps: Set<ApplicationToken>, categories: Set<ActivityCategoryToken>, sites: Set<WebDomainToken>) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 10) {
                ForEach(Array(categories), id: \.self) { token in
                    Label(token).labelStyle(.titleAndIcon).font(.subheadline).foregroundStyle(Theme.secondary)
                        .padding(.horizontal, 10).frame(height: 30)
                        .background(Theme.sheet, in: Capsule())
                }
                ForEach(Array(apps), id: \.self) { token in
                    Label(token).labelStyle(.iconOnly).scaleEffect(1.35).frame(width: 32, height: 32)
                }
                ForEach(Array(sites), id: \.self) { token in
                    Label(token).labelStyle(.titleAndIcon).font(.subheadline).foregroundStyle(Theme.secondary)
                        .padding(.horizontal, 10).frame(height: 30)
                        .background(Theme.sheet, in: Capsule())
                }
            }
            .padding(.vertical, 8)
        }
        .accessibilityLabel("Locked: \(earned.locked.summary)")
    }
    #endif
}

/// How to make the Shortcuts automation that runs "Lock My Apps Now" (`LockAppsNowIntent`) when a locked app closes.
/// An app can't create an automation, only offer the action, so this is a one-time walk-through. It is optional, and
/// says so first: with an unlock counting only time in the apps, nothing is lost by skipping it.
struct ShortcutGuideSheet: View {
    /// Unlocks count only time in the apps (the setting): then this shortcut only makes them lock sooner.
    var countsUse = true
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL

    private let steps = [
        "Open Shortcuts and tap Automation at the bottom.",
        "Tap +, then App.",
        "Tap Choose and tick your locked apps. Leave only “Is Closed” ticked.",
        "Pick Run Immediately, then Next.",
        "Search for “Lock My Apps Now”, tap it, then Done.",
    ]

    var body: some View {
        NavigationStack {
            ScrollView {
                Gym.Column(spacing: 28) {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Lock the Moment You Leave").font(.title2.bold()).foregroundStyle(Theme.text).accessibilityAddTraits(.isHeader)
                        Text(countsUse
                             ? "You don’t need this. Pelotonal already counts only the time you spend in your locked apps, and gives back the rest. With it, they lock again as soon as you leave one."
                             : "Leave a locked app and the clock stops: the minutes you didn’t use go back in the bank and the apps lock again.")
                            .font(.subheadline).foregroundStyle(Theme.soft)
                    }
                    VStack(alignment: .leading, spacing: 18) {
                        ForEach(Array(steps.enumerated()), id: \.offset) { index, step in Step(number: index + 1, text: step) }
                    }
                    Button { if let url = URL(string: "shortcuts://") { openURL(url) } } label: { PillLabel("Open Shortcuts") }
                        .buttonStyle(.filledPill)
                    VStack(alignment: .leading, spacing: 10) {
                        Text(countsUse
                             ? "You open 30 minutes, use 10 and leave: the apps lock and the other 20 go back in the bank. The minute you were in counts as used."
                             : "You open 30 minutes, use 10 and leave: the other 20 go back in the bank.")
                        Text("Going from one locked app to another counts as leaving. An emergency pass or a partner code keeps running, because neither gives anything back.")
                        Text("Apple doesn’t let an app set this up for you. Siri does the same when you say “Lock my apps in Pelotonal”.")
                    }
                    .font(.footnote).foregroundStyle(Theme.secondary)
                }
                .fixedSize(horizontal: false, vertical: true)
            }
            .background(Theme.background)
            .navigationTitle("Siri Shortcut")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Gym.CloseSign { dismiss() } } }
        }
        .presentationDetents([.large])
    }

    private struct Step: View {
        let number: Int
        let text: String
        @ScaledMetric(relativeTo: .body) private var side: CGFloat = 34
        var body: some View {
            HStack(alignment: .firstTextBaseline, spacing: 14) {
                Text("\(number)").font(.subheadline.weight(.semibold)).foregroundStyle(Theme.text)
                    .frame(width: side, height: side)
                    .overlay { Circle().strokeBorder(Theme.chevron, lineWidth: 1.5) }
                Text(text).font(.body).foregroundStyle(Theme.text)
            }
            .accessibilityElement(children: .combine)
        }
    }
}
