import SwiftUI
import UIKit
import ImageIO
import RideCore

/// A photo picked for a rider's avatar, waiting to be cropped.
struct PhotoCropRequest: Identifiable {
    let id = UUID()
    let rider: Rider
    let image: UIImage
}

/// Turns a picked photo (any size, HEIC or JPEG, any orientation) into an upright image small enough to crop smoothly.
enum PhotoImport {
    static func image(from data: Data, maxPixel: Int = 2048) -> UIImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary) else { return nil }
        let options: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true,
                                        kCGImageSourceCreateThumbnailWithTransform: true,
                                        kCGImageSourceShouldCacheImmediately: true,
                                        kCGImageSourceThumbnailMaxPixelSize: maxPixel]
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
        return UIImage(cgImage: image)
    }
}

/// A person's picture as every machine and phone of the gym takes it: a square JPEG of 512 pixels in sRGB, about 50 KB.
enum PersonPicture {
    /// The most the gym's server takes.
    static let largest = 184_320

    /// `draw` fills a square of so many pixels, upright.
    static func jpeg(_ draw: (CGContext, CGFloat) -> Void) -> Data? {
        let side = CGFloat(RiderPhotoStore.pixelSize)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        // The Tonal and the bike ignore a color profile: wide colors would look pale there.
        format.preferredRange = .standard
        let output = UIGraphicsImageRenderer(size: CGSize(width: side, height: side), format: format).image { context in
            context.cgContext.interpolationQuality = .high
            UIColor.black.setFill()
            context.fill(CGRect(x: 0, y: 0, width: side, height: side))
            draw(context.cgContext, side)
        }
        for quality in [0.8, 0.72, 0.64, 0.55] as [CGFloat] {
            if let jpeg = output.jpegData(compressionQuality: quality), jpeg.count <= 100_000 { return jpeg }
        }
        return output.jpegData(compressionQuality: 0.45)
    }

    /// The picture as it is when the server takes it. One that came from iCloud may be larger, or not quite square: that one
    /// is drawn again. Nil when it can't be read.
    static func fitting(_ data: Data) -> Data? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let facts = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = facts[kCGImagePropertyPixelWidth] as? Int, let height = facts[kCGImagePropertyPixelHeight] as? Int else { return nil }
        if data.count <= largest, width == height, (256...1024).contains(width), CGImageSourceGetType(source) as String? == "public.jpeg" { return data }
        guard let image = PhotoImport.image(from: data, maxPixel: 1024) else { return nil }
        return jpeg { _, side in
            let fill = side / max(1, min(image.size.width, image.size.height))
            let size = CGSize(width: image.size.width * fill, height: image.size.height * fill)
            image.draw(in: CGRect(x: (side - size.width) / 2, y: (side - size.height) / 2, width: size.width, height: size.height))
        }
    }
}

/// Move and scale a photo inside a circle, like setting a contact photo: pinch to zoom (around your fingers), drag to
/// move, double-tap to zoom in or out. The circle always stays filled. Choose makes the person's picture of it.
struct PhotoCropSheet: View {
    let request: PhotoCropRequest
    let onChoose: (Data) -> Void
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// Committed zoom (1 = the photo just covers the circle) and offset of the photo's centre from the circle's, in points.
    @State private var scale: CGFloat = 1
    @State private var offset: CGSize = .zero
    @State private var pinch: Pinch?
    @State private var drag: CGSize = .zero
    @State private var diameter: CGFloat = 300
    @State private var chosen = 0

    private struct Pinch: Equatable {
        var magnification: CGFloat
        /// Where the fingers started, relative to the circle's centre.
        var anchor: CGSize
    }

    private var image: UIImage { request.image }
    private var pixels: CGSize {
        guard let cg = image.cgImage else { return image.size }
        return CGSize(width: cg.width, height: cg.height)
    }
    /// Never zoom so far that the crop has fewer than about 160 source pixels across.
    private var maxScale: CGFloat { max(1, min(6, min(pixels.width, pixels.height) / 160)) }

