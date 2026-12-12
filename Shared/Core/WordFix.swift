import Foundation

/// A word or a name fixed by hand in one line of a meeting's transcript ("Luka" → "Luca"), to fix in the rest of
/// the note too: the other lines and the recap. Speaker labels and Lapis's hidden line are left alone (renaming a
/// voice does those).
nonisolated struct WordFix: Equatable, Identifiable {
    let old: String
    let new: String
    /// Other places in the note that still say `old`.
    var count = 0
    var id: String { old + "→" + new }

    /// The new spelling looks like a name or a term (it has a capital letter or a digit): it goes in the Dictionary,
    /// so it's heard right the next time.
    var learnable: Bool { new.contains { $0.isUppercase || $0.isNumber } }

    /// What changed between a line as it was and as it was saved, when it's one to three words for one to three
    /// words. nil for a bigger rewrite, or for a change of punctuation only.
    static func between(_ before: String, _ after: String) -> WordFix? {
        let a = before.split(whereSeparator: \.isWhitespace).map(String.init)
        let b = after.split(whereSeparator: \.isWhitespace).map(String.init)
        var p = 0
        while p < a.count, p < b.count, a[p] == b[p] { p += 1 }
        var s = 0
        while s < a.count - p, s < b.count - p, a[a.count - 1 - s] == b[b.count - 1 - s] { s += 1 }
        let was = a[p..<(a.count - s)], now = b[p..<(b.count - s)]
        guard (1...3).contains(was.count), (1...3).contains(now.count) else { return nil }
        let edges = CharacterSet.punctuationCharacters.union(.symbols)
        let old = was.joined(separator: " ").trimmingCharacters(in: edges)
        let new = now.joined(separator: " ").trimmingCharacters(in: edges)
        guard old.count >= 2, !new.isEmpty, old != new, old.contains(where: \.isLetter) else { return nil }
        // A capital put on the first word of a sentence ("ok" → "Ok") is that sentence's, not the word's: every "ok"
        // in the note shouldn't change. A capital in the middle of one ("roma" → "Roma") is a name.
        if old.lowercased() == new.lowercased(), p == 0 || a[p - 1].last.map({ ".!?…".contains($0) }) == true {
            return nil
        }
        return WordFix(old: old, new: new)
    }

    /// `old` as a whole word, any case: "Luka" and "luka", not "Lukas".
    private var pattern: String { "(?<![\\p{L}\\p{N}])" + NSRegularExpression.escapedPattern(for: old) + "(?![\\p{L}\\p{N}])" }

    /// How many times the note still says `old`, where `apply` would change it.
    func occurrences(in note: String) -> Int {
        guard let re = try? NSRegularExpression(pattern: pattern, options: .caseInsensitive) else { return 0 }
        return Self.editable(note).reduce(0) { n, part in
            n + re.numberOfMatches(in: part, range: NSRange(part.startIndex..., in: part))
        }
    }

    /// The note with `old` changed to `new` in the recap, your notes and what each line says.
    func apply(to note: String) -> String {
        guard let re = try? NSRegularExpression(pattern: pattern, options: .caseInsensitive) else { return note }
        let template = NSRegularExpression.escapedTemplate(for: new)
        func fix(_ s: String) -> String {
            re.stringByReplacingMatches(in: s, range: NSRange(s.startIndex..., in: s), withTemplate: template)
        }
        return note.components(separatedBy: "\n").map { line in
            guard let (label, said) = Self.split(line) else { return line }
            return label + fix(said)
        }.joined(separator: "\n")
    }

    /// The parts of the note's lines a fix may touch.
    private static func editable(_ note: String) -> [String] {
        note.components(separatedBy: "\n").compactMap { split($0)?.said }
    }

    /// A line as the part kept as it is and the part a fix may change: a transcript line's "**1:23 Name:** " stays,
    /// the title and the hidden line stay whole.
    private static func split(_ line: String) -> (label: String, said: String)? {
        if line.hasPrefix("# ") || MeetingFile.isMeta(line) { return nil }
        if line.hasPrefix("**"), let end = line.range(of: ":** ") {
            return (String(line[..<end.upperBound]), String(line[end.upperBound...]))
        }
        return ("", line)
    }
}
