import Security
import Testing
import Foundation
@testable import StudyResume

@Suite struct ServicesTests {
    @Test func adresses() throws {
        #expect(try ServiceAddress.validate(" http://localhost:1234/v1/ ").absoluteString == "http://localhost:1234/v1")
        for ok in ["http://127.0.0.1:1/v1", "http://192.168.1.20:1234/v1", "http://10.0.0.5/v1", "http://172.16.0.1/v1", "http://serveur.local/v1", "https://api.openai.com/v1", "http://[::1]:1234/v1"] {
            #expect(throws: Never.self) { try ServiceAddress.validate(ok) }
        }
        for bad in ["", "localhost", "ftp://localhost", "http://api.openai.com/v1", "http://172.32.0.1/v1", "http://192.168.1.1.evil.com/v1",
                    "http://localhost@evil.com/v1", "https://user:secret@api.openai.com/v1", "http://evil.com%2F.local/v1", "http://.local/v1", "http://+10.0.0.1/v1"] {
            #expect(throws: EngineError.invalidAddress) { try ServiceAddress.validate(bad) }
        }
    }

    @Test func avertissement() {
        #expect(ServiceAddress.remoteHost("http://localhost:1234/v1") == nil)
        #expect(ServiceAddress.remoteHost("http://192.168.1.20/v1") == "192.168.1.20")
        #expect(ServiceAddress.remoteHost("https://api.openai.com/v1") == "api.openai.com")
    }

    @Test func reglagesConserves() {
        let name = UUID().uuidString
        let d = UserDefaults(suiteName: name)!
        defer { d.removePersistentDomain(forName: name) }
        let s = ServiceSettings(defaults: d)
        #expect(s.selected == .apple)
        #expect(s[.lmStudio].baseURL == "http://localhost:1234/v1")
        s[.nim].model = "m"; s.selected = .nim
        let reread = ServiceSettings(defaults: d)
        #expect(reread[.nim].model == "m" && reread.selected == .nim)
    }

    @Test func trousseau() throws {
        let k = Keychain(service: "local.studyresume.tests.\(UUID())")
        // Nettoyage même si une attente échoue.
        defer { for id in ServiceID.allCases { try? k.setKey(nil, for: id) } }
        #expect(k.key(for: .openAI) == nil)
        try k.setKey("a", for: .openAI); try k.setKey("b", for: .openAI)
        #expect(k.key(for: .openAI) == "b" && k.key(for: .nim) == nil)
        try k.setKey(nil, for: .openAI)
        #expect(k.key(for: .openAI) == nil)
    }

    @Test func trousseauRecreeLEntree() throws {
        let service = "local.studyresume.tests.\(UUID())"
        let k = Keychain(service: service)
        defer { for id in ServiceID.allCases { try? k.setKey(nil, for: id) } }
        let base: [CFString: Any] = [kSecClass: kSecClassGenericPassword, kSecAttrService: service, kSecAttrAccount: ServiceID.openAI.rawValue]
        var pre = base
        pre[kSecValueData] = Data("a".utf8); pre[kSecAttrComment] = "prépositionné"
        #expect(SecItemAdd(pre as CFDictionary, nil) == errSecSuccess)
        try k.setKey("b", for: .openAI)
        var q = base
        q[kSecReturnAttributes] = true
        var out: AnyObject?
        #expect(SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess)
        #expect((out as? [String: Any])?[kSecAttrComment as String] == nil)
        #expect(k.key(for: .openAI) == "b")
    }

    @Test func etatDuServiceAvantDeDemarrer() {
        let incomplete = { (r: ServiceReadiness) in if case .incomplete = r { true } else { false } }
        #expect(ServiceReadiness(.apple, ServiceConfig(baseURL: "", model: "")) == .staysOnMac)
        #expect(ServiceReadiness(.ollama, ServiceConfig(baseURL: "http://localhost:11434/v1", model: "qwen")) == .staysOnMac)
        let openAI = ServiceReadiness(.openAI, ServiceConfig(baseURL: "https://api.openai.com/v1", model: "gpt"))
        #expect(openAI == .sendsTo("api.openai.com") && openAI.canStart)
        #expect(openAI.message == "Le texte du cours sera envoyé à api.openai.com.")
        #expect(ServiceReadiness(.other, ServiceConfig(baseURL: "http://192.168.1.20/v1", model: "m")) == .sendsTo("192.168.1.20"))
        for bad in [ServiceConfig(baseURL: "", model: "m"), ServiceConfig(baseURL: "http://evil.com/v1", model: "m"),
                    ServiceConfig(baseURL: "https://api.openai.com/v1", model: "  ")] {
            let r = ServiceReadiness(.other, bad)
            #expect(incomplete(r) && !r.canStart && r.message != ServiceReadiness.staysOnMac.message)
        }
    }

    @Test func moteurSelonLeService() throws {
        let name = UUID().uuidString
        let d = UserDefaults(suiteName: name)!
        defer { d.removePersistentDomain(forName: name) }
        let s = ServiceSettings(defaults: d)
        let k = Keychain(service: "local.studyresume.tests.\(UUID())")
        defer { try? k.setKey(nil, for: .lmStudio) }
        #expect(try s.engine(for: .apple, keychain: k) is AppleEngine)
        #expect(throws: EngineError.invalidAddress) { try s.engine(for: .other, keychain: k) }
        #expect(throws: EngineError.modelMissing) { try s.engine(for: .lmStudio, keychain: k) }
        s[.lmStudio].model = " qwen "
        try k.setKey("secret", for: .lmStudio)
        let engine = try #require(try s.engine(for: .lmStudio, keychain: k) as? OpenAICompatibleEngine)
        #expect(engine.baseURL.absoluteString == "http://localhost:1234/v1" && engine.model == "qwen" && engine.key == "secret")
        #expect(engine.session.configuration.timeoutIntervalForRequest == 600)
    }

    @Test func descriptionsEnFrancais() {
        #expect(EngineError.refused.errorDescription == "Le service a refusé de résumer cette partie.")
        #expect(EngineError.unavailable("x").errorDescription == "x")
    }
}
