import SwiftUI

struct ProcessingView: View {
    let model: AppModel
    @Bindable var course: Course
    let settings: ServiceSettings
    @State private var service = ServiceID.apple

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            if case .failed(let message) = course.phase {
                let readiness = settings.readiness(of: service)
                Label(message, systemImage: "exclamationmark.triangle")
                Picker("Résumé", selection: $service) {
                    ForEach(settings.ids, id: \.self) { Text(settings.label(of: $0)).tag($0) }
                }
                ServiceMessage(readiness: readiness)
                HStack {
                    Button("Reprendre") { model.retry(course, with: service) }
                        .disabled(!course.canRetry(with: readiness))
                    if course.hasSavedNote {
                        Button("Revenir à la note") { course.backToNote() }
                    }
                }
            } else {
                step("Enregistrement", done: true, current: false)
                let queued = course.phase == .queued
                let transcribing = course.phase == .transcribing
                step("Transcription", done: !queued && !transcribing, current: transcribing)
                step("Résumé", done: false, current: !queued && !transcribing)
                if queued {
                    Text("En attente de la fin de l'analyse précédente.").foregroundStyle(.secondary)
                } else if case .summarizing(let part, let total) = course.phase {
                    ProgressView(value: Double(part - 1), total: Double(total))
                    Text("partie \(part) sur \(total)").monospacedDigit().foregroundStyle(.secondary)
                } else {
                    ProgressView()
                }
                ServiceMessage(readiness: settings.readiness(of: course.session.serviceID))
            }
            Button("Nouveau cours") { model.selection = nil }
        }
        .padding(32)
        .frame(maxWidth: 420)
        .onAppear { service = settings.contains(course.session.serviceID) ? course.session.serviceID : .apple }
        .onChange(of: settings.ids) { if !settings.contains(service) { service = .apple } }
    }

    private func step(_ title: String, done: Bool, current: Bool) -> some View {
        Label(title, systemImage: done ? "checkmark.circle.fill" : current ? "circle.dotted" : "circle")
            .foregroundStyle(current ? .primary : .secondary)
    }
}
