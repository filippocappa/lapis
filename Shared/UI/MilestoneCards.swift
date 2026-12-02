import SwiftUI
#if os(iOS)
import CoreMotion
#endif

/// Milestones on the Stats page: one tile, the latest cards fanned out, how many of the set you have, and the
/// next one coming. Opens the whole collection.
struct MilestonesTile: View {
    let milestones: [Milestone]

    var body: some View {
        let earned = milestones.filter { $0.earned != nil }.count
        let next = Milestones.next(milestones)
        HStack(spacing: 22) {
            fan
            VStack(alignment: .leading, spacing: 6) {
                Text("Milestones").font(.headline)
                Text("\(earned) of \(milestones.count) cards collected")
                    .font(.subheadline).foregroundStyle(.secondary)
                if let next {
                    VStack(alignment: .leading, spacing: 5) {
                        Text("Next: \(next.goalText)").font(.callout.weight(.medium)).lineLimit(2)
                        ProgressView(value: next.progress)
                        Text("\(Int((next.progress * 100).rounded(.down)))% there")
                            .font(.caption).foregroundStyle(.secondary).monospacedDigit()
                    }
                    .padding(.top, 6)
                }
            }
            .frame(maxWidth: 380, alignment: .leading)
            Spacer(minLength: 0)
            Image(systemName: "chevron.right").font(.callout.weight(.semibold)).foregroundStyle(.tertiary)
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 16)
        .tile()
        .contentShape(.rect)
    }

    /// The three latest cards, held like a hand of cards. None yet: the first one, still locked.
    private var fan: some View {
        let recent = Milestones.recent(milestones, 3)
        let cards = recent.isEmpty ? Array(milestones.prefix(1)) : recent.reversed()
        let angles: [Double] = cards.count == 1 ? [0] : cards.count == 2 ? [-7, 7] : [-12, 0, 12]
        return ZStack {
            ForEach(Array(cards.enumerated()), id: \.element.id) { i, m in
                MilestoneCard(milestone: m, shine: CGPoint(x: angles[i] / 20, y: -0.3), width: 62)
                    .rotationEffect(.degrees(angles[i]), anchor: .bottom)
                    .offset(x: angles[i] * 1.3)
            }
        }
        .frame(width: 110, height: 96)
    }
}

/// The whole set, a section for each kind: what counts, where you are, and its cards in order, the ones still
/// ahead greyed with how far along you are. Tap a card to hold it up.
struct MilestonesView: View {
    let milestones: [Milestone]
    let now: [Milestone.Kind: Double]
    @State private var spotlight: Milestone?
    @State private var width: CGFloat = 0
    #if os(macOS)
    @Environment(\.dismiss) private var dismiss
    #endif

    private var margin: CGFloat { PageLayout.margin }
    private let gap: CGFloat = 12

    var body: some View {
        let inner = max(0, width - margin * 2)
        let columns = max(2, Int((inner + gap) / (140 + gap)))
        let card = max(60, min(170, (inner - gap * CGFloat(columns - 1)) / CGFloat(columns)))
        ScrollView {
            VStack(alignment: .leading, spacing: 34) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Milestones").font(.pageTitle)
                    Text("\(milestones.filter { $0.earned != nil }.count) of \(milestones.count) cards collected. Tap one to hold it up.")
                        .foregroundStyle(.secondary)
                }
                ForEach(Milestone.Kind.allCases, id: \.self) { kind in
                    VStack(alignment: .leading, spacing: 12) {
                        VStack(alignment: .leading, spacing: 3) {
                            HStack(alignment: .firstTextBaseline) {
                                Label(kind.title, systemImage: kind.symbol).font(.title3.weight(.semibold))
                                Spacer()
                                Text(kind.now(now[kind] ?? 0)).foregroundStyle(.secondary).monospacedDigit()
                            }
                            Text(kind.explain).font(.callout).foregroundStyle(.secondary)
                        }
                        LazyVGrid(columns: Array(repeating: GridItem(.fixed(card), spacing: gap), count: columns),
                                  alignment: .leading, spacing: gap + 4) {
                            ForEach(milestones.filter { $0.kind == kind }) { m in
                                GridCard(milestone: m, width: card)
                                    .onTapGesture { withAnimation(.spring(duration: 0.45, bounce: 0.25)) { spotlight = m } }
                            }
                        }
                    }
                }
            }
            .padding(.horizontal, margin)
            .padding(.vertical, 22)
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        .navigationTitle("Milestones")
        #if os(iOS)
        .toolbarTitleDisplayMode(.inline)
        .toolbar(spotlight == nil ? .visible : .hidden, for: .tabBar, .navigationBar)
        #else
        .toolbar {
            ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
        }
        #endif
        .overlay {
            if let m = spotlight {
                MilestoneSpotlight(milestone: m, total: milestones.count) { spotlight = nil }
            }
        }
    }
}

