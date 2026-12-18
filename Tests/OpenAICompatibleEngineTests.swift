import Foundation
import Testing

@testable import StudyResume

/// Rend une réponse choisie et garde les requêtes reçues. Aucun accès réseau.
nonisolated final class StubProtocol: URLProtocol {
    nonisolated(unsafe) static var handler: (URLRequest) throws -> (HTTPURLResponse, Data) = { _ in throw URLError(.badServerResponse) }
    nonisolated(unsafe) static var requests: [URLRequest] = []
    nonisolated(unsafe) static var bodies: [Data] = []
    static var last: URLRequest? { requests.last }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}

    override func startLoading() {
        var body = request.httpBody ?? Data()
        if let s = request.httpBodyStream {
            s.open()
            defer { s.close() }
            var buf = [UInt8](repeating: 0, count: 4096)
            while s.hasBytesAvailable {
                let n = s.read(&buf, maxLength: buf.count)
                if n <= 0 { break }
                body.append(buf, count: n)
            }
        }
        Self.requests.append(request)
        Self.bodies.append(body)
        do {
            let (resp, data) = try Self.handler(request)
            if (300..<400).contains(resp.statusCode), let loc = resp.value(forHTTPHeaderField: "Location"), let url = URL(string: loc) {
                var next = URLRequest(url: url)
                next.setValue(request.value(forHTTPHeaderField: "Authorization"), forHTTPHeaderField: "Authorization")
                client?.urlProtocol(self, wasRedirectedTo: next, redirectResponse: resp)
                // Redirection refusée : le client attend alors la réponse 3xx elle-même.
            }
            client?.urlProtocol(self, didReceive: resp, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: data)
            client?.urlProtocolDidFinishLoading(self)
        } catch {
            client?.urlProtocol(self, didFailWithError: error)
        }
    }

    static func reply(_ status: Int, _ json: String, for req: URLRequest) -> (HTTPURLResponse, Data) {
        (HTTPURLResponse(url: req.url!, statusCode: status, httpVersion: nil, headerFields: nil)!, Data(json.utf8))
    }
    static func reset() {
        requests = []
        bodies = []
    }
}

@Suite(.serialized) struct OpenAICompatibleEngineTests {
    let base = URL(string: "http://localhost:1234/v1")!

    func engine(key: String? = nil, base: URL? = nil) -> OpenAICompatibleEngine {
        let c = URLSessionConfiguration.ephemeral
        c.protocolClasses = [StubProtocol.self]
        StubProtocol.reset()
        return OpenAICompatibleEngine(baseURL: base ?? self.base, model: "m", key: key, session: URLSession(configuration: c))
    }
    func respond(_ json: String, status: Int = 200) {
        StubProtocol.handler = { StubProtocol.reply(status, json, for: $0) }
    }
    func completion(_ content: String, finish: String = "stop") -> String {
        let c = String(data: try! JSONEncoder().encode(content), encoding: .utf8)!
        return #"{"choices":[{"message":{"content":\#(c)},"finish_reason":"\#(finish)"}]}"#
    }

    @Test func requeteEtReponse() async throws {
        let e = engine()
        respond(completion("ok"))
        #expect(try await e.summarize("cours") == "ok")
        let req = try #require(StubProtocol.last)
        #expect(req.httpMethod == "POST")
        #expect(req.url?.absoluteString == "http://localhost:1234/v1/chat/completions")
        #expect(req.timeoutInterval == 600)
        let json = try #require(try JSONSerialization.jsonObject(with: StubProtocol.bodies.last!) as? [String: Any])
        #expect(json["model"] as? String == "m")
        #expect(json["stream"] as? Bool == false)
        let msgs = try #require(json["messages"] as? [[String: String]])
        #expect(msgs.count == 2)
        #expect(msgs[0] == ["role": "system", "content": SummaryPrompt.instructions])
        #expect(msgs[1]["role"] == "user" && msgs[1]["content"]!.contains("cours"))
    }

