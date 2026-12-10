import AppKit
import SwiftUI

/// The first launch, as the "hello" of a new Mac: the screen darkens a little at its edges, gold flecks come in
/// round it and the pen writes "lapis" over it in clear round glass; "apis" goes back into the pen, the l moves
/// to the middle and fills out to the icon's l; then it all fades to leave set-up in front.
/// A click skips it; with Reduce Motion it doesn't play.
/// To see it again: `open /Applications/Lapis.app --args -intro YES` (with Lapis quit).
@MainActor
enum Intro {
    private static var window: NSWindow?

    static func play() {
        guard window == nil, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion,
              let screen = NSScreen.main else { return }
        let w = NSWindow(contentRect: screen.frame, styleMask: .borderless, backing: .buffered, defer: false)
        w.isOpaque = false
        w.backgroundColor = .clear
        w.hasShadow = false
        // Above the menu bar and every app, set-up included.
        w.level = .screenSaver
        w.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        w.isReleasedWhenClosed = false
        w.contentView = FirstClickHostingView(rootView: IntroView(done: finish))
        w.setFrame(screen.frame, display: true)
        w.orderFrontRegardless()
        window = w
    }

    private static func finish() {
        window?.orderOut(nil)
        window = nil
        // Set-up was waiting underneath: bring it forward.
        if !UserDefaults.standard.bool(forKey: Prefs.Key.didOnboard) { WindowRouter.show(WindowID.onboarding) }
    }
}

/// The intro's window never becomes key: without this the click that skips it would be swallowed.
private final class FirstClickHostingView<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

private struct IntroView: View {
    let done: () -> Void
    private let start = Date.now
    @State private var shown = 0.0
    @State private var writingSince: Date?
    @State private var leaving = false

    // The moments, in seconds from when the pen sets off.
    private let writeEnd = 2.6, dotAt = 2.72, eraseAt = 3.5, eraseEnd = 4.3, fillEnd = 4.6, end = 5.6

    var body: some View {
        GeometryReader { geo in
            let frame = Tubes.frame(in: geo.size)
            ZStack {
                #if DEBUG
                // -introBackdrop YES: something behind, to judge the glass in a picture of just this window.
                if UserDefaults.standard.bool(forKey: "introBackdrop") { TestBackdrop() }
                #endif
                // The screen stays as it is, a little darker towards its edges.
                RadialGradient(colors: [.clear, .black.opacity(0.42)], center: .center,
                               startRadius: min(geo.size.width, geo.size.height) * 0.25,
                               endRadius: max(geo.size.width, geo.size.height) * 0.75)
                // Gold flecks round the word, as in lapis lazuli.
                TimelineView(.animation(paused: leaving)) { context in
                    Flecks(time: context.date.timeIntervalSince(start), clear: frame)
                }
                // The word, in glass: drawn only where it can be, for a smooth sixty frames.
                TimelineView(.animation(paused: writingSince == nil || leaving)) { context in
                    let t = writingSince.map { context.date.timeIntervalSince($0) } ?? -1
                    let tubes = Tubes.at(t, in: geo.size, frame: frame, times: self)
                    Rectangle()
                        .colorEffect(ShaderLibrary.lapisGlass(.floatArray(tubes.points), .floatArray(tubes.chunks),
                                                              .float(Float(Tubes.chunk)), .float(Float(t))))
                        .frame(width: frame.width, height: frame.height)
                        .position(x: frame.midX, y: frame.midY)
                }
                .accessibilityElement()
                .accessibilityLabel(AppInfo.name)
            }
        }
        .ignoresSafeArea()
        .opacity(shown)
        .contentShape(.rect)
        .onTapGesture { leave(quickly: true) }
        .task { await run() }
    }

    /// The word as it stands `t` seconds in, as tubes: written at one pace, the i dotted, "apis" taken back into
    /// the pen while what's left moves to the middle, the l filling out to the icon's weight as it gets there.
    private enum Tubes {
        static let chunk = 16
        static let l = Pen(LapisWord(part: .l).path(in: LapisWord.box))
        static let apis = Pen(LapisWord(part: .apis).path(in: LapisWord.box))
        static let dot = CGPoint(x: 1371.5, y: 438.5)
        /// The middle of the word and of the l alone, on the icon's grid.
        static let wordMiddle = (l.bounds.union(apis.bounds).midX, l.bounds.midY)
        static let lMiddle = (l.bounds.midX, l.bounds.midY)

        static func scale(in size: CGSize) -> CGFloat { min(970, size.width * 0.62) / LapisWord.box.width }

        /// Where the glass can be on screen: round the word as it's written (the l ends up inside it).
        static func frame(in size: CGSize) -> CGRect {
            let s = scale(in: size)
            let word = l.bounds.union(apis.bounds).union(CGRect(origin: dot, size: .zero))
            return CGRect(x: size.width / 2 + (word.minX - wordMiddle.0) * s, y: size.height / 2 + (word.minY - wordMiddle.1) * s,
                          width: word.width * s, height: word.height * s).insetBy(dx: -70 * s, dy: -70 * s).integral
        }

