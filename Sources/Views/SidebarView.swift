import SwiftUI

struct SidebarView: View {
    @Bindable var model: AppModel
    let recorder: Recorder
    @State private var discarding: Course?

    var body: some View {
        List(selection: $model.selection) {
            section("En cours", model.active)
            section("À reprendre", model.toResume)
            section("Cours", model.finished)
        }
        .onDeleteCommand {
            if let course = model.selected, model.canDelete(course) { discarding = course }
        }
        .safeAreaInset(edge: .top) {
            Button("Nouveau cours", systemImage: "square.and.pencil") { model.selection = nil }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding([.horizontal, .top], 12)
        }
        .confirmationDialog(
            "Supprimer ce cours ?",
            isPresented: Binding {
                discarding != nil
            } set: {
                if !$0 { discarding = nil }
            },
            presenting: discarding
        ) { course in
            Button("Supprimer", role: .destructive) { model.delete(course) }
        } message: { course in
            let title = course.title.isEmpty ? "Sans titre" : course.title
            let date = course.session.date.formatted(date: .abbreviated, time: .shortened)
            Text("\(title), \(date). L'audio, la transcription et la note de ce cours seront effacés de l'app. Les fichiers déjà exportés restent.")
        }
    }

    @ViewBuilder private func section(_ title: String, _ courses: [Course]) -> some View {
        if !courses.isEmpty {
            Section(title) {
                ForEach(courses) { course in
                    CourseRow(course: course, recorder: recorder)
                        .contextMenu {
                            Button("Supprimer…") { discarding = course }
                                .disabled(!model.canDelete(course))
                        }
                }
            }
        }
    }
}

private struct CourseRow: View {
    let course: Course
    let recorder: Recorder

    var body: some View {
        HStack {
            icon.accessibilityHidden(true)
            VStack(alignment: .leading) {
                Text(course.title.isEmpty ? "Sans titre" : course.title).lineLimit(1)
                HStack(spacing: 4) {
                    if !course.subject.isEmpty {
                        Text(course.subject)
                        Text("·")
                    }
                    // Une matière longue se coupe avant l'état.
                    state.layoutPriority(1)
                }
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
            }
        }
        // La ligne se lit d'un bloc : l'icône est muette, le texte suffit.
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder private var icon: some View {
        switch course.phase {
        case .recording: Image(systemName: "record.circle.fill").foregroundStyle(.red)
        case .queued: Image(systemName: "clock")
        case .transcribing, .summarizing: ProgressView().controlSize(.small)
        case .failed: Image(systemName: "exclamationmark.triangle").foregroundStyle(.orange)
        case .note: EmptyView()
        }
    }

    @ViewBuilder private var state: some View {
        switch course.phase {
        case .recording: Elapsed(recorder: recorder)
        case .queued: Text("En attente")
        case .transcribing: Text("Transcription")
        case .summarizing(let part, let total): Text("partie \(part) sur \(total)")
        case .failed:
            let date = course.session.date.formatted(date: .abbreviated, time: .shortened)
            Text(date).accessibilityLabel("À reprendre, \(date)")
        case .note: Text(course.session.date.formatted(date: .abbreviated, time: .omitted))
        }
    }
}

/// À part : `elapsed` change dix fois par seconde et ne doit redessiner que ce texte.
private struct Elapsed: View {
    let recorder: Recorder

    var body: some View {
        if recorder.isSilent {
            Text("Aucun son capté").foregroundStyle(.orange)
        } else {
            Text(RecordingView.clock(recorder.elapsed)).monospacedDigit()
        }
    }
}