    @Test func cle() async throws {
        respond(completion("ok"))
        _ = try await engine(key: "k").summarize("x")
        #expect(StubProtocol.last?.value(forHTTPHeaderField: "Authorization") == "Bearer k")
        _ = try await engine(key: nil).summarize("x")
        #expect(StubProtocol.last?.value(forHTTPHeaderField: "Authorization") == nil)
    }

    @Test func raisonnementRetire() async throws {
        respond(completion("<think>brouillon</think>\nok"))
        #expect(try await engine().summarize("x") == "ok")
    }

    @Test func erreurs() async {
        let cases: [(Int, String, EngineError)] = [
            (200, completion("t", finish: "length"), .truncated),
            (200, completion("t", finish: "content_filter"), .refused),
            (401, "{}", .badKey), (403, "{}", .badKey), (404, "{}", .modelMissing),
            (429, "{}", .quota), (500, "{}", .server(500)),
            (200, "{}", .server(200)), (200, completion(""), .server(200)),
        ]
        for (status, body, expected) in cases {
            let e = engine()
            respond(body, status: status)
            await #expect(throws: expected) { try await e.summarize("x") }
        }
    }

    @Test func injoignable() async {
        let e = engine()
        StubProtocol.handler = { _ in throw URLError(.cannotConnectToHost) }
        await #expect(throws: EngineError.unreachable("localhost")) { try await e.summarize("x") }
    }

    @Test func annulationNEstPasInjoignable() async {
        let e = engine()
        StubProtocol.handler = { _ in throw URLError(.cancelled) }
        await #expect(throws: CancellationError.self) { try await e.summarize("x") }
    }

    @Test func modeles() async throws {
        let e = engine(key: "k")
        respond(#"{"data":[{"id":"b"},{"id":"a"}]}"#)
        #expect(try await e.models() == ["a", "b"])
        #expect(StubProtocol.last?.httpMethod == "GET")
        #expect(StubProtocol.last?.url?.path == "/v1/models")
    }

    @Test func redirectionVersUnAutreHoteRefusee() async {
        let e = engine(key: "k")
        StubProtocol.handler = { req in
            let r = HTTPURLResponse(
                url: req.url!, statusCode: 307, httpVersion: nil,
                headerFields: ["Location": "http://evil.example/steal"])!
            return (r, Data())
        }
        await #expect(throws: EngineError.server(307)) { try await e.summarize("x") }
        #expect(StubProtocol.requests.count == 1)
        #expect(StubProtocol.requests.allSatisfy { $0.url?.host == "localhost" })
    }

    @Test func redirectionMemeHoteAutreSchemaOuPortRefusee() async {
        for (from, to) in [("https://localhost:1234/v1", "http://localhost:1234/x"), ("http://localhost:1234/v1", "http://localhost:9999/x")] {
            let e = engine(key: "k", base: URL(string: from)!)
            StubProtocol.handler = { req in
                (HTTPURLResponse(url: req.url!, statusCode: 307, httpVersion: nil, headerFields: ["Location": to])!, Data())
            }
            await #expect(throws: EngineError.server(307)) { try await e.summarize("x") }
            #expect(StubProtocol.requests.count == 1)
        }
    }

    @Test func messagesSansSecret() async {
        let key = "sk-secret-123"
        for status in [401, 403, 404, 429, 500, 200] {
            let e = engine(key: key)
            respond(#"{"error":"corps-secret"}"#, status: status)
            do {
                _ = try await e.summarize("x")
                Issue.record("aurait dû échouer")
            } catch {
                let d = (error as? EngineError)?.errorDescription ?? ""
                #expect(!d.isEmpty && !d.contains(key) && !d.contains("corps-secret"))
            }
        }
        let e = engine(key: key)
        StubProtocol.handler = { _ in throw URLError(.cannotConnectToHost) }
        do {
            _ = try await e.summarize("x")
            Issue.record("aurait dû échouer")
        } catch {
            let d = (error as? EngineError)?.errorDescription ?? ""
            #expect(!d.isEmpty && !d.contains(key))
        }
    }
}
