import SwiftUI

/// The illustration card's wallpaper, black and white: light above, night
/// below. The widget's glass picks it up as it does a desk — bright along
/// its top edge, dark lower down — and a slow drifting light keeps the
/// horizon from sitting perfectly still.
struct TourBackdrop: View {
    var body: some View {
        ZStack {
            LinearGradient(
                stops: [
                    .init(color: .white, location: 0),
                    .init(color: Color(white: 0.94), location: 0.22),
                    .init(color: Color(white: 0.38), location: 0.40),
                    .init(color: .black, location: 0.56),
                    .init(color: .black, location: 1),
                ],
                startPoint: .top,
                endPoint: .bottom
            )
            LoopingLayer(id: 0) { host in
                let size = host.bounds.size
                // The shadow of an ellipse that is not there: a blurred light.
                let light = CALayer()
                light.bounds.size = CGSize(width: size.width * 0.7, height: size.height * 0.45)
                light.position = CGPoint(x: size.width * 0.34, y: size.height * 0.78)
                light.shadowPath = CGPath(ellipseIn: light.bounds, transform: nil)
                light.shadowColor = .white
                light.shadowOpacity = 0.35
                light.shadowRadius = 50
                light.shadowOffset = .zero
                host.addSublayer(light)
                guard !Theme.reduceMotion else { return }
                let drift = CABasicAnimation(keyPath: "position.x")
                drift.fromValue = size.width * 0.34
                drift.toValue = size.width * 0.66
                drift.duration = 9
                drift.autoreverses = true
                drift.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
                light.loop(drift)
            }
        }
    }
}
