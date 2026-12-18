import SwiftUI

nonisolated enum MarkdownBlock: Equatable {
    case heading(Int, String)
    case bullet(Int, String)
    case paragraph(String)

    /// Les propriétés en tête de note sont ignorées ; les lignes d'un paragraphe sont jointes.
    static func parse(_ markdown: String) -> [MarkdownBlock] {
        var lines = markdown.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        if lines.first == "---", let end = lines.dropFirst().firstIndex(of: "---") { lines.removeSubrange(...end) }
        var blocks: [MarkdownBlock] = []
        var paragraph: [String] = []
        func flush() {
            if !paragraph.isEmpty { blocks.append(.paragraph(paragraph.joined(separator: " "))) }
            paragraph = []
        }
        for line in lines {
            let text = line.trimmingCharacters(in: .whitespaces)
            let hashes = text.prefix { $0 == "#" }.count
            if text.isEmpty {
                flush()
            } else if (1...6).contains(hashes), text.dropFirst(hashes).first == " " {
                flush()
                blocks.append(.heading(hashes, text.dropFirst(hashes).trimmingCharacters(in: .whitespaces)))
            } else if text.hasPrefix("- ") || text.hasPrefix("* ") {
                flush()
                let indent = line.prefix { $0 == " " }.count / 2
                blocks.append(.bullet(indent, String(text.dropFirst(2))))
            } else {
                paragraph.append(text)
            }
        }
        flush()
        return blocks
    }
}

struct MarkdownPreview: View {
    private let blocks: [MarkdownBlock]

    init(_ markdown: String) { blocks = MarkdownBlock.parse(markdown) }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 8) {
                ForEach(Array(blocks.enumerated()), id: \.offset) { _, block in
                    switch block {
                    case .heading(let level, let text):
                        inline(text).font(level == 1 ? .title : level == 2 ? .title2 : .headline).padding(.top, 6)
                    case .bullet(let indent, let text):
                        HStack(alignment: .firstTextBaseline) {
                            Text("•")
                            inline(text)
                        }
                        .padding(.leading, CGFloat(indent) * 20)
                    case .paragraph(let text):
                        inline(text)
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding()
            .textSelection(.enabled)
        }
    }

    private func inline(_ text: String) -> Text {
        let options = AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        return Text((try? AttributedString(markdown: text, options: options)) ?? AttributedString(text))
    }
}
