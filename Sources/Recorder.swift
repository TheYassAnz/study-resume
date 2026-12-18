import AVFoundation
import AppKit
import Synchronization

nonisolated struct Microphone: Identifiable, Hashable, Sendable {
    let id: String
    let name: String
}

protocol Recording: AnyObject {
    var elapsed: TimeInterval { get }
    var level: Float { get }
    var isSilent: Bool { get }
    var onInterruption: ((String) -> Void)? { get set }
    func start(to: URL, microphoneID: String?) async throws
    func stop() async
}

nonisolated enum RecorderError: LocalizedError {
    case microphoneDenied, microphoneMissing, cannotWrite

    var errorDescription: String? {
        switch self {
        case .microphoneDenied: "Study Resume n'a pas accès au micro. Autorise-le dans Réglages Système > Confidentialité et sécurité > Micro."
        case .microphoneMissing: "Micro introuvable ou inutilisable. Vérifie qu'il est branché, ou choisis-en un autre."
        case .cannotWrite: "Impossible d'écrire le fichier audio."
        }
    }
}

/// Fichier CAF 16 kHz mono, lisible en entier même si l'app est tuée pendant l'écriture.
nonisolated final class AudioFileWriter {
    static var settings: [String: Any] {
        [
            AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: 16_000, AVNumberOfChannelsKey: 1,
            AVLinearPCMBitDepthKey: 16, AVLinearPCMIsFloatKey: false, AVLinearPCMIsBigEndianKey: false,
        ]
    }

    private let file: AVAudioFile
    private(set) var duration: TimeInterval = 0
    var format: AVAudioFormat { file.processingFormat }

    init(url: URL) throws {
        // AVAudioFile écraserait sans prévenir un cours déjà enregistré.
        guard !FileManager.default.fileExists(atPath: url.path) else { throw RecorderError.cannotWrite }
        do {
            file = try AVAudioFile(forWriting: url, settings: Self.settings, commonFormat: .pcmFormatInt16, interleaved: true)
        } catch {
            throw RecorderError.cannotWrite
        }
    }

    func append(_ buffer: AVAudioPCMBuffer) throws {
        guard buffer.format == file.processingFormat else { throw RecorderError.cannotWrite }
        try file.write(from: buffer)
        duration += Double(buffer.frameLength) / 16_000
    }

    func close() { file.close() }
}

nonisolated struct SilenceDetector {
    private var silentSince: TimeInterval?

    mutating func update(decibels: Float, at time: TimeInterval) -> Bool {
        guard decibels < -70 else {
            silentSince = nil
            return false
        }
        let start = silentSince ?? time
        silentSince = start
        return time - start >= 10
    }
}

