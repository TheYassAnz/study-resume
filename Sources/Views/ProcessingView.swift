import SwiftUI

struct ProcessingView: View {
    let model: AppModel
    let settings: ServiceSettings
    @State private var service = ServiceID.apple

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            if case .failed(let message) = model.phase {
                let readiness = settings.readiness(of: service)
                Label(message, systemImage: "exclamationmark.triangle")
                Picker("Résumé", selection: $service) {
                    ForEach(settings.ids, id: \.self) { Text(settings.label(of: $0)).tag($0) }
                }
                ServiceMessage(readiness: readiness)
                HStack {
                    Button("Réessayer") { Task { await model.retry(with: service) } }
                        .disabled(!model.canRetry(with: readiness))
                    if model.hasSavedNote {
                        Button("Revenir à la note") { model.backToNote() }
                    }
                    // Sans issue, un cours sans parole bloquerait l'app ; il reste à reprendre depuis l'accueil.
                    Button("Nouveau cours") { model.newSession() }
                }
            } else {
                step("Enregistrement", done: true, current: false)
                step("Transcription", done: model.phase != .transcribing, current: model.phase == .transcribing)
                step("Résumé", done: false, current: model.phase != .transcribing)
                if case .summarizing(let part, let total) = model.phase {
                    ProgressView(value: Double(part - 1), total: Double(total))
                    Text("partie \(part) sur \(total)").monospacedDigit().foregroundStyle(.secondary)
                } else {
                    ProgressView()
                }
                ServiceMessage(readiness: settings.readiness(of: model.session?.serviceID ?? model.serviceID))
            }
        }
        .padding(32)
        .frame(maxWidth: 420)
        .onAppear { service = settings.contains(model.serviceID) ? model.serviceID : .apple }
        .onChange(of: settings.ids) { if !settings.contains(service) { service = .apple } }
    }

    private func step(_ title: String, done: Bool, current: Bool) -> some View {
        Label(title, systemImage: done ? "checkmark.circle.fill" : current ? "circle.dotted" : "circle")
            .foregroundStyle(current ? .primary : .secondary)
    }
}
