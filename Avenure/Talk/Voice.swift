import Accelerate
import AVFoundation
import AvenureKit
import Speech

enum VoiceProblem: LocalizedError {
    case refused, unsupported, needsModel, noMicrophone, nothingHeard
    var errorDescription: String? {
        switch self {
        case .refused: "Avenure can't use the microphone. Allow it in this device's settings, or type instead."
        case .unsupported: "Speech recognition isn't available on this device. You can type instead."
        case .needsModel: "Speech recognition needs a free download from Apple first."
        case .noMicrophone: "No microphone was found. You can type instead."
        case .nothingHeard: "I didn't hear anything."
        }
    }
}

enum AudioSession {
    static func use(speaking: Bool) throws {
        #if os(iOS)
        let s = AVAudioSession.sharedInstance()
        if speaking { try s.setCategory(.playback, mode: .spokenAudio, options: [.duckOthers]) }          // heard even when the ringer is off
        else { try s.setCategory(.playAndRecord, mode: .default, options: [.defaultToSpeaker, .allowBluetoothHFP, .duckOthers]) }
        try s.setActive(true)
        #endif
    }
    static func release() {
        #if os(iOS)
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        #endif
    }
}

/// One spoken turn, recognised on the device. The microphone runs only inside `listen`, and sound is never stored.
final class Listener {
    private var finish: (() -> Void)?

    static func model() async throws -> SpeechTranscriber {
        guard SpeechTranscriber.isAvailable, let l = await SpeechTranscriber.supportedLocale(equivalentTo: Locale(identifier: "en-US")) else { throw VoiceProblem.unsupported }
        return SpeechTranscriber(locale: l, preset: .progressiveTranscription)
    }
    /// Apple's own speech model: a free download, kept and shared by the system.
    static func install() async throws { try await AssetInventory.assetInstallationRequest(supporting: [model()])?.downloadAndInstall() }

    func stop() { finish?() }

    func listen(level: @escaping (Float) -> Void, partial: @escaping (String) -> Void) async throws -> String {
        guard await AVCaptureDevice.requestAccess(for: .audio) else { throw VoiceProblem.refused }
        let transcriber = try await Self.model()
        guard await AssetInventory.status(forModules: [transcriber]) == .installed else { throw VoiceProblem.needsModel }
        guard let target = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [transcriber]) else { throw VoiceProblem.unsupported }
        try AudioSession.use(speaking: false)
        let engine = AVAudioEngine(), node = engine.inputNode
        #if os(iOS)
        try? node.setVoiceProcessingEnabled(true)                      // echo and noise removal; the format can change, so read it after
        #endif
        let source = node.outputFormat(forBus: 0)
        guard source.sampleRate > 0, source.channelCount > 0, let converter = AVAudioConverter(from: source, to: target) else { throw VoiceProblem.noMicrophone }
        let (sound, input) = AsyncStream<AnalyzerInput>.makeStream(bufferingPolicy: .bufferingNewest(64))
        let (levels, meter) = AsyncStream<Float>.makeStream(bufferingPolicy: .bufferingNewest(1))
        Tap(converter: converter, target: target, input: input, meter: meter).install(on: node, format: source)
        let analyzer = SpeechAnalyzer(modules: [transcriber])
        finish = { input.finish() }
        let showing = Task { for await l in levels { level(l) } }
        let limit = Task { try? await Task.sleep(for: .seconds(45)); input.finish() }
        defer { engine.stop(); node.removeTap(onBus: 0); input.finish(); meter.finish(); finish = nil; showing.cancel(); limit.cancel(); level(0) }
        engine.prepare(); try engine.start()
        try await analyzer.start(inputSequence: sound)
        let words = Task { () throws -> String in
            var text = ""
            for try await r in transcriber.results { let t = String(r.text.characters); if r.isFinal { text += t }; partial(r.isFinal ? text : text + t) }
            return text
        }
        try await withTaskCancellationHandler { try await analyzer.finalizeAndFinishThroughEndOfInput() } onCancel: { input.finish() }
        let heard = try await words.value.trimmingCharacters(in: .whitespacesAndNewlines)
        try Task.checkCancellation()
        guard !heard.isEmpty else { throw VoiceProblem.nothingHeard }
        return heard
    }
}