    var body: some View {
        VStack(spacing: 0) {
            VStack(spacing: 4) {
                Text("Move and Scale").font(.title.bold()).foregroundStyle(Theme.text)
                Text("\(request.rider.name)’s picture").font(.subheadline).foregroundStyle(Theme.secondary)
            }
            .multilineTextAlignment(.center)
            .padding(.horizontal, Gym.margin).padding(.top, 32)
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isHeader)

            GeometryReader { proxy in
                let side = max(120, min(proxy.size.width - 40, proxy.size.height - 40, 520))
                ZStack {
                    // Both pinned to the crop area: the photo may be far bigger than it, and the mask's circle must
                    // line up with the area's centre.
                    photo(diameter: side).frame(width: proxy.size.width, height: proxy.size.height)
                    mask(diameter: side, in: proxy.size).frame(width: proxy.size.width, height: proxy.size.height)
                }
                .frame(width: proxy.size.width, height: proxy.size.height)
                .clipped()
                .contentShape(Rectangle())
                .gesture(gestures(diameter: side, in: proxy.size))
                .onTapGesture(count: 2) { location in doubleTap(at: location, in: proxy.size, diameter: side) }
                .onAppear { diameter = side }
                .onChange(of: side) { _, value in diameter = value; settle(animated: false) }
                .accessibilityElement()
                .accessibilityLabel("Photo, zoomed \(Int((scale * 100).rounded())) percent")
                .accessibilityHint("Pinch to zoom and drag to move. Swipe up or down to zoom.")
                .accessibilityAdjustableAction { direction in
                    switch direction {
                    case .increment: zoom(to: scale + 0.25)
                    case .decrement: zoom(to: scale - 0.25)
                    @unknown default: break
                    }
                }
                .accessibilityAction(named: "Reset") { zoom(to: 1, recenter: true) }
            }

            // Side by side under the thumbs.
            HStack(spacing: 12) {
                Button { dismiss() } label: { Text("Cancel").frame(maxWidth: .infinity) }.buttonStyle(.pill)
                Button(action: choose) { Text("Choose").frame(maxWidth: .infinity) }.buttonStyle(.filledPill)
                    .accessibilityHint("Saves this as \(request.rider.name)’s picture")
            }
            .frame(maxWidth: 520)
            .padding(.horizontal, Gym.margin)
            .padding(.bottom, 12)
        }
        .frame(maxWidth: .infinity)
        .background(Theme.background.ignoresSafeArea())
        .preferredColorScheme(.dark)
        .sensoryFeedback(.success, trigger: chosen)
        .task { await demo() }
    }

    private func choose() {
        guard let jpeg = export() else { dismiss(); return }
        chosen += 1
        onChoose(jpeg)
        dismiss()
    }

    /// Preview build only: `-demoCropZoom 1.6 -demoCropShift 40` start zoomed and moved; `-demoCropChoose` then presses Choose.
    private func demo() async {
        #if PREVIEW
        try? await Task.sleep(for: .milliseconds(400))
        if let zoom = Demo.value("demoCropZoom").flatMap(Double.init) { scale = CGFloat(zoom) }
        if let shift = Demo.value("demoCropShift").flatMap(Double.init) { offset = CGSize(width: shift, height: shift / 2) }
        settle(animated: false)
        guard Demo.flag("-demoCropChoose") else { return }
        try? await Task.sleep(for: .seconds(1.5))
        choose()
        #endif
    }

    // MARK: Drawing

    private func photo(diameter: CGFloat) -> some View {
        let live = liveTransform(diameter: diameter)
        let fill = diameter / max(1, min(pixels.width, pixels.height))
        return Image(uiImage: image)
            .resizable()
            .interpolation(.high)
            .frame(width: pixels.width * fill * live.scale, height: pixels.height * fill * live.scale)
            .offset(live.offset)
            .accessibilityHidden(true)
    }

    /// Dark outside the circle, a hairline on its edge.
    private func mask(diameter: CGFloat, in size: CGSize) -> some View {
        let circle = CGRect(x: (size.width - diameter) / 2, y: (size.height - diameter) / 2, width: diameter, height: diameter)
        return ZStack {
            Path { path in
                path.addRect(CGRect(origin: .zero, size: size))
                path.addEllipse(in: circle)
            }
            .fill(Color.black.opacity(0.64), style: FillStyle(eoFill: true))
            Circle().strokeBorder(.white.opacity(0.85), lineWidth: 1.5)
                .frame(width: diameter, height: diameter)
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    // MARK: Gestures

    /// The scale and offset on screen right now: the committed ones, with any pinch and drag in progress applied
    /// (zooming around the fingers) and a rubber-band past the edges.
    private func liveTransform(diameter: CGFloat) -> (scale: CGFloat, offset: CGSize) {
        var s = scale, o = offset
        if let pinch {
            let next = rubber(scale * pinch.magnification, lower: 1, upper: maxScale)
            let ratio = next / scale
            o = CGSize(width: pinch.anchor.width + (o.width - pinch.anchor.width) * ratio,
                       height: pinch.anchor.height + (o.height - pinch.anchor.height) * ratio)
            s = next
        }
        o = CGSize(width: o.width + drag.width, height: o.height + drag.height)
        let limit = limits(scale: max(1, s), diameter: diameter)
        return (s, CGSize(width: rubber(o.width, lower: -limit.width, upper: limit.width),
                          height: rubber(o.height, lower: -limit.height, upper: limit.height)))
    }

    private func gestures(diameter: CGFloat, in size: CGSize) -> some Gesture {
        let magnify = MagnifyGesture()
            .onChanged { value in
                let anchor = CGSize(width: value.startLocation.x - size.width / 2, height: value.startLocation.y - size.height / 2)
                pinch = Pinch(magnification: value.magnification, anchor: pinch?.anchor ?? anchor)
            }
            .onEnded { _ in commit(diameter: diameter) }
        let move = DragGesture(minimumDistance: 1)
            .onChanged { value in drag = value.translation }
            .onEnded { _ in commit(diameter: diameter) }
        return SimultaneousGesture(magnify, move)
    }

    private func commit(diameter: CGFloat) {
        let live = liveTransform(diameter: diameter)
        scale = live.scale
        offset = live.offset
        pinch = nil
        drag = .zero
        settle(animated: true)
    }

    /// Springs back inside the limits: never smaller than the circle, never past the photo's edges.
    private func settle(animated: Bool) {
        let s = min(max(scale, 1), maxScale)
        let limit = limits(scale: s, diameter: diameter)
        let o = CGSize(width: min(max(offset.width * (s / max(scale, 0.01)), -limit.width), limit.width),
                       height: min(max(offset.height * (s / max(scale, 0.01)), -limit.height), limit.height))
        guard s != scale || o != offset else { return }
        withAnimation(animated ? Motion.choose(.spring(response: 0.38, dampingFraction: 0.82), reduce: reduceMotion) : nil) {
            scale = s
            offset = o
        }
    }

    private func doubleTap(at location: CGPoint, in size: CGSize, diameter: CGFloat) {
        let anchor = CGSize(width: location.x - size.width / 2, height: location.y - size.height / 2)
        let target: CGFloat = scale > 1.2 ? 1 : min(2.5, maxScale)
        let ratio = target / scale
        withAnimation(Motion.choose(.spring(response: 0.42, dampingFraction: 0.84), reduce: reduceMotion)) {
            offset = target == 1 ? .zero : CGSize(width: anchor.width + (offset.width - anchor.width) * ratio,
                                                  height: anchor.height + (offset.height - anchor.height) * ratio)
            scale = target
        }
        settle(animated: true)
    }

    private func zoom(to value: CGFloat, recenter: Bool = false) {
        withAnimation(Motion.choose(.spring(response: 0.38, dampingFraction: 0.84), reduce: reduceMotion)) {
            let target = min(max(value, 1), maxScale)
            offset = recenter ? .zero : CGSize(width: offset.width * target / scale, height: offset.height * target / scale)
            scale = target
        }
        settle(animated: true)
    }

    /// How far the photo's centre may move from the circle's at `scale` while still covering it.
    private func limits(scale: CGFloat, diameter: CGFloat) -> CGSize {
        let fill = diameter / max(1, min(pixels.width, pixels.height)) * scale
        return CGSize(width: max(0, (pixels.width * fill - diameter) / 2), height: max(0, (pixels.height * fill - diameter) / 2))
    }

    /// Follows freely inside the range and resists past it.
    private func rubber(_ value: CGFloat, lower: CGFloat, upper: CGFloat) -> CGFloat {
        if value < lower { return lower - (lower - value) * 0.35 }
        if value > upper { return upper + (value - upper) * 0.35 }
        return value
    }

    // MARK: Export

    /// The circle's square.
    private func export() -> Data? {
        guard let cg = image.cgImage else { return nil }
        let w = CGFloat(cg.width), h = CGFloat(cg.height)
        let k = diameter / min(w, h) * scale
        let crop = CGRect(x: w / 2 + (-diameter / 2 - offset.width) / k, y: h / 2 + (-diameter / 2 - offset.height) / k,
                          width: diameter / k, height: diameter / k)
        return PersonPicture.jpeg { _, side in
            let s = side / crop.width
            UIImage(cgImage: cg).draw(in: CGRect(x: -crop.minX * s, y: -crop.minY * s, width: w * s, height: h * s))
        }
    }
}
