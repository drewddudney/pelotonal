import SwiftUI
import RideCore

/// The gym's eight colors. A tap shows the new one at once, on every page; the server keeps it for all other devices, or
/// says why not. Nothing at all where this phone may not change it (or the gym has no such service).
struct ColorChooser: View {
    @ObservedObject var gym: HomeGymStore
    let rider: Rider
    @State private var problem: String?

    var body: some View {
        if gym.canEditLook(rider) {
            // The nearest of the eight counts as chosen: older colors are a shade beside them.
            let chosen = PersonColor.swatch(for: People.rgb(of: rider))
            VStack(spacing: 8) {
                HStack(spacing: 0) {
                    ForEach(PersonColor.swatches, id: \.name) { swatch in
                        Button {
                            if swatch != chosen { choose(swatch.rgb) }
                        } label: {
                            Circle().fill(Color(uiColor: UIColor(rgb: swatch.rgb))).frame(width: 32, height: 32)
                                .padding(4)
                                .overlay { if swatch == chosen { Circle().strokeBorder(Theme.text, lineWidth: 2.5) } }
                                .frame(maxWidth: .infinity, minHeight: 44)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(swatch.name)
                        .accessibilityAddTraits(swatch == chosen ? .isSelected : [])
                    }
                }
                if let problem {
                    Text(problem).font(.footnote).foregroundStyle(Theme.secondary).multilineTextAlignment(.center)
                }
            }
            .sensoryFeedback(.selection, trigger: chosen?.name)
            #if PREVIEW
            // `-demoChoose FE8498` chooses it two seconds later, for pictures of the change and of a server that refuses.
            .task {
                guard let rgb = PersonColor.rgb(Demo.value("demoChoose")) else { return }
                try? await Task.sleep(for: .seconds(2))
                choose(rgb)
            }
            #endif
        }
    }

    private func choose(_ rgb: UInt32) {
        problem = nil
        Task {
            do { try await gym.setColor(rgb, for: rider) } catch { problem = Self.words(error, about: rider) }
        }
    }

    static func words(_ error: Error, about rider: Rider) -> String {
        guard let problem = error as? HomeGymError else { return error.localizedDescription }
        return problem.isDenied ? "This account can’t change \(rider.name)’s color." : problem.changeWords
    }
}
