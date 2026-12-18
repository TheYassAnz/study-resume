import SwiftUI

@main
struct StudyResumeApp: App {
    @State private var settings: ServiceSettings
    @State private var recorder: Recorder
    @State private var model: AppModel?

    /// Les tests tournent dans l'app : elle ne doit alors ni lire ni nettoyer les vrais cours.
    static var isRunningTests: Bool { ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil }

    init() {
        let settings = ServiceSettings()
        let recorder = Recorder()
        _settings = State(initialValue: settings)
        _recorder = State(initialValue: recorder)
        _model = State(initialValue: Self.isRunningTests ? nil : AppModel(
            store: SessionStore(root: SessionStore.defaultRoot),
            recorder: recorder,
            transcribe: Transcriber.transcribe,
            makeEngine: { try settings.engine(for: $0) }))
    }

    var body: some Scene {
        Window("Study Resume", id: "main") {
            if let model {
                ContentView(model: model, settings: settings, recorder: recorder)
            }
        }
        Settings {
            SettingsView(settings: settings)
        }
    }
}

private struct ContentView: View {
    let model: AppModel
    let settings: ServiceSettings
    let recorder: Recorder

    var body: some View {
        Group {
            switch model.phase {
            case .prepare: PrepareView(model: model, settings: settings)
            case .recording: RecordingView(model: model, recorder: recorder, settings: settings)
            case .transcribing, .summarizing, .failed: ProcessingView(model: model, settings: settings)
            // Remplacé par l'écran de la note à la tâche 8.
            case .note: ScrollView { Text(model.noteText).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading).padding() }
            }
        }
        .frame(minWidth: 480, minHeight: 420)
        .safeAreaInset(edge: .top) {
            if let notice = model.notice {
                Label(notice, systemImage: "info.circle")
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(10)
                    .background(.yellow.opacity(0.2))
            }
        }
    }
}
