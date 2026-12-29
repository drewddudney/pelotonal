import SwiftUI
import UIKit
import RideCore

/// Pictures from the signed-in server, decoded away from the main thread at the size they are shown. Kept by account, never
/// with a credential in a URL or in the hands of another loader.
enum GymPictures {
    /// Three heroes, a shelf and the small ones of a list.
    static let cache: NSCache<NSString, Kept> = {
        let cache = NSCache<NSString, Kept>()
        cache.totalCostLimit = 24 * 1024 * 1024
        return cache
    }()

    final class Kept: Sendable {
        enum Kind { case filling, standing, blank }
        let image: UIImage
        let kind: Kind
        init(_ image: UIImage, kind: Kind) { self.image = image; self.kind = kind }
        var cost: Int { Int(image.size.width * image.scale * image.size.height * image.scale) * 4 }
    }

    /// A workout's picture cut to the shape it is shown in. The Tonal's covers are a dark stage with small athletes in
    /// the middle, so they come nearer; a movement on no background is freed of its empty margins; a cover with nothing
    /// on it (workouts made in the Tonal app have those) counts as none.
    nonisolated static func workout(_ data: Data, pixels: CGSize) -> Kept? {
        guard let source = UIImage(data: data)?.cgImage else { return nil }
        let sample = Sample(source), whole = CGSize(width: source.width, height: source.height)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        if sample.clear {
            guard let cut = source.cropping(to: sample.content(in: whole)) else { return nil }
            let fit = min(pixels.width / CGFloat(cut.width), pixels.height / CGFloat(cut.height), 1.5)
            let size = CGSize(width: CGFloat(cut.width) * fit, height: CGFloat(cut.height) * fit)
            format.opaque = false
            return Kept(UIGraphicsImageRenderer(size: size, format: format).image { _ in
                UIImage(cgImage: cut).draw(in: CGRect(origin: .zero, size: size))
            }, kind: .standing)
        }
        if sample.contrast < 40 { return Kept(UIImage(), kind: .blank) }
        let nearer = sample.stage ? 1.37 : 1, middle = sample.stage ? 0.538 : 0.5
        let fill = max(pixels.width / whole.width, pixels.height / whole.height) * nearer
        let size = CGSize(width: whole.width * fill, height: whole.height * fill)
        let y = min(0, max(pixels.height - size.height, pixels.height / 2 - size.height * middle))
        format.opaque = true
        return Kept(UIGraphicsImageRenderer(size: pixels, format: format).image { _ in
            UIImage(cgImage: source).draw(in: CGRect(x: (pixels.width - size.width) / 2, y: y, width: size.width, height: size.height))
        }, kind: .filling)
    }

    /// The picture at 64 dots a side: enough to say what kind it is.
    private struct Sample {
        static let side = 64
        private var dots = [UInt8](repeating: 0, count: side * side * 4)

        init(_ image: CGImage) {
            let side = Self.side
            dots.withUnsafeMutableBytes { bytes in
                guard let context = CGContext(data: bytes.baseAddress, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side * 4,
                                              space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return }
                context.interpolationQuality = .medium
                context.draw(image, in: CGRect(x: 0, y: 0, width: side, height: side))
            }
        }
        private func light(_ x: Int, _ y: Int) -> Double {
            let at = (y * Self.side + x) * 4
            return 0.299 * Double(dots[at]) + 0.587 * Double(dots[at + 1]) + 0.114 * Double(dots[at + 2])
        }
        private func alpha(_ x: Int, _ y: Int) -> UInt8 { dots[(y * Self.side + x) * 4 + 3] }