/// A card in the collection. The light sweeps across it as the page scrolls.
private struct GridCard: View {
    let milestone: Milestone
    let width: CGFloat
    @State private var shine = CGPoint(x: 0, y: -0.3)

    var body: some View {
        MilestoneCard(milestone: milestone, shine: shine, width: width)
            .onGeometryChange(for: CGFloat.self) { proxy in
                let f = proxy.frame(in: .scrollView)
                let height = proxy.bounds(of: .scrollView)?.height ?? 800
                return max(-1, min(1, (f.midY / max(height, 1)) * 2 - 1))
            } action: { shine = CGPoint(x: $0 * 0.9, y: -0.3 + $0 * 0.3) }
    }
}

/// One milestone as a collector's card. `shine` is where the light comes from, -1 to 1 on each axis: it moves
/// the rainbow foil and the glare.
struct MilestoneCard: View {
    let milestone: Milestone
    var shine: CGPoint = .zero
    var width: CGFloat = 150

    private var height: CGFloat { width * 1.4 }
    private var radius: CGFloat { width * 0.075 }
    private var earned: Bool { milestone.earned != nil }
    private var s: CGFloat { width / 150 }
    /// Too small for the small print: only the symbol and the number.
    private var compact: Bool { width < 100 }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        ZStack {
            shape.fill(base)
            if earned {
                foil.clipShape(shape)
                sparkles.clipShape(shape)
            }
            face
            if earned {
                glare.clipShape(shape)
            }
            // The card's edge: a thin bright rim, then an inner frame like a printed border.
            shape.strokeBorder(rim, lineWidth: 1.5 * s)
            RoundedRectangle(cornerRadius: radius * 0.6, style: .continuous)
                .strokeBorder(.white.opacity(earned ? 0.28 : 0.12), lineWidth: 0.75 * s)
                .padding(7 * s)
        }
        .frame(width: width, height: height)
        .saturation(earned ? 1 : 0)
        .opacity(earned ? 1 : 0.55)
        .shadow(color: shadowColor.opacity(earned ? 0.45 : 0.15), radius: 12 * s, y: 6 * s)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(milestone.value) \(milestone.caption), \(earned ? "earned" : "\(Int(milestone.progress * 100)) percent")")
    }

    // MARK: Face

    private var face: some View {
        VStack(spacing: 0) {
            if !compact {
                HStack {
                    Text(milestone.kind.label.uppercased())
                    Spacer()
                    Text(milestone.tier.name.uppercased())
                }
                .font(.system(size: 8.5 * s, weight: .bold, design: .rounded))
                .tracking(0.8 * s)
                .foregroundStyle(.white.opacity(0.8))
            }

            Spacer(minLength: 0)

            ZStack {
                Circle().fill(.white.opacity(0.14))
                Circle().strokeBorder(.white.opacity(0.35), lineWidth: 1 * s)
                Image(systemName: earned ? milestone.kind.symbol : "lock.fill")
                    .font(.system(size: 22 * s, weight: .semibold))
                    .foregroundStyle(.white)
                    .shadow(color: .black.opacity(0.25), radius: 2 * s, y: 1 * s)
            }
            .frame(width: 50 * s, height: 50 * s)

            Spacer(minLength: 0)

            Text(milestone.value)
                .font(.system(size: 34 * s, weight: .heavy, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(.white)
                .shadow(color: .black.opacity(0.25), radius: 2 * s, y: 1 * s)
                .minimumScaleFactor(0.6)
                .lineLimit(1)
            if !compact {
                Text(milestone.caption)
                    .font(.system(size: 11 * s, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.85))
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }

            Spacer(minLength: 0)

            if compact {
                EmptyView()
            } else if let date = milestone.earned {
                Text(date.formatted(.dateTime.day().month(.abbreviated).year()))
                    .font(.system(size: 8.5 * s, weight: .medium, design: .monospaced))
                    .foregroundStyle(.white.opacity(0.7))
            } else {
                VStack(spacing: 4 * s) {
                    GeometryReader { g in
                        ZStack(alignment: .leading) {
                            Capsule().fill(.white.opacity(0.2))
                            Capsule().fill(.white.opacity(0.85)).frame(width: max(4 * s, g.size.width * milestone.progress))
                        }
                    }
                    .frame(height: 4 * s)
                    Text("\(Int((milestone.progress * 100).rounded(.down)))%")
                        .font(.system(size: 8.5 * s, weight: .medium, design: .monospaced))
                        .foregroundStyle(.white.opacity(0.75))
                }
            }
        }
        .padding(.horizontal, 15 * s)
        .padding(.vertical, 16 * s)
    }

    // MARK: Colours

    private var palette: [Color] {
        switch milestone.tier {
        case .bronze: [Color(red: 0.55, green: 0.30, blue: 0.16), Color(red: 0.80, green: 0.50, blue: 0.28), Color(red: 0.42, green: 0.22, blue: 0.12)]
        case .silver: [Color(red: 0.42, green: 0.46, blue: 0.52), Color(red: 0.72, green: 0.76, blue: 0.82), Color(red: 0.34, green: 0.37, blue: 0.43)]
        case .gold: [Color(red: 0.62, green: 0.44, blue: 0.08), Color(red: 0.93, green: 0.74, blue: 0.27), Color(red: 0.55, green: 0.36, blue: 0.05)]
        case .holo: [Color(red: 0.20, green: 0.16, blue: 0.45), Color(red: 0.36, green: 0.30, blue: 0.70), Color(red: 0.10, green: 0.22, blue: 0.40)]
        }
    }

    private var shadowColor: Color { palette[1] }

    private var base: some ShapeStyle {
        LinearGradient(colors: palette, startPoint: .topLeading, endPoint: .bottomTrailing)
    }

    private var rim: some ShapeStyle {
        LinearGradient(colors: [.white.opacity(0.75), palette[1].opacity(0.6), .white.opacity(0.3), palette[1].opacity(0.8)],
                       startPoint: UnitPoint(x: 0.5 + shine.x * 0.5, y: 0), endPoint: UnitPoint(x: 0.5 - shine.x * 0.5, y: 1))
    }

    // MARK: Foil

    /// Rainbow bands that slide across as the light moves. Strongest on Holo cards.
    private var foil: some View {
        let strength: Double = milestone.tier == .holo ? 0.75 : milestone.tier == .gold ? 0.22 : 0.25
        let rainbow: [Color] = [.red, .orange, .yellow, .green, .cyan, .blue, .purple, .pink, .red, .orange, .yellow, .green, .cyan]
        return LinearGradient(colors: rainbow.map { $0.opacity(0.9) },
                              startPoint: UnitPoint(x: -0.6 + shine.x * 0.6, y: -0.6 + shine.y * 0.4),
                              endPoint: UnitPoint(x: 1.6 + shine.x * 0.6, y: 1.6 + shine.y * 0.4))
            .blendMode(.overlay)
            .opacity(strength)
            .overlay {
                // Fine diagonal lines, the texture of a foil print.
                Canvas { ctx, size in
                    let step: CGFloat = 3.5 * s
                    var x: CGFloat = -size.height
                    var path = Path()
                    while x < size.width {
                        path.move(to: CGPoint(x: x, y: size.height))
                        path.addLine(to: CGPoint(x: x + size.height, y: 0))
                        x += step
                    }
                    ctx.stroke(path, with: .color(.white.opacity(0.10)), lineWidth: 0.6 * s)
                }
                .blendMode(.overlay)
            }
    }

    /// Small stars that twinkle in and out as the light passes over them.
    private var sparkles: some View {
        Canvas { ctx, size in
            var rng = SeededRandom(seed: milestone.id.unicodeScalars.reduce(UInt64(5381)) { $0 &* 33 &+ UInt64($1.value) })
            let count = milestone.tier == .holo ? 26 : 14
            for _ in 0..<count {
                let p = CGPoint(x: rng.next() * size.width, y: rng.next() * size.height)
                let phase = rng.next() * 2 * .pi
                let lit = (sin(phase + Double(shine.x) * 4 + Double(shine.y) * 3) + 1) / 2
                guard lit > 0.55 else { continue }
                let r = (1.2 + rng.next() * 2.2) * s * lit
                var star = Path()
                star.move(to: CGPoint(x: p.x, y: p.y - r * 2))
                star.addQuadCurve(to: CGPoint(x: p.x + r * 2, y: p.y), control: p)
                star.addQuadCurve(to: CGPoint(x: p.x, y: p.y + r * 2), control: p)
                star.addQuadCurve(to: CGPoint(x: p.x - r * 2, y: p.y), control: p)
                star.addQuadCurve(to: CGPoint(x: p.x, y: p.y - r * 2), control: p)
                ctx.fill(star, with: .color(.white.opacity(0.9 * (lit - 0.5) * 2)))
            }
        }
        .blendMode(.plusLighter)
    }

    /// The light itself: a soft bright spot where it hits.
    private var glare: some View {
        RadialGradient(colors: [.white.opacity(0.55), .white.opacity(0.12), .clear],
                       center: UnitPoint(x: 0.5 + shine.x * 0.6, y: 0.5 + shine.y * 0.6),
                       startRadius: 0, endRadius: width * 0.9)
            .blendMode(.softLight)
    }
}

/// Always the same stars on the same card.
private struct SeededRandom {
    var state: UInt64
    init(seed: UInt64) { state = seed &+ 0x9E3779B97F4A7C15 }
    mutating func next() -> Double {
        state = state &* 6364136223846793005 &+ 1442695040888963407
        return Double(state >> 11) / Double(1 << 53)
    }
}

/// One card held up close: drag it (or, on the iPhone, tilt the phone) and the foil follows. Tap outside to
/// put it back.
struct MilestoneSpotlight: View {
    let milestone: Milestone
    let total: Int
    let close: () -> Void
    @State private var drag: CGSize = .zero
    @State private var dragging = false
    @State private var appeared = false
    #if os(iOS)
    @State private var motion = Motion()
    #endif

    var body: some View {
        GeometryReader { geo in
            let width = min(geo.size.width * 0.72, 300)
            TimelineView(.animation(paused: dragging)) { t in
                let tilt = tilt(at: t.date, width: width)
                VStack(spacing: 22) {
                    MilestoneCard(milestone: milestone, shine: tilt, width: width)
                        .rotation3DEffect(.degrees(Double(tilt.x) * 18), axis: (x: 0, y: 1, z: 0), perspective: 0.5)
                        .rotation3DEffect(.degrees(Double(-tilt.y) * 14), axis: (x: 1, y: 0, z: 0), perspective: 0.5)
                        .scaleEffect(appeared ? 1 : 0.6)
                        .gesture(DragGesture(minimumDistance: 0)
                            .onChanged { v in dragging = true; drag = v.translation }
                            .onEnded { _ in
                                withAnimation(.spring(duration: 0.6, bounce: 0.4)) { drag = .zero }
                                dragging = false
                            })
                    VStack(spacing: 6) {
                        Text(milestone.goalText).font(.headline)
                        Text(milestone.earned.map { "Earned \($0.formatted(date: .long, time: .omitted)) · card \(milestone.number) of \(total)" }
                             ?? "\(Int((milestone.progress * 100).rounded(.down)))% of the way · card \(milestone.number) of \(total)")
                            .font(.subheadline.weight(.medium))
                        Text(milestone.story).font(.subheadline).foregroundStyle(.secondary).multilineTextAlignment(.center)
                    }
                    .padding(.horizontal, 30)
                    .opacity(appeared ? 1 : 0)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .background {
            Rectangle().fill(.ultraThinMaterial).ignoresSafeArea()
                .opacity(appeared ? 1 : 0)
                .onTapGesture { dismiss() }
        }
        .onAppear {
            withAnimation(.spring(duration: 0.5, bounce: 0.3)) { appeared = true }
            #if os(iOS)
            motion.start()
            #endif
        }
        .onDisappear {
            #if os(iOS)
            motion.stop()
            #endif
        }
    }

    private func dismiss() {
        withAnimation(.easeOut(duration: 0.2)) { appeared = false }
        Task {
            try? await Task.sleep(for: .milliseconds(200))
            close()
        }
    }

    /// Where the light is: the finger while dragging, otherwise the phone's tilt, or a slow sway on the Mac.
    private func tilt(at date: Date, width: CGFloat) -> CGPoint {
        if drag != .zero {
            return CGPoint(x: max(-1, min(1, drag.width / (width * 0.6))), y: max(-1, min(1, drag.height / (width * 0.8))))
        }
        #if os(iOS)
        if motion.active { return motion.tilt }
        #endif
        let t = date.timeIntervalSinceReferenceDate
        return CGPoint(x: sin(t * 0.9) * 0.55, y: cos(t * 0.7) * 0.3)
    }
}

#if os(iOS)
/// The phone's tilt, for the foil.
@MainActor @Observable
private final class Motion {
    private let manager = CMMotionManager()
    private(set) var tilt: CGPoint = .zero
    private(set) var active = false
    @ObservationIgnored private var rest: (roll: Double, pitch: Double)?

    func start() {
        guard manager.isDeviceMotionAvailable, !manager.isDeviceMotionActive else { return }
        manager.deviceMotionUpdateInterval = 1 / 60
        manager.startDeviceMotionUpdates(to: .main) { [weak self] data, _ in
            guard let a = data?.attitude else { return }
            let roll = a.roll, pitch = a.pitch
            MainActor.assumeIsolated { self?.moved(roll: roll, pitch: pitch) }
        }
    }

    private func moved(roll: Double, pitch: Double) {
        // Relative to how the phone was held when the card came up.
        let r = rest ?? (roll, pitch)
        rest = r
        tilt = CGPoint(x: max(-1, min(1, (roll - r.roll) / 0.45)), y: max(-1, min(1, (pitch - r.pitch) / 0.45)))
        active = true
    }

    func stop() {
        manager.stopDeviceMotionUpdates()
        active = false
        rest = nil
    }
}
#endif
