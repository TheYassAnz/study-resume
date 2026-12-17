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

    @Test func descriptionsEnFrancais() {
        #expect(EngineError.refused.errorDescription == "Le service a refusé de résumer cette partie.")
        #expect(EngineError.unavailable("x").errorDescription == "x")
    }
}
