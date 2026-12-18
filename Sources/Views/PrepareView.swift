import AVFoundation
import SwiftUI

struct PrepareView: View {
    @Bindable var model: AppModel
    @Bindable var settings: ServiceSettings
    @State private var microphones: [Microphone] = []
    @State private var discarding: Course?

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
                    .disabled(!readiness.canStart || model.recording != nil)
                if model.recording != nil {
                    Text("Un enregistrement est déjà en cours.").foregroundStyle(.secondary)
                }
            }
            if !model.courses.isEmpty {
                Section("Cours à reprendre") {
                    ForEach(model.courses) { course in
                        HStack {
                            VStack(alignment: .leading) {
                                Text(course.title.isEmpty ? "Sans titre" : course.title)
                                Text(
                                    [course.subject, course.session.date.formatted(date: .abbreviated, time: .shortened)]
                                        .filter { !$0.isEmpty }.joined(separator: " · ")
                                )
                                .foregroundStyle(.secondary)
                            }
                            Spacer()
                            Button("Ouvrir") { model.selection = course.id }
                            Button("Supprimer…") { discarding = course }
                                .disabled(!model.canDelete(course))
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
        ) { course in
            Button("Supprimer", role: .destructive) { model.delete(course) }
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
