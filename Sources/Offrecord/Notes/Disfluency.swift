import Foundation

/// Makes spoken sentences readable for notes: drops filler words and stammered
/// repeats ("we, we, we will" -> "we will", "the, the clear, the clear picture" ->
/// "the clear picture"). The transcript itself is never changed.
enum Disfluency {
    static let fillers: Set<String> = [
        "uh", "uhh", "um", "umm", "uhm", "er", "erm", "eh", "ah", "hmm", "hm", "mm", "mmm", "mhm", "mm-hmm", "uh-huh",
        "ıı", "ııı", "ee", "eee", "hı", "hıhı",
    ]
    /// Longest stammered phrase that is collapsed (in words).
    private static let longestRepeat = 4
    /// Words a complete sentence does not end with.
    private static let danglingWords: Set<String> = [
        "the", "a", "an", "to", "of", "and", "but", "or", "with", "for", "because", "that", "if", "so", "in", "on", "at",
        "is", "are", "my", "your", "our", "their",
        "ve", "ama", "ile", "için", "çünkü", "ki", "da", "de",
    ]

    /// The sentence without fillers and repeats; empty when nothing is left.
    static func tidy(_ sentence: String, locale: Locale) -> String {
        var tokens = sentence.split(whereSeparator: \.isWhitespace).map(String.init)
        tokens.removeAll { fillers.contains(core($0, locale)) }
        var changed = true
        while changed {
            changed = false
            outer: for length in 1...longestRepeat {
                var index = 0
                while index + 2 * length <= tokens.count {
                    let first = tokens[index..<index + length].map { core($0, locale) }
                    let second = tokens[index + length..<index + 2 * length].map { core($0, locale) }
                    if !first.contains(""), first == second {
                        tokens.removeSubrange(index..<index + length)
                        changed = true
                        break outer
                    }
                    index += 1
                }
            }
        }
        var text = tokens.joined(separator: " ")
        while let first = text.first, ",;:.…-".contains(first) { text = String(text.dropFirst()).trimmingCharacters(in: .whitespaces) }
        guard text.contains(where: \.isLetter) else { return "" }
        return String(text.prefix(1)).uppercased(with: locale) + text.dropFirst()
    }

    /// A sentence the speaker broke off ("…how we will proceed the,").
    static func isFragment(_ sentence: String, locale: Locale) -> Bool {
        let trimmed = sentence.trimmingCharacters(in: .whitespaces)
        if trimmed.hasSuffix(",") || trimmed.hasSuffix("...") || trimmed.hasSuffix("…") || trimmed.hasSuffix("-") { return true }
        let last = trimmed.split(whereSeparator: \.isWhitespace).last.map { core(String($0), locale) } ?? ""
        return danglingWords.contains(last)
    }

    static func wordCount(_ sentence: String) -> Int {
        sentence.split(whereSeparator: \.isWhitespace).count
    }

    /// Lower-cased word without surrounding punctuation ("We," -> "we").
    private static func core(_ token: String, _ locale: Locale) -> String {
        token.trimmingCharacters(in: .punctuationCharacters.union(.symbols)).lowercased(with: locale)
    }
}
