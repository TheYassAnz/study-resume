import Foundation
import Testing

@testable import StudyResume

@Suite struct SplitterTests {
    @Test func rienNEstPerdu() {
        let text = (1...900).map { "Phrase numéro \($0) du cours." }.joined(separator: " ")
        let parts = Splitter.split(text)
        #expect(parts.joined() == text)
        #expect(parts.count > 1)
        #expect(parts.allSatisfy { $0.count <= 8_000 })
        #expect(parts.dropLast().allSatisfy { $0.trimmingCharacters(in: .whitespaces).hasSuffix(".") })
    }
    @Test func sansPonctuation() {
        let words = Array(repeating: "mot", count: 5_000).joined(separator: " ")
        #expect(Splitter.split(words).joined() == words)
        #expect(Splitter.split(words).allSatisfy { $0.count <= 8_000 })
        let bloc = String(repeating: "a", count: 20_000)
        #expect(Splitter.split(bloc).joined() == bloc)
    }
    @Test func casSimples() {
        #expect(Splitter.split("Court.") == ["Court."])
        #expect(Splitter.split("  \n") == [])
    }
}
