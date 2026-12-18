import SwiftUI

struct SettingsView: View {
    let settings: ServiceSettings
    @State private var shown: ServiceID? = .apple
    /// Sélection de la liste, distincte de `shown` : un changement refusé doit pouvoir être annulé dans la table.
    @State private var listSelection: ServiceID? = .apple
    /// Nouvelle configuration en cours de création : aucune entrée de la liste n'est sélectionnée.
    @State private var creating = false
    @State private var draft = ServiceDraft(name: "", address: "", model: "", key: "")
    @State private var hasKey = false
    @State private var status: String?
    @State private var models: [String] = []
    @State private var check: String?
    @State private var checking = false
    @State private var target: ServiceID?
    @State private var askingSwitch = false
    @State private var removing = false
    @State private var previous: ServiceID?
    @State private var verification: Task<Void, Never>?

    private var editedID: ServiceID? { creating ? nil : shown }
    private var hasChanges: Bool { creating || (shown.map { draft != settings.draft(for: $0) } ?? false) }
    private var problem: String? { settings.problem(with: draft, for: editedID) }
    private var validAddress: URL? { try? ServiceAddress.validate(draft.address) }
    private var isCustom: Bool { creating || shown.map { !$0.isBuiltIn } == true }

    var body: some View {
        HStack(spacing: 0) {
            sidebar
            Divider()
            if creating || (shown != nil && shown != .apple) {
                form
            } else if shown == .apple {
                Form {
                    LabeledContent("Disponibilité", value: AppleEngine.unavailability ?? "Disponible sur ce Mac.")
                }
                .formStyle(.grouped)
            } else {
                Spacer()
            }
        }
        .frame(width: 680, height: 440)
        // Pas dans `init` : évite de lire le trousseau à chaque recréation de la vue.
        .onAppear { select(.apple) }
        .confirmationDialog("Enregistrer les modifications ?", isPresented: $askingSwitch) {
            if problem == nil {
                Button("Enregistrer") { if save(), let target { select(target) } }
            }
            Button("Ne pas enregistrer") { if let target { select(target) } }
            Button("Annuler", role: .cancel) { syncList() }
        }
        .onChange(of: askingSwitch) { if !askingSwitch { syncList() } }
        .confirmationDialog("Supprimer « \(shown.map(settings.label(of:)) ?? "") » ?", isPresented: $removing) {
            Button("Supprimer", role: .destructive) { remove() }
        } message: {
            Text("Son adresse, son modèle et sa clé API seront effacés.")
        }
    }

    private var sidebar: some View {
        VStack(spacing: 0) {
            List(selection: $listSelection) {
                Section { ForEach(ServiceID.builtIns, id: \.self) { Text(settings.label(of: $0)) } }
                let customs = settings.ids.filter { !$0.isBuiltIn }
                if !customs.isEmpty {
                    Section { ForEach(customs, id: \.self) { Text(settings.label(of: $0)) } }
                }
            }
            .listStyle(.sidebar)
            .onChange(of: listSelection) { requestSelect(listSelection) }
            Divider()
            HStack {
                Menu {
                    ForEach([ServiceID.ollama, .lmStudio, .nim, .openAI], id: \.self) { t in
                        Button(t.builtInLabel) { startCreating(from: t) }
                    }
                    Button("Vide") { startCreating(from: .other) }
                } label: {
                    Image(systemName: "plus")
                }
                .menuIndicator(.hidden)
                .fixedSize()
                .disabled(hasChanges)  // évite de perdre des modifications : Enregistrer ou Annuler d'abord
                .accessibilityLabel("Ajouter une configuration")
                Button {
                    removing = true
                } label: {
                    Image(systemName: "minus")
                }
                .disabled(creating || shown.map(\.isBuiltIn) != false)
                .accessibilityLabel("Supprimer la configuration")
                Spacer()
            }
            .buttonStyle(.borderless)
            .padding(8)
        }
        .frame(width: 190)
    }

