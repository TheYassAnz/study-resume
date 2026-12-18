import Foundation
import Security

nonisolated struct ServiceConfig: Codable, Equatable, Sendable {
    var baseURL: String
    var model: String
}

extension ServiceID {
    nonisolated var label: String {
        switch self {
        case .apple: "Apple (sur ce Mac)"
        case .ollama: "Ollama"
        case .lmStudio: "LM Studio"
        case .nim: "NVIDIA NIM"
        case .openAI: "OpenAI"
        case .other: "Autre"
        }
    }

    nonisolated var defaultConfig: ServiceConfig {
        let url: String = switch self {
        case .ollama: "http://localhost:11434/v1"
        case .lmStudio: "http://localhost:1234/v1"
        case .nim: "https://integrate.api.nvidia.com/v1"
        case .openAI: "https://api.openai.com/v1"
        case .apple, .other: ""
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
        guard groups.count == 4, groups.allSatisfy({ (1...3).contains($0.count) && $0.allSatisfy(\.isASCII) && $0.allSatisfy(\.isNumber) }) else { return false }
        let p = groups.compactMap { UInt8($0) }
        guard p.count == 4 else { return false }
        return p[0] == 10 || (p[0] == 172 && (16...31).contains(p[1])) || (p[0] == 192 && p[1] == 168)
    }
}

@Observable final class ServiceSettings {
    private let defaults: UserDefaults
    private var configs: [ServiceID: ServiceConfig]

    var selected: ServiceID { didSet { defaults.set(selected.rawValue, forKey: "selected") } }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        selected = defaults.string(forKey: "selected").flatMap(ServiceID.init(rawValue:)) ?? .apple
        configs = Dictionary(uniqueKeysWithValues: ServiceID.allCases.map { id in
            (id, defaults.data(forKey: "config." + id.rawValue)
                .flatMap { try? JSONDecoder().decode(ServiceConfig.self, from: $0) } ?? id.defaultConfig)
        })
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
    case staysOnMac, sendsTo(String), incomplete(String)

    init(_ id: ServiceID, _ config: ServiceConfig) {
        guard id != .apple else { self = .staysOnMac; return }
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
    func readiness(of id: ServiceID) -> ServiceReadiness { ServiceReadiness(id, self[id]) }

    func engine(for id: ServiceID, keychain: Keychain = Keychain()) throws -> any SummaryEngine {
        guard id != .apple else { return AppleEngine() }
        let config = self[id]
        let url = try ServiceAddress.validate(config.baseURL)
        let model = config.model.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !model.isEmpty else { throw EngineError.modelMissing }
        return OpenAICompatibleEngine(baseURL: url, model: model, key: keychain.key(for: id), session: OpenAICompatibleEngine.urlSession)
    }
}
