import SwiftUI
import RideCore

extension PersonWeek {
    /// This week of the person the app shows: their lifts and rides as the phone knows them, and what the gym's other
    /// machines add (`HomeGymStore.week`, companion 2.4). It goes through the rides, so not in a page's own `body`: in a view
    /// that only changes with them.
    @MainActor init(_ gym: HomeGymStore, rides: [HouseholdRide]?, now: Date = Date()) {
        let zone = gym.timeZone, unread = MachineWeek.ownSources.subtracting(gym.readSources(rides, now: now))
        self.init(lifting: gym.summary.map { LiftWeek.make(Demo.fullWeek($0), rider: gym.rider, now: now, calendar: LiftWeek.calendar(zone)) },
                  cycling: RideWeek(gym.rider, rides: rides ?? [], now: now, zone: zone), machines: gym.week?.counting(unread), zone: zone)
    }
}

extension HomeGymStore {
    /// The Tonal and the bike, as far as the phone has read their workouts itself by now. For the rest the server's summary
    /// counts, so a day isn't missing here that every other device shows.
    func readSources(_ rides: [HouseholdRide]?, now: Date = Date()) -> Set<String> {
        let lifted = summary?.dashboard.coversWeek(of: now, calendar: LiftWeek.calendar(timeZone)) == true
        return Set((lifted ? ["tonal"] : []) + (rides == nil ? [] : ["peloton-bike"]))
    }
}

private extension MachineWeek {
    /// `PersonWeek` leaves out the phone's own sources. Under another name these come through.
    func counting(_ kinds: Set<String>) -> MachineWeek {
        guard !kinds.isEmpty else { return self }
        var week = self
        for kind in kinds { week.marks["server." + kind] = marks[kind] }
        for index in days.indices { week.days[index].kinds = days[index].kinds.map { kinds.contains($0) ? "server." + $0 : $0 } }
        return week
    }
}

extension Gym {
    /// The week at a glance: today filled with the person's color, and under each day what they did. A lift is a filled dot,
    /// as the Tonal shows it, a ride an open ring. An empty day says nothing about a missed workout.
    ///
    /// With `chosen` the days that have a workout can be tapped, as on the Tonal: the color moves there and the page shows that
    /// day. Nil is today.
    struct WeekRow: View {
        let week: PersonWeek
        var zone: TimeZone = .current
        var now = Date()
        var chosen: Binding<Date?>?
        @Namespace private var space
        @Environment(\.accessibilityReduceMotion) private var reduceMotion

        var body: some View {
            let calendar = LiftWeek.calendar(zone)
            let today = week.days.first { calendar.isDate($0.date, inSameDayAs: now) }?.date
            let lit = chosen?.wrappedValue.flatMap { day in week.days.first { $0.date == day }?.date } ?? today
            HStack(spacing: 0) {
                ForEach(week.days) { day in
                    let column = column(day, today: day.date == today, lit: day.date == lit)
                    if let chosen, day.date == today || (day.date < now && !day.entries.isEmpty) {
                        Button {
                            withAnimation(reduceMotion ? nil : .snappy(duration: 0.28)) { chosen.wrappedValue = day.date == today ? nil : day.date }
                        } label: { column }
                            .buttonStyle(.pressable)
                            .accessibilityAddTraits(day.date == lit ? .isSelected : [])
                    } else {
                        column
                    }
                }
            }
            // Seven columns can't grow without end.
            .dynamicTypeSize(...DynamicTypeSize.xxLarge)
            .sensoryFeedback(.selection, trigger: lit)
        }

        private func column(_ day: PersonWeek.Day, today: Bool, lit: Bool) -> some View {
            let style = Date.FormatStyle(timeZone: zone), ahead = day.date > now
            return VStack(spacing: 4) {
                Text(day.date.formatted(style.weekday(.abbreviated)))
                    .font(.caption.weight(lit ? .semibold : .regular)).foregroundStyle(lit ? Theme.text : Theme.secondary)
                Text(day.date.formatted(style.day()))
                    .font(.body.weight(today || lit ? .semibold : .regular))
                    .foregroundStyle(lit ? Theme.onAccent : today ? Theme.accent : ahead ? Theme.secondary : Theme.text)
                    .frame(width: 38, height: 38)
                    .background { if lit { Circle().fill(Theme.accent).matchedGeometryEffect(id: "day", in: space) } }
                HStack(spacing: 4) {
                    ForEach(day.entries.prefix(3), id: \.self) { WeekSign(mark: $0.mark) }
                }
                .frame(height: 6).padding(.top, 1)
            }
            .lineLimit(1).minimumScaleFactor(0.75)
            .frame(maxWidth: .infinity)
            .contentShape(Rectangle())
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(day.date.formatted(style.weekday(.wide).month(.wide).day()))
            .accessibilityValue(day.entries.map(\.word).joined(separator: ", "))
        }
    }
}
