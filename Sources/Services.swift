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
        if ["localhost", "127.0.0.1", "::1"].contains(h) || h.hasSuffix(".local") { return true }
        let p = h.split(separator: ".", omittingEmptySubsequences: false).map { UInt8($0) }
        guard p.count == 4, !p.contains(nil), let a = p[0], let b = p[1] else { return false }
        return a == 10 || (a == 172 && (16...31).contains(b)) || (a == 192 && b == 168)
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

    func setKey(_ key: String?, for id: ServiceID) throws {
        var status = SecItemDelete(query(id) as CFDictionary)
        if status == errSecItemNotFound { status = errSecSuccess }
        if let key, status == errSecSuccess {
            var q = query(id)
            q[kSecValueData] = Data(key.utf8)
            q[kSecAttrAccessible] = kSecAttrAccessibleWhenUnlocked
            status = SecItemAdd(q as CFDictionary, nil)
        }
        guard status == errSecSuccess else { throw EngineError.unavailable("Trousseau inaccessible (\(status)).") }
    }
}
