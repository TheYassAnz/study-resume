import Testing
import Foundation
import AVFoundation
import CoreMedia
@testable import StudyResume

@Suite struct RecorderTests {
    private func temp() -> URL {
        FileManager.default.temporaryDirectory.appending(path: "\(UUID()).caf")
    }

    private func tampon(frames: AVAudioFrameCount, rate: Double = 16_000, valeur: Int16 = 0) -> AVAudioPCMBuffer {
        let format = AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: rate, channels: 1, interleaved: true)!
        let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames)!
        buffer.frameLength = frames
        for i in 0..<Int(frames) { buffer.int16ChannelData![0][i] = valeur }
        return buffer
    }

    /// Échantillon tel que la capture le livre, sans toucher au micro.
    private func echantillon(frames: AVAudioFrameCount, rate: Double = 16_000, valeur: Int16 = 0) throws -> CMSampleBuffer {
        try echantillon(tampon(frames: frames, rate: rate, valeur: valeur))
    }

    /// Ce que livre un micro USB courant : 48 kHz, stéréo, Float32 non entrelacé. Sinus de 440 Hz d'amplitude 0,5 sur `canaux`.
    private func echantillonStereo(frames: AVAudioFrameCount, canaux: [Int] = [0, 1]) throws -> CMSampleBuffer {
        let buffer = AVAudioPCMBuffer(pcmFormat: AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 2)!, frameCapacity: frames)!
        buffer.frameLength = frames
        for c in canaux {
            for i in 0..<Int(frames) { buffer.floatChannelData![c][i] = 0.5 * sin(Float(i) * 2 * .pi * 440 / 48_000) }
        }
        return try echantillon(buffer)
    }

    /// `remplir: false` donne un échantillon sans données, dont la copie échoue.
    private func echantillon(_ buffer: AVAudioPCMBuffer, remplir: Bool = true) throws -> CMSampleBuffer {
        let timing = CMSampleTimingInfo(duration: CMTime(value: 1, timescale: CMTimeScale(buffer.format.sampleRate)),
                                        presentationTimeStamp: .zero, decodeTimeStamp: .invalid)
        let sample = try CMSampleBuffer(dataBuffer: nil, formatDescription: buffer.format.formatDescription,
                                        numSamples: Int(buffer.frameLength), sampleTimings: [timing], sampleSizes: [])
        if remplir { try sample.setDataBuffer(fromAudioBufferList: buffer.audioBufferList) }
        return sample
    }

    @Test func lisibleSansFermerLeFichier() throws {
        let url = temp()
        let copy = url.appendingPathExtension("copie.caf")
        defer { for u in [url, copy] { try? FileManager.default.removeItem(at: u) } }
        let writer = try AudioFileWriter(url: url)
        for _ in 0..<20 { try writer.append(tampon(frames: 1_600)) }
        #expect(abs(writer.duration - 2) < 0.01)
        try FileManager.default.copyItem(at: url, to: copy)   // état du disque pendant l'écriture
        let file = try AVAudioFile(forReading: copy)
        #expect(file.fileFormat.sampleRate == 16_000 && file.fileFormat.channelCount == 1)
        #expect(Double(file.length) / 16_000 >= 1.5)
        withExtendedLifetime(writer) {}
    }

    @Test func nEcraseJamaisUnEnregistrement() throws {
        let url = temp()
        defer { try? FileManager.default.removeItem(at: url) }
        try Data([1, 2, 3]).write(to: url)
        #expect(throws: RecorderError.cannotWrite) { try AudioFileWriter(url: url) }
        #expect(try Data(contentsOf: url) == Data([1, 2, 3]))
    }

    @Test func dossierAbsentSignale() {
        let url = temp().appending(path: "audio.caf")
        #expect(throws: RecorderError.cannotWrite) { try AudioFileWriter(url: url) }
    }

    @Test func microMuetSignaleApresDixSecondes() {
        var d = SilenceDetector()
        #expect(d.update(decibels: -120, at: 0) == false)
        #expect(d.update(decibels: -120, at: 9.9) == false)
        #expect(d.update(decibels: -120, at: 10) == true)
        #expect(d.update(decibels: -40, at: 11) == false)
        #expect(d.update(decibels: -120, at: 12) == false)
    }

    @Test func leNiveauResteEntreZeroEtUn() {
        #expect(Recorder.level(decibels: -.infinity) == 0)
        #expect(Recorder.level(decibels: -90) == 0)
        #expect(Recorder.level(decibels: -30) == 0.5)
        #expect(Recorder.level(decibels: 6) == 1)
    }

    @Test func toutCeQuiEstCaptureEstEcritAvantLaFermeture() async throws {
        let url = temp()
        defer { try? FileManager.default.removeItem(at: url) }
        let capture = Capture()
        try capture.open(url)
        for i in 1...50 {
            // Confié à la seule file `samples`, comme dans la vraie capture.
            nonisolated(unsafe) let sample = try echantillon(frames: 320, valeur: Int16(i))
            capture.samples.async { capture.write(sample) }
        }
        await capture.close()
        await capture.close()
        #expect(abs(capture.state.duration - 1) < 0.0001 && !capture.state.failed)

        let file = try AVAudioFile(forReading: url, commonFormat: .pcmFormatInt16, interleaved: true)
        #expect(file.length == 16_000)
        let read = try #require(AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: 16_000))
        try file.read(into: read)
        let values = try #require(read.int16ChannelData)[0]
        #expect((0..<16_000).allSatisfy { values[$0] == Int16($0 / 320 + 1) })
    }

    @Test func unMicro48kHzStereoDonneUnFichier16kHzMono() async throws {
        let url = temp()
        defer { try? FileManager.default.removeItem(at: url) }
        let capture = Capture()
        try capture.open(url)
        let samples = try (0..<10).map { _ in try echantillonStereo(frames: 4_800) }
        capture.samples.sync { samples.forEach(capture.write) }
        let decibels = capture.takeDecibels()
        #expect(decibels > -12 && decibels < -6)   // sinus d'amplitude 0,5 : −9 dBFS
        #expect(capture.takeDecibels() == -.infinity)   // rien d'écrit depuis
        await capture.close()
        #expect(!capture.state.failed)
        let file = try AVAudioFile(forReading: url)
        #expect(file.fileFormat.sampleRate == 16_000 && file.fileFormat.channelCount == 1)
        #expect(file.length == 16_000)   // le rééchantillonneur est vidé à la fermeture
        #expect(capture.state.duration == Double(file.length) / 16_000)
    }

    /// Micro branché sur l'entrée 2 d'une interface audio.
    @Test func unSignalSurLeSecondCanalEstEnregistre() async throws {
        let url = temp()
        defer { try? FileManager.default.removeItem(at: url) }
        let capture = Capture()
        try capture.open(url)
        let samples = try (0..<10).map { _ in try echantillonStereo(frames: 4_800, canaux: [1]) }
        capture.samples.sync { samples.forEach(capture.write) }
        #expect(capture.takeDecibels() > -20)
        await capture.close()
        let file = try AVAudioFile(forReading: url, commonFormat: .pcmFormatInt16, interleaved: true)
        let read = try #require(AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(file.length)))
        try file.read(into: read)
        #expect(file.length == 16_000 && Recorder.decibels(read) > -20)
    }

    @Test func uneErreurArreteLEcritureUneFoisEtGardeLeDebut() async throws {
        let url = temp()
        defer { try? FileManager.default.removeItem(at: url) }
        let capture = Capture()
        try capture.open(url)
        let samples = try [echantillon(frames: 1_600), echantillon(tampon(frames: 1_600), remplir: false), echantillon(frames: 1_600)]
        capture.samples.sync { samples.forEach(capture.write) }
        #expect(capture.state.failed)
        await capture.close()
        #expect(try AVAudioFile(forReading: url).length == 1_600)
        #expect(abs(capture.state.duration - 0.1) < 0.0001)
    }

    @Test func leNiveauEstMesureSurLesEchantillonsEcrits() {
        #expect(Recorder.decibels(tampon(frames: 160)) == -.infinity)
        #expect(abs(Recorder.decibels(tampon(frames: 160, valeur: 16_384)) + 6.02) < 0.01)
    }

    /// Des réglages incomplets lèvent une exception Objective-C qui ferait planter l'app au démarrage.
    /// Sur macOS, la lecture ne rend que AVFormatIDKey : le format réellement livré se vérifie sur chaque échantillon.
    @Test func laCaptureAccepteLeFormatDuFichier() {
        let output = AVCaptureAudioDataOutput()
        output.audioSettings = AudioFileWriter.settings
        #expect(output.audioSettings[AVFormatIDKey] as? AudioFormatID == kAudioFormatLinearPCM)
    }

    @Test func arreterSansEnregistrerNeFaitRien() async {
        let recorder = Recorder()
        var interruptions = 0
        recorder.onInterruption = { _ in interruptions += 1 }
        await recorder.stop()
        await recorder.stop()
        #expect(interruptions == 0 && recorder.elapsed == 0)
    }

    @Test func leRefusDuMicroDitOuLAutoriser() {
        #expect(RecorderError.microphoneDenied.localizedDescription.contains("Réglages Système > Confidentialité et sécurité > Micro"))
    }
}