        /// Something can be seen through it.
        var clear: Bool { [(0, 0), (Self.side - 1, 0), (0, Self.side - 1), (Self.side - 1, Self.side - 1)].contains { alpha($0.0, $0.1) < 128 } }
        var contrast: Double {
            var low = 255.0, high = 0.0
            for y in 0..<Self.side { for x in 0..<Self.side { low = min(low, light(x, y)); high = max(high, light(x, y)) } }
            return high - low
        }
        /// Dark all along the upper and the lower edge.
        var stage: Bool { (0..<Self.side).allSatisfy { x in [0, 5, Self.side - 6, Self.side - 1].allSatisfy { light(x, $0) < 48 } } }
        /// What isn't empty, with a little air.
        func content(in size: CGSize) -> CGRect {
            var left = Self.side, right = -1, top = Self.side, bottom = -1
            for y in 0..<Self.side { for x in 0..<Self.side where alpha(x, y) > 24 {
                left = min(left, x); right = max(right, x); top = min(top, y); bottom = max(bottom, y)
            } }
            guard right >= left else { return CGRect(origin: .zero, size: size) }
            let dot = CGSize(width: size.width / CGFloat(Self.side), height: size.height / CGFloat(Self.side))
            return CGRect(x: CGFloat(left - 1) * dot.width, y: CGFloat(top - 1) * dot.height,
                          width: CGFloat(right - left + 3) * dot.width, height: CGFloat(bottom - top + 3) * dot.height)
                .intersection(CGRect(origin: .zero, size: size)).integral
        }
    }
}

extension Gym {
    /// A soft light on a dark ground, for a drawing or a figure that stands in the place of a photograph.
    struct Light: View {
        var color = Theme.accent
        var strength = 0.2
        var body: some View {
            Theme.ground.overlay {
                EllipticalGradient(colors: [color.opacity(strength), color.opacity(0)], center: UnitPoint(x: 0.5, y: 0.56), startRadiusFraction: 0, endRadiusFraction: 0.5)
            }
        }
    }

    /// A workout's own picture, filling a hero or a card: `Gym.Hero(…) { Gym.WorkoutPicture(asset: workout.assetId, …) }`.
    /// The dark ground while it loads; the muscle figure when there is no picture. `muscles` takes the server's muscles or
    /// its area ("UPPER BODY").
    struct WorkoutPicture: View {
        let asset: String?
        let client: HomeGymClient?
        var muscles: [String] = []
        /// The size it is shown at: a hero's, or `Gym.card`.
        var size = Gym.hero
        @State private var loaded: (key: String, picture: GymPictures.Kept)?
        @State private var missing: String?
        @Environment(\.displayScale) private var scale

        private var pixels: CGSize { CGSize(width: size.width * min(scale, 3), height: size.height * min(scale, 3)) }
        private var key: String? {
            guard let client, let asset, let url = client.assetURL(asset, width: Int(pixels.width), height: Int(pixels.height)) else { return nil }
            return url.absoluteString + "|" + (client.accessID?.uuidString ?? "")
        }

        var body: some View {
            let current = key
            let shown = loaded?.key == current ? loaded?.picture : nil
            ZStack {
                if let shown, shown.kind == .filling {
                    Image(uiImage: shown.image).resizable().scaledToFill().transition(.opacity)
                } else if let shown, shown.kind == .standing {
                    Light().transition(.opacity)
                    Image(uiImage: shown.image).resizable().scaledToFit().padding(.vertical, size.height * 0.06).transition(.opacity)
                } else if current == nil || missing == current || shown != nil {
                    Light().transition(.opacity)
                    BodyFigure(muscles: muscles, close: true).transition(.opacity)
                }
            }
            .animation(.easeOut(duration: 0.25), value: loaded?.key)
            .animation(.easeOut(duration: 0.25), value: missing)
            .accessibilityHidden(true)
            .task(id: current) {
                guard let current, let client, let asset, loaded?.key != current else { return }
                if let kept = GymPictures.cache.object(forKey: current as NSString) { loaded = (current, kept); return }
                let pixels = pixels
                let data = try? await client.assetData(asset, width: Int(pixels.width), height: Int(pixels.height))
                guard !Task.isCancelled else { return }
                let ready = await Task.detached(priority: .userInitiated) { data.flatMap { GymPictures.workout($0, pixels: pixels) } }.value
                guard !Task.isCancelled else { return }
                guard let ready else { missing = current; return }
                GymPictures.cache.setObject(ready, forKey: current as NSString, cost: ready.cost)
                loaded = (current, ready)
            }
        }
    }

    /// A hero's picture on an iPhone, and a shelf card's.
    static let hero = CGSize(width: 362, height: 196)
    static let card = CGSize(width: 240, height: 135)
}
