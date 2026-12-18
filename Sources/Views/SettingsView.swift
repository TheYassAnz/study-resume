import SwiftUI

struct SettingsView: View {
    let settings: ServiceSettings
    @State private var shown: ServiceID? = .apple

    var body: some View {
        HStack(spacing: 0) {
            List(settings.ids, id: \.self, selection: $shown) { Text(settings.label(of: $0)) }
                .listStyle(.sidebar)
                .frame(width: 190)
            Divider()
            switch shown {
            case .apple:
                Form {
                    LabeledContent("Disponibilité", value: AppleEngine.unavailability ?? "Disponible sur ce Mac.")
                }
                .formStyle(.grouped)
            case let id?:
                ServiceForm(id: id, settings: settings).id(id)
            case nil:
                Spacer()
            }
        }
        .frame(width: 640, height: 400)
    }
}

private struct ServiceForm: View {
    let id: ServiceID
    let settings: ServiceSettings
    /// Brouillon : enregistré seulement quand l'adresse est valide.
    @State private var address = ""
    @State private var model = ""
    @State private var key = ""
    @State private var hasKey = false
    @State private var keyStatus: String?
    @State private var models: [String] = []
    @State private var check: String?
    @State private var checking = false
    @FocusState private var addressFocused: Bool

    private var validAddress: URL? { try? ServiceAddress.validate(address) }

    var body: some View {
        Form {
            Section {
                TextField("Adresse", text: $address, prompt: Text("https://…/v1"))
                    .focused($addressFocused)
                    .onSubmit(saveAddress)
                if validAddress == nil {
                    Text(EngineError.invalidAddress.errorDescription ?? "").foregroundStyle(.orange)
                }
                HStack {
                    TextField("Modèle", text: $model)
                    if !models.isEmpty {
                        Menu("Modèles trouvés") {
                            ForEach(models, id: \.self) { m in Button(m) { model = m } }
                        }
                        .fixedSize()
                    }
                }
            }
            Section {
                SecureField("Clé API", text: $key, prompt: Text(hasKey ? "Enregistrée dans le trousseau" : "Aucune"))
                HStack {
                    Button(key.isEmpty ? "Supprimer la clé" : "Enregistrer la clé") { saveKey() }
                        .disabled(key.isEmpty && !hasKey)
                    if let keyStatus { Text(keyStatus).foregroundStyle(.secondary) }
                }
            }
            Section {
                HStack {
                    Button("Vérifier") { Task { await verify() } }
                        .disabled(validAddress == nil || checking)
                    if checking { ProgressView().controlSize(.small) }
                    if let check { Text(check).foregroundStyle(.secondary) }
                }
            }
        }
        .formStyle(.grouped)
        // Pas dans `init` : la vue est recréée à chaque modification des réglages, et lirait le trousseau à chaque frappe.
        .onAppear {
            address = settings[id].baseURL
            model = settings[id].model
            hasKey = Keychain().key(for: id) != nil
        }
        // Pas à chaque frappe : une adresse à moitié tapée serait annoncée comme destination du texte du cours.
        .onChange(of: address) { check = nil }
        .onChange(of: addressFocused) { if !addressFocused { saveAddress() } }
        .onDisappear(perform: saveAddress)
        .onChange(of: model) { settings[id].model = model.trimmingCharacters(in: .whitespacesAndNewlines) }
    }

    private func saveAddress() {
        if let validAddress { settings[id].baseURL = validAddress.absoluteString }
    }

    private func saveKey() {
        do {
            try Keychain().setKey(key.isEmpty ? nil : key, for: id)
            hasKey = !key.isEmpty
            keyStatus = key.isEmpty ? "Clé supprimée." : "Clé enregistrée."
            key = ""
        } catch {
            keyStatus = (error as? EngineError)?.errorDescription ?? "Trousseau inaccessible."
        }
    }

    private func verify() async {
        guard let url = validAddress else { return }
        checking = true
        defer { checking = false }
        let engine = OpenAICompatibleEngine(baseURL: url, model: model, key: key.isEmpty ? Keychain().key(for: id) : key,
                                            session: OpenAICompatibleEngine.urlSession)
        do {
            models = try await engine.models()
            check = "Service joignable"
        } catch {
            check = (error as? EngineError)?.errorDescription ?? "Vérification impossible."
        }
    }
}
