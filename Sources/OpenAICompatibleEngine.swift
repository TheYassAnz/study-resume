import Foundation

nonisolated struct OpenAICompatibleEngine: SummaryEngine {
    let baseURL: URL
    let model: String
    let key: String?
    let session: URLSession

    func summarize(_ part: String) async throws -> String {
        // Pas de limite de longueur : le nom du champ varie selon les services.
        let body: [String: Any] = [
            "model": model, "stream": false,
            "messages": [
                ["role": "system", "content": SummaryPrompt.instructions],
                ["role": "user", "content": SummaryPrompt.message(for: part)],
            ],
        ]
        var req = request("chat/completions", method: "POST")
        req.httpBody = try JSONSerialization.data(withJSONObject: body)
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        let data = try await send(req)

        struct Reply: Decodable {
            struct Choice: Decodable {
                struct Message: Decodable { let content: String? }
                let message: Message
                let finishReason: String?
                enum CodingKeys: String, CodingKey {
                    case message
                    case finishReason = "finish_reason"
                }
            }
            let choices: [Choice]?
        }
        guard let choice = (try? JSONDecoder().decode(Reply.self, from: data))?.choices?.first else { throw EngineError.server(200) }
        switch choice.finishReason {
        case "length": throw EngineError.truncated
        case "content_filter": throw EngineError.refused
        default: break
        }
        let text = (choice.message.content ?? "")
            .replacing(/(?s)<think>.*?<\/think>/, with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { throw EngineError.server(200) }
        return text
    }

    func models() async throws -> [String] {
        struct Reply: Decodable {
            struct M: Decodable { let id: String }
            let data: [M]
        }
        let data = try await send(request("models", method: "GET"))
        guard let r = try? JSONDecoder().decode(Reply.self, from: data) else { throw EngineError.server(200) }
        return r.data.map(\.id).sorted()
    }

    private func request(_ path: String, method: String) -> URLRequest {
        var req = URLRequest(url: baseURL.appending(path: path), timeoutInterval: 600)  // un modèle local peut être lent
        req.httpMethod = method
        if let key, !key.isEmpty { req.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization") }
        return req
    }

    private func send(_ req: URLRequest) async throws -> Data {
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: req, delegate: SameHostOnly())
        } catch is CancellationError {
            throw CancellationError()
        } catch let e as URLError where e.code == .cancelled {
            throw CancellationError()
        } catch {
            throw EngineError.unreachable(req.url?.host() ?? "")
        }
        let code = (response as? HTTPURLResponse)?.statusCode ?? 0
        switch code {
        case 200..<300: return data
        case 401, 403: throw EngineError.badKey
        case 404: throw EngineError.modelMissing
        case 429: throw EngineError.quota
        default: throw EngineError.server(code)
        }
    }
}

/// La clé API et la transcription ne doivent jamais partir ailleurs : on ne suit qu'une redirection de même schéma, hôte et port.
private nonisolated final class SameHostOnly: NSObject, URLSessionTaskDelegate {
    func urlSession(
        _ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest
    ) async -> URLRequest? {
        guard let from = task.originalRequest?.url, let to = request.url, Self.origin(from) == Self.origin(to) else { return nil }
        return request
    }

    private static func origin(_ url: URL) -> [String?] {
        let scheme = url.scheme?.lowercased()
        return [scheme, url.host()?.lowercased(), String(url.port ?? (scheme == "https" ? 443 : 80))]
    }
}

extension OpenAICompatibleEngine {
    /// Même délai que les requêtes : la valeur par défaut de 60 s couperait un modèle local lent.
    nonisolated static let urlSession: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 600
        return URLSession(configuration: config)
    }()
}
