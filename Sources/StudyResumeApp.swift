import SwiftUI

@main
struct StudyResumeApp: App {
    @NSApplicationDelegateAdaptor private var appDelegate: AppDelegate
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
        _model = State(
            initialValue: Self.isRunningTests
                ? nil
                : AppModel(
                    store: SessionStore(root: SessionStore.defaultRoot),
                    recorder: recorder,
                    transcribe: Transcriber.transcribe,
                    makeEngine: { try settings.engine(for: $0) }))
    }

    var body: some Scene {
        Window("Study Resume", id: "main") {
            if let model {
                ContentView(model: model, settings: settings, recorder: recorder)
                    .onAppear { appDelegate.model = model }
            }
        }
        Settings {
            SettingsView(settings: settings)
        }
    }
}

/// Quitter pendant un cours demande d'abord : l'enregistrement ne peut pas être refait.
final class AppDelegate: NSObject, NSApplicationDelegate {
    var model: AppModel?

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard let model, model.recording != nil else { return .terminateNow }
        let alert = NSAlert()
        alert.messageText = "Un cours est en cours d'enregistrement."
        alert.informativeText = "Si tu arrêtes, ce qui a été enregistré est gardé dans « À reprendre »."
        alert.addButton(withTitle: "Continuer l'enregistrement")
        alert.addButton(withTitle: "Arrêter et quitter")
        guard alert.runModal() == .alertSecondButtonReturn else { return .terminateCancel }
        Task {
            await model.stopBeforeQuitting()
            sender.reply(toApplicationShouldTerminate: true)
        }
        return .terminateLater
    }
}

private struct ContentView: View {
    let model: AppModel
    let settings: ServiceSettings
    let recorder: Recorder

    var body: some View {
        NavigationSplitView {
            SidebarView(model: model, recorder: recorder)
                .navigationSplitViewColumnWidth(min: 200, ideal: 240, max: 320)
        } detail: {
            detail
                .safeAreaInset(edge: .top) {
                    // Les deux ensemble : un message de l'app ne doit pas cacher qu'une correction n'est pas enregistrée.
                    let notices = [model.notice, model.selected?.notice].compactMap { $0 }
                    if !notices.isEmpty {
                        VStack(spacing: 0) {
                            ForEach(notices, id: \.self) { notice in
                                Label(notice, systemImage: "info.circle")
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .padding(10)
                                    .background(.yellow.opacity(0.2))
                            }
                        }
                    }
                }
        }
        .frame(minWidth: 760, minHeight: 420)
    }

    @ViewBuilder private var detail: some View {
        if let course = model.selected {
            Group {
                switch course.phase {
                case .recording: RecordingView(model: model, course: course, recorder: recorder, settings: settings)
                case .queued, .transcribing, .summarizing, .failed: ProcessingView(model: model, course: course, settings: settings)
                case .note: NoteView(model: model, course: course, settings: settings)
                }
            }
            // Sans cela, l'aperçu, le service choisi et les confirmations d'un cours resteraient affichés sur le suivant.
            .id(course.id)
        } else {
            PrepareView(model: model, settings: settings)
        }
    }
}
