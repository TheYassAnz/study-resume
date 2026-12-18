import Foundation
import Security

nonisolated struct ServiceConfig: Codable, Equatable, Sendable {
    var baseURL: String
    var model: String
}

extension ServiceID {
    nonisolated var builtInLabel: String {
        switch self {
        case .apple: "Apple (sur ce Mac)"
        case .ollama: "Ollama"
        case .lmStudio: "LM Studio"
        case .nim: "NVIDIA NIM"
        case .openAI: "OpenAI"
        default: "Autre"
        }
    }

    nonisolated var defaultConfig: ServiceConfig {
        let url: String =
            switch self {
            case .ollama: "http://localhost:11434/v1"
            case .lmStudio: "http://localhost:1234/v1"
            case .nim: "https://integrate.api.nvidia.com/v1"
            case .openAI: "https://api.openai.com/v1"
            default: ""
            }
        return ServiceConfig(baseURL: url, model: "")
    }
}

nonisolated enum ServiceAddress {
    static func validate(_ text: String) throws -> URL {
        var s = text.trimmingCharacters(in: .whitespacesAndNewlines)
        while s.hasSuffix("/") { s.removeLast() }
        guard let url = URL(string: s), let scheme = url.scheme?.lowercased(), let host = url.host(),
            url.user() == nil, url.password() == nil,
            scheme == "https" || (scheme == "http" && isThisMacOrLAN(host))
        else { throw EngineError.invalidAddress }
        return url
    }

    /// Hôte à signaler à l'utilisateur, ou nil si le service est sur ce Mac.
    static func remoteHost(_ text: String) -> String? {
        guard let host = URL(string: text.trimmingCharacters(in: .whitespacesAndNewlines))?.host() else { return nil }
        return ["localhost", "127.0.0.1", "::1"].contains(host.lowercased()) ? nil : host
    }

    private static func isThisMacOrLAN(_ host: String) -> Bool {
        let h = host.lowercased()
        if ["localhost", "127.0.0.1", "::1"].contains(h) { return true }
        if h.hasSuffix(".local") {
            return h.count > ".local".count && h.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-" || $0 == ".") }
                && !h.hasPrefix(".")
        }
        let groups = h.split(separator: ".", omittingEmptySubsequences: false)
        guard groups.count == 4, groups.allSatisfy({ (1...3).contains($0.count) && $0.allSatisfy(\.isASCII) && $0.allSatisfy(\.isNumber) }) else {
            return false
        }
        let p = groups.compactMap { UInt8($0) }
        guard p.count == 4 else { return false }
        return p[0] == 10 || (p[0] == 172 && (16...31).contains(p[1])) || (p[0] == 192 && p[1] == 168)
    }
}

nonisolated struct CustomService: Codable, Equatable, Sendable {
    let id: ServiceID
    var name: String
}

/// Ce que l'utilisateur édite avant d'enregistrer. `key` vide = garder la clé enregistrée.
nonisolated struct ServiceDraft: Equatable, Sendable {
    var name: String
    var address: String
    var model: String
    var key: String
}

@Observable final class ServiceSettings {
    private let defaults: UserDefaults
    private var configs: [ServiceID: ServiceConfig]
    private var customs: [CustomService]

    var selected: ServiceID { didSet { defaults.set(selected.rawValue, forKey: "selected") } }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        var seen = Set(ServiceID.builtIns)
        // Un doublon ou un identifiant intégré dans les données stockées ferait planter le dictionnaire : on garde le premier.
        let customs =
            (defaults.data(forKey: "customServices")
            .flatMap { try? JSONDecoder().decode([CustomService].self, from: $0) } ?? [])
            .filter { seen.insert($0.id).inserted }
        self.customs = customs
        let known = ServiceID.builtIns + customs.map(\.id)
        let saved = defaults.string(forKey: "selected").map(ServiceID.init(rawValue:))
        selected = saved.flatMap { known.contains($0) ? $0 : nil } ?? .apple
        configs = Dictionary(
            uniqueKeysWithValues: known.map { id in
                (
                    id,
                    defaults.data(forKey: "config." + id.rawValue)
                        .flatMap { try? JSONDecoder().decode(ServiceConfig.self, from: $0) } ?? id.defaultConfig
                )
            })
    }

    var ids: [ServiceID] { ServiceID.builtIns + customs.map(\.id) }

    func contains(_ id: ServiceID) -> Bool { id.isBuiltIn || customs.contains { $0.id == id } }

    func label(of id: ServiceID) -> String {
        if id.isBuiltIn { return id.builtInLabel }
        return customs.first { $0.id == id }?.name ?? "Configuration supprimée"
    }

    func draft(for id: ServiceID) -> ServiceDraft {
        let c = self[id]
        return ServiceDraft(name: label(of: id), address: c.baseURL, model: c.model, key: "")
    }

    func draft(from template: ServiceID) -> ServiceDraft {
        let base = template == .other ? "Nouvelle configuration" : label(of: template)
        let taken = Set(ids.map { label(of: $0).lowercased() })
        var name = base
        var n = 2
        while taken.contains(name.lowercased()) {
            name = "\(base) \(n)"
            n += 1
        }
        return ServiceDraft(name: name, address: template.defaultConfig.baseURL, model: "", key: "")
    }

    func problem(with draft: ServiceDraft, for id: ServiceID?) -> String? {
        if id.map({ !$0.isBuiltIn }) ?? true {
            let name = draft.name.trimmingCharacters(in: .whitespacesAndNewlines)
            if name.isEmpty { return "Donne un nom à cette configuration." }
            if ids.contains(where: { $0 != id && label(of: $0).caseInsensitiveCompare(name) == .orderedSame }) {
                return "Ce nom est déjà utilisé."
            }
        }
        if (try? ServiceAddress.validate(draft.address)) == nil { return EngineError.invalidAddress.errorDescription }
        if draft.model.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return "Choisis un modèle." }
        return nil
    }

    /// Écrit la clé d'abord : si le trousseau échoue, rien d'autre n'est modifié.
    @discardableResult
    func save(_ draft: ServiceDraft, for id: ServiceID?, keychain: Keychain = Keychain()) throws -> ServiceID {
        if let problem = problem(with: draft, for: id) { throw EngineError.unavailable(problem) }
        let url = try ServiceAddress.validate(draft.address)
        let target = id ?? .newCustom()
        if !draft.key.isEmpty { try keychain.setKey(draft.key, for: target) }
        self[target] = ServiceConfig(baseURL: url.absoluteString, model: draft.model.trimmingCharacters(in: .whitespacesAndNewlines))
        if !target.isBuiltIn {
            let name = draft.name.trimmingCharacters(in: .whitespacesAndNewlines)
            if let i = customs.firstIndex(where: { $0.id == target }) { customs[i].name = name } else { customs.append(CustomService(id: target, name: name)) }
            defaults.set(try? JSONEncoder().encode(customs), forKey: "customServices")
        }
        return target
    }

    func removeCustom(_ id: ServiceID, keychain: Keychain = Keychain()) throws {
        guard !id.isBuiltIn else { return }
        try keychain.setKey(nil, for: id)
        configs[id] = nil
        defaults.removeObject(forKey: "config." + id.rawValue)
        customs.removeAll { $0.id == id }
        defaults.set(try? JSONEncoder().encode(customs), forKey: "customServices")
        if selected == id { selected = .apple }
    }

    subscript(id: ServiceID) -> ServiceConfig {
        get { configs[id] ?? id.defaultConfig }
        set {
            configs[id] = newValue
            defaults.set(try? JSONEncoder().encode(newValue), forKey: "config." + id.rawValue)
        }
    }
}

