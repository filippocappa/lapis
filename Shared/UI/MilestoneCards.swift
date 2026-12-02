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

/// The whole set, a section for each kind: what counts, where you are, what's next, and its cards in order. The
/// ones still ahead are only outlines. Tap a card to hold it up.
struct MilestonesView: View {
    let milestones: [Milestone]
    let now: [Milestone.Kind: Double]
    @State private var spotlight: Milestone?
    @State private var width: CGFloat = 0
    /// Kinds showing every card still ahead, not just the next one.
    @State private var opened: Set<Milestone.Kind> = []
    #if os(macOS)
    @Environment(\.dismiss) private var dismiss
    #endif

    private var margin: CGFloat { PageLayout.margin }
    private let gap: CGFloat = 12
    private let pad: CGFloat = PageLayout.isPhone ? 14 : 18

    var body: some View {
        // The section's inside: the page less its margins and the section's own padding.
        let inner = max(0, width - margin * 2 - pad * 2)
        let columns = max(3, Int((inner + gap) / ((PageLayout.isPhone ? 96 : 128) + gap)))
        let card = max(60, ((inner - gap * CGFloat(columns - 1)) / CGFloat(columns)).rounded(.down))
        ScrollViewReader { proxy in
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                header
                    .padding(.bottom, 6)
                ForEach(Milestone.Kind.allCases, id: \.self) { kind in
                    section(kind, card: card, columns: columns)
                        .id(kind)
                }
            }
            .padding(.horizontal, margin)
            .padding(.vertical, 22)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        #if DEBUG
        // -milestonesAt streak: opens on that kind. -spotlight words-50000: holds that card up.
        .task {
            let d = UserDefaults.standard
            try? await Task.sleep(for: .seconds(0.5))
            if let k = d.string(forKey: "milestonesAt").flatMap(Milestone.Kind.init(rawValue:)) { proxy.scrollTo(k, anchor: .top) }
            if let id = d.string(forKey: "spotlight") { spotlight = milestones.first { $0.id == id } }
        }
        #endif
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.width.rounded() } action: { width = $0 }
        #if os(iOS)
        .navigationTitle("Milestones")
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

