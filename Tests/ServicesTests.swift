import Foundation
import Security
import Testing

@testable import StudyResume

@Suite struct ServicesTests {
    @Test func adresses() throws {
        #expect(try ServiceAddress.validate(" http://localhost:1234/v1/ ").absoluteString == "http://localhost:1234/v1")
        for ok in [
            "http://127.0.0.1:1/v1", "http://192.168.1.20:1234/v1", "http://10.0.0.5/v1", "http://172.16.0.1/v1", "http://serveur.local/v1",
            "https://api.openai.com/v1", "http://[::1]:1234/v1",
        ] {
            #expect(throws: Never.self) { try ServiceAddress.validate(ok) }
        }
        for bad in [
            "", "localhost", "ftp://localhost", "http://api.openai.com/v1", "http://172.32.0.1/v1", "http://192.168.1.1.evil.com/v1",
            "http://localhost@evil.com/v1", "https://user:secret@api.openai.com/v1", "http://evil.com%2F.local/v1", "http://.local/v1", "http://+10.0.0.1/v1",
        ] {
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
        s[.nim].model = "m"
        s.selected = .nim
        let reread = ServiceSettings(defaults: d)
        #expect(reread[.nim].model == "m" && reread.selected == .nim)
    }

    @Test func trousseau() throws {
        let k = Keychain(service: "local.studyresume.tests.\(UUID())")
        // Nettoyage même si une attente échoue.
        defer { for id in ServiceID.builtIns { try? k.setKey(nil, for: id) } }
        #expect(k.key(for: .openAI) == nil)
        try k.setKey("a", for: .openAI)
        try k.setKey("b", for: .openAI)
        #expect(k.key(for: .openAI) == "b" && k.key(for: .nim) == nil)
        try k.setKey(nil, for: .openAI)
        #expect(k.key(for: .openAI) == nil)
    }

    @Test func trousseauRecreeLEntree() throws {
        let service = "local.studyresume.tests.\(UUID())"
        let k = Keychain(service: service)
        defer { for id in ServiceID.builtIns { try? k.setKey(nil, for: id) } }
        let base: [CFString: Any] = [kSecClass: kSecClassGenericPassword, kSecAttrService: service, kSecAttrAccount: ServiceID.openAI.rawValue]
        var pre = base
        pre[kSecValueData] = Data("a".utf8)
        pre[kSecAttrComment] = "prépositionné"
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
        for bad in [
            ServiceConfig(baseURL: "", model: "m"), ServiceConfig(baseURL: "http://evil.com/v1", model: "m"),
            ServiceConfig(baseURL: "https://api.openai.com/v1", model: "  "),
        ] {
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

    /// Réglages et trousseau jetables ; `done()` nettoie (à appeler en defer).
    private struct Fixture {
        let name = UUID().uuidString
        let d: UserDefaults
        let s: ServiceSettings
        let k = Keychain(service: "local.studyresume.tests.\(UUID())")
        init() {
            d = UserDefaults(suiteName: name)!
            s = ServiceSettings(defaults: d)
        }
        func done() {
            for id in ServiceID.builtIns + s.ids { try? k.setKey(nil, for: id) }
            d.removePersistentDomain(forName: name)
        }
    }

    @Test func identifiantCompatible() throws {
        #expect(try JSONDecoder().decode(ServiceID.self, from: Data(#""lmStudio""#.utf8)) == .lmStudio)
        #expect(String(decoding: try JSONEncoder().encode(ServiceID(rawValue: "custom.x")), as: UTF8.self) == #""custom.x""#)
        #expect(ServiceID.builtIns == [.apple, .ollama, .lmStudio, .nim, .openAI, .other])
        #expect(!ServiceID.newCustom().isBuiltIn && ServiceID.newCustom().rawValue.hasPrefix("custom."))
    }

    @Test func configPersoAjouteeEtConservee() throws {
        let f = Fixture()
        defer { f.done() }
        let id = try f.s.save(ServiceDraft(name: " LM Studio · Qwen ", address: "http://localhost:1234/v1/", model: " qwen ", key: ""), for: nil, keychain: f.k)
        let reread = ServiceSettings(defaults: f.d)
        #expect(reread.ids == ServiceID.builtIns + [id])
        #expect(reread.label(of: id) == "LM Studio · Qwen")
        #expect(reread[id] == ServiceConfig(baseURL: "http://localhost:1234/v1", model: "qwen"))
        #expect(reread.draft(for: id) == ServiceDraft(name: "LM Studio · Qwen", address: "http://localhost:1234/v1", model: "qwen", key: ""))
    }

    @Test func chargementIgnoreLesIdentifiantsEnDouble() throws {
        let name = UUID().uuidString
        let d = UserDefaults(suiteName: name)!
        defer { d.removePersistentDomain(forName: name) }
        let stored = [
            CustomService(id: ServiceID(rawValue: "custom.a"), name: "A"),
            CustomService(id: .lmStudio, name: "Faux"),
            CustomService(id: ServiceID(rawValue: "custom.a"), name: "Doublon"),
        ]
        d.set(try JSONEncoder().encode(stored), forKey: "customServices")
        let s = ServiceSettings(defaults: d)
        #expect(s.ids == ServiceID.builtIns + [ServiceID(rawValue: "custom.a")])
        #expect(s.label(of: ServiceID(rawValue: "custom.a")) == "A")
    }

    @Test func problemesDuBrouillon() throws {
        let f = Fixture()
        defer { f.done() }
        let s = f.s
        let ok = ServiceDraft(name: "Mistral", address: "https://api.mistral.ai/v1", model: "m", key: "")
        #expect(s.problem(with: ok, for: nil) == nil)
        var d1 = ok
        d1.name = "  "
        #expect(s.problem(with: d1, for: nil) == "Donne un nom à cette configuration.")
        d1.name = " lm studio "
        #expect(s.problem(with: d1, for: nil) == "Ce nom est déjà utilisé.")
        let id = try s.save(ok, for: nil, keychain: f.k)
        #expect(s.problem(with: ok, for: nil) == "Ce nom est déjà utilisé.")
        #expect(s.problem(with: ok, for: id) == nil)  // garder son propre nom
        var d2 = ok
        d2.address = "ftp://x"
        #expect(s.problem(with: d2, for: id) == EngineError.invalidAddress.errorDescription)
        var d3 = ok
        d3.model = " "
        #expect(s.problem(with: d3, for: id) == "Choisis un modèle.")
        var d4 = ok
        d4.name = ""
        #expect(s.problem(with: d4, for: .nim) == nil)  // le nom d'une entrée fixe est ignoré
    }

    @Test func enregistrementRefuseSansToucher() {
        let f = Fixture()
        defer { f.done() }
        let bad = ServiceDraft(name: "X", address: "pas une adresse", model: "m", key: "sk")
        #expect(throws: (any Error).self) { try f.s.save(bad, for: nil, keychain: f.k) }
        #expect(throws: (any Error).self) { try f.s.save(bad, for: .ollama, keychain: f.k) }
        #expect(f.s.ids == ServiceID.builtIns)
        #expect(f.s[.ollama] == ServiceID.ollama.defaultConfig)
        #expect(f.k.key(for: .ollama) == nil)
    }

    @Test func cleEnregistreeAvecLaConfig() throws {
        let f = Fixture()
        defer { f.done() }
        let id = try f.s.save(ServiceDraft(name: "A", address: "https://a.example/v1", model: "m", key: "sk"), for: nil, keychain: f.k)
        #expect(f.k.key(for: id) == "sk")
        try f.s.save(ServiceDraft(name: "A", address: "https://a.example/v1", model: "m2", key: ""), for: id, keychain: f.k)
        #expect(f.k.key(for: id) == "sk" && f.s[id].model == "m2")
    }

    @Test func suppressionConfigPerso() throws {
        let f = Fixture()
        defer { f.done() }
        let s = f.s
        let k = f.k
        let id = try s.save(ServiceDraft(name: "A", address: "https://a.example/v1", model: "m", key: "sk"), for: nil, keychain: k)
        s.selected = id
        try s.removeCustom(id, keychain: k)
        #expect(s.ids == ServiceID.builtIns && !s.contains(id) && s.selected == .apple)
        #expect(k.key(for: id) == nil)
        #expect(!ServiceSettings(defaults: f.d).contains(id))
        #expect(s.readiness(of: id) == .incomplete("Cette configuration a été supprimée. Choisis un autre service."))
        #expect(throws: (any Error).self) { try s.engine(for: id, keychain: k) }
        try s.removeCustom(.ollama, keychain: k)  // sans effet sur une entrée fixe
        #expect(s.ids == ServiceID.builtIns)
    }

    @Test func selectionInconnueRevientAApple() {
        let f = Fixture()
        defer { f.done() }
        f.d.set("custom.disparu", forKey: "selected")
        #expect(ServiceSettings(defaults: f.d).selected == .apple)
    }

    @Test func brouillonDepuisModele() throws {
        let f = Fixture()
        defer { f.done() }
        let s = f.s
        #expect(s.draft(from: .lmStudio) == ServiceDraft(name: "LM Studio 2", address: "http://localhost:1234/v1", model: "", key: ""))
        #expect(s.draft(from: .other).name == "Nouvelle configuration")
        try s.save(ServiceDraft(name: "LM Studio 2", address: "http://localhost:1234/v1", model: "m", key: ""), for: nil, keychain: f.k)
        try s.save(ServiceDraft(name: "Nouvelle configuration", address: "https://a.example/v1", model: "m", key: ""), for: nil, keychain: f.k)
        #expect(s.draft(from: .lmStudio).name == "LM Studio 3")
        #expect(s.draft(from: .other).name == "Nouvelle configuration 2")
    }

    @Test func descriptionsEnFrancais() {
        #expect(EngineError.refused.errorDescription == "Le service a refusé de résumer cette partie.")
        #expect(EngineError.unavailable("x").errorDescription == "x")
    }
}
