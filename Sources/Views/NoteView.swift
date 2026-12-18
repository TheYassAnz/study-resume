import AppKit
import SwiftUI

struct NoteView: View {
    let model: AppModel
    @Bindable var course: Course
    let settings: ServiceSettings
    @State private var preview = false
    @State private var inspectorShown = true
    @State private var redoTarget: ServiceID?
    @State private var exportError: String?

    private static let folderKey = "exportFolder"

    var body: some View {
        Group {
            if preview {
                MarkdownPreview(course.noteText)
            } else {
                TextEditor(text: $course.noteText)
                    .font(.system(.body, design: .monospaced))
                    .padding(4)
            }
        }
        .toolbar {
            ToolbarItem { Toggle("Aperçu", isOn: $preview) }
            ToolbarItem { Toggle("Réglages du cours", systemImage: "sidebar.right", isOn: $inspectorShown) }
        }
        .inspector(isPresented: $inspectorShown) { inspector.inspectorColumnWidth(min: 220, ideal: 260, max: 340) }
        .confirmationDialog(redoTitle, isPresented: Binding(get: { redoTarget != nil }, set: { if !$0 { redoTarget = nil } }), titleVisibility: .visible) {
            if let target = redoTarget {
                Button("Refaire le résumé") { model.redo(course, with: target) }
            }
        } message: {
            if let target = redoTarget {
                Text(redoMessage(for: target))
            }
        }
        .alert("Export impossible", isPresented: Binding(get: { exportError != nil }, set: { if !$0 { exportError = nil } })) {
            Button("OK") {}
        } message: {
            Text(exportError ?? "")
        }
    }

    private var inspector: some View {
        Form {
            TextField("Matière", text: $course.subject)
            TextField("Titre", text: $course.title)
            Menu("Refaire le résumé avec…") {
                ForEach(settings.ids, id: \.self) { id in
                    Button(settings.label(of: id)) { redoTarget = id }
                        .disabled(!settings.readiness(of: id).canStart)
                }
            }
            Button("Exporter en markdown…") { export() }
            Button("Nouveau cours") { model.selection = nil }
        }
        .formStyle(.grouped)
    }

    private var redoTitle: String { "Refaire le résumé avec \(redoTarget.map(settings.label(of:)) ?? "") ?" }

    private func redoMessage(for id: ServiceID) -> String {
        let location = settings.readiness(of: id).message
        return course.noteEdited ? "\(location) Tes corrections à la main seront remplacées." : location
    }

    private func export() {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.init(filenameExtension: "md") ?? .plainText]
        panel.nameFieldStringValue = Note.fileBaseName(date: course.session.date, title: course.title) + ".md"
        // Documents la première fois ; ensuite le dernier dossier choisi.
        panel.directoryURL =
            UserDefaults.standard.string(forKey: Self.folderKey).map { URL(filePath: $0, directoryHint: .isDirectory) }
            ?? URL.documentsDirectory
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try Exporter.write(note: course.noteText, transcript: course.transcript, to: url)
        } catch {
            exportError = "La note n'a pas pu être écrite dans ce dossier. Rien n'a été supprimé : choisis un autre dossier et réessaie."
            return
        }
        UserDefaults.standard.set(url.deletingLastPathComponent().path, forKey: Self.folderKey)
        course.didExport()
    }
}
