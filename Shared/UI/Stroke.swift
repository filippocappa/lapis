import SwiftUI

/// The l of the app icon: one handwritten stroke, the line a pencil (lapis, in Italian) leaves.
/// The same curve as AppIcon.icon's l.svg and the menu bar's LapisMark image.
nonisolated struct LapisStroke: Shape {
    func path(in rect: CGRect) -> Path {
        // Drawn on the icon's 1024 grid; this square holds the stroke and its round ends.
        let box = CGRect(x: 190, y: 164, width: 656, height: 656)
        let s = min(rect.width, rect.height) / box.width
        let dx = rect.midX - box.midX * s, dy = rect.midY - box.midY * s
        func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: x * s + dx, y: y * s + dy) }
        var path = Path()
        path.move(to: p(236, 716))
        path.addCurve(to: p(572, 318), control1: p(380, 676), control2: p(560, 470))
        path.addCurve(to: p(452, 300), control1: p(582, 196), control2: p(470, 190))
        path.addCurve(to: p(520, 720), control1: p(430, 440), control2: p(432, 640))
        path.addCurve(to: p(800, 650), control1: p(600, 792), control2: p(704, 770))
        return path
    }

    /// The stroke's width for a mark this big: the icon's weight.
    static func lineWidth(for size: CGFloat) -> CGFloat { size * 88 / 656 }

    static func style(for size: CGFloat) -> StrokeStyle {
        StrokeStyle(lineWidth: lineWidth(for: size), lineCap: .round, lineJoin: .round)
    }
}

/// The l as an icon, in the accent colour: for empty screens, where an SF Symbol would go.
struct StrokeMark: View {
    var size: CGFloat = 44

    var body: some View {
        LapisStroke()
            .stroke(Color.accentColor, style: LapisStroke.style(for: size))
            .frame(width: size, height: size)
            .accessibilityHidden(true)
    }
}

/// The l writing itself once, like a pen, for the moments that matter: set-up done, the first dictation.
/// With Reduce Motion it's simply there.
struct DrawnL: View {
    var size: CGFloat = 64
    var delay: Double = 0.15
    @State private var drawn: CGFloat = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        LapisStroke()
            .trim(from: 0, to: drawn)
            .stroke(Color.accentColor, style: LapisStroke.style(for: size))
            .frame(width: size, height: size)
            .accessibilityHidden(true)
            .onAppear {
                guard drawn == 0 else { return }
                if reduceMotion { drawn = 1; return }
                // Slow into the first stroke, quick through the loop, easing off at the tail: a hand, not a machine.
                withAnimation(.timingCurve(0.45, 0, 0.25, 1, duration: 1.2).delay(delay)) { drawn = 1 }
            }
    }
}

/// "lapis" in the same hand: the pen writes the l of the icon and carries on, without lifting, through "apis".
/// The dot of the i is apart, written last, as a hand would (`dot`). `part` draws only the l or only the rest.
nonisolated struct LapisWord: Shape {
    enum Part { case whole, l, apis }
    var part = Part.whole

    /// Drawn on the icon's grid, the l where it is on the icon; this box holds the word and its round ends, with
    /// room for the l at the icon's weight.
    static let box = CGRect(x: 180, y: 160, width: 1460, height: 840)
    /// How much of the word's length is the l: to write it all at one pace.
    static let lShare: CGFloat = 0.299

    func path(in rect: CGRect) -> Path {
        let p = Self.place(in: rect).point
        var path = Path()
        if part != .apis {
            // l
            path.move(to: p(236, 716))
            path.addCurve(to: p(572, 318), control1: p(380, 676), control2: p(560, 470))
            path.addCurve(to: p(452, 300), control1: p(582, 196), control2: p(470, 190))
            path.addCurve(to: p(520, 720), control1: p(430, 440), control2: p(432, 640))
            path.addCurve(to: p(800, 650), control1: p(600, 792), control2: p(704, 770))
        }
        guard part != .l else { return path }
        if part == .apis { path.move(to: p(800, 650)) }
        // a
        path.addCurve(to: p(965, 535), control1: p(840, 600), control2: p(900, 535))
        path.addCurve(to: p(845, 650), control1: p(905, 515), control2: p(845, 565))
        path.addCurve(to: p(958, 700), control1: p(845, 735), control2: p(910, 760))
        path.addCurve(to: p(995, 528), control1: p(980, 665), control2: p(990, 600))
        path.addCurve(to: p(1015, 742), control1: p(990, 610), control2: p(985, 705))
        path.addCurve(to: p(1135, 640), control1: p(1045, 772), control2: p(1100, 700))
        // p
        path.addCurve(to: p(1160, 520), control1: p(1145, 600), control2: p(1155, 560))
        path.addCurve(to: p(1150, 960), control1: p(1157, 650), control2: p(1153, 800))
        path.addCurve(to: p(1163, 580), control1: p(1152, 800), control2: p(1155, 650))
        path.addCurve(to: p(1292, 600), control1: p(1185, 520), control2: p(1280, 505))
        path.addCurve(to: p(1176, 726), control1: p(1302, 690), control2: p(1240, 752))
        path.addCurve(to: p(1340, 640), control1: p(1230, 748), control2: p(1295, 722))
        // i
        path.addCurve(to: p(1365, 525), control1: p(1350, 600), control2: p(1360, 560))
        path.addCurve(to: p(1385, 735), control1: p(1360, 620), control2: p(1358, 700))
        path.addCurve(to: p(1480, 640), control1: p(1410, 760), control2: p(1455, 700))
        // s
        path.addCurve(to: p(1510, 525), control1: p(1490, 600), control2: p(1500, 560))
        path.addCurve(to: p(1575, 680), control1: p(1555, 560), control2: p(1585, 620))
        path.addCurve(to: p(1455, 720), control1: p(1565, 742), control2: p(1490, 762))
        return path
    }

    /// The dot of the i, as a point: stroke it with a round cap.
    static func dot(in rect: CGRect) -> Path {
        let p = place(in: rect).point
        var path = Path()
        path.move(to: p(1370, 440))
        path.addLine(to: p(1373, 437))
        return path
    }

    /// Grid units to points, for the word drawn in `rect`.
    static func scale(in rect: CGRect) -> CGFloat { place(in: rect).scale }

    /// The pen's width for the word drawn in `rect`.
    static func lineWidth(in rect: CGRect) -> CGFloat { 56 * scale(in: rect) }

    private static func place(in rect: CGRect) -> (scale: CGFloat, point: (CGFloat, CGFloat) -> CGPoint) {
        let s = min(rect.width / box.width, rect.height / box.height)
        let dx = rect.midX - box.midX * s, dy = rect.midY - box.midY * s
        return (s, { x, y in CGPoint(x: x * s + dx, y: y * s + dy) })
    }
}