/// Session de capture et fichier du cours.
// @unchecked Sendable : session et `device` ne changent que sur `control`, avant que `start` rende la main ; `writer` et `converter` ne vivent que sur `samples` ; `lock` protège le reste.
nonisolated final class Capture: NSObject, AVCaptureAudioDataOutputSampleBufferDelegate, @unchecked Sendable {
    struct State: Sendable {
        var duration: TimeInterval = 0
        var failed = false
        var decibels = -Float.infinity
    }

    let session = AVCaptureSession()
    let output = AVCaptureAudioDataOutput()
    let samples = DispatchQueue(label: "StudyResume.samples")
    private let control = DispatchQueue(label: "StudyResume.control")
    private(set) var device: AVCaptureDevice?
    private var writer: AudioFileWriter?
    private var converter: AVAudioConverter?
    private let lock = Mutex(State())

    var state: State { lock.withLock { $0 } }

    /// Niveau le plus fort écrit depuis l'appel précédent, −∞ si rien n'a été écrit.
    func takeDecibels() -> Float {
        lock.withLock { s in
            defer { s.decibels = -.infinity }
            return s.decibels
        }
    }

    func open(_ url: URL) throws {
        try samples.sync { writer = try AudioFileWriter(url: url) }
    }

    /// `microphoneID == nil` : micro par défaut du système.
    func start(microphoneID: String?, writingTo url: URL) async throws {
        try await withCheckedThrowingContinuation { (c: CheckedContinuation<Void, Error>) in
            control.async { c.resume(with: Result { try self.run(microphoneID, url) }) }
        }
    }

    /// Quand elle rend la main, tout ce qui a été capté est écrit et le fichier est fermé.
    func close() async {
        await withCheckedContinuation { (c: CheckedContinuation<Void, Never>) in
            control.async {
                self.session.stopRunning()
                // File série : passe après le dernier échantillon reçu.
                self.samples.sync { self.finish(failed: false) }
                c.resume()
            }
        }
    }

    func write(_ sample: CMSampleBuffer) {
        guard let writer, sample.numSamples > 0 else { return }
        do {
            let input = try Self.buffer(sample)
            if converter?.inputFormat != input.format {
                try drain(into: writer)
                converter = AVAudioConverter(from: input.format, to: writer.format)
                converter?.downmix = true  // sinon seul le canal 1 est gardé : un micro sur l'entrée 2 donnerait un fichier muet
            }
            try convert(input, into: writer)
        } catch {
            // Une seule erreur arrête l'écriture ; ce qui est sur le disque reste lisible.
            finish(failed: true)
        }
    }

    /// Vide le convertisseur puis ferme le fichier. Sur `samples` uniquement.
    private func finish(failed: Bool) {
        guard let writer else { return }
        let drained = (try? drain(into: writer)) != nil
        writer.close()
        self.writer = nil
        if failed || !drained { lock.withLock { $0.failed = true } }
    }

    /// Le rééchantillonneur garde quelques images jusqu'à la fin du flux.
    private func drain(into writer: AudioFileWriter) throws {
        defer { converter = nil }
        if converter != nil { try convert(nil, into: writer) }
    }

    /// `input == nil` signale la fin du flux.
    private func convert(_ input: AVAudioPCMBuffer?, into writer: AudioFileWriter) throws {
        guard let converter else { throw RecorderError.cannotWrite }
        var pending = input
        let expected = input.map { Double($0.frameLength) * writer.format.sampleRate / $0.format.sampleRate } ?? 0
        while true {
            guard let output = AVAudioPCMBuffer(pcmFormat: writer.format, frameCapacity: AVAudioFrameCount(expected) + 1_024) else {
                throw RecorderError.cannotWrite
            }
            var error: NSError?
            let status = converter.convert(to: output, error: &error) { _, inputStatus in
                if let buffer = pending {
                    pending = nil
                    inputStatus.pointee = .haveData
                    return buffer
                }
                inputStatus.pointee = input == nil ? .endOfStream : .noDataNow
                return nil
            }
            if status == .error { throw error ?? RecorderError.cannotWrite }
            if output.frameLength > 0 {
                try writer.append(output)
                let decibels = Recorder.decibels(output)
                lock.withLock {
                    $0.duration = writer.duration
                    $0.decibels = max($0.decibels, decibels)
                }
            }
            if status != .haveData { return }
        }
    }

    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        write(sampleBuffer)
    }

    private func run(_ microphoneID: String?, _ url: URL) throws {
        device =
            if let microphoneID {
                Recorder.discovery.devices.first { $0.uniqueID == microphoneID }
            } else {
                AVCaptureDevice.default(for: .audio)
            }
        guard let device, let input = try? AVCaptureDeviceInput(device: device), session.canAddInput(input) else {
            throw RecorderError.microphoneMissing
        }
        session.addInput(input)
        output.audioSettings = AudioFileWriter.settings
        output.setSampleBufferDelegate(self, queue: samples)
        guard session.canAddOutput(output) else { throw RecorderError.microphoneMissing }
        session.addOutput(output)
        try open(url)
        session.startRunning()
        guard session.isRunning else {
            samples.sync { finish(failed: false) }
            if state.duration == 0 { try? FileManager.default.removeItem(at: url) }
            throw RecorderError.microphoneMissing
        }
    }

    /// Copie l'échantillon dans un tampon à son propre format ; la conversion vient ensuite.
    private static func buffer(_ sample: CMSampleBuffer) throws -> AVAudioPCMBuffer {
        guard let description = sample.formatDescription,
            let format = AVAudioFormat(formatDescription: description),
            format.streamDescription.pointee.mFormatID == kAudioFormatLinearPCM,
            let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(sample.numSamples))
        else { throw RecorderError.cannotWrite }
        buffer.frameLength = buffer.frameCapacity
        try sample.copyPCMData(fromRange: 0..<sample.numSamples, into: buffer.mutableAudioBufferList)
        return buffer
    }
}

@Observable final class Recorder: Recording {
    private(set) var elapsed: TimeInterval = 0
    private(set) var level: Float = 0
    private(set) var isSilent = false
    var onInterruption: ((String) -> Void)?

    private enum Phase { case idle, starting, recording, stopping }
    @ObservationIgnored private var phase = Phase.idle
    @ObservationIgnored private var capture: Capture?
    @ObservationIgnored private var activity: NSObjectProtocol?
    @ObservationIgnored private var observers: [NSObjectProtocol] = []
    @ObservationIgnored private var polling: Task<Void, Never>?
    @ObservationIgnored private var silence = SilenceDetector()

    static func microphones() -> [Microphone] {
        discovery.devices.map { Microphone(id: $0.uniqueID, name: $0.localizedName) }
    }

