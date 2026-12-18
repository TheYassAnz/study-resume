import SwiftUI

struct RecordingView: View {
    let model: AppModel
    @Bindable var course: Course
    let recorder: Recorder
    let settings: ServiceSettings
    @State private var confirmStop = false

    var body: some View {
        VStack(spacing: 24) {
            VStack {
                TextField("Titre", text: $course.title).font(.title2)
                TextField("Matière", text: $course.subject).foregroundStyle(.secondary)
            }
            .textFieldStyle(.plain)
            .multilineTextAlignment(.center)

            Text(Self.clock(recorder.elapsed))
                .font(.system(size: 40, weight: .light).monospacedDigit())
                .accessibilityLabel("Durée")
                .accessibilityValue(Self.clock(recorder.elapsed))

            HStack(spacing: 3) {
                ForEach(0..<30, id: \.self) { i in
                    Capsule()
                        .fill(Float(i) < recorder.level * 30 ? AnyShapeStyle(.tint) : AnyShapeStyle(.quaternary))
                        .frame(width: 6, height: 28)
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Niveau sonore")
            .accessibilityValue("\(Int(recorder.level * 100)) %")

            if recorder.isSilent {
                Label("Aucun son capté. Vérifie le micro.", systemImage: "mic.slash")
                    .foregroundStyle(.orange)
            }

            Button("Arrêter et résumer") { confirmStop = true }
                .controlSize(.large)
                .confirmationDialog("Arrêter l'enregistrement ?", isPresented: $confirmStop, titleVisibility: .visible) {
                    Button("Arrêter et résumer") { Task { await model.stop() } }
                } message: {
                    Text("L'enregistrement ne pourra pas reprendre.")
                }
            ServiceMessage(readiness: settings.readiness(of: course.session.serviceID))
            Button("Nouveau cours") { model.selection = nil }
        }
        .padding(32)
    }

    /// Durée en heures, minutes et secondes : « 01:12:45 ».
    nonisolated static func clock(_ seconds: TimeInterval) -> String {
        let s = Int(max(seconds, 0))
        return String(format: "%02d:%02d:%02d", s / 3600, s / 60 % 60, s % 60)
    }
}
