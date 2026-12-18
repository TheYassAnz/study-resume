import Testing

@testable import StudyResume

@Suite struct RecordingViewTests {
    @Test func duree() {
        #expect(RecordingView.clock(0) == "00:00:00")
        #expect(RecordingView.clock(4_365.9) == "01:12:45")
        #expect(RecordingView.clock(36_000) == "10:00:00")
    }

    @Test func lAppNeToucheAuxVraisCoursQuHorsDesTests() {
        #expect(StudyResumeApp.isRunningTests)
    }
}