        static func at(_ t: Double, in size: CGSize, frame: CGRect, times v: IntroView) -> (points: [Float], chunks: [Float]) {
            guard t >= 0 else { return ([], []) }
            let s = scale(in: size)
            let written = ease(t / v.writeEnd)
            let erased = ease((t - v.eraseAt) / (v.eraseEnd - v.eraseAt))
            let moved = ease((t - v.eraseAt) / (v.fillEnd - v.eraseAt))
            let total = l.length + apis.length
            let pen = written * total
            let dot = ramp((t - v.dotAt) / 0.18) * (1 - ramp((t - v.eraseAt) / 0.2))
            let mid = (wordMiddle.0 + (lMiddle.0 - wordMiddle.0) * moved, wordMiddle.1)
            func place(_ g: CGPoint) -> (Float, Float) {
                (Float(size.width / 2 + (g.x - mid.0) * s - frame.minX), Float(size.height / 2 + (g.y - mid.1) * s - frame.minY))
            }
            var out: [Float] = []
            let lr = Float((28 + 16 * moved) * s)
            for g in l.prefix(pen) { let p = place(g); out += [p.0, p.1, lr] }
            let rest = max(0, pen - l.length) * (1 - erased)
            if rest > 0 { for g in apis.prefix(rest).dropFirst() { let p = place(g); out += [p.0, p.1, Float(28 * s)] } }
            if dot > 0.01 { let p = place(Self.dot); out += [p.0, p.1, -Float(28 * s * (0.3 + 0.7 * dot))] }
            return (out, chunks(of: out))
        }

        /// A circle round every `chunk` points and their tubes (with the point before, where their first tube
        /// starts), for the shader to skip what's far.
        static func chunks(of pts: [Float]) -> [Float] {
            let n = pts.count / 3
            var out: [Float] = []
            for k in stride(from: 0, to: n, by: chunk) {
                let range = max(k - 1, 0)..<min(k + chunk, n)
                var lo = (Float.infinity, Float.infinity), hi = (-Float.infinity, -Float.infinity)
                for i in range { lo = (min(lo.0, pts[i * 3]), min(lo.1, pts[i * 3 + 1])); hi = (max(hi.0, pts[i * 3]), max(hi.1, pts[i * 3 + 1])) }
                let c = ((lo.0 + hi.0) / 2, (lo.1 + hi.1) / 2)
                var r: Float = 0
                for i in range { r = max(r, hypot(pts[i * 3] - c.0, pts[i * 3 + 1] - c.1) + abs(pts[i * 3 + 2])) }
                out += [c.0, c.1, r + 1]
            }
            return out
        }

        static func ramp(_ x: Double) -> CGFloat { CGFloat(min(1, max(0, x))) }
    }

    private static func ease(_ x: Double) -> CGFloat {
        let t = min(1, max(0, x))
        return t < 0.5 ? 4 * t * t * t : 1 - pow(-2 * t + 2, 3) / 2
    }

    private func run() async {
        withAnimation(.easeOut(duration: 0.7)) { shown = 1 }
        try? await Task.sleep(for: .milliseconds(700))
        writingSince = .now
        try? await Task.sleep(for: .seconds(end))
        leave(quickly: false)
    }

    private func leave(quickly: Bool) {
        guard !leaving else { return }
        let time = quickly ? 0.3 : 0.9
        withAnimation(.easeIn(duration: time)) {
            leaving = true
            shown = 0
        }
        Task {
            try? await Task.sleep(for: .seconds(time))
            done()
        }
    }
}

/// A path as points along it, to cut at any length.
private struct Pen {
    private(set) var points: [CGPoint] = []
    private var lengths: [CGFloat] = []

    init(_ path: Path) {
        var last = CGPoint.zero
        func add(_ p: CGPoint) {
            lengths.append((lengths.last ?? 0) + (points.isEmpty ? 0 : hypot(p.x - last.x, p.y - last.y)))
            points.append(p)
            last = p
        }
        path.forEach { element in
            switch element {
            case .move(let p): if points.isEmpty { add(p) }
            case .line(let p): add(p)
            case .quadCurve(let p, let c):
                let a = last
                for i in 1...24 {
                    let t = CGFloat(i) / 24, u = 1 - t
                    add(CGPoint(x: u * u * a.x + 2 * u * t * c.x + t * t * p.x, y: u * u * a.y + 2 * u * t * c.y + t * t * p.y))
                }
            case .curve(let p, let c1, let c2):
                let a = last
                for i in 1...32 {
                    let t = CGFloat(i) / 32, u = 1 - t
                    let x = u * u * u * a.x + 3 * u * u * t * c1.x + 3 * u * t * t * c2.x + t * t * t * p.x
                    let y = u * u * u * a.y + 3 * u * u * t * c1.y + 3 * u * t * t * c2.y + t * t * t * p.y
                    add(CGPoint(x: x, y: y))
                }
            case .closeSubpath: break
            }
        }
    }

