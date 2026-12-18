import Foundation
import Testing

@testable import StudyResume

@Suite struct NoteTests {
    let date = Calendar.current.date(from: DateComponents(year: 2026, month: 12, day: 17, hour: 9))!
    let raw = """
        ## Résumé
        ### Thème
        Texte.
        ## Concepts clés
        - **Index** : accélère la lecture
          - détail
        ## Questions ouvertes
        - Aucune
        """

    @Test func litLesTroisSections() {
        let s = PartSections(parsing: raw)
        #expect(s.summary == "### Thème\nTexte.")
        #expect(s.concepts == ["- **Index** : accélère la lecture\n  - détail"])
        #expect(s.questions == [])
    }
    @Test func seulsLesItemsVidesSontRetires() {
        let s = PartSections(parsing: "## Questions ouvertes\n- Aucune.\n- Aucun\n- aucun(e)\n- Néant\n- Rien.\n- Aucune différence entre clé et index ?")
        #expect(s.questions == ["- Aucune différence entre clé et index ?"])
    }
    @Test func uneReponseMalStructureeEstGardeeEntiere() {
        let s = PartSections(parsing: "Voici le cours.\nSans titre.")
        #expect(s.summary == "Voici le cours.\nSans titre.")
        #expect(PartSections(parsing: "# RESUME\nA\n### Concepts clés (terme : définition)\n* **B** : c").concepts == ["- **B** : c"])
    }
    @Test func assembleDansLOrdreSansDoublon() {
        let note = Note.build(
            subject: "BDD", title: "Index", date: date,
            parts: [
                .summary(raw),
                .unsummarized("texte brut"),
                .summary("## Résumé\nFin.\n## Concepts clés\n- **index** : doublon\n- **Clé** : unique"),
            ], transcript: "Bonjour. Ça tombe à l'examen. Fin.")
        #expect(
            note.hasPrefix(
                "---\ntype: note\nstatut: actif\ntags: []\ncree: \"2026-12-17\"\nmaj: \"2026-12-17\"\nsource: ia\n---\n\n# Index\n\n## Matière\n\nBDD\n\n## Date\n\n2026-12-17\n\n## Résumé\n\n"
            ))
        let order = [
            "Texte.", "### Partie non résumée", "texte brut", "Fin.", "## Signalé pour l'examen", "Ça tombe à l'examen.", "## Concepts clés", "**Index**",
            "**Clé**", "## Questions ouvertes",
        ]
        let positions = order.compactMap { note.range(of: $0)?.lowerBound }
        #expect(positions.count == order.count && positions == positions.sorted())
        #expect(!note.contains("doublon"))
    }
    @Test func examen() {
        #expect(
            Note.examMentions(in: "Un index. Retenez ce point. La dépendance partielle. À retenir : la clé.") == ["Retenez ce point.", "À retenir : la clé."])
        #expect(!Note.build(subject: "", title: "", date: date, parts: [], transcript: "Rien.").contains("Signalé"))
    }
    @Test func changerLeTitreGardeLeReste() {
        let note = Note.build(subject: "A", title: "B", date: date, parts: [.summary("## Résumé\nMa phrase.")], transcript: "")
        let expected = Note.build(subject: "C", title: "D", date: date, parts: [.summary("## Résumé\nMa phrase.")], transcript: "")
        #expect(Note.updatingHeader(of: note, subject: "C", title: "D") == expected)
        #expect(Note.updatingHeader(of: "texte libre", subject: "C", title: "D") == "texte libre")
    }
    @Test func nomsDeFichier() {
        #expect(Note.fileBaseName(date: date, title: "Les microservices") == "2026-12-17 Les microservices")
        #expect(Note.fileBaseName(date: date, title: "TCP/IP : bases #1 [v2]") == "2026-12-17 TCP-IP - bases -1 -v2-")
        #expect(Note.fileBaseName(date: date, title: "  ") == "2026-12-17 Cours")
    }
}
