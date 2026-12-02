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
            if let id = d.string(forKey: "spotlight"), let m = milestones.first(where: { $0.id == id }) { hold(m) }
        }
        #endif
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.width.rounded() } action: { width = $0 }
        #if os(iOS)
        .navigationTitle("Milestones")
        .toolbarTitleDisplayMode(.inline)
        // Over everything, tab bar included, without hiding the bars: hiding them made the whole set of
        // cards underneath move and redraw just as the card came up.
        .fullScreenCover(item: $spotlight) { m in
            MilestoneSpotlight(milestones: milestones, start: m) { hold(nil) }
                .presentationBackground(.clear)
        }
        #else
        .toolbar {
            ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
        }
        .overlay {
            if let m = spotlight {
                MilestoneSpotlight(milestones: milestones, start: m) { spotlight = nil }
            }
        }
        #endif
    }

    /// Holds a card up, or puts it back. The card comes up on its own: no sheet sliding in under it.
    private func hold(_ m: Milestone?) {
        #if os(iOS)
        var still = Transaction()
        still.disablesAnimations = true
        withTransaction(still) { spotlight = m }
        #else
        withAnimation(.spring(duration: 0.45, bounce: 0.25)) { spotlight = m }
        #endif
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
                        .onTapGesture { hold(m) }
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
/// `shine` is where the light comes from, -1 to 1 on each axis. Each holo is different: see `HoloLook`.
/// One still ahead is just an outline with how far along you are.
struct MilestoneCard: View {
    let milestone: Milestone
    var shine: CGPoint = CGPoint(x: -0.3, y: -0.4)
    var width: CGFloat = 150
    /// Held up close: even a plain card catches a little light as it tilts.
    var held = false
    /// Shown as it will look once earned, stamped "Preview".
    var preview = false

    private var height: CGFloat { (width * 1.4).rounded() }
    private var radius: CGFloat { width * 0.075 }
    private var earned: Bool { milestone.earned != nil }
    private var fancy: Bool { earned && milestone.tier >= .gold }
    private var s: CGFloat { width / 150 }
    /// Too small for the small print: only the symbol and the number.
    private var compact: Bool { width < 100 }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        let look = milestone.tier == .holo ? HoloLook(milestone) : nil
        ZStack {
            if !earned {
                shape.fill(.fill.quaternary)
                shape.strokeBorder(.secondary.opacity(0.45), style: StrokeStyle(lineWidth: max(1, 1.2 * s), dash: [4 * s, 3 * s]))
            } else {
                switch milestone.tier {
                case .bronze, .silver:
                    shape.fill(flat)
                    if held {
                        // Matte: a soft patch of light, nothing more.
                        RadialGradient(colors: [.white.opacity(0.22), .clear],
                                       center: UnitPoint(x: 0.5 + shine.x * 0.6, y: 0.5 + shine.y * 0.6),
                                       startRadius: 0, endRadius: width * 0.8)
                            .clipShape(shape)
                    }
                    shape.strokeBorder(.white.opacity(0.18), lineWidth: max(0.5, 1 * s))
                case .gold:
                    gold.clipShape(shape)
                    shape.strokeBorder(rim, lineWidth: 1.5 * s)
                case .holo:
                    if let look { holo(look).clipShape(shape) }
                    shape.strokeBorder(prism, lineWidth: 2 * s)
                }
            }
            face(crown: look?.crown == true)
        }
        .frame(width: width, height: height)
        // The glow under a gold or holo card: cast by a plain shape, so it isn't worked out again from
        // everything on the card each time the light moves.
        .background {
            if fancy {
                shape.fill(.black).shadow(color: (look?.base[1] ?? Color(red: 0.93, green: 0.70, blue: 0.20)).opacity(0.45),
                                          radius: 8 * s, y: 4 * s)
            }
        }
        .contentShape(shape)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(milestone.value) \(milestone.caption), \(milestone.tier.name), \(earned ? "earned" : "\(Int(milestone.progress * 100)) percent")")
    }

    // MARK: Face

    private var ink: Color { earned ? .white : .secondary }

    private func face(crown: Bool) -> some View {
        VStack(spacing: 0) {
            if !compact {
                HStack {
                    Text(milestone.kind.label.uppercased())
                    Spacer()
                    Text(crown ? "BLACK HOLO" : milestone.tier.name.uppercased())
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
            } else if preview {
                Text("PREVIEW")
                    .font(.system(size: 9 * s, weight: .heavy, design: .rounded))
                    .tracking(1.5 * s)
                    .foregroundStyle(.white)
                    .padding(.horizontal, 8 * s).padding(.vertical, 3 * s)
                    .background(.black.opacity(0.35), in: .capsule)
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

    /// A holo card's edge: the whole rainbow, turning with the light.
    private var prism: some ShapeStyle {
        AngularGradient(colors: ([.pink, .orange, .yellow, .green, .cyan, .blue, .purple, .pink] as [Color]).map { $0.opacity(0.95) },
                        center: .center, angle: .degrees(Double(shine.x) * 90 + Double(shine.y) * 40))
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

    /// Rainbow foil over the kind's colours (each kind its own, the last card black), the card's own print, and
    /// stars that light up as the light passes. The print never changes, so it's drawn once and kept; only the
    /// foil, the stars and the glare follow the light.
    private func holo(_ look: HoloLook) -> some View {
        let rainbow: [Color] = [.red, .orange, .yellow, .green, .cyan, .blue, .purple, .pink, .red, .orange, .yellow, .green, .cyan]
        let turn = look.angle
        return ZStack {
            LinearGradient(colors: look.base, startPoint: .topLeading, endPoint: .bottomTrailing)
            LinearGradient(colors: rainbow,
                           startPoint: UnitPoint(x: -0.6 * turn.x + shine.x * 0.6, y: -0.6 * turn.y + shine.y * 0.4),
                           endPoint: UnitPoint(x: 1 + 0.6 * turn.x + shine.x * 0.6, y: 1 + 0.6 * turn.y + shine.y * 0.4))
                .blendMode(.overlay)
                .opacity(look.crown ? 0.95 : 0.8)
            HoloPrint(print: look.print, crown: look.crown, s: s)
            Canvas { ctx, size in
                // Stars, always in the same places on the same card.
                var rng = SeededRandom(seed: milestone.id.unicodeScalars.reduce(UInt64(5381)) { $0 &* 33 &+ UInt64($1.value) })
                for _ in 0..<(look.crown ? 34 : 22) {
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
                    ctx.fill(star, with: .color((look.crown ? Color(red: 1, green: 0.9, blue: 0.6) : .white).opacity(0.95 * (lit - 0.5) * 2)))
                }
            }
            glare
        }
        .compositingGroup()
    }

    /// The light itself: a soft bright spot where it hits.
    private var glare: some View {
        RadialGradient(colors: [.white.opacity(0.5), .white.opacity(0.1), .clear],
                       center: UnitPoint(x: 0.5 + shine.x * 0.6, y: 0.5 + shine.y * 0.6),
                       startRadius: 0, endRadius: width * 0.9)
            .blendMode(.softLight)
    }
}

/// A holo card's print: fine lines, dots, waves… in white over the foil. Depends only on the card, so
/// SwiftUI leaves it alone as the light moves.
private struct HoloPrint: View {
    let print: HoloLook.Print
    let crown: Bool
    let s: CGFloat

    var body: some View {
        Canvas { ctx, size in
            let ink = GraphicsContext.Shading.color(.white.opacity(crown ? 0.14 : 0.17))
            let line = 0.8 * s
            switch print {
            case .lines, .crosshatch:
                let step: CGFloat = 3.5 * s
                var p = Path()
                var x: CGFloat = -size.height
                while x < size.width {
                    p.move(to: CGPoint(x: x, y: size.height)); p.addLine(to: CGPoint(x: x + size.height, y: 0))
                    if print == .crosshatch {
                        p.move(to: CGPoint(x: x, y: 0)); p.addLine(to: CGPoint(x: x + size.height, y: size.height))
                    }
                    x += print == .crosshatch ? step * 1.6 : step
                }
                ctx.stroke(p, with: ink, lineWidth: line)
            case .dots:
                let step: CGFloat = 7 * s
                var p = Path()
                var y: CGFloat = step / 2, row = 0
                while y < size.height {
                    var x: CGFloat = row % 2 == 0 ? step / 2 : step
                    while x < size.width {
                        p.addEllipse(in: CGRect(x: x - 1.3 * s, y: y - 1.3 * s, width: 2.6 * s, height: 2.6 * s))
                        x += step
                    }
                    y += step * 0.87; row += 1
                }
                ctx.fill(p, with: ink)
            case .waves:
                let step: CGFloat = 5 * s
                var p = Path()
                var y: CGFloat = 0
                while y < size.height + step {
                    p.move(to: CGPoint(x: 0, y: y))
                    var x: CGFloat = 0
                    while x <= size.width {
                        p.addLine(to: CGPoint(x: x, y: y + sin(x / (9 * s)) * 2.5 * s))
                        x += 3 * s
                    }
                    y += step
                }
                ctx.stroke(p, with: ink, lineWidth: line)
            case .rays:
                let c = CGPoint(x: size.width * 0.5, y: size.height * 0.36)
                var p = Path()
                for k in 0..<36 {
                    let a = Double(k) / 36 * 2 * .pi
                    p.move(to: c)
                    p.addLine(to: CGPoint(x: c.x + cos(a) * size.height, y: c.y + sin(a) * size.height))
                }
                ctx.stroke(p, with: ink, lineWidth: line * 1.6)
            case .rings:
                let c = CGPoint(x: size.width * 0.5, y: size.height * 0.36)
                var p = Path()
                var r: CGFloat = 4 * s
                while r < size.height {
                    p.addEllipse(in: CGRect(x: c.x - r, y: c.y - r, width: r * 2, height: r * 2))
                    r += 4.5 * s
                }
                ctx.stroke(p, with: ink, lineWidth: line)
            }
        }
        .drawingGroup()
    }
}

/// How one holo card looks. Every holo in the set has its own foil, named like a colour of ink: Aurora,
/// Sunset, Lagoon… and its own print, so no two look alike. The last of each kind is the black holo.
struct HoloLook {
    enum Print { case lines, dots, waves, crosshatch, rings, rays }

    let name: String
    let base: [Color]
    let print: Print
    /// Which way the rainbow runs.
    let angle: CGPoint
    /// The last card of its kind.
    let crown: Bool

    private static func c(_ r: Double, _ g: Double, _ b: Double) -> Color { Color(red: r, green: g, blue: b) }

    private static let foils: [(String, [Color])] = [
        ("Aurora", [c(0.16, 0.12, 0.48), c(0.45, 0.25, 0.80), c(0.05, 0.45, 0.50)]),
        ("Sunset", [c(0.62, 0.10, 0.38), c(0.95, 0.42, 0.20), c(0.85, 0.65, 0.15)]),
        ("Lagoon", [c(0.02, 0.32, 0.42), c(0.10, 0.62, 0.70), c(0.10, 0.25, 0.60)]),
        ("Ember", [c(0.50, 0.05, 0.10), c(0.88, 0.30, 0.12), c(0.35, 0.05, 0.30)]),
        ("Jade", [c(0.02, 0.32, 0.20), c(0.15, 0.62, 0.45), c(0.02, 0.22, 0.28)]),
        ("Nebula", [c(0.22, 0.04, 0.38), c(0.80, 0.22, 0.60), c(0.05, 0.08, 0.35)]),
        ("Glacier", [c(0.30, 0.48, 0.70), c(0.62, 0.78, 0.90), c(0.32, 0.40, 0.62)]),
        ("Rosé", [c(0.72, 0.32, 0.48), c(0.95, 0.62, 0.55), c(0.55, 0.40, 0.70)]),
        ("Citrus", [c(0.25, 0.48, 0.08), c(0.80, 0.78, 0.15), c(0.08, 0.45, 0.30)]),
        ("Midnight", [c(0.04, 0.08, 0.30), c(0.15, 0.30, 0.78), c(0.05, 0.55, 0.75)]),
        ("Lava", [c(0.30, 0.02, 0.04), c(0.85, 0.15, 0.08), c(0.95, 0.55, 0.10)]),
        ("Opal", [c(0.42, 0.62, 0.66), c(0.78, 0.55, 0.78), c(0.50, 0.50, 0.80)]),
        ("Cosmic", [c(0.04, 0.40, 0.45), c(0.40, 0.15, 0.62), c(0.80, 0.12, 0.50)]),
    ]

    init(_ m: Milestone) {
        let goals = Milestones.goals[m.kind] ?? []
        crown = m.goal == goals.last?.0
        // Its place among every holo in the set, the kinds in order, the black ones left out.
        var i = 0
        outer: for kind in Milestone.Kind.allCases {
            let all = Milestones.goals[kind] ?? []
            for (goal, tier) in all where tier == .holo && goal != all.last?.0 {
                if kind == m.kind, goal == m.goal { break outer }
                i += 1
            }
        }
        let prints: [Print] = [.lines, .dots, .waves, .crosshatch, .rings, .rays]
        print = prints[i % prints.count]
        angle = [CGPoint(x: 1, y: 1), CGPoint(x: 1, y: -0.4), CGPoint(x: -0.3, y: 1), CGPoint(x: 1, y: 0.2), CGPoint(x: 0.6, y: 1)][i % 5]
        if crown {
            name = "Black"
            base = [Self.c(0.05, 0.05, 0.08), Self.c(0.16, 0.14, 0.22), Self.c(0.02, 0.02, 0.05)]
        } else {
            (name, base) = Self.foils[i % Self.foils.count]
        }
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

/// One card held up close: drag it, point at it on the Mac, or tilt the iPhone, and the light follows. The
/// arrows go round the cards of its kind; a card still ahead can be seen as it will look. Nothing moves on its own,
/// so it costs nothing while you just look. Tap outside to put it back.
struct MilestoneSpotlight: View {
    let milestones: [Milestone]
    let close: () -> Void
    @State private var index: Int
    @State private var appeared = false
    @State private var preview = false
    @State private var forward = true
    #if os(iOS)
    @State private var motion = Motion()
    #endif

    init(milestones: [Milestone], start: Milestone, close: @escaping () -> Void) {
        self.milestones = milestones
        self.close = close
        _index = State(initialValue: milestones.firstIndex { $0.id == start.id } ?? 0)
        #if DEBUG
        _preview = State(initialValue: UserDefaults.standard.bool(forKey: "preview"))
        #endif
    }

    private var milestone: Milestone { milestones[index] }
    /// The card as drawn: a card still ahead, previewed, wears its earned face.
    private var shown: Milestone {
        var m = milestone
        if preview, m.earned == nil { m.earned = .now; m.progress = 1 }
        return m
    }
    private var locked: Bool { milestone.earned == nil }
    /// "Gold", or a holo's own foil: "Holo Aurora", "Black Holo".
    private var tierName: String {
        guard milestone.tier == .holo else { return milestone.tier.name }
        let look = HoloLook(milestone)
        return look.crown ? "Black Holo" : "Holo \(look.name)"
    }

    var body: some View {
        GeometryReader { geo in
            let width = min(geo.size.width * 0.72, 300)
            VStack(spacing: 22) {
                held(width: width)
                    .id(milestone.id)
                    .transition(.asymmetric(insertion: .move(edge: forward ? .trailing : .leading).combined(with: .opacity),
                                            removal: .move(edge: forward ? .leading : .trailing).combined(with: .opacity)))
                    .scaleEffect(appeared ? 1 : 0.6)
                VStack(spacing: 6) {
                    Text(milestone.goalText).font(.headline)
                    Text(milestone.earned.map { "\(tierName) · earned \($0.formatted(date: .long, time: .omitted)) · card \(milestone.number) of \(milestones.count)" }
                         ?? "\(tierName) · \(Int((milestone.progress * 100).rounded(.down)))% of the way · card \(milestone.number) of \(milestones.count)")
                        .font(.subheadline.weight(.medium))
                        .monospacedDigit()
                    Text(milestone.story).font(.subheadline).foregroundStyle(.secondary).multilineTextAlignment(.center)
                }
                .padding(.horizontal, 30)
                .opacity(appeared ? 1 : 0)
                controls
                    .opacity(appeared ? 1 : 0)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .background {
            Rectangle().fill(.ultraThinMaterial).ignoresSafeArea()
                .opacity(appeared ? 1 : 0)
                .onTapGesture { dismiss() }
        }
        .focusable()
        .focusEffectDisabled()
        .onKeyPress(.leftArrow) { step(-1); return .handled }
        .onKeyPress(.rightArrow) { step(1); return .handled }
        .onKeyPress(.space) { if locked { preview.toggle() }; return .handled }
        .onAppear {
            withAnimation(.spring(duration: 0.5, bounce: 0.3)) { appeared = true }
        }
        #if os(iOS)
        .task {
            // Once it's up: the tilt coming in while it grows only got in the way.
            try? await Task.sleep(for: .milliseconds(500))
            motion.start()
        }
        #endif
        .onDisappear {
            #if os(iOS)
            motion.stop()
            #endif
        }
    }

    /// Back and forth through the set, and for a card still ahead, how it'll look.
    private var controls: some View {
        HStack(spacing: 14) {
            Button { step(-1) } label: { Image(systemName: "chevron.left").frame(width: 22, height: 22) }
                .disabled(kin.count < 2)
                .accessibilityLabel("Previous card")
            Button {
                withAnimation(.snappy) { preview.toggle() }
            } label: {
                Label(preview ? "Hide preview" : "Preview", systemImage: preview ? "eye.slash" : "eye")
                    .frame(minWidth: 120)
            }
            .disabled(!locked)
            .opacity(locked ? 1 : 0)
            Button { step(1) } label: { Image(systemName: "chevron.right").frame(width: 22, height: 22) }
                .disabled(kin.count < 2)
                .accessibilityLabel("Next card")
        }
        .buttonStyle(.glass)
        .controlSize(.large)
    }

    /// Where the cards of this one's kind are in the set, in order.
    private var kin: [Int] { milestones.indices.filter { milestones[$0].kind == milestone.kind } }

    /// To the next or previous card of the same kind, going round: after the last Time Saved card comes the
    /// first Time Saved card, not the next kind's.
    private func step(_ by: Int) {
        let kin = kin
        guard kin.count > 1, let at = kin.firstIndex(of: index) else { return }
        let to = kin[(at + by + kin.count) % kin.count]
        forward = by > 0
        withAnimation(.snappy(duration: 0.3)) {
            index = to
            // Each card shows as it is; a preview is for the one it was asked on.
            preview = false
        }
    }

    private func held(width: CGFloat) -> some View {
        #if os(iOS)
        HeldCard(milestone: shown, width: width, preview: preview && locked, motion: motion, flick: step)
        #else
        HeldCard(milestone: shown, width: width, preview: preview && locked, flick: step)
        #endif
    }

    private func dismiss() {
        withAnimation(.easeOut(duration: 0.2)) { appeared = false }
        Task {
            try? await Task.sleep(for: .milliseconds(200))
            close()
        }
    }
}

/// The card in the spotlight, following the light. On its own so that only it is drawn again as the phone
/// tilts, not the page around it.
private struct HeldCard: View {
    let milestone: Milestone
    let width: CGFloat
    let preview: Bool
    #if os(iOS)
    let motion: Motion
    #endif
    let flick: (Int) -> Void
    @State private var tilt: CGPoint = .zero
    @State private var dragging = false

    var body: some View {
        let light = lightNow
        MilestoneCard(milestone: milestone, shine: CGPoint(x: light.x, y: light.y - 0.2), width: width,
                      held: true, preview: preview)
            .rotation3DEffect(.degrees(Double(light.x) * 16), axis: (x: 0, y: 1, z: 0), perspective: 0.5)
            .rotation3DEffect(.degrees(Double(-light.y) * 12), axis: (x: 1, y: 0, z: 0), perspective: 0.5)
            .gesture(DragGesture(minimumDistance: 0)
                .onChanged { v in
                    dragging = true
                    tilt = CGPoint(x: max(-1, min(1, v.translation.width / (width * 0.6))),
                                   y: max(-1, min(1, v.translation.height / (width * 0.8))))
                }
                .onEnded { v in
                    dragging = false
                    withAnimation(.spring(duration: 0.6, bounce: 0.4)) { tilt = .zero }
                    // A quick flick sideways goes to the next card.
                    if abs(v.predictedEndTranslation.width) > width * 1.2, abs(v.translation.height) < width * 0.5 {
                        flick(v.predictedEndTranslation.width < 0 ? 1 : -1)
                    }
                })
            #if os(macOS)
            .onContinuousHover { phase in
                guard !dragging else { return }
                switch phase {
                case .active(let p):
                    tilt = CGPoint(x: max(-1, min(1, p.x / width * 2 - 1)) * 0.8,
                                   y: max(-1, min(1, p.y / (width * 1.4) * 2 - 1)) * 0.8)
                case .ended:
                    withAnimation(.spring(duration: 0.6, bounce: 0.3)) { tilt = .zero }
                }
            }
            #endif
    }

    /// Where the light is: the finger or pointer, otherwise the phone's tilt.
    private var lightNow: CGPoint {
        #if os(iOS)
        if !dragging, tilt == .zero, motion.active { return motion.tilt }
        #endif
        return tilt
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