nonisolated struct Keychain: Sendable {
    var service = "local.studyresume"

    init(service: String = "local.studyresume") { self.service = service }

    private func query(_ id: ServiceID) -> [CFString: Any] {
        [kSecClass: kSecClassGenericPassword, kSecAttrService: service, kSecAttrAccount: id.rawValue]
    }

    func key(for id: ServiceID) -> String? {
        var q = query(id)
        q[kSecReturnData] = true
        var out: AnyObject?
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let data = out as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    /// Recrée toujours l'entrée : un item préexistant garderait ses droits d'accès.
    func setKey(_ key: String?, for id: ServiceID) throws {
        let previous = self.key(for: id)
        var status = SecItemDelete(query(id) as CFDictionary)
        if status == errSecItemNotFound { status = errSecSuccess }
        guard status == errSecSuccess else { throw Self.failure(status) }
        guard let key else { return }
        status = add(key, for: id)
        guard status == errSecSuccess else {
            if let previous { _ = add(previous, for: id) }
            throw Self.failure(status)
        }
    }

    private func add(_ key: String, for id: ServiceID) -> OSStatus {
        var q = query(id)
        q[kSecValueData] = Data(key.utf8)
        q[kSecAttrAccessible] = kSecAttrAccessibleWhenUnlocked
        return SecItemAdd(q as CFDictionary, nil)
    }

    private static func failure(_ status: OSStatus) -> EngineError {
        .unavailable("Trousseau inaccessible (\(status)).")
    }
}

/// Ce que l'écran Préparer dit du service choisi, et si l'enregistrement peut démarrer.
nonisolated enum ServiceReadiness: Equatable {
    case staysOnMac
    case sendsTo(String)
    case incomplete(String)

    init(_ id: ServiceID, _ config: ServiceConfig) {
        guard id != .apple else {
            self = .staysOnMac
            return
        }
        guard let url = try? ServiceAddress.validate(config.baseURL) else {
            self = .incomplete("Ce service n'a pas d'adresse valide. Corrige-la dans les réglages.")
            return
        }
        guard !config.model.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            self = .incomplete("Aucun modèle choisi pour ce service. Choisis-en un dans les réglages.")
            return
        }
        self = ServiceAddress.remoteHost(url.absoluteString).map(Self.sendsTo) ?? .staysOnMac
    }

    var canStart: Bool {
        if case .incomplete = self { false } else { true }
    }

    var message: String {
        switch self {
        case .staysOnMac: "Rien n'est envoyé sur Internet."
        case .sendsTo(let host): "Le texte du cours sera envoyé à \(host)."
        case .incomplete(let text): text
        }
    }
}

extension ServiceSettings {
    private static let removedMessage = "Cette configuration a été supprimée. Choisis un autre service."

    func readiness(of id: ServiceID) -> ServiceReadiness {
        contains(id) ? ServiceReadiness(id, self[id]) : .incomplete(Self.removedMessage)
    }

    func engine(for id: ServiceID, keychain: Keychain = Keychain()) throws -> any SummaryEngine {
        guard contains(id) else { throw EngineError.unavailable(Self.removedMessage) }
        guard id != .apple else { return AppleEngine() }
        let config = self[id]
        let url = try ServiceAddress.validate(config.baseURL)
        let model = config.model.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !model.isEmpty else { throw EngineError.modelMissing }
        return OpenAICompatibleEngine(baseURL: url, model: model, key: keychain.key(for: id), session: OpenAICompatibleEngine.urlSession)
    }
}
