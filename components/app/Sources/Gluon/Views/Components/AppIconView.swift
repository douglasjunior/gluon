import SwiftUI

/// Original app mark, drawn as vectors: a "G" ring (blue to green) whose open end releases a glowing particle,
/// on a dark navy tile. Used for the Dock/Finder icon (`--icon`) and for the in-app header.
struct AppIconView: View {
    /// Fraction of the circle the "G" ring covers (the rest is the opening).
    private static let ringCoverage = 0.884

    /// `true` draws the tile at 80% of the canvas with a soft shadow, like Apple's icon template (used for the .icns).
    var padded = false

    var body: some View {
        if padded {
            GeometryReader { proxy in
                let side = min(proxy.size.width, proxy.size.height)
                AppIconView().frame(width: side * 0.8, height: side * 0.8)
                    .shadow(color: .black.opacity(0.35), radius: side * 0.012, x: 0, y: side * 0.008)
                    .frame(width: side, height: side)
            }
        } else {
            tile
        }
    }

    private var tile: some View {
        GeometryReader { proxy in
            let side = min(proxy.size.width, proxy.size.height)
            let radius = side * 0.27            // ring radius
            let width = side * 0.125            // stroke width
            let center = CGPoint(x: side / 2, y: side / 2)
            let openEndAngle = Angle(degrees: -42)   // where the open end of the "G" stops
            let end = CGPoint(x: center.x + radius * CGFloat(cos(openEndAngle.radians)),
                              y: center.y + radius * CGFloat(sin(openEndAngle.radians)))
            ZStack {
                background(side: side)
                glow(radius: radius, width: width, side: side, center: center)
                letter(radius: radius, width: width, center: center)
                particle(radius: radius, width: width, side: side, end: end)
            }.frame(width: side, height: side)
        }.accessibilityHidden(true)
    }

    private func background(side: CGFloat) -> some View {
        ZStack {
            RoundedRectangle(cornerRadius: side * 0.225, style: .continuous)
                .fill(LinearGradient(colors: [Color(hex: 0x1D2A5E), Color(hex: 0x0C1124)],
                                     startPoint: .topLeading, endPoint: .bottomTrailing))
            RoundedRectangle(cornerRadius: side * 0.225, style: .continuous)
                .fill(RadialGradient(colors: [Color(hex: 0x4169E1).opacity(0.38), .clear],
                                     center: UnitPoint(x: 0.3, y: 0.22), startRadius: 0, endRadius: side * 0.75))
            RoundedRectangle(cornerRadius: side * 0.225 - side * 0.004, style: .continuous)
                .strokeBorder(LinearGradient(colors: [Color.white.opacity(0.28), Color.white.opacity(0.03)],
                                             startPoint: .top, endPoint: .bottom),
                              lineWidth: side * 0.008)
        }
    }

    /// Soft glow under the ring.
    private func glow(radius: CGFloat, width: CGFloat, side: CGFloat, center: CGPoint) -> some View {
        Circle().trim(from: 0, to: Self.ringCoverage)
            .stroke(Color(hex: 0x4F86F0).opacity(0.55), style: StrokeStyle(lineWidth: width * 1.6, lineCap: .round))
            .frame(width: radius * 2, height: radius * 2).blur(radius: side * 0.04).position(center)
    }

    /// The "G": the ring plus the bar of the letter.
    private func letter(radius: CGFloat, width: CGFloat, center: CGPoint) -> some View {
        let ring = AngularGradient(stops: [.init(color: Color(hex: 0x5BE3A8), location: 0.0),
                                           .init(color: Color(hex: 0x3FB6C8), location: 0.18),
                                           .init(color: Color(hex: 0x4F86F0), location: 0.45),
                                           .init(color: Color(hex: 0x6F8CFF), location: 0.88)],
                                   center: .center, angle: .degrees(0))
        return ZStack {
            Circle().trim(from: 0, to: Self.ringCoverage)
                .stroke(ring, style: StrokeStyle(lineWidth: width, lineCap: .round))
                .frame(width: radius * 2, height: radius * 2).position(center)
            Path { path in
                path.move(to: CGPoint(x: center.x + radius * 0.02, y: center.y))
                path.addLine(to: CGPoint(x: center.x + radius, y: center.y))
            }
            .stroke(LinearGradient(colors: [Color(hex: 0x4F86F0), Color(hex: 0x5BE3A8)],
                                   startPoint: .leading, endPoint: .trailing),
                    style: StrokeStyle(lineWidth: width, lineCap: .round))
        }
    }

    /// The particle released from the open end, and two smaller ones trailing it.
    private func particle(radius: CGFloat, width: CGFloat, side: CGFloat, end: CGPoint) -> some View {
        ZStack {
            Circle().fill(Color(hex: 0x9FE9FF).opacity(0.55)).frame(width: width * 1.9, height: width * 1.9)
                .blur(radius: side * 0.02).position(end)
            Circle().fill(.white).frame(width: width * 0.62, height: width * 0.62).position(end)
            Circle().fill(Color(hex: 0x6FA8FF)).frame(width: width * 0.34, height: width * 0.34)
                .position(x: end.x + radius * 0.5, y: end.y - radius * 0.2)
            Circle().fill(Color(hex: 0x5BE3A8)).frame(width: width * 0.22, height: width * 0.22)
                .position(x: end.x + radius * 0.28, y: end.y - radius * 0.62)
        }
    }
}
