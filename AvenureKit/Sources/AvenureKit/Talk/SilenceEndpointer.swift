import Foundation

/// Decides when a spoken turn has ended, from the loudness of short audio buffers (energy-based VAD).
/// Pure and deterministic, so it is unit-tested; the microphone adapter feeds it RMS values.
/// It ends the turn after `trailingSilence` of quiet that follows speech, or after `noSpeechTimeout` if the user
/// never starts speaking. The noise floor adapts to the room, so a fixed threshold isn't needed.
public struct SilenceEndpointer: Sendable, Equatable {
    public enum Decision: Sendable, Equatable { case keepListening, endOfSpeech, noSpeech }
    public var minimumSpeechLevel: Float = 0.01
    public var speechToNoiseRatio: Float = 2.5
    public var trailingSilence: Double = 1.2
    public var noSpeechTimeout: Double = 7
    public private(set) var heardSpeech = false
    private var noiseFloor: Float?
    private var openingLevel: Float?
    private var silence = 0.0, elapsed = 0.0

    public init(trailingSilence: Double = 1.2, noSpeechTimeout: Double = 7) {
        self.trailingSilence = trailingSilence; self.noSpeechTimeout = noSpeechTimeout
    }

    public mutating func feed(rms: Float, seconds: Double) -> Decision {
        guard rms.isFinite, seconds > 0 else { return .keepListening }
        elapsed += seconds
        if openingLevel == nil { openingLevel = rms }
        let floor = noiseFloor ?? rms
        let isSpeech = rms > max(minimumSpeechLevel, floor * speechToNoiseRatio)
        if isSpeech {
            heardSpeech = true; silence = 0
        } else {
            noiseFloor = floor * 0.9 + rms * 0.1          // adapt only on non-speech audio
            silence += seconds
            // Talking from the very first frame makes the voice the initial "floor". If the level then falls far
            // below that opening level, the opening was speech, not noise. Steady noise (a fan) never falls.
            if !heardSpeech, let opening = openingLevel, opening > minimumSpeechLevel, rms * speechToNoiseRatio < opening {
                heardSpeech = true; noiseFloor = rms; silence = seconds
            }
        }
        if heardSpeech, silence + 1e-9 >= trailingSilence { return .endOfSpeech }   // tolerate summed rounding
        if !heardSpeech, elapsed + 1e-9 >= noSpeechTimeout { return .noSpeech }
        return .keepListening
    }
}
