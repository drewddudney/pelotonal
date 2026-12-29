import Combine
import SwiftUI

/// Keep calibration, motion and controls independent. Tiny variations in
/// tilt need no UI work while the calibrated wheel is inside its dead zone.
@MainActor @Observable
final class WheelModel {
    private(set) var calibrated = false
    /// The indicator consumes every angle directly, outside the SwiftUI
    /// layout cycle. The optional degree readout needs only whole degrees.
    fileprivate let steering = CurrentValueSubject<Double, Never>(0)
    private(set) var calibration = WheelSteering.Reading()

    func update(_ reading: WheelSteering.Reading) {
        if calibrated != reading.calibrated { calibrated = reading.calibrated }
        if !calibrated, calibration != reading { calibration = reading }
        let next = calibrated ? max(-1, min(1, reading.steer)) : 0
        if steering.value != next { steering.send(next) }
    }
}

// MARK: - Steering

/// The scale and gear display change with layout or game state. Only the
/// indicator (and degrees, when shown) reads the 60 Hz steering value.
struct SteerDial<Center: View>: View {
    let wheel: WheelModel
    let tint: Color
    var active = true
    @ViewBuilder var center: () -> Center

    var body: some View {
        GeometryReader { proxy in
            let d = min(proxy.size.width, proxy.size.height)
            ZStack {
                Circle().strokeBorder(Theme.rowRule, lineWidth: 2)
                ForEach(-6...6, id: \.self) { i in
                    Capsule()
                        .fill(i == 0 ? Theme.secondary : Theme.unlit)
                        .frame(width: 2, height: i.isMultiple(of: 2) ? 12 : 7)
                        .offset(y: -d / 2 + 14)
                        .rotationEffect(.degrees(Double(i) * 15))
                }
                SteeringIndicator(wheel: wheel, tint: tint)
                center().accessibilityHidden(true)
            }
            .frame(width: d, height: d)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .opacity(active ? 1 : 0.4)
    }
}

/// Keep the semicircle path and the needle on the compositor. A tilt
/// changes just two stroke fractions and a rotation, without animating.
private struct SteeringIndicator: UIViewRepresentable {
    let wheel: WheelModel
    let tint: Color

    func makeUIView(context: Context) -> NeedleView { NeedleView() }

    func updateUIView(_ view: NeedleView, context: Context) {
        view.bind(to: wheel, tint: UIColor(tint))
    }

    final class NeedleView: UIView {
        private let sweep = CAShapeLayer()
        private let needle = CALayer()
        private weak var wheel: WheelModel?
        private var subscription: AnyCancellable?

        override init(frame: CGRect) {
            super.init(frame: frame)
            isAccessibilityElement = true
            accessibilityLabel = "Steering"
            sweep.fillColor = nil
            sweep.lineWidth = 3
            sweep.lineCap = .round
            sweep.opacity = 0.55
            needle.bounds.size = CGSize(width: 4, height: 26)
            needle.cornerRadius = 2
            layer.addSublayer(sweep)
            layer.addSublayer(needle)
        }

        required init?(coder: NSCoder) { nil }

        override func layoutSubviews() {
            super.layoutSubviews()
            let center = CGPoint(x: bounds.midX, y: bounds.midY)
            let radius = max(0, min(center.x, center.y) - 2)
            sweep.path = UIBezierPath(arcCenter: center, radius: radius, startAngle: .pi,
                                      endAngle: 2 * .pi, clockwise: true).cgPath
            needle.anchorPoint = CGPoint(x: 0.5, y: radius / needle.bounds.height)
            needle.position = center
        }

        func bind(to wheel: WheelModel, tint: UIColor) {
            sweep.strokeColor = tint.cgColor
            needle.backgroundColor = tint.cgColor
            guard self.wheel !== wheel else { return }
            self.wheel = wheel
            subscription = wheel.steering.sink { [weak self] in self?.show($0) }
        }

        private func show(_ steer: Double) {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            sweep.strokeStart = (1 + min(0, steer)) / 2
            sweep.strokeEnd = (1 + max(0, steer)) / 2
            needle.setAffineTransform(CGAffineTransform(rotationAngle: steer * .pi / 2))
            CATransaction.commit()
            accessibilityValue = steer == 0 ? "Straight" : "\(Int(abs(steer) * 100)) percent \(steer < 0 ? "left" : "right")"
        }
    }
}

/// The steering in degrees, for a dial's middle: "12° R", "0°".
struct SteerDegrees: View {
    let wheel: WheelModel
    @State private var degrees = 0

    var body: some View {
        VStack(spacing: 2) {
            PadLabel("Steer")
            PadFigure(value: "\(abs(degrees))°", unit: degrees == 0 ? "" : degrees < 0 ? "L" : "R")
        }
        .onReceive(wheel.steering.map { Int(($0 * 90).rounded()) }.removeDuplicates()) { degrees = $0 }
    }
}

struct CalibrationCard: View {
    let arcade: ArcadeController
    let wheel: WheelModel
    let tint: Color

    var body: some View {
        let r = wheel.calibration
        let level = max(-25, min(25, r.level))
        let near = abs(r.level) < 2.5
        let mark = near ? Theme.connected : Theme.text
        ZStack {
            Theme.background.opacity(0.94).ignoresSafeArea()
            HStack(spacing: 44) {
                // The gauge: a horizon and the phone's outline, tilted as it's held.
                ZStack {
                    Rectangle().fill(Theme.rowRule).frame(width: 200, height: 1)
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .strokeBorder(mark, lineWidth: 2)
                        .frame(width: 112, height: 54)
                        .overlay(Capsule().fill(mark).frame(width: 26, height: 3))
                        .rotationEffect(.degrees(-level))
                    if !r.upright {
                        Text("Hold it up, like a wheel").font(.footnote).foregroundStyle(Theme.amber).offset(y: 52)
                    }
                }
                .frame(width: 210, height: 140)

                VStack(alignment: .leading, spacing: 10) {
                    HStack(spacing: 8) {
                        Text("Hold It Level").font(.title2.bold()).foregroundStyle(Theme.text)
                        if arcade.isSample { SampleTag() }
                    }
                    Text("Hold your iPhone sideways like a steering wheel, level and still. That sets the center.")
                        .font(.subheadline).foregroundStyle(Theme.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    Gym.Meter(fraction: r.steady, color: near ? Theme.connected : Theme.text, height: 4)
                        .animation(.linear(duration: 0.1), value: r.steady)
                        .padding(.vertical, 4)
                    Button("Set Center Now") { arcade.calibrateSteering() }.buttonStyle(.filledPill).padding(.top, 4)
                }
                .frame(maxWidth: 340, alignment: .leading)
            }
            .padding(24)
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Hold it level")
    }
}
