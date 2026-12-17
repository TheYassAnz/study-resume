import Foundation
import NaturalLanguage

nonisolated enum Splitter {
    static let maxLength = 8_000

    static func split(_ text: String, max: Int = maxLength) -> [String] {
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return [] }
        var parts: [String] = []
        var current = ""
        var currentCount = 0
        for sentence in sentences(text) {
            let n = sentence.count
            if currentCount + n > max, !current.isEmpty {
                parts.append(current)
                current = ""
                currentCount = 0
            }
            if n > max {
                parts.append(contentsOf: cut(sentence, max: max))
            } else {
                current += sentence
                currentCount += n
            }
        }
        if !current.isEmpty { parts.append(current) }
        return parts
    }

    /// Phrases contiguës qui recouvrent tout le texte, espaces compris.
    static func sentences(_ text: String) -> [Substring] {
        let tokenizer = NLTokenizer(unit: .sentence)
        tokenizer.string = text
        var starts = [text.startIndex]
        tokenizer.enumerateTokens(in: text.startIndex..<text.endIndex) { range, _ in
            if range.lowerBound > starts[starts.count - 1] { starts.append(range.lowerBound) }
            return true
        }
        starts.append(text.endIndex)
        return zip(starts, starts.dropFirst()).map { text[$0..<$1] }
    }

    /// Coupe au dernier espace avant `max`, ou net s'il n'y en a pas.
    private static func cut(_ s: Substring, max: Int) -> [String] {
        let chars = Array(s)
        var result: [String] = []
        var i = 0
        while chars.count - i > max {
            var end = i + max
            if let space = chars[i..<end].lastIndex(where: \.isWhitespace), space > i { end = space + 1 }
            result.append(String(chars[i..<end]))
            i = end
        }
        result.append(String(chars[i...]))
        return result
    }
}