    /// How many of the set, and how many of each tier: the rare ones are what you're after.
    private var header: some View {
        let earned = milestones.filter { $0.earned != nil }
        return VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Milestones").font(.pageTitle)
                Text("\(earned.count) of \(milestones.count) cards collected. Tap one to hold it up.")
                    .foregroundStyle(.secondary)
            }
            // The tier names when they fit, only the colours on a narrow phone.
            ViewThatFits(in: .horizontal) {
                tiers(earned, named: true)
                tiers(earned, named: false)
            }
        }
    }

    private func tiers(_ earned: [Milestone], named: Bool) -> some View {
        HStack(spacing: 8) {
            ForEach([Milestone.Tier.bronze, .silver, .gold, .holo], id: \.self) { tier in
                let have = earned.filter { $0.tier == tier }.count
                let all = milestones.filter { $0.tier == tier }.count
                HStack(spacing: 6) {
                    Circle().fill(tier.swatch).frame(width: 9, height: 9)
                    if named { Text(tier.name).font(.callout.weight(.medium)) }
                    Text("\(have)/\(all)").font(.callout).foregroundStyle(named ? .secondary : .primary).monospacedDigit()
                }
                .lineLimit(1)
                .fixedSize()
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(.fill.quaternary, in: .capsule)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("\(tier.name): \(have) of \(all)")
            }
        }
    }

    /// One kind in its own box: the heading, where you are, the next card and how far, then the cards.
    private func section(_ kind: Milestone.Kind, card: CGFloat, columns: Int) -> some View {
        let cards = milestones.filter { $0.kind == kind }
        let earned = cards.filter { $0.earned != nil }.count
        let next = cards.first { $0.earned == nil }
        return VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .center, spacing: 12) {
                Image(systemName: kind.symbol)
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 34, height: 34)
                    .background(kind.color.gradient, in: .rect(cornerRadius: 9, style: .continuous))
                VStack(alignment: .leading, spacing: 2) {
                    Text(kind.title).font(.headline)
                    Text(kind.explain).font(.subheadline).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 8)
                VStack(alignment: .trailing, spacing: 2) {
                    Text(kind.now(now[kind] ?? 0)).font(.headline).monospacedDigit()
                    Text("\(earned) of \(cards.count)").font(.subheadline).foregroundStyle(.secondary).monospacedDigit()
                }
            }
            if let next {
                HStack(spacing: 10) {
                    Text("Next: \(next.goalText)").font(.subheadline.weight(.medium)).lineLimit(1)
                    Capsule().fill(.quaternary)
                        .frame(height: 6)
                        .overlay(alignment: .leading) {
                            Capsule().fill(kind.color).scaleEffect(x: max(0.02, next.progress), anchor: .leading)
                        }
                    Text("\(Int((next.progress * 100).rounded(.down)))%")
                        .font(.subheadline).foregroundStyle(.secondary).monospacedDigit()
                }
            } else {
                Label("All of them. Nothing left to earn here.", systemImage: "checkmark.seal.fill")
                    .font(.subheadline.weight(.medium)).foregroundStyle(kind.color)
            }
            // Flexible columns: the grid takes the width it's given and never asks for more, or a sheet on the Mac
            // grows to fit it, which widens the grid again, round and round.
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: gap), count: columns),
                      alignment: .leading, spacing: gap) {
                // The ones earned and the next one; the rest wait behind one card until asked for.
                let open = opened.contains(kind)
                let shown = cards.filter { $0.earned != nil || $0.id == next?.id || open }
                let hidden = cards.count - shown.count
                ForEach(shown) { m in
                    MilestoneCard(milestone: m, width: card)
                        .onTapGesture { withAnimation(.spring(duration: 0.45, bounce: 0.25)) { spotlight = m } }
                }
                if hidden > 0 || (open && cards.count - earned > 1) {
                    MoreCards(count: hidden, open: open, color: kind.color, width: card)
                        .onTapGesture {
                            withAnimation(.snappy) {
                                if open { opened.remove(kind) } else { opened.insert(kind) }
                            }
                        }
                }
            }
        }
        .padding(pad)
        .tile()
    }
}

/// Stands for the cards still to come in a kind: "+6 to unlock". Opens them all, or folds them away again.
private struct MoreCards: View {
    let count: Int
    let open: Bool
    let color: Color
    let width: CGFloat

    var body: some View {
        let s = width / 150
        let shape = RoundedRectangle(cornerRadius: width * 0.075, style: .continuous)
        VStack(spacing: 8 * s) {
            Image(systemName: open ? "chevron.up" : "rectangle.stack")
                .font(.system(size: 24 * s, weight: .semibold))
                .foregroundStyle(color)
            Text(open ? "Show less" : "+\(count)")
                .font(.system(size: (open ? 15 : 30) * s, weight: .heavy, design: .rounded))
            if !open {
                Text(count == 1 ? "one more to unlock" : "more to unlock")
                    .font(.system(size: 11 * s, weight: .semibold))
                    .foregroundStyle(.secondary)
            }
        }
        .frame(width: width, height: (width * 1.4).rounded())
        .background(shape.fill(.fill.quinary))
        .contentShape(shape)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
    }
}

extension Milestone.Kind {
    /// Each kind's colour, for its section.
    var color: Color {
        switch self {
        case .words: .blue
        case .dictations: .purple
        case .streak: .orange
        case .saved: .green
        case .speed: .pink
        }
    }
}

extension Milestone.Tier {
    /// The tier as one dot of colour.
    var swatch: AnyShapeStyle {
        switch self {
        case .bronze: AnyShapeStyle(Color(red: 0.66, green: 0.45, blue: 0.30))
        case .silver: AnyShapeStyle(Color(red: 0.62, green: 0.65, blue: 0.69))
        case .gold: AnyShapeStyle(LinearGradient(colors: [Color(red: 0.95, green: 0.78, blue: 0.30), Color(red: 0.70, green: 0.50, blue: 0.10)],
                                                startPoint: .top, endPoint: .bottom))
        case .holo: AnyShapeStyle(AngularGradient(colors: [.pink, .orange, .yellow, .green, .cyan, .blue, .purple, .pink], center: .center))
        }
    }
}

