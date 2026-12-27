import Foundation

/// Ranks the palette's items for a query.
///
/// One word is scored by the best tier it reaches (higher first): title equals 1000, title starts with 900, a word of
/// the title starts with 800, a keyword (or a word of one) starts with 700, title contains 600, a keyword or the
/// detail contains 500, the letters in order in the title 300 down to 100 (fewer gaps better). A query of several
/// words scores the better of the whole phrase against those tiers and the *weakest* of its words (every word must
/// match somewhere). Ties keep catalog order.
///
/// Quit is guarded against accidental quits: it matches only when the query is at least two letters and starts a word
/// of its title or a keyword, so "q" and "it" never find it and it is never a fuzzy hit.
public enum CommandPaletteSearch {
    /// Lowercased, without accents or width variants, and with Vietnamese "đ" written "d" (Foundation leaves it alone).
    public static func fold(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)
            .replacingOccurrences(of: "đ", with: "d")
            .replacingOccurrences(of: "Đ", with: "d")
    }

    public static func rank(_ query: String, in items: [CommandPaletteItem]) -> [CommandPaletteItem] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return items }
        let phrase = fold(trimmed)
        let words = phrase.split(whereSeparator: { $0.isWhitespace }).map(String.init)
        return items.enumerated()
            .compactMap { offset, item in score(phrase: phrase, words: words, item).map { (item, $0, offset) } }
            .sorted { $0.1 != $1.1 ? $0.1 > $1.1 : $0.2 < $1.2 }
            .map(\.0)
    }

    private struct Fields {
        let title: String
        let titleWords: [String]
        let keywords: [String]
        let detail: String
    }

    private static func score(phrase: String, words: [String], _ item: CommandPaletteItem) -> Int? {
        let title = fold(item.title)
        let fields = Fields(title: title, titleWords: splitWords(title), keywords: item.keywords.map(fold), detail: fold(item.detail))
        let guarded = item.tool == .quit
        var best: Int?
        if words.count > 1, let whole = wordScore(phrase, fields, guarded: guarded) { best = whole }
        let scores = words.map { wordScore($0, fields, guarded: guarded) }
        if !scores.contains(where: { $0 == nil }), let weakest = scores.compactMap({ $0 }).min() {
            best = max(best ?? 0, weakest)
        }
        return best
    }

    private static func wordScore(_ needle: String, _ f: Fields, guarded: Bool) -> Int? {
        let startsWord = f.titleWords.contains { $0.hasPrefix(needle) }
        let keywordStarts = f.keywords.contains { $0.hasPrefix(needle) || splitWords($0).contains { $0.hasPrefix(needle) } }
        if guarded {
            guard needle.count >= 2 else { return nil }
            if f.title == needle { return 1000 }
            if f.title.hasPrefix(needle) { return 900 }
            if startsWord { return 800 }
            return keywordStarts ? 700 : nil
        }
        if f.title == needle { return 1000 }
        if f.title.hasPrefix(needle) { return 900 }
        if startsWord { return 800 }
        if keywordStarts { return 700 }
        if f.title.contains(needle) { return 600 }
        if f.keywords.contains(where: { $0.contains(needle) }) || f.detail.contains(needle) { return 500 }
        if let gaps = subsequenceGaps(needle, in: f.title) { return 300 - min(gaps, 200) }
        return nil
    }

    private static func splitWords(_ text: String) -> [String] {
        text.split(whereSeparator: { !$0.isLetter && !$0.isNumber }).map(String.init)
    }

    /// How many characters lie between the query's letters when they appear in order, or nil if they do not.
    private static func subsequenceGaps(_ needle: String, in haystack: String) -> Int? {
        var gaps = 0
        var started = false
        var iterator = needle.makeIterator()
        guard var wanted = iterator.next() else { return 0 }
        for character in haystack {
            if character == wanted {
                started = true
                guard let next = iterator.next() else { return gaps }
                wanted = next
            } else if started {
                gaps += 1
            }
        }
        return nil
    }
}
