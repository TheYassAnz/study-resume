import Foundation
import Testing

@testable import StudyResume

@Suite struct TranscriberTests {
    @Test func sansAudioLeMessageLeDit() async {
        let missing = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString + ".caf")
        await #expect(throws: TranscriberError.noAudio) { try await Transcriber.transcribe(missing) }
        #expect(TranscriberError.noAudio.errorDescription?.contains("conservé") == false)
    }
}
