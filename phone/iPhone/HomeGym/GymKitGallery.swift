#if PREVIEW
import SwiftUI
import RideCore

/// Every shared piece on one page, to look at them in any color and text size: `-demoKit`, or `-demoKit more` for the rest
/// (only in the Preview app).
struct GymKitGallery: View {
    @ObservedObject var gym: HomeGymStore
    @ObservedObject var cloud: HouseholdCloud
    @StateObject private var list = MachineList()
    private let more = Demo.value("demoKit") == "more"

    var body: some View {
        NavigationStack {
            ScrollView {
                Gym.Column {
                    if more { rest } else { first }
                }
            }
            .defaultScrollAnchor(Demo.anchor)
            .background(Theme.background)
            .navigationTitle("Kit").navigationBarTitleDisplayMode(.inline)
            .coachStar()
            .ownPicture()
            .toolbar { ToolbarItem(placement: .topBarTrailing) { Button("Add", systemImage: "plus") {} } }
        }
        .task { await list.load(gym) }
    }

    @ViewBuilder private var first: some View {
        let today = gym.workouts.first { $0.workoutId == gym.dailyLift[gym.profileKey]?.today.value?.todayItem?.workoutId }
        VStack(alignment: .leading, spacing: 18) {
            Gym.PageHeader(name: gym.rider.name, zone: gym.timeZone).titleWhenGone("Home")
            Gym.WeekRow(week: PersonWeek(gym, rides: cloud.rides), zone: gym.timeZone)
            Button {} label: {
                Gym.Hero(today?.title ?? "Today’s Lift", facts: "45 min · Upper Body · 11 movements", end: .pill("Details")) {
                    Gym.WorkoutPicture(asset: today?.assetId, client: gym.client, muscles: [today?.targetArea ?? "FULL BODY"])
                }
            }
            .buttonStyle(.pressable)
        }
        Gym.Stats([.init(value: "12.4K", label: "lb lifted", mark: .dot, spoken: "12,400 pounds lifted"), .init(value: "90", label: "min ridden", mark: .ring),
                   .init(value: "3", label: "active days")])
        VStack(alignment: .leading, spacing: 4) {
            Gym.SectionHeader(title: "December Race", action: {}) {
                HStack(spacing: 5) {
                    Gym.Mark(.cup, size: 17).foregroundStyle(Theme.gold)
                    Text("$100").foregroundStyle(Theme.gold)
                    Text("21 days left")
                }
            }
            ForEach(gym.members) { rider in
                Button {} label: {
                    Gym.Row(.person(rider), rider.name, detail: "167.0 mi", figure: "1,284", unit: "pts", chevron: false, rule: rider != gym.members.last)
                }
                .buttonStyle(.row)
            }
        }
    }

    @ViewBuilder private var rest: some View {
        if let ride = cloud.rides.first {
            Button {} label: { Gym.Hero(ride.title, facts: "Yesterday · 46 min · 15.4 mi · 174 W") { RidePicture(ride) } }.buttonStyle(.pressable)
        }
        VStack(alignment: .leading, spacing: 10) {
            Gym.SectionHeader(title: "Minutes", qualifier: "26 weeks", action: {}, actionTitle: "History")
            Gym.Bars(bars: (0..<26).map { week in
                let minutes = [96, 80, 128, 160, 60, 0, 160, 110, 96, 96, 160, 160, 142, 80, 96, 80, 142, 0, 60, 80, 180, 110, 0, 110, 160, 142][week]
                return .init(id: week, value: Double(minutes), figure: "\(minutes)", words: "min, week \(week + 1)", tick: [0: "Jul", 9: "Sep", 22: "Dec"][week])
            }, headline: ("112", "min a week, last 12 weeks"), summary: "Minutes a week. 112 on average.")
        }
        VStack(alignment: .leading, spacing: 14) {
            Gym.SectionHeader(title: "Custom Workouts", action: {}, actionTitle: "Library")
            Gym.Shelf {
                ForEach(gym.workouts.prefix(6)) { workout in
                    Button {} label: {
                        Gym.ShelfCard(title: workout.title, line: GymFormat.area(workout.targetArea)) {
                            Gym.WorkoutPicture(asset: workout.assetId, client: gym.client, muscles: [workout.targetArea ?? ""], size: Gym.card)
                        }
                    }
                    .buttonStyle(.pressable)
                }
            }
        }
        VStack(spacing: 0) {
            Gym.Row(.mark(.lift), "Leg Day", detail: "Tuesday · 50 min", figure: "9,800", unit: "lb")
            Gym.Row(.ride(.coast), "Coast Road", detail: "Yesterday · 46 min", figure: "15.4", unit: "mi")
            Gym.Row(.sign(.heart), "Apple Health", words: "On")
            Gym.Row(.sign(.friends), "Friends", words: "2 new", rule: false)
        }
        ColorChooser(gym: gym, rider: gym.rider)
        Button {} label: {
            Gym.Hero("Nothing Planned", facts: "Your last lift was on Tuesday.", end: .none) { Gym.WorkoutPicture(asset: nil, client: nil, muscles: ["UPPER BODY"]) }
        }
        .buttonStyle(.pressable)
        HStack(spacing: 10) {
            Button("Plan with \(Coach.name)") {}.buttonStyle(.filledPill)
            Button("Details") {}.buttonStyle(.pill)
            Button {} label: { Gym.RoundSign(systemImage: "arrow.right") }.buttonStyle(.pressable)
        }
        LazyVGrid(columns: [GridItem(.flexible(), spacing: 14), GridItem(.flexible())], spacing: 14) {
            ForEach(list.state?.kinds ?? []) { kind in Gym.MachineArt(kind: kind) }
        }
        Gym.Notice(title: "No Rides Yet", detail: "Your next ride on the bike shows up here.", mark: .ride, retry: {})
    }
}
#endif