    private var form: some View {
        Form {
            if isCustom {
                Section { TextField("Nom", text: $draft.name) }
            }
            Section {
                TextField("Adresse", text: $draft.address, prompt: Text("https://…/v1"))
                HStack {
                    TextField("Modèle", text: $draft.model)
                    if !models.isEmpty {
                        Menu("Modèles trouvés") {
                            ForEach(models, id: \.self) { m in Button(m) { draft.model = m } }
                        }
                        .fixedSize()
                    }
                }
                if hasChanges, let problem { Text(problem).foregroundStyle(.orange) }
            }
            Section {
                SecureField("Clé API", text: $draft.key, prompt: Text(hasKey ? "Enregistrée dans le trousseau" : "Aucune"))
                HStack {
                    Button("Supprimer la clé", action: deleteKey).disabled(!hasKey)
                }
            }
            Section {
                HStack {
                    Button("Vérifier") { verification = Task { await verify() } }
                        .disabled(validAddress == nil || checking)
                    if checking { ProgressView().controlSize(.small) }
                    if let check { Text(check).foregroundStyle(.secondary) }
                }
            }
            Section {
                HStack {
                    if let status { Text(status).foregroundStyle(.secondary) }
                    Spacer()
                    Button("Annuler", action: cancel).disabled(!hasChanges)
                    Button("Enregistrer") { save() }
                        .keyboardShortcut(.defaultAction)
                        .disabled(!hasChanges || problem != nil)
                }
            }
        }
        .formStyle(.grouped)
        // Pas à chaque frappe : une adresse à moitié tapée serait annoncée comme destination du texte du cours.
        .onChange(of: draft.address) { check = nil }
        // Après un enregistrement le brouillon égale l'enregistré : « Enregistré. » reste affiché.
        .onChange(of: draft) { if hasChanges { status = nil } }
    }

    private func requestSelect(_ id: ServiceID?) {
        guard let id, id != shown || creating else { return syncList() }
        if hasChanges {
            target = id
            askingSwitch = true
        } else {
            select(id)
        }
    }

    /// Remet la table sur ce que le formulaire montre (rien pendant une création).
    private func syncList() {
        let wanted = creating ? nil : shown
        if listSelection != wanted { listSelection = wanted }
    }

    private func select(_ id: ServiceID) {
        shown = id
        creating = false
        draft = settings.draft(for: id)
        hasKey = Keychain().key(for: id) != nil
        resetCheck()
        syncList()
    }

    private func startCreating(from template: ServiceID) {
        previous = shown
        shown = nil
        creating = true
        draft = settings.draft(from: template)
        hasKey = false
        resetCheck()
        syncList()
    }

    private func resetCheck() {
        verification?.cancel()
        verification = nil
        status = nil
        check = nil
        models = []
        checking = false
    }

    private func cancel() {
        if creating { select(previous ?? .apple) } else if let shown { select(shown) }
    }

    @discardableResult
    private func save() -> Bool {
        do {
            let id = try settings.save(draft, for: editedID)
            select(id)
            status = "Enregistré."
            return true
        } catch {
            status = (error as? EngineError)?.errorDescription ?? "Trousseau inaccessible."
            return false
        }
    }

    private func remove() {
        guard let id = shown else { return }
        do {
            try settings.removeCustom(id)
            // Quitter l'entrée supprimée : un brouillon périmé ne doit jamais la recréer à l'enregistrement.
            select(.apple)
        } catch {
            status = (error as? EngineError)?.errorDescription ?? "Trousseau inaccessible."
        }
    }

    private func deleteKey() {
        guard let id = editedID else { return }
        do {
            try Keychain().setKey(nil, for: id)
            hasKey = false
            status = "Clé supprimée."
        } catch {
            status = (error as? EngineError)?.errorDescription ?? "Trousseau inaccessible."
        }
    }

    private func verify() async {
        guard !Task.isCancelled, let url = validAddress else { return }
        checking = true
        defer { if !Task.isCancelled { checking = false } }
        // La clé enregistrée ne part que vers l'adresse enregistrée : jamais vers une adresse tapée et non enregistrée.
        let savedHost = editedID.flatMap { try? ServiceAddress.validate(settings[$0].baseURL).host()?.lowercased() }
        let sameHost = savedHost != nil && savedHost == url.host()?.lowercased()
        let key = !draft.key.isEmpty ? draft.key : (sameHost ? editedID.flatMap { Keychain().key(for: $0) } : nil)
        let engine = OpenAICompatibleEngine(baseURL: url, model: draft.model, key: key, session: OpenAICompatibleEngine.urlSession)
        do {
            let found = try await engine.models()
            guard !Task.isCancelled else { return }
            models = found
            check = "Service joignable"
        } catch {
            guard !Task.isCancelled else { return }
            check = (error as? EngineError)?.errorDescription ?? "Vérification impossible."
        }
    }
}
