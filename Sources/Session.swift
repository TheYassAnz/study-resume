import Foundation

nonisolated struct ServiceID: RawRepresentable, Hashable, Codable, Sendable {
    let rawValue: String
    init(rawValue: String) { self.rawValue = rawValue }

    static let apple = ServiceID(rawValue: "apple")
    static let ollama = ServiceID(rawValue: "ollama")
    static let lmStudio = ServiceID(rawValue: "lmStudio")
    static let nim = ServiceID(rawValue: "nim")
    static let openAI = ServiceID(rawValue: "openAI")
    static let other = ServiceID(rawValue: "other")
    static let builtIns: [ServiceID] = [.apple, .ollama, .lmStudio, .nim, .openAI, .other]

    var isBuiltIn: Bool { Self.builtIns.contains(self) }
    static func newCustom() -> ServiceID { ServiceID(rawValue: "custom." + UUID().uuidString) }
}

nonisolated enum PartResult: Codable, Equatable, Sendable {
    case summary(String)
    case unsummarized(String)
}

nonisolated struct Session: Codable, Identifiable, Equatable, Sendable {
    let id: UUID
    var subject: String
    var title: String
    let date: Date
    var serviceID: ServiceID
    var parts: [PartResult]
    var exported: Bool
}

nonisolated struct SessionStore: Sendable {
    let root: URL

    init(root: URL) { self.root = root }

    static var defaultRoot: URL {
        URL.applicationSupportDirectory.appending(path: "StudyResume")
    }

    func create(subject: String, title: String, serviceID: ServiceID) throws -> Session {
        // Date arrondie à la seconde : le JSON ISO 8601 ne garde pas les fractions.
        let date = Date(timeIntervalSince1970: Date().timeIntervalSince1970.rounded(.down))
        let s = Session(id: UUID(), subject: subject, title: title, date: date,
                        serviceID: serviceID, parts: [], exported: false)
        try save(s)
        return s
    }

    func save(_ s: Session) throws {
        try FileManager.default.createDirectory(at: folder(s), withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        try encoder.encode(s).write(to: folder(s).appending(path: "session.json"), options: .atomic)
    }

    func pending() throws -> [Session] {
        guard FileManager.default.fileExists(atPath: root.path) else { return [] }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        var result: [Session] = []
        for dir in try FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil) {
            guard let data = try? Data(contentsOf: dir.appending(path: "session.json")),
                  let s = try? decoder.decode(Session.self, from: data) else { continue }
            if s.exported { try? FileManager.default.removeItem(at: dir) } else { result.append(s) }
        }
        return result.sorted { $0.date > $1.date }
    }

    func delete(_ s: Session) throws {
        try FileManager.default.removeItem(at: folder(s))
    }

    func markExported(_ s: Session) throws -> Session {
        var s = s
        try? FileManager.default.removeItem(at: audioURL(s))
        s.exported = true
        try save(s)
        return s
    }

    func audioURL(_ s: Session) -> URL { folder(s).appending(path: "audio.caf") }

    func transcript(_ s: Session) -> String? { try? String(contentsOf: folder(s).appending(path: "transcript.txt"), encoding: .utf8) }
    func saveTranscript(_ text: String, _ s: Session) throws {
        try text.write(to: folder(s).appending(path: "transcript.txt"), atomically: true, encoding: .utf8)
    }

    func note(_ s: Session) -> String? { try? String(contentsOf: folder(s).appending(path: "note.md"), encoding: .utf8) }
    func saveNote(_ text: String, _ s: Session) throws {
        try text.write(to: folder(s).appending(path: "note.md"), atomically: true, encoding: .utf8)
    }

    private func folder(_ s: Session) -> URL { root.appending(path: s.id.uuidString) }
}
