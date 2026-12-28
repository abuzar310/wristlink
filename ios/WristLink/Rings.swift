import SwiftUI

/// One ring: how far a value is towards its goal.
struct RingValue: Identifiable {
    let id: String
    let fraction: Double
    let color: Color
}

/// Rings inside each other that fill clockwise from the top, and go round again past the goal.
/// Adapted from WristKit (MIT, see THIRD_PARTY_NOTICES.md).
struct Rings: View {
    let rings: [RingValue]
    var lineWidth: CGFloat = 15

    @State private var shown = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack {
            ForEach(Array(rings.enumerated()), id: \.element.id) { index, ring in
                Ring(fraction: shown || reduceMotion ? ring.fraction : 0, color: ring.color, lineWidth: lineWidth)
                    .padding(CGFloat(index) * (lineWidth + 3))
            }
        }
        .aspectRatio(1, contentMode: .fit)
        .onAppear { withAnimation(.spring(duration: 1, bounce: 0.1)) { shown = true } }
        .accessibilityHidden(true)
    }
}

private struct Ring: View, Animatable {
    var fraction: Double
    let color: Color
    let lineWidth: CGFloat

    var animatableData: Double {
        get { fraction }
        set { fraction = newValue }
    }

    var body: some View {
        let lap = fraction > 1 ? fraction - fraction.rounded(.down) : fraction
        GeometryReader { space in
            let radius = (min(space.size.width, space.size.height) - lineWidth) / 2
            ZStack {
                Circle().stroke(color.opacity(fraction > 1 ? 1 : 0.2), lineWidth: lineWidth).padding(lineWidth / 2)
                if fraction > 0 {
                    Circle().trim(from: 0, to: max(lap, 0.001))
                        .stroke(color.gradient, style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                        .padding(lineWidth / 2)
                }
                if fraction > 1 {
                    // The shadow under its end keeps the second lap apart from the first
                    Circle().fill(color).frame(width: lineWidth, height: lineWidth)
                        .shadow(color: .black.opacity(0.5), radius: 3, x: 2)
                        .offset(y: -radius)
                        .rotationEffect(.degrees(360 * lap))
                }
            }
            .frame(width: space.size.width, height: space.size.height)
        }
    }
}

/// The two devices, drawn here, with dots that run between them while they look for each other.
struct PairArt: View {
    enum Link { case none, busy, linked }

    let link: Link
    var scale: CGFloat = 1

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(spacing: 18 * scale) {
            watch
            TimelineView(.animation(minimumInterval: 0.05, paused: link != .busy || reduceMotion)) { time in
                let step = Int(time.date.timeIntervalSinceReferenceDate * 4) % 4
                HStack(spacing: 7 * scale) {
                    ForEach(0..<3, id: \.self) { i in
                        Circle()
                            .fill(link == .linked ? Color.green : Color.accentColor)
                            .opacity(link == .linked || (link == .busy && i < step) ? 1 : 0.25)
                            .frame(width: 8 * scale, height: 8 * scale)
                    }
                }
            }
            phone
        }
        .accessibilityHidden(true)
    }

    private var watch: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 12 * scale, style: .continuous)
                .fill(LinearGradient(colors: [Color(white: 0.42), Color(white: 0.25)], startPoint: .top, endPoint: .bottom))
                .frame(width: 58 * scale, height: 136 * scale)
            Circle().fill(LinearGradient(colors: [Color(white: 0.85), Color(white: 0.5)], startPoint: .topLeading, endPoint: .bottomTrailing))
                .frame(width: 90 * scale, height: 90 * scale)
            Circle().fill(.black).frame(width: 80 * scale, height: 80 * scale)
            Rings(rings: [
                RingValue(id: "a", fraction: 0.78, color: Metric.steps.color),
                RingValue(id: "b", fraction: 0.6, color: Metric.distance.color),
                RingValue(id: "c", fraction: 0.88, color: Metric.sleep.color),
            ], lineWidth: 7 * scale)
            .frame(width: 62 * scale)
        }
    }

    private var phone: some View {
        RoundedRectangle(cornerRadius: 19 * scale, style: .continuous)
            .fill(LinearGradient(colors: [Color(white: 0.85), Color(white: 0.5)], startPoint: .topLeading, endPoint: .bottomTrailing))
            .frame(width: 76 * scale, height: 150 * scale)
            .overlay {
                RoundedRectangle(cornerRadius: 16 * scale, style: .continuous)
                    .fill(LinearGradient(colors: [.indigo, .accentColor, .teal], startPoint: .topLeading, endPoint: .bottomTrailing))
                    .padding(3.5 * scale)
            }
            .overlay(alignment: .top) {
                Capsule().fill(.black).frame(width: 23 * scale, height: 7 * scale).padding(.top, 10 * scale)
            }
    }
}

/// A round watch for the tab bar, drawn here.
enum WatchGlyph {
    static let image: UIImage = {
        let size = CGSize(width: 26, height: 26)
        return UIGraphicsImageRenderer(size: size).image { _ in
            UIColor.black.setFill()
            UIBezierPath(roundedRect: CGRect(x: 8, y: 1, width: 10, height: 24), cornerRadius: 3).fill()
            UIBezierPath(ovalIn: CGRect(x: 4, y: 4, width: 18, height: 18)).fill(with: .clear, alpha: 1)
            let face = UIBezierPath(ovalIn: CGRect(x: 5.2, y: 5.2, width: 15.6, height: 15.6))
            face.lineWidth = 2
            UIColor.black.setStroke()
            face.stroke()
            let hands = UIBezierPath()
            hands.move(to: CGPoint(x: 13, y: 9))
            hands.addLine(to: CGPoint(x: 13, y: 13))
            hands.addLine(to: CGPoint(x: 16, y: 14.5))
            hands.lineWidth = 1.7
            hands.lineCapStyle = .round
            hands.lineJoinStyle = .round
            hands.stroke()
        }.withRenderingMode(.alwaysTemplate)
    }()
}
