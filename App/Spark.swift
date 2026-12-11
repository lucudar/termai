import Foundation
import SwiftUI

/// The app's mark: a small burst of rays in the accent colour. It stands over a new chat, next to the
/// app's name and under the latest answer, and turns slowly while the agent works.
struct Spark: View {
    let color: Color
    var size: CGFloat = 28
    /// Turning and breathing: the agent is working.
    var active = false

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30.0, paused: !active)) { context in
            let time: Double = context.date.timeIntervalSinceReferenceDate
            let turn: Double = active ? (time * 40).truncatingRemainder(dividingBy: 360) : 0
            let scale: CGFloat = active ? CGFloat(1 + 0.07 * sin(time * 3.2)) : 1
            SparkShape()
                .fill(color)
                .rotationEffect(.degrees(turn))
                .scaleEffect(scale)
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

/// Ten rounded rays around a small hollow, every other one shorter.
struct SparkShape: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        let radius = min(rect.width, rect.height) / 2
        let rays = 10
        let width = radius * 0.2
        for index in 0..<rays {
            let length = radius * (index % 2 == 0 ? 1.0 : 0.76)
            let ray = Path(roundedRect: CGRect(x: -width / 2, y: -length, width: width, height: length * 0.78),
                           cornerRadius: width / 2)
            let angle = CGFloat(index) / CGFloat(rays) * 2 * .pi
            path.addPath(ray, transform: CGAffineTransform(translationX: rect.midX, y: rect.midY).rotated(by: angle))
        }
        return path
    }
}
