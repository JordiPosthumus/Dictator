import Foundation
import MLX
import MLXFFT

/// Configuration for Parakeet's audio-to-log-mel frontend, matching NeMo / `parakeet-mlx` defaults.
internal struct ParakeetPreprocessConfig: Decodable, Sendable, Equatable {
    let sampleRate: Int
    let normalize: String
    let windowSize: Double
    let windowStride: Double
    let window: String
    let features: Int
    let nFFT: Int
    let padTo: Int
    let padValue: Float
    let preemph: Float?
    let magPower: Float

    var winLength: Int { Int(windowSize * Double(sampleRate)) }
    var hopLength: Int { Int(windowStride * Double(sampleRate)) }

    enum CodingKeys: String, CodingKey {
        case sampleRate = "sample_rate"
        case normalize
        case windowSize = "window_size"
        case windowStride = "window_stride"
        case window
        case features
        case nFFT = "n_fft"
        case padTo = "pad_to"
        case padValue = "pad_value"
        case preemph
        case magPower = "mag_power"
    }

    init(
        sampleRate: Int = 16_000,
        normalize: String = "per_feature",
        windowSize: Double = 0.025,
        windowStride: Double = 0.01,
        window: String = "hann",
        features: Int = 128,
        nFFT: Int = 512,
        padTo: Int = 0,
        padValue: Float = 0.0,
        preemph: Float? = 0.97,
        magPower: Float = 2.0
    ) {
        self.sampleRate = sampleRate
        self.normalize = normalize
        self.windowSize = windowSize
        self.windowStride = windowStride
        self.window = window
        self.features = features
        self.nFFT = nFFT
        self.padTo = padTo
        self.padValue = padValue
        self.preemph = preemph
        self.magPower = magPower
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.sampleRate = try c.decodeIfPresent(Int.self, forKey: .sampleRate) ?? 16_000
        self.normalize = try c.decodeIfPresent(String.self, forKey: .normalize) ?? "per_feature"
        self.windowSize = try c.decodeIfPresent(Double.self, forKey: .windowSize) ?? 0.025
        self.windowStride = try c.decodeIfPresent(Double.self, forKey: .windowStride) ?? 0.01
        self.window = try c.decodeIfPresent(String.self, forKey: .window) ?? "hann"
        self.features = try c.decodeIfPresent(Int.self, forKey: .features) ?? 128
        self.nFFT = try c.decodeIfPresent(Int.self, forKey: .nFFT) ?? 512
        self.padTo = try c.decodeIfPresent(Int.self, forKey: .padTo) ?? 0
        self.padValue = try c.decodeIfPresent(Float.self, forKey: .padValue) ?? 0.0
        if c.contains(.preemph) {
            self.preemph = try c.decode(Float?.self, forKey: .preemph)
        } else {
            self.preemph = 0.97
        }
        self.magPower = try c.decodeIfPresent(Float.self, forKey: .magPower) ?? 2.0
    }
}

/// Pure-Swift Slaney Mel filterbank generator matching `librosa.filters.mel(..., norm="slaney", htk=False)`.
internal enum SlaneyMelFilterbank {
    private static let fMinLinear: Double = 0.0
    private static let fSp: Double = 200.0 / 3.0
    private static let minLogHz: Double = 1000.0
    private static let minLogMel: Double = (1000.0 - 0.0) / (200.0 / 3.0) // 15.0
    private static let logStep: Double = Foundation.log(6.4) / 27.0

    static func hzToMel(_ hz: Double) -> Double {
        if hz >= minLogHz {
            return minLogMel + Foundation.log(hz / minLogHz) / logStep
        }
        return (hz - fMinLinear) / fSp
    }

    static func melToHz(_ mel: Double) -> Double {
        if mel >= minLogMel {
            return minLogHz * Foundation.exp(logStep * (mel - minLogMel))
        }
        return fMinLinear + fSp * mel
    }

    /// Returns a row-major `[nMels, 1 + nFFT / 2]` Float32 matrix.
    static func build(
        sampleRate: Int,
        nFFT: Int,
        nMels: Int,
        fMin: Double = 0.0,
        fMax: Double? = nil
    ) -> [Float] {
        let nyquist = fMax ?? (Double(sampleRate) / 2.0)
        let nFreqs = 1 + nFFT / 2
        guard nMels > 0, nFreqs > 1 else { return [] }

        let fftFreqs = (0..<nFreqs).map { i in
            Double(i) * (Double(sampleRate) / 2.0) / Double(nFreqs - 1)
        }

        let minMel = hzToMel(fMin)
        let maxMel = hzToMel(nyquist)
        let melPointsCount = nMels + 2
        let melHz = (0..<melPointsCount).map { i -> Double in
            let mel = minMel + (maxMel - minMel) * Double(i) / Double(melPointsCount - 1)
            return melToHz(mel)
        }

        var weights = [Float](repeating: 0, count: nMels * nFreqs)
        for m in 0..<nMels {
            let fLeft = melHz[m]
            let fCenter = melHz[m + 1]
            let fRight = melHz[m + 2]
            let diffLower = fCenter - fLeft
            let diffUpper = fRight - fCenter
            let enorm = 2.0 / (fRight - fLeft)
            let rowOffset = m * nFreqs

            for k in 0..<nFreqs {
                let freq = fftFreqs[k]
                let lower = (freq - fLeft) / diffLower
                let upper = (fRight - freq) / diffUpper
                let tri = max(0.0, min(lower, upper))
                weights[rowOffset + k] = Float(tri * enorm)
            }
        }
        return weights
    }

