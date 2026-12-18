import Foundation

nonisolated struct PartSections: Equatable {
    var summary: String
    var concepts: [String]
    var questions: [String]

    init(parsing raw: String) {
        enum Section { case summary, concepts, questions }
        var section = Section.summary
        var summaryLines: [String] = []
        var concepts: [String] = []
        var questions: [String] = []

        func append(_ line: String, to items: inout [String]) {
            if line.hasPrefix("- ") || line.hasPrefix("* ") {
                items.append("- " + line.dropFirst(2))
            } else if !line.trimmingCharacters(in: .whitespaces).isEmpty {
                if items.isEmpty { items.append(line) } else { items[items.count - 1] += "\n" + line }
            }
        }

        for line in raw.split(separator: "\n", omittingEmptySubsequences: false).map(String.init) {
            if let title = Self.headingTitle(line) {
                if title.hasPrefix("resume") {
                    section = .summary
                    continue
                }
                if title.hasPrefix("concepts cles") {
                    section = .concepts
                    continue
                }
                if title.hasPrefix("questions ouvertes") {
                    section = .questions
                    continue
                }
            }
            switch section {
            case .summary: summaryLines.append(line)
            case .concepts: append(line, to: &concepts)
            case .questions: append(line, to: &questions)
            }
        }
        summary = summaryLines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        self.concepts = concepts.filter { !Self.isNone($0) }
        self.questions = questions.filter { !Self.isNone($0) }
    }

    /// Titre markdown sans les `#`, sans accents ni casse ; nil si la ligne n'est pas un titre.
    private static func headingTitle(_ line: String) -> String? {
        guard line.hasPrefix("#") else { return nil }
        return Note.fold(line.drop { $0 == "#" }.trimmingCharacters(in: .whitespaces))
    }

    /// Seul un item qui ne dit rien d'autre que « aucun » est retiré : « Aucune différence entre… ? » est une vraie question.
    private static func isNone(_ item: String) -> Bool {
        var text = (item.hasPrefix("- ") ? item.dropFirst(2) : Substring(item)).trimmingCharacters(in: .whitespaces)
        if text.hasSuffix(".") { text.removeLast() }
        return ["aucun", "aucune", "aucun(e)", "neant", "rien"].contains(Note.fold(text))
    }
}

nonisolated enum Note {
    static func build(subject: String, title: String, date: Date, parts: [PartResult], transcript: String) -> String {
        let day = dayString(date)
        var summaries: [String] = []
        var concepts: [String] = []
        var questions: [String] = []
        var seen: Set<String> = []
        for part in parts {
            switch part {
            case .summary(let raw):
                let s = PartSections(parsing: raw)
                if !s.summary.isEmpty { summaries.append(s.summary) }
                for c in s.concepts where seen.insert(conceptKey(c)).inserted { concepts.append(c) }
                questions += s.questions
            case .unsummarized(let text):
                summaries.append("### Partie non résumée\n\n" + text)
            }
        }
        var out = """
            ---
            type: note
            statut: actif
            tags: []
            cree: "\(day)"
            maj: "\(day)"
            source: ia
            ---

            # \(title)

            ## Matière

            \(subject)

            ## Date

            \(day)

            ## Résumé

            \(summaries.joined(separator: "\n\n"))

            """
        let mentions = examMentions(in: transcript)
        if !mentions.isEmpty {
            out += "\n## Signalé pour l'examen\n\n" + mentions.map { "- « \($0) »" }.joined(separator: "\n") + "\n"
        }
        out += "\n## Concepts clés\n\n" + concepts.joined(separator: "\n") + "\n"
        out += "\n## Questions ouvertes\n\n" + questions.joined(separator: "\n") + "\n"
        return out
    }

    static func updatingHeader(of note: String, subject: String, title: String) -> String {
        var lines = note.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        guard let t = lines.firstIndex(where: { $0.hasPrefix("# ") }),
            let m = lines.firstIndex(of: "## Matière"),
            let next = lines[(m + 1)...].firstIndex(where: { $0.hasPrefix("## ") })
        else { return note }
        lines.replaceSubrange((m + 1)..<next, with: ["", subject, ""])
        lines[t] = "# \(title)"
        return lines.joined(separator: "\n")
    }

    static func examMentions(in transcript: String) -> [String] {
        // Pas de \b : Swift Regex ne coupe pas "l'examen" à l'apostrophe.
        let marker = /(?:^|[^\p{L}\p{N}_])(examens?|partiels?|retenez|à retenir)(?![\p{L}\p{N}_])/.ignoresCase()
        var result: [String] = []
        for sentence in Splitter.sentences(transcript) {
            let pieces = sentence.count > 400 ? Splitter.split(String(sentence), max: 400) : [String(sentence)]
            for piece in pieces where piece.contains(marker) {
                result.append(piece.trimmingCharacters(in: .whitespacesAndNewlines))
            }
        }
        return result
    }

    static func fileBaseName(date: Date, title: String) -> String {
        var name = title.trimmingCharacters(in: .whitespacesAndNewlines)
        for c in "/\\:#^[]|" { name = name.replacingOccurrences(of: String(c), with: "-") }
        return "\(dayString(date)) \(name.isEmpty ? "Cours" : name)"
    }

    fileprivate static func fold(_ s: String) -> String {
        s.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil)
    }

    private static func conceptKey(_ item: String) -> String {
        let text = item.dropFirst(2)
        if let open = text.range(of: "**"), let close = text[open.upperBound...].range(of: "**") {
            return fold(String(text[open.upperBound..<close.lowerBound]).trimmingCharacters(in: .whitespaces))
        }
        return fold(String(text.prefix { $0 != ":" }).trimmingCharacters(in: .whitespaces))
    }

    private static func dayString(_ date: Date) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = .current
        f.dateFormat = "yyyy-MM-dd"
        return f.string(from: date)
    }
}