    var length: CGFloat { lengths.last ?? 0 }

    var bounds: CGRect {
        let xs = points.map(\.x), ys = points.map(\.y)
        return CGRect(x: xs.min()!, y: ys.min()!, width: xs.max()! - xs.min()!, height: ys.max()! - ys.min()!)
    }

    /// The points up to `length` along, the last one cut in where it ends.
    func prefix(_ length: CGFloat) -> [CGPoint] {
        guard length > 0, let first = points.first else { return [] }
        var out = [first]
        for i in 1..<points.count {
            if lengths[i] <= length { out.append(points[i]); continue }
            let f = (length - lengths[i - 1]) / max(lengths[i] - lengths[i - 1], 0.0001)
            out.append(CGPoint(x: points[i - 1].x + (points[i].x - points[i - 1].x) * f,
                               y: points[i - 1].y + (points[i].y - points[i - 1].y) * f))
            break
        }
        return out
    }
}

private enum IntroColor {
    /// The pyrite in lapis lazuli.
    static let gold = Color(red: 0xE9 / 255, green: 0xB9 / 255, blue: 0x49 / 255)
}

/// Gold flecks across the screen, coming in one by one and twinkling, a few of them catching the light as stars.
private struct Flecks: View {
    let time: Double
    /// Where the word is: no fleck there, to keep it clear.
    var clear: CGRect = .null

    private struct Fleck {
        let x, y, size, delay, speed, phase: Double
        let star: Bool
    }

    /// The same flecks every time.
    private static let flecks: [Fleck] = {
        var seed: UInt64 = 0x1A915
        func next() -> Double {
            seed = seed &* 6364136223846793005 &+ 1442695040888963407
            return Double(seed >> 11) / Double(1 << 53)
        }
        var out: [Fleck] = []
        while out.count < 80 {
            let x = next(), y = next()
            let star = out.count % 7 == 0
            out.append(Fleck(x: x, y: y, size: star ? 7 + next() * 7 : 1.2 + next() * 2.6,
                             delay: 0.2 + next() * 2.2, speed: 1.5 + next() * 2.5, phase: next() * .pi * 2, star: star))
        }
        return out
    }()

    var body: some View {
        Canvas { context, size in
            for f in Self.flecks {
                let shown = min(1, max(0, (time - f.delay) / 0.6))
                guard shown > 0 else { continue }
                let twinkle = 0.55 + 0.45 * sin(time * f.speed + f.phase)
                let alpha = shown * twinkle
                let p = CGPoint(x: f.x * size.width, y: f.y * size.height - time * 4)
                if clear.contains(p) { continue }
                if f.star {
                    let r = f.size * (0.7 + 0.3 * twinkle)
                    context.fill(Self.star(at: p, radius: r), with: .color(IntroColor.gold.opacity(alpha)))
                    context.fill(Path(ellipseIn: CGRect(x: p.x - r, y: p.y - r, width: r * 2, height: r * 2)),
                                 with: .color(IntroColor.gold.opacity(alpha * 0.15)))
                } else {
                    let r = f.size
                    context.fill(Path(ellipseIn: CGRect(x: p.x - r * 2.5, y: p.y - r * 2.5, width: r * 5, height: r * 5)),
                                 with: .color(IntroColor.gold.opacity(alpha * 0.12)))
                    context.fill(Path(ellipseIn: CGRect(x: p.x - r, y: p.y - r, width: r * 2, height: r * 2)),
                                 with: .color(IntroColor.gold.opacity(alpha * 0.9)))
                }
            }
        }
        .allowsHitTesting(false)
    }

    /// A four-pointed sparkle, its points drawn in to curves.
    private static func star(at c: CGPoint, radius r: Double) -> Path {
        var path = Path()
        let k = r * 0.18
        path.move(to: CGPoint(x: c.x, y: c.y - r))
        path.addQuadCurve(to: CGPoint(x: c.x + r, y: c.y), control: CGPoint(x: c.x + k, y: c.y - k))
        path.addQuadCurve(to: CGPoint(x: c.x, y: c.y + r), control: CGPoint(x: c.x + k, y: c.y + k))
        path.addQuadCurve(to: CGPoint(x: c.x - r, y: c.y), control: CGPoint(x: c.x - k, y: c.y + k))
        path.addQuadCurve(to: CGPoint(x: c.x, y: c.y - r), control: CGPoint(x: c.x - k, y: c.y - k))
        return path
    }
}

#if DEBUG
private struct TestBackdrop: View {
    var body: some View {
        ZStack {
            LinearGradient(colors: [.orange, .pink, .teal], startPoint: .topLeading, endPoint: .bottomTrailing)
            VStack(alignment: .leading, spacing: 18) {
                ForEach(0..<14) { i in
                    Text("Meeting notes · Pricing review · the quick brown fox jumps over the lazy dog \(i)")
                        .font(.system(size: 30, weight: .bold))
                        .foregroundStyle(i.isMultiple(of: 2) ? .white : .black)
                }
            }
        }
    }
}
#endif
