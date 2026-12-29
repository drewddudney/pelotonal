import SwiftUI
import RideCore

/// The picture of a ride, filling the space it gets (clip it there). All of them are the app's own (Assets.xcassets/Rides,
/// the bike's scenes); `RideScene` in RideCore picks one by the ride's name and kind.
struct RidePicture: View {
    let scene: RideScene

    init(_ scene: RideScene) { self.scene = scene }
    init(_ ride: HouseholdRide) { scene = ride.scene }

    var body: some View {
        // In a small square these keep what stands at their right: the rider, the helmet, the sun over the sea.
        let right: Set<RideScene> = [.ride, .coast, .studio, .race]
        Color.clear
            .overlay(alignment: right.contains(scene) ? .trailing : .center) {
                picture.resizable().scaledToFill()
            }
            .accessibilityHidden(true)
    }

    private var picture: Image {
        guard scene == .own else { return Image("Rides/" + scene.rawValue) }
        return Self.own.map(Image.init(uiImage:)) ?? Image("Rides/" + RideScene.race.rawValue)
    }
    private static let own = UIImage(named: "Household.jpg")
}
