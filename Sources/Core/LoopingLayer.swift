import SwiftUI

/// A decoration that moves for as long as it is on screen. Its animations
/// run in the render server: a repeating SwiftUI animation or a
/// `TimelineView` redraws the whole panel in this process on every frame.
struct LoopingLayer: NSViewRepresentable {
    /// What the drawing depends on; `fill` runs again when it changes.
    let id: AnyHashable
    /// Adds sublayers and their animations to an empty layer of the view's
    /// size (origin at the bottom left).
    let fill: @MainActor (CALayer) -> Void

    func makeNSView(context: Context) -> HostView { HostView() }

    func updateNSView(_ view: HostView, context: Context) {
        guard view.id != id else { return }
        view.id = id
        view.fill = fill
        view.needsLayout = true
    }

    final class HostView: NSView {
        var id: AnyHashable?
        var fill: (@MainActor (CALayer) -> Void)?

        override init(frame: NSRect) {
            super.init(frame: frame)
            wantsLayer = true
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) { fatalError("unused") }

        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        /// Core Animation drops the animations of a layer that leaves its window.
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            needsLayout = true
        }

        override func layout() {
            super.layout()
            guard let layer, window != nil else { return }
            layer.sublayers = nil
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            fill?(layer)
            CATransaction.commit()
        }
    }
}

extension CALayer {
    /// Runs `animation` forever, in step with the clock, so drawing it anew
    /// does not make it jump.
    func loop(_ animation: CAPropertyAnimation, frameRate: Float = 30) {
        let cycle = animation.duration * (animation.autoreverses ? 2 : 1)
        animation.repeatCount = .infinity
        animation.timeOffset = CACurrentMediaTime().truncatingRemainder(dividingBy: cycle)
        animation.preferredFrameRateRange = CAFrameRateRange(minimum: 8, maximum: frameRate, preferred: frameRate)
        add(animation, forKey: nil)
    }
}

/// Capsule bars that bob forever: the strip's playing badge, the player's
/// equalizer, the tour's input levels.
struct WaveBars: View {
    /// One loop of heights per bar, `step` seconds apart. A single height
    /// keeps the bar still.
    let heights: [[CGFloat]]
    let step: Double
    /// Jump from height to height instead of gliding.
    var stepped = false
    let color: Color
    var width: CGFloat = 2
    let spacing: CGFloat
    /// Bars grow from the bottom edge, or from the middle.
    var centered = false
    var glow: CGFloat = 0

    var body: some View {
        LoopingLayer(id: [heights, color, centered] as [AnyHashable]) { host in
            let color = NSColor(color).cgColor
            for (index, loop) in heights.enumerated() {
                let bar = CALayer()
                bar.backgroundColor = color
                bar.cornerRadius = width / 2
                bar.anchorPoint = CGPoint(x: 0, y: centered ? 0.5 : 0)
                bar.position = CGPoint(x: CGFloat(index) * (width + spacing), y: centered ? host.bounds.midY : 0)
                bar.bounds.size = CGSize(width: width, height: loop[0])
                if glow > 0 {
                    bar.shadowColor = color
                    bar.shadowOpacity = 0.5
                    bar.shadowRadius = glow
                    bar.shadowOffset = .zero
                }
                host.addSublayer(bar)
                guard loop.count > 1 else { continue }
                let bob = CAKeyframeAnimation(keyPath: "bounds.size.height")
                bob.values = stepped ? loop : loop + [loop[0]]
                bob.calculationMode = stepped ? .discrete : .linear
                bob.duration = step * Double(loop.count)
                bar.loop(bob)
            }
        }
        .frame(width: CGFloat(heights.count) * (width + spacing) - spacing)
    }
}
