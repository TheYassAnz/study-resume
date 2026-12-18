import SwiftUI
import UserNotifications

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
final class AppDelegate: NSObject, NSApplicationDelegate, UNUserNotificationCenterDelegate {
    var model: AppModel? {
        didSet {
            model?.onFinish = { [weak self] in self?.notify($0) }
            if let requested { open(requested) }
        }
    }
    /// Cours d'une notification cliquée avant que `model` soit prêt.
    private var requested: UUID?

    /// Gardée par SwiftUI même réduite, masquée ou fermée ; son identifiant est celui de la scène.
    private var mainWindow: NSWindow? { NSApp.windows.first { $0.identifier?.rawValue == "main" } }

    func applicationWillFinishLaunching(_ notification: Notification) {
        guard !StudyResumeApp.isRunningTests else { return }
        UNUserNotificationCenter.current().delegate = self
    }

    private func notify(_ course: Course) {
        // `isVisible` est faux pour une fenêtre réduite dans le Dock.
        if model?.selection == course.id && NSApp.isActive && mainWindow?.isVisible == true { return }
        let body: String
        switch course.phase {
        case .note: body = "Le résumé est prêt."
        case .failed(let message): body = message
        default: return
        }
        let title = course.title.isEmpty ? "Sans titre" : course.title
        let id = course.id.uuidString
        Task {
            let center = UNUserNotificationCenter.current()
            // Refus ou erreur : la liste à gauche suffit.
            guard (try? await center.requestAuthorization(options: [.alert])) == true else { return }
            let content = UNMutableNotificationContent()
            content.title = title
            content.body = body
            try? await center.add(UNNotificationRequest(identifier: id, content: content, trigger: nil))
        }
    }

    func open(_ id: UUID) {
        guard let model else {
            requested = id
            return
        }
        requested = nil
        if model.courses.contains(where: { $0.id == id }) { model.selection = id }
    }

    // Sans `.banner`, macOS n'affiche rien quand l'app est devant.
    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter, willPresent notification: UNNotification
    ) async -> UNNotificationPresentationOptions { [.banner, .list] }

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse
    ) async {
        let id = UUID(uuidString: response.notification.request.identifier)
        await MainActor.run {
            if let id { open(id) }
            NSApp.activate()
            if mainWindow?.isMiniaturized == true { mainWindow?.deminiaturize(nil) }
            mainWindow?.makeKeyAndOrderFront(nil)
        }
    }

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