/// One milestone as a collector's card. Bronze and silver are plain on purpose, flat colour and nothing else,
/// so gold (a metal sheen) and holo (rainbow foil and stars) feel like something when they come.
/// `shine` is where the light comes from, -1 to 1 on each axis; it only moves anything on gold and holo.
/// One still ahead is just an outline with how far along you are.
struct MilestoneCard: View {
    let milestone: Milestone
    var shine: CGPoint = CGPoint(x: -0.3, y: -0.4)
    var width: CGFloat = 150

    private var height: CGFloat { (width * 1.4).rounded() }
    private var radius: CGFloat { width * 0.075 }
    private var earned: Bool { milestone.earned != nil }
    private var fancy: Bool { earned && milestone.tier >= .gold }
    private var s: CGFloat { width / 150 }
    /// Too small for the small print: only the symbol and the number.
    private var compact: Bool { width < 100 }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        ZStack {
            if !earned {
                shape.fill(.fill.quaternary)
                shape.strokeBorder(.secondary.opacity(0.45), style: StrokeStyle(lineWidth: max(1, 1.2 * s), dash: [4 * s, 3 * s]))
            } else {
                switch milestone.tier {
                case .bronze, .silver:
                    shape.fill(flat)
                    shape.strokeBorder(.white.opacity(0.18), lineWidth: max(0.5, 1 * s))
                case .gold:
                    gold.clipShape(shape)
                    shape.strokeBorder(rim, lineWidth: 1.5 * s)
                case .holo:
                    holo.clipShape(shape)
                    shape.strokeBorder(rim, lineWidth: 1.5 * s)
                }
            }
            face
        }
        .frame(width: width, height: height)
        .shadow(color: fancy ? glow.opacity(0.45) : .clear, radius: fancy ? 8 * s : 0, y: fancy ? 4 * s : 0)
        .contentShape(shape)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(milestone.value) \(milestone.caption), \(milestone.tier.name), \(earned ? "earned" : "\(Int(milestone.progress * 100)) percent")")
    }

    // MARK: Face

    private var ink: Color { earned ? .white : .secondary }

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
                .foregroundStyle(ink.opacity(0.8))
            }

            Spacer(minLength: 0)

            Image(systemName: earned ? milestone.kind.symbol : "lock.fill")
                .font(.system(size: (earned ? 22 : 18) * s, weight: .semibold))
                .foregroundStyle(ink.opacity(earned ? 1 : 0.7))
                .frame(width: 50 * s, height: 50 * s)
                .background(Circle().fill(earned ? .white.opacity(fancy ? 0.16 : 0.12) : .clear))

            Spacer(minLength: 0)

            Text(milestone.value)
                .font(.system(size: 34 * s, weight: .heavy, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(ink)
                .minimumScaleFactor(0.6)
                .lineLimit(1)
            if !compact {
                Text(milestone.caption)
                    .font(.system(size: 11 * s, weight: .semibold))
                    .foregroundStyle(ink.opacity(0.85))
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
                let bar = width - 30 * s
                VStack(spacing: 4 * s) {
                    ZStack(alignment: .leading) {
                        Capsule().fill(.secondary.opacity(0.25))
                        Capsule().fill(.secondary).frame(width: max(4 * s, bar * milestone.progress))
                    }
                    .frame(width: bar, height: 4 * s)
                    Text("\(Int((milestone.progress * 100).rounded(.down)))%")
                        .font(.system(size: 8.5 * s, weight: .medium, design: .monospaced))
                        .foregroundStyle(.secondary)
                }
            }
        }
        .padding(.horizontal, 15 * s)
        .padding(.vertical, 16 * s)
    }

    // MARK: Plain

    private var flat: Color {
        milestone.tier == .bronze ? Color(red: 0.58, green: 0.40, blue: 0.28) : Color(red: 0.52, green: 0.55, blue: 0.60)
    }

    private var glow: Color {
        milestone.tier == .holo ? Color(red: 0.55, green: 0.40, blue: 0.95) : Color(red: 0.93, green: 0.70, blue: 0.20)
    }

    private var rim: some ShapeStyle {
        let edge = milestone.tier == .holo ? Color(red: 0.75, green: 0.70, blue: 1) : Color(red: 1, green: 0.88, blue: 0.55)
        return LinearGradient(colors: [.white.opacity(0.85), edge.opacity(0.6), .white.opacity(0.35), edge.opacity(0.9)],
                              startPoint: UnitPoint(x: 0.5 + shine.x * 0.5, y: 0), endPoint: UnitPoint(x: 0.5 - shine.x * 0.5, y: 1))
    }

    // MARK: Gold

    /// Polished metal: a deep gold with a bright band that follows the light.
    private var gold: some View {
        ZStack {
            LinearGradient(colors: [Color(red: 0.60, green: 0.42, blue: 0.08), Color(red: 0.93, green: 0.75, blue: 0.28),
                                    Color(red: 0.55, green: 0.36, blue: 0.05)],
                           startPoint: .topLeading, endPoint: .bottomTrailing)
            LinearGradient(colors: [.clear, .white.opacity(0.45), .clear],
                           startPoint: UnitPoint(x: 0.1 + shine.x * 0.5, y: 0), endPoint: UnitPoint(x: 0.9 + shine.x * 0.5, y: 1))
                .blendMode(.softLight)
            glare
        }
    }

    // MARK: Holo

    /// Rainbow foil, the fine lines of a foil print, and stars that light up as the light passes. Drawn as one
    /// layer on the GPU.
    private var holo: some View {
        let rainbow: [Color] = [.red, .orange, .yellow, .green, .cyan, .blue, .purple, .pink, .red, .orange, .yellow, .green, .cyan]
        return ZStack {
            LinearGradient(colors: [Color(red: 0.20, green: 0.16, blue: 0.45), Color(red: 0.36, green: 0.30, blue: 0.70),
                                    Color(red: 0.10, green: 0.22, blue: 0.40)],
                           startPoint: .topLeading, endPoint: .bottomTrailing)
            LinearGradient(colors: rainbow,
                           startPoint: UnitPoint(x: -0.6 + shine.x * 0.6, y: -0.6 + shine.y * 0.4),
                           endPoint: UnitPoint(x: 1.6 + shine.x * 0.6, y: 1.6 + shine.y * 0.4))
                .blendMode(.overlay)
                .opacity(0.75)
            Canvas { ctx, size in
                // Fine diagonal lines.
                let step: CGFloat = 3.5 * s
                var x: CGFloat = -size.height
                var lines = Path()
                while x < size.width {
                    lines.move(to: CGPoint(x: x, y: size.height))
                    lines.addLine(to: CGPoint(x: x + size.height, y: 0))
                    x += step
                }
                ctx.stroke(lines, with: .color(.white.opacity(0.08)), lineWidth: 0.6 * s)
                // Stars, always in the same places on the same card.
                var rng = SeededRandom(seed: milestone.id.unicodeScalars.reduce(UInt64(5381)) { $0 &* 33 &+ UInt64($1.value) })
                for _ in 0..<22 {
                    let p = CGPoint(x: rng.next() * size.width, y: rng.next() * size.height)
                    let phase = rng.next() * 2 * .pi
                    let size = rng.next()
                    let lit = (sin(phase + Double(shine.x) * 4 + Double(shine.y) * 3) + 1) / 2
                    guard lit > 0.5 else { continue }
                    let r = (1.2 + size * 2.2) * s * lit
                    var star = Path()
                    star.move(to: CGPoint(x: p.x, y: p.y - r * 2))
                    star.addQuadCurve(to: CGPoint(x: p.x + r * 2, y: p.y), control: p)
                    star.addQuadCurve(to: CGPoint(x: p.x, y: p.y + r * 2), control: p)
                    star.addQuadCurve(to: CGPoint(x: p.x - r * 2, y: p.y), control: p)
                    star.addQuadCurve(to: CGPoint(x: p.x, y: p.y - r * 2), control: p)
                    ctx.fill(star, with: .color(.white.opacity(0.9 * (lit - 0.5) * 2)))
                }
            }
            glare
        }
        .drawingGroup()
    }

    /// The light itself: a soft bright spot where it hits.
    private var glare: some View {
        RadialGradient(colors: [.white.opacity(0.5), .white.opacity(0.1), .clear],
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

/// One card held up close. Gold and holo catch the light: drag them, point at them on the Mac, or tilt the
/// iPhone. Nothing moves on its own, so it costs nothing while you just look. Tap outside to put it back.
struct MilestoneSpotlight: View {
    let milestone: Milestone
    let total: Int
    let close: () -> Void
    @State private var tilt: CGPoint = .zero
    @State private var dragging = false
    @State private var appeared = false
    #if os(iOS)
    @State private var motion = Motion()
    #endif

    private var fancy: Bool { milestone.earned != nil && milestone.tier >= .gold }

    var body: some View {
        GeometryReader { geo in
            let width = min(geo.size.width * 0.72, 300)
            let light = fancy ? lightNow : .zero
            VStack(spacing: 22) {
                MilestoneCard(milestone: milestone, shine: fancy ? CGPoint(x: light.x, y: light.y - 0.2) : CGPoint(x: -0.3, y: -0.4), width: width)
                    .rotation3DEffect(.degrees(Double(light.x) * 16), axis: (x: 0, y: 1, z: 0), perspective: 0.5)
                    .rotation3DEffect(.degrees(Double(-light.y) * 12), axis: (x: 1, y: 0, z: 0), perspective: 0.5)
                    .scaleEffect(appeared ? 1 : 0.6)
                    .gesture(DragGesture(minimumDistance: 0)
                        .onChanged { v in
                            dragging = true
                            tilt = CGPoint(x: max(-1, min(1, v.translation.width / (width * 0.6))),
                                           y: max(-1, min(1, v.translation.height / (width * 0.8))))
                        }
                        .onEnded { _ in
                            dragging = false
                            withAnimation(.spring(duration: 0.6, bounce: 0.4)) { tilt = .zero }
                        })
                    #if os(macOS)
                    .onContinuousHover { phase in
                        guard fancy, !dragging else { return }
                        switch phase {
                        case .active(let p):
                            tilt = CGPoint(x: max(-1, min(1, p.x / width * 2 - 1)) * 0.8,
                                           y: max(-1, min(1, p.y / (width * 1.4) * 2 - 1)) * 0.8)
                        case .ended:
                            withAnimation(.spring(duration: 0.6, bounce: 0.3)) { tilt = .zero }
                        }
                    }
                    #endif
                VStack(spacing: 6) {
                    Text(milestone.goalText).font(.headline)
                    Text(milestone.earned.map { "\(milestone.tier.name) · earned \($0.formatted(date: .long, time: .omitted)) · card \(milestone.number) of \(total)" }
                         ?? "\(Int((milestone.progress * 100).rounded(.down)))% of the way · card \(milestone.number) of \(total)")
                        .font(.subheadline.weight(.medium))
                    Text(milestone.story).font(.subheadline).foregroundStyle(.secondary).multilineTextAlignment(.center)
                }
                .padding(.horizontal, 30)
                .opacity(appeared ? 1 : 0)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .background {
            Rectangle().fill(.ultraThinMaterial).ignoresSafeArea()
                .opacity(appeared ? 1 : 0)
                .onTapGesture { dismiss() }
        }
        .onAppear {
            withAnimation(.spring(duration: 0.5, bounce: 0.3)) { appeared = true }
            #if os(iOS)
            if fancy { motion.start() }
            #endif
        }
        .onDisappear {
            #if os(iOS)
            motion.stop()
            #endif
        }
    }

    /// Where the light is: the finger or pointer, otherwise the phone's tilt.
    private var lightNow: CGPoint {
        #if os(iOS)
        if !dragging, tilt == .zero, motion.active { return motion.tilt }
        #endif
        return tilt
    }

    private func dismiss() {
        withAnimation(.easeOut(duration: 0.2)) { appeared = false }
        Task {
            try? await Task.sleep(for: .milliseconds(200))
            close()
        }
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
        manager.deviceMotionUpdateInterval = 1 / 30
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
