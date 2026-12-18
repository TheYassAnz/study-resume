import Foundation

nonisolated enum Exporter {
    /// Le dossier du vault réservé aux textes écrits par une IA, ou Documents s'il n'existe pas.
    static var defaultFolder: URL {
        let inbox = URL.homeDirectory.appending(path: "DEV/PERSO/secondBrain/00-Inbox/Claude", directoryHint: .isDirectory)
        var isDirectory: ObjCBool = false
        if FileManager.default.fileExists(atPath: inbox.path, isDirectory: &isDirectory), isDirectory.boolValue { return inbox }
        return URL.documentsDirectory
    }

    /// Écrit la transcription d'abord, puis la note : si la note existe, tout est exporté.
    /// Le remplacement de la note est confirmé par l'appelant ; une autre transcription n'est jamais remplacée.
    static func write(note: String, transcript: String, to noteURL: URL) throws {
        let folder = noteURL.deletingLastPathComponent()
        let base = noteURL.deletingPathExtension().lastPathComponent
        var n = 1
        while true {
            let name = n == 1 ? "\(base) - transcription.md" : "\(base) - transcription \(n).md"
            let url = folder.appending(path: name)
            if !FileManager.default.fileExists(atPath: url.path) {
                try transcript.write(to: url, atomically: true, encoding: .utf8)
                break
            }
            if try String(contentsOf: url, encoding: .utf8) == transcript { break }
            n += 1
        }
        try note.write(to: noteURL, atomically: true, encoding: .utf8)
    }
}
