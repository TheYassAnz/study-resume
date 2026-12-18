import Testing

@testable import StudyResume

@Suite struct MarkdownPreviewTests {
    @Test func blocs() {
        #expect(
            MarkdownBlock.parse("---\ntype: note\n---\n\n# T\n\nligne 1\nligne 2\n\n- **a** : b\n  - c") == [
                .heading(1, "T"), .paragraph("ligne 1 ligne 2"), .bullet(0, "**a** : b"), .bullet(1, "c"),
            ])
    }
}
