import SwiftUI
import RideCore

/// A person: their picture in a circle, else their letters on their own color. The name beside it is what VoiceOver
/// reads. `size` is the diameter. The Watch keeps its own: one letter, and with `ring` a 2 pt border from 56 pt up.
struct RiderAvatar: View {
    let rider: Rider
    var size: CGFloat = 96
    var ring = true
    @ObservedObject private var photos = RiderPhotos.shared
    #if os(iOS)
    /// New letters from the server draw this again; a new color does so by itself.
    @Environment(\.people) private var people
    #endif

    init(rider: Rider, size: CGFloat = 96, ring: Bool = true) {
        self.rider = rider
        self.size = size
        self.ring = ring
    }

    var body: some View {
        let photo = photos.image(for: rider)
        ZStack {
            if let photo {
                Image(uiImage: photo).resizable().scaledToFill()
                    .transition(.opacity)
            } else {
                Theme.riderFill(rider)
                letters.transition(.opacity)
            }
        }
        .frame(width: size, height: size)
        .clipShape(Circle())
        #if os(watchOS)
        .overlay {
            if ring && size >= 56 { Circle().strokeBorder(Theme.rider(rider), lineWidth: 2) }
        }
        #endif
        .animation(.easeInOut(duration: 0.3), value: photo == nil)
        .accessibilityHidden(true)
    }

    #if os(iOS)
    private var letters: some View {
        let _ = people
        // The same share of the circle on every device of the gym; they don't grow with the text size, the circle doesn't either.
        return Text(People.initials(of: rider))
            .font(.system(size: size * 0.42, weight: .semibold)).lineLimit(1).minimumScaleFactor(0.6)
            .foregroundStyle(.ink(on: Theme.riderFill(rider)))
            .padding(.horizontal, size * 0.08)
    }
    #else
    private var letters: some View {
        Text(String(rider.name.prefix(1)))
            .font(.barlow(size * (size >= 56 ? 0.42 : 0.43), .bold, relativeTo: .body))
            .dynamicTypeSize(.large)
            .foregroundStyle(Color.white)
    }
    #endif
}