    nonisolated static var discovery: AVCaptureDevice.DiscoverySession {
        AVCaptureDevice.DiscoverySession(deviceTypes: [.microphone, .external], mediaType: .audio, position: .unspecified)
    }

    nonisolated static func level(decibels: Float) -> Float {
        min(max((decibels + 60) / 60, 0), 1)
    }

    /// Niveau RMS en dBFS d'un tampon Int16, −∞ pour un silence parfait.
    nonisolated static func decibels(_ buffer: AVAudioPCMBuffer) -> Float {
        guard let samples = buffer.int16ChannelData?[0], buffer.frameLength > 0 else { return -.infinity }
        var sum = 0.0
        for i in 0..<Int(buffer.frameLength) {
            let v = Double(samples[i]) / 32_768
            sum += v * v
        }
        return Float(10 * log10(sum / Double(buffer.frameLength)))
    }

    func start(to url: URL, microphoneID: String?) async throws {
        // Un seul enregistrement à la fois.
        guard phase == .idle else { throw RecorderError.cannotWrite }
        phase = .starting
        do {
            try await begin(url, microphoneID)
        } catch {
            await stop()
            throw error
        }
    }

    func stop() async {
        guard phase != .idle else { return }
        phase = .stopping
        polling?.cancel()
        polling = nil
        observers.forEach(NotificationCenter.default.removeObserver)
        observers = []
        if let capture {
            await capture.close()
            guard self.capture === capture else { return }  // un autre appel a déjà terminé
            elapsed = capture.state.duration
        }
        capture = nil
        if let activity { ProcessInfo.processInfo.endActivity(activity) }
        activity = nil
        level = 0
        isSilent = false
        phase = .idle
    }

    private func begin(_ url: URL, _ microphoneID: String?) async throws {
        let allowed =
            AVCaptureDevice.authorizationStatus(for: .audio) == .authorized
            ? true : await AVCaptureDevice.requestAccess(for: .audio)
        guard allowed else { throw RecorderError.microphoneDenied }
        guard phase == .starting else { throw CancellationError() }

        let capture = Capture()
        self.capture = capture
        elapsed = 0
        silence = SilenceDetector()
        activity = ProcessInfo.processInfo.beginActivity(
            options: [.userInitiated, .idleSystemSleepDisabled],
            reason: "Enregistrement d'un cours")
        try await capture.start(microphoneID: microphoneID, writingTo: url)
        guard phase == .starting, let device = capture.device else { throw CancellationError() }
        observe(capture.session, device.uniqueID)
        phase = .recording
        polling = Task {
            while !Task.isCancelled {
                poll()
                try? await Task.sleep(for: .milliseconds(100))
            }
        }
    }

    private func observe(_ session: AVCaptureSession, _ deviceID: String) {
        let center = NotificationCenter.default
        observers = [
            center.addObserver(forName: AVCaptureDevice.wasDisconnectedNotification, object: nil, queue: .main) { [weak self] note in
                guard (note.object as? AVCaptureDevice)?.uniqueID == deviceID else { return }
                MainActor.assumeIsolated { self?.interrupt("Micro déconnecté.") }
            },
            center.addObserver(forName: AVCaptureSession.runtimeErrorNotification, object: session, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.interrupt(self?.stoppedReason ?? "") }
            },
        ]
    }

    /// Le polling rattrape aussi ce que les notifications ne disent pas : arrêt silencieux de la session, fichier qui n'avance plus.
    private func poll() {
        guard let capture, let device = capture.device else { return }
        let state = capture.state
        if state.failed { return interrupt("Écriture impossible, le disque est peut-être plein.") }
        if !device.isConnected || !capture.session.isRunning { return interrupt(stoppedReason) }
        // Mesuré sur ce qui est écrit : rien d'écrit depuis la dernière lecture compte comme du silence.
        let decibels = capture.takeDecibels()
        level = Self.level(decibels: decibels)
        let silent = silence.update(decibels: decibels, at: ProcessInfo.processInfo.systemUptime)
        if silent && !isSilent { Self.alertUser() }
        isSilent = silent
        elapsed = state.duration
    }

    private var stoppedReason: String {
        capture?.device?.isConnected == false ? "Micro déconnecté." : "Enregistrement interrompu par macOS."
    }

    private func interrupt(_ reason: String) {
        guard phase == .recording, let capture else { return }
        phase = .stopping  // une seule interruption
        Task {
            guard self.capture === capture else { return }  // déjà arrêté, peut-être relancé depuis
            await stop()
            Self.alertUser()
            onInterruption?(reason)
        }
    }

    /// L'étudiant ne regarde pas forcément la fenêtre pendant le cours : son et icône du Dock.
    private static func alertUser() {
        NSSound.beep()
        _ = NSApp.requestUserAttention(.criticalRequest)
    }
}