/// Runs on the audio thread only.
private nonisolated final class Tap: @unchecked Sendable {
    private let converter: AVAudioConverter, target: AVAudioFormat, input: AsyncStream<AnalyzerInput>.Continuation, meter: AsyncStream<Float>.Continuation
    private var end = SilenceEndpointer(), ended = false
    init(converter: AVAudioConverter, target: AVAudioFormat, input: AsyncStream<AnalyzerInput>.Continuation, meter: AsyncStream<Float>.Continuation) {
        self.converter = converter; self.target = target; self.input = input; self.meter = meter
    }
    func install(on node: AVAudioInputNode, format: AVAudioFormat) { node.installTap(onBus: 0, bufferSize: 4096, format: format) { b, _ in self.take(b) } }

    private func take(_ b: AVAudioPCMBuffer) {
        guard !ended, let data = b.floatChannelData, b.frameLength > 0 else { return }
        if let c = convert(b) { input.yield(AnalyzerInput(buffer: c)) }
        var rms: Float = 0
        vDSP_rmsqv(data[0], 1, &rms, vDSP_Length(b.frameLength))
        meter.yield(min(rms * 8, 1))
        if end.feed(rms: rms, seconds: Double(b.frameLength) / b.format.sampleRate) != .keepListening { ended = true; input.finish() }
    }
    private func convert(_ b: AVAudioPCMBuffer) -> AVAudioPCMBuffer? {
        guard let out = AVAudioPCMBuffer(pcmFormat: target, frameCapacity: AVAudioFrameCount((Double(b.frameLength) * target.sampleRate / b.format.sampleRate).rounded(.up)) + 1) else { return nil }
        nonisolated(unsafe) var given = false
        nonisolated(unsafe) let buffer = b
        var error: NSError?
        converter.convert(to: out, error: &error) { _, status in
            if given { status.pointee = .noDataNow; return nil }
            given = true; status.pointee = .haveData; return buffer
        }
        return error == nil && out.frameLength > 0 ? out : nil
    }
}

/// Apple's voices. `stop` ends speech at once.
@MainActor final class Speaker: NSObject, AVSpeechSynthesizerDelegate {
    private let synthesizer = AVSpeechSynthesizer()
    private var done: CheckedContinuation<Void, Never>?
    override init() { super.init(); synthesizer.delegate = self }
    /// The best English voice installed; the person can add better ones in the device's settings.
    private static let voice = AVSpeechSynthesisVoice.speechVoices().filter { $0.language.hasPrefix("en") && !$0.voiceTraits.contains(.isNoveltyVoice) && !$0.voiceTraits.contains(.isPersonalVoice) }
        .max { ($0.quality.rawValue, $0.language == AVSpeechSynthesisVoice.currentLanguageCode() ? 1 : 0) < ($1.quality.rawValue, $1.language == AVSpeechSynthesisVoice.currentLanguageCode() ? 1 : 0) }
    func speak(_ text: String) async {
        stop()
        guard !Task.isCancelled, (try? AudioSession.use(speaking: true)) != nil else { return }
        let u = AVSpeechUtterance(string: text); u.voice = Self.voice
        await withTaskCancellationHandler { await withCheckedContinuation { done = $0; synthesizer.speak(u) } } onCancel: { Task { @MainActor in self.stop() } }
    }
    func stop() { synthesizer.stopSpeaking(at: .immediate); end() }
    private func end() { done?.resume(); done = nil }
    nonisolated func speechSynthesizer(_ s: AVSpeechSynthesizer, didFinish u: AVSpeechUtterance) { Task { @MainActor in self.end() } }
}
