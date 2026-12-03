import SwiftUI

/// The live captions, a block for each turn: whose it is (a coloured dot and "Voice 2", or "You") and what
/// they're saying, the newest brightest. The voices are only numbered: names come with the note.
struct LiveBlocks: View {
    struct Turn: Equatable {
        let who: String?
        let color: Color
        let text: String
    }

    let turns: [Turn]
    var font: Font = .title3

    /// One source's blocks, each voice numbered.
    init(_ blocks: [LiveCaptions.Block], font: Font = .title3) {
        turns = blocks.map(Self.turn)
        self.font = font
    }

    /// Your side of a call and theirs, in the order they were said.
    init(mine: [LiveCaptions.Block], theirs: [LiveCaptions.Block], font: Font = .title3) {
        // Without headphones the mic also hears them: a block of yours whose words they just said is their echo.
        func words(_ s: String) -> [String] { s.lowercased().components(separatedBy: .alphanumerics.inverted).filter { !$0.isEmpty } }
        let you = mine.filter { block in
            let w = words(block.text)
            guard !w.isEmpty else { return false }
            let near = Set(theirs.filter { $0.at > block.at - 8 && $0.at < block.at + 8 }.flatMap { words($0.text) })
            return Double(w.filter(near.contains).count) / Double(w.count) < 0.6
        }
        .map { (at: $0.at, turn: Turn(who: "You", color: .blue, text: $0.text)) }
        let them = theirs.map { (at: $0.at, turn: Self.turn($0, unknown: "Them")) }
        turns = Array((you + them).sorted { $0.at < $1.at }.map(\.turn).suffix(30))
        self.font = font
    }

    private static func turn(_ block: LiveCaptions.Block) -> Turn { turn(block, unknown: nil) }

    private static func turn(_ block: LiveCaptions.Block, unknown: String?) -> Turn {
        guard let voice = block.voice else { return Turn(who: unknown, color: .gray, text: block.text) }
        return Turn(who: "Voice \(voice)", color: SpeakerColors.palette[(voice - 1) % SpeakerColors.palette.count], text: block.text)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            ForEach(Array(turns.enumerated()), id: \.offset) { i, turn in
                let newest = i == turns.count - 1
                VStack(alignment: .leading, spacing: 4) {
                    if let who = turn.who {
                        HStack(spacing: 6) {
                            Circle().fill(turn.color).frame(width: 8, height: 8)
                            Text(who)
                        }
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(turn.color)
                    }
                    Text(turn.text)
                        .font(font.weight(newest ? .medium : .regular))
                        .foregroundStyle(newest ? .primary : .secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
    }
}