    /// Periodic analysis window matching `np.hanning(size + 1)[:-1]` (and hamming/blackman/bartlett),
    /// right-padded with zeros to `nFFT` when `winLength < nFFT`.
    static func periodicWindow(kind: String, winLength: Int, nFFT: Int) -> [Float] {
        var win = [Float](repeating: 0, count: nFFT)
        let count = min(winLength, nFFT)
        guard count > 0 else { return win }
        let denom = Double(winLength)
        let normalized = kind.lowercased()

        for k in 0..<count {
            let phase = 2.0 * Double.pi * Double(k) / denom
            let value: Double
            switch normalized {
            case "hann", "hanning":
                value = 0.5 - 0.5 * Foundation.cos(phase)
            case "hamming":
                value = 0.54 - 0.46 * Foundation.cos(phase)
            case "blackman":
                value = 0.42 - 0.5 * Foundation.cos(phase) + 0.08 * Foundation.cos(2.0 * phase)
            case "bartlett":
                let half = denom / 2.0
                value = 1.0 - abs((Double(k) - half) / half)
            default:
                value = 1.0
            }
            win[k] = Float(value)
        }
        return win
    }
}

/// Computes normalized log-mel spectrograms on MLX matching `parakeet_mlx.audio.get_logmel`.
internal final class ParakeetAudioPreprocessor {
    let config: ParakeetPreprocessConfig
    private let filterbanks: MLXArray
    private let window: MLXArray

    init(config: ParakeetPreprocessConfig) {
        self.config = config
        let nFreqs = 1 + config.nFFT / 2
        let fb = SlaneyMelFilterbank.build(
            sampleRate: config.sampleRate,
            nFFT: config.nFFT,
            nMels: config.features
        )
        self.filterbanks = MLXArray(fb, [config.features, nFreqs])

        let win = SlaneyMelFilterbank.periodicWindow(
            kind: config.window,
            winLength: config.winLength,
            nFFT: config.nFFT
        )
        self.window = MLXArray(win, [config.nFFT])
    }

    func logMel(_ samples: MLXArray, outputDType: DType = .bfloat16) -> MLXArray {
        var x = samples.asType(.float32)

        if config.padTo > 0 && x.dim(0) < config.padTo {
            let padLen = config.padTo - x.dim(0)
            x = padded(x, widths: [IntOrPair((0, padLen))], value: MLXArray(config.padValue))
        }

        if let preemph = config.preemph, x.dim(0) > 1 {
            let first = x[0..<1]
            let diff = x[1...] - MLXArray(preemph) * x[0..<(x.dim(0) - 1)]
            x = concatenated([first, diff], axis: 0)
        }

        let padding = config.nFFT / 2
        // Guard extremely short clips so reflect indexing never underflows.
        if x.dim(0) <= padding + 1 {
            let needed = (padding + 2) - x.dim(0)
            x = padded(x, widths: [IntOrPair((0, needed))])
        }

        // Reflect pad: prefix = x[1 : padding + 1][::-1], suffix = x[-(padding + 1) : -1][::-1]
        let n = x.dim(0)
        let prefix = x[1..<(padding + 1)][.stride(by: -1)]
        let suffix = x[(n - padding - 1)..<(n - 1)][.stride(by: -1)]
        x = concatenated([prefix, x, suffix], axis: 0)

        let winLen = config.winLength
        let hopLen = config.hopLength
        let nFFT = config.nFFT
        let frameCount = max(1, (x.dim(0) - winLen + hopLen) / hopLen)
        let requiredSamples = (frameCount - 1) * hopLen + nFFT
        if requiredSamples > x.dim(0) {
            x = padded(x, widths: [IntOrPair((0, requiredSamples - x.dim(0)))])
        }

        let frames = asStrided(x, [frameCount, nFFT], strides: [hopLen, 1])
        let spectrum = MLXFFT.rfft(frames * window, axis: -1)

        // Match parakeet_mlx.audio.get_logmel: L1 complex norm (|re| + |im|) raised to mag_power.
        let absComponents = abs(spectrum.view(dtype: .float32))
        var mag = absComponents[0..., .stride(from: 0, by: 2)] + absComponents[0..., .stride(from: 1, by: 2)]
        if config.magPower == 2.0 {
            mag = mag * mag
        } else if config.magPower != 1.0 {
            mag = pow(mag, MLXArray(config.magPower))
        }

        var mel = matmul(filterbanks, mag.T)
        mel = log(mel + MLXArray(Float(1e-5)))

        let normalized: MLXArray
        if config.normalize == "per_feature" {
            let mu = mean(mel, axis: 1, keepDims: true)
            let sigma = std(mel, axis: 1, keepDims: true)
            normalized = (mel - mu) / (sigma + MLXArray(Float(1e-5)))
        } else {
            let mu = mean(mel)
            let sigma = std(mel)
            normalized = (mel - mu) / (sigma + MLXArray(Float(1e-5)))
        }

        return expandedDimensions(normalized.T, axis: 0).asType(outputDType)
    }
}
