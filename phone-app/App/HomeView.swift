import GymCore
import SwiftUI

/// The week at a glance. Lift and Ride have the details.
struct HomeView: View {
    @Binding var tab: Tab
    @Environment(GymStore.self) private var store
    @State private var path: [Place] = []

    var body: some View {
        NavigationStack(path: $path) {
            Page {
                ConnectionLine()
                WeekCard(week: ActiveWeek(store.person.key, summary: store.lifting.summary, book: store.book, calendar: store.calendar, now: Date()),
                         knowsRides: store.book != nil, openLift: { tab = .lift }, openRide: { tab = .ride })
                if let workout = store.todaysWorkout { todaysLift(workout) }
                if let month = store.month, month.scores.count > 1, store.book?.rides.isEmpty == false { race(month) }
                if let friends = store.friends, friends.on { FriendsRow(friends: friends) }
                recent
            }
            .navigationTitle("Home")
            .modifier(Subtitle("\(store.person.name) · \(Date().formatted(store.calendar.style.weekday(.wide).month(.wide).day()))"))
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    Button { tab = .profile } label: { Avatar(person: store.person, size: 32) }
                        .buttonStyle(.plain).accessibilityLabel("Profile of \(store.person.name)")
                }
            }
            .refreshable { await store.refresh() }
            .opensPlaces()
        }
    }

    private func todaysLift(_ workout: GymCustomWorkout) -> some View {
        NavigationLink(value: Place.workout(workout)) {
            HStack(spacing: 14) {
                Image(systemName: "dumbbell.fill").font(.title3).foregroundStyle(Theme.accent).typeWidth(36)
                VStack(alignment: .leading, spacing: 4) {
                    Text(Words.joined(["Today’s lift", Words.minutes(workout.durationSec)])).font(.subheadline.weight(.medium)).foregroundStyle(Theme.accent)
                    Text(workout.title).font(.headline).multilineTextAlignment(.leading)
                }
                Spacer(minLength: 4)
                Chevron()
            }
            .padding(.horizontal, 14).padding(.vertical, 16)
            .background(Theme.amber.opacity(0.12), in: .rect(cornerRadius: 20))
        }
        .buttonStyle(.plain)
    }

    private func race(_ month: RaceMonth) -> some View {
        Button { tab = .ride } label: {
            VStack(alignment: .leading, spacing: 16) {
                RaceTitle(month: month, opens: true)
                RaceBoard(month: month, shortFor: store.person)
                Text(month.standing(of: store.person.key)).font(.subheadline).foregroundStyle(.secondary)
            }
            .multilineTextAlignment(.leading)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityHint("Opens Ride")
    }

    /// The last lift and the last ride, the newer one first.
    @ViewBuilder private var recent: some View {
        let lift = store.lifting.lifts.first, ride = store.book?.rides(of: store.person.key).first
        if lift != nil || ride != nil {
            VStack(alignment: .leading, spacing: 4) {
                SectionTitle("Recent activity")
                if (ride?.completedAt ?? .distantPast) > (lift?.end ?? .distantPast) { row(ride); row(lift) } else { row(lift); row(ride) }
            }
        } else if store.lifting.summary != nil {
            Notice(title: "Nothing yet", detail: "Finish a workout on the trainer and it shows up here.")
        }
    }
    @ViewBuilder private func row(_ lift: GymActivity?) -> some View {
        if let lift { NavigationLink(value: Place.lift(lift)) { LiftRow(lift: lift) }.buttonStyle(.plain) }
    }
    @ViewBuilder private func row(_ ride: Ride?) -> some View {
        if let ride { NavigationLink(value: Place.ride(ride)) { RideRow(ride: ride, person: store.person) }.buttonStyle(.plain) }
    }
}

/// One circle a day: amber for a lift, the person's color for a ride, half and half for both. An empty day is just a day.
private struct WeekCard: View {
    let week: ActiveWeek
    let knowsRides: Bool
    let openLift: () -> Void
    let openRide: () -> Void
    @Environment(GymStore.self) private var store
    @Environment(\.dynamicTypeSize) private var type

    var body: some View {
        let large = type.isAccessibilitySize
        let across = large ? AnyLayout(VStackLayout(alignment: .leading, spacing: 12)) : AnyLayout(HStackLayout(alignment: .top, spacing: 16))
        VStack(alignment: .leading, spacing: 16) {
            HStack(alignment: .firstTextBaseline) {
                Text("This week").font(.headline).accessibilityAddTraits(.isHeader)
                Spacer(minLength: 4)
                Text(Words.count(week.activeDays, "active day")).font(.subheadline).foregroundStyle(.secondary)
            }
            HStack(spacing: 4) { ForEach(0..<7, id: \.self) { day(at: $0) } }
            Divider()
            across {
                metric("Lifted", "dumbbell.fill", Theme.accent, store.lifting.summary == nil ? "–" : Words.number(week.pounds), "lb", openLift)
                if !large { Divider().frame(height: 56) }
                metric("Rode", "figure.indoor.cycle", Theme.text(store.person), knowsRides ? "\(week.rideMinutes)" : "–", "min", openRide)
            }
            if week.streakWeeks > 1 {
                Label("\(week.streakWeeks) weeks in a row with a lift", systemImage: "flame.fill").font(.subheadline).foregroundStyle(.secondary)
            }
        }
        .card()
    }

    private func day(at index: Int) -> some View {
        let calendar = store.calendar, now = Date(), date = calendar.adding(index, .day, to: week.start)
        let isToday = calendar.day(of: now) == date, isAhead = date > now
        let lift = week.lifts[index] > 0, ride = week.rides[index] > 0
        return VStack(spacing: 7) {
            Text(date.formatted(calendar.style.weekday(.abbreviated))).font(.caption.weight(.medium))
                .foregroundStyle(isToday ? .primary : .secondary).lineLimit(1).minimumScaleFactor(0.75)
            ZStack {
                Circle().strokeBorder(Color.primary.opacity(isAhead ? 0.05 : 0.14), lineWidth: 3)
                if lift { arc(0, ride ? 0.48 : 1, Theme.amber) }
                if ride { arc(lift ? 0.52 : 0, lift ? 0.98 : 1, Theme.fill(store.person)) }
                if isToday { Circle().fill(Color.primary).padding(5) }
                Text(date.formatted(calendar.style.day())).font(.figure(.subheadline)).monospacedDigit()
                    .foregroundStyle(isToday ? Color(uiColor: .systemBackground) : isAhead ? .secondary : .primary)
                    .lineLimit(1).minimumScaleFactor(0.7).padding(5)
            }
            .aspectRatio(1, contentMode: .fit).frame(maxWidth: 43)
        }
        .frame(maxWidth: .infinity)
        .dynamicTypeSize(...DynamicTypeSize.xxLarge)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(date.formatted(calendar.style.weekday(.wide).month().day()))
        .accessibilityValue([lift ? "Lift" : nil, ride ? "Ride" : nil].compactMap { $0 }.joined(separator: ", "))
    }

    private func arc(_ from: Double, _ to: Double, _ color: Color) -> some View {
        Circle().trim(from: from, to: to).stroke(color, style: .init(lineWidth: 3, lineCap: .round)).padding(1.5).rotationEffect(.degrees(-90))
    }

    private func metric(_ title: String, _ symbol: String, _ color: Color, _ value: String, _ unit: String, _ open: @escaping () -> Void) -> some View {
        Button(action: open) {
            VStack(alignment: .leading, spacing: 5) {
                Label(title, systemImage: symbol).font(.subheadline.weight(.semibold)).foregroundStyle(color)
                Figure(value: value, unit: unit)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
    }
}
