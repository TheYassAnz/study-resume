import AVFoundation
import SwiftUI

struct PrepareView: View {
    @Bindable var model: AppModel
    @Bindable var settings: ServiceSettings
    @State private var microphones: [Microphone] = []
    @State private var discarding: Session?

    var body: some View {
        let readiness = settings.readiness(of: settings.selected)
        Form {
            Section {
                TextField("Matière", text: $model.subject)
                TextField("Titre", text: $model.title)
                Picker("Micro", selection: $model.microphoneID) {
                    Text("Micro par défaut").tag(String?.none)
                    ForEach(microphones) { Text($0.name).tag(String?.some($0.id)) }
                }
                Picker("Résumé", selection: $settings.selected) {
                    ForEach(settings.ids, id: \.self) { Text(settings.label(of: $0)).tag($0) }
                }
                ServiceMessage(readiness: readiness)
                // L'enregistrement reste possible : le résumé pourra se faire plus tard, ou avec un autre service.
                if settings.selected == .apple, let reason = AppleEngine.unavailability {
                    Text(reason).foregroundStyle(.orange)
                }
            }
            Section {
                Button("Démarrer l'enregistrement") { Task { await model.start() } }
                    .disabled(!readiness.canStart)
            }
            if !model.recoverable.isEmpty {
                Section("Cours à reprendre") {
                    ForEach(model.recoverable) { s in
                        // Reprendre utilise le service du cours ; une note déjà écrite s'affiche sans rien envoyer.
                        let service = model.hasNote(s) ? nil : settings.readiness(of: s.serviceID)
                        HStack {
                            VStack(alignment: .leading) {
                                Text(s.title.isEmpty ? "Sans titre" : s.title)
                                Text(
                                    [s.subject, s.date.formatted(date: .abbreviated, time: .shortened)]
                                        .filter { !$0.isEmpty }.joined(separator: " · ")
                                )
                                .foregroundStyle(.secondary)
                                if let service { ServiceMessage(readiness: service) }
                            }
                            Spacer()
                            Button("Reprendre") { Task { await model.resume(s) } }
                                .disabled(service?.canStart == false && settings.contains(s.serviceID))
                            Button("Supprimer…") { discarding = s }
                        }
                    }
                }
            }
        }
        .formStyle(.grouped)
        .toolbar {
            SettingsLink { Label("Réglages", systemImage: "gearshape") }
                .accessibilityLabel("Réglages")
        }
        .confirmationDialog(
            "Supprimer ce cours ?",
            isPresented: Binding {
                discarding != nil
            } set: {
                if !$0 { discarding = nil }
            },
            presenting: discarding
        ) { s in
            Button("Supprimer", role: .destructive) { model.discard(s) }
        } message: { _ in
            Text("L'audio, la transcription et la note de ce cours seront effacés.")
        }
        .onAppear { microphones = Recorder.microphones() }
        .onReceive(
            NotificationCenter.default.publisher(for: AVCaptureDevice.wasConnectedNotification)
                .merge(with: NotificationCenter.default.publisher(for: AVCaptureDevice.wasDisconnectedNotification))
                .receive(on: DispatchQueue.main)
        ) { _ in microphones = Recorder.microphones() }
        .onChange(of: settings.selected, initial: true) { model.serviceID = settings.selected }
    }
}

/// Où part le texte du cours, ou pourquoi le service n'est pas prêt.
struct ServiceMessage: View {
    let readiness: ServiceReadiness

    var body: some View {
        Text(readiness.message)
            .foregroundStyle(readiness.canStart ? Color.secondary : Color.orange)
    }
}
