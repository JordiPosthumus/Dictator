import Foundation
import MLX
import MLXNN

// MARK: - Aligned Tokens & Configuration

internal struct ParakeetAlignedToken: Equatable, Sendable {
    let id: Int
    let text: String
    let start: Double
    let duration: Double
    var end: Double { start + duration }
}

internal struct ParakeetConformerConfig: Decodable, Sendable {
    let featIn: Int
    let nLayers: Int
    let dModel: Int
    let nHeads: Int
    let ffExpansionFactor: Int
    let subsamplingFactor: Int
    let selfAttentionModel: String
    let subsampling: String
    let convKernelSize: Int
    let subsamplingConvChannels: Int
    let posEmbMaxLen: Int
    let causalDownsampling: Bool
    let useBias: Bool
    let xscaling: Bool

    enum CodingKeys: String, CodingKey {
        case featIn = "feat_in"
        case nLayers = "n_layers"
        case dModel = "d_model"
        case nHeads = "n_heads"
        case ffExpansionFactor = "ff_expansion_factor"
        case subsamplingFactor = "subsampling_factor"
        case selfAttentionModel = "self_attention_model"
        case subsampling
        case convKernelSize = "conv_kernel_size"
        case subsamplingConvChannels = "subsampling_conv_channels"
        case posEmbMaxLen = "pos_emb_max_len"
        case causalDownsampling = "causal_downsampling"
        case useBias = "use_bias"
        case xscaling
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.featIn = try c.decode(Int.self, forKey: .featIn)
        self.nLayers = try c.decode(Int.self, forKey: .nLayers)
        self.dModel = try c.decode(Int.self, forKey: .dModel)
        self.nHeads = try c.decode(Int.self, forKey: .nHeads)
        self.ffExpansionFactor = try c.decode(Int.self, forKey: .ffExpansionFactor)
        self.subsamplingFactor = try c.decode(Int.self, forKey: .subsamplingFactor)
        self.selfAttentionModel = try c.decodeIfPresent(String.self, forKey: .selfAttentionModel) ?? "rel_pos"
        self.subsampling = try c.decodeIfPresent(String.self, forKey: .subsampling) ?? "dw_striding"
        self.convKernelSize = try c.decode(Int.self, forKey: .convKernelSize)
        self.subsamplingConvChannels = try c.decode(Int.self, forKey: .subsamplingConvChannels)
        self.posEmbMaxLen = try c.decodeIfPresent(Int.self, forKey: .posEmbMaxLen) ?? 5000
        self.causalDownsampling = try c.decodeIfPresent(Bool.self, forKey: .causalDownsampling) ?? false
        self.useBias = try c.decodeIfPresent(Bool.self, forKey: .useBias) ?? true
        self.xscaling = try c.decodeIfPresent(Bool.self, forKey: .xscaling) ?? false
    }
}

internal struct ParakeetPredictConfig: Decodable, Sendable {
    struct PredNet: Decodable, Sendable {
        let predHidden: Int
        let predRNNLayers: Int
        let rnnHiddenSize: Int?

        enum CodingKeys: String, CodingKey {
            case predHidden = "pred_hidden"
            case predRNNLayers = "pred_rnn_layers"
            case rnnHiddenSize = "rnn_hidden_size"
        }
    }

    let blankAsPad: Bool
    let vocabSize: Int
    let prednet: PredNet

    enum CodingKeys: String, CodingKey {
        case blankAsPad = "blank_as_pad"
        case vocabSize = "vocab_size"
        case prednet
    }
}

internal struct ParakeetJointConfig: Decodable, Sendable {
    struct JointNet: Decodable, Sendable {
        let jointHidden: Int
        let activation: String
        let encoderHidden: Int
        let predHidden: Int

        enum CodingKeys: String, CodingKey {
            case jointHidden = "joint_hidden"
            case activation
            case encoderHidden = "encoder_hidden"
            case predHidden = "pred_hidden"
        }
    }

    let numClasses: Int
    let vocabulary: [String]
    let jointnet: JointNet
    let numExtraOutputs: Int

    enum CodingKeys: String, CodingKey {
        case numClasses = "num_classes"
        case vocabulary
        case jointnet
        case numExtraOutputs = "num_extra_outputs"
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.numClasses = try c.decode(Int.self, forKey: .numClasses)
        self.vocabulary = try c.decode([String].self, forKey: .vocabulary)
        self.jointnet = try c.decode(JointNet.self, forKey: .jointnet)
        self.numExtraOutputs = try c.decodeIfPresent(Int.self, forKey: .numExtraOutputs) ?? 0
    }
}

internal struct ParakeetDecodingConfig: Decodable, Sendable {
    struct Greedy: Decodable, Sendable {
        let maxSymbols: Int?
        enum CodingKeys: String, CodingKey {
            case maxSymbols = "max_symbols"
        }
    }

    let modelType: String?
    let durations: [Int]?
    let greedy: Greedy?

    enum CodingKeys: String, CodingKey {
        case modelType = "model_type"
        case durations
        case greedy
    }
}

internal struct ParakeetModelDefaults: Decodable, Sendable {
    let tdtDurations: [Int]?
    enum CodingKeys: String, CodingKey {
        case tdtDurations = "tdt_durations"
    }
}

internal struct ParakeetModelConfig: Decodable, Sendable {
    let target: String?
    let modelDefaults: ParakeetModelDefaults?
    let preprocessor: ParakeetPreprocessConfig
    let encoder: ParakeetConformerConfig
    let decoder: ParakeetPredictConfig
    let joint: ParakeetJointConfig
    let decoding: ParakeetDecodingConfig

    enum CodingKeys: String, CodingKey {
        case target
        case modelDefaults = "model_defaults"
        case preprocessor
        case encoder
        case decoder
        case joint
        case decoding
    }
}

// MARK: - Conformer & Relative-Position Attention Modules

internal final class RelPositionalEncoding {
    private let dModel: Int
    private var maxLen: Int
    private let scale: Float
    private var pe: MLXArray

    init(dModel: Int, maxLen: Int = 5000, scaleInput: Bool = false) {
        self.dModel = dModel
        self.maxLen = maxLen
        self.scale = scaleInput ? sqrt(Float(dModel)) : 1.0
        self.pe = Self.buildPE(dModel: dModel, maxLen: maxLen)
    }

    private static func buildPE(dModel: Int, maxLen: Int) -> MLXArray {
        let length = 2 * maxLen - 1
        let half = dModel / 2
        var host = [Float](repeating: 0, count: length * dModel)
        let log10000 = Foundation.log(10000.0)
        let invFreqs = (0..<half).map { i in
            Foundation.exp(Double(2 * i) * -(log10000 / Double(dModel)))
        }

        for row in 0..<length {
            let pos = Double((maxLen - 1) - row)
            let base = row * dModel
            for i in 0..<half {
                let angle = pos * invFreqs[i]
                host[base + 2 * i] = Float(Foundation.sin(angle))
                host[base + 2 * i + 1] = Float(Foundation.cos(angle))
            }
        }
        let array = MLXArray(host, [1, length, dModel])
        eval(array)
        return array
    }

    func encode(_ x: MLXArray, offset: Int = 0) -> (MLXArray, MLXArray) {
        let inputLen = x.dim(1) + offset
        if inputLen > maxLen {
            maxLen = inputLen + 1
            pe = Self.buildPE(dModel: dModel, maxLen: maxLen)
        }
        let scaled = scale == 1.0 ? x : (x * MLXArray(scale, dtype: x.dtype))
        let bufferLen = pe.dim(1)
        let startIdx = bufferLen / 2 - (inputLen - 1)
        let endIdx = bufferLen / 2 + (inputLen - 1) + 1
        let posEmb = pe[0..., startIdx..<endIdx, 0...].asType(x.dtype)
        return (scaled, posEmb)
    }
}

internal class ConformerAttention: Module {
    let nHead: Int
    let nFeat: Int
    let headDim: Int
    let scale: Float

    @ModuleInfo(key: "linear_q") var linearQ: Linear
    @ModuleInfo(key: "linear_k") var linearK: Linear
    @ModuleInfo(key: "linear_v") var linearV: Linear
    @ModuleInfo(key: "linear_out") var linearOut: Linear

    init(nHead: Int, nFeat: Int, bias: Bool) {
        self.nHead = nHead
        self.nFeat = nFeat
        self.headDim = nFeat / nHead
        self.scale = 1.0 / sqrt(Float(nFeat / nHead))
        self._linearQ.wrappedValue = Linear(nFeat, nFeat, bias: bias)
        self._linearK.wrappedValue = Linear(nFeat, nFeat, bias: bias)
        self._linearV.wrappedValue = Linear(nFeat, nFeat, bias: bias)
        self._linearOut.wrappedValue = Linear(nFeat, nFeat, bias: bias)
        super.init()
    }

    func callAsFunction(_ x: MLXArray, posEmb: MLXArray?) -> MLXArray {
        let batch = x.dim(0)
        let seq = x.dim(1)
        let q = linearQ(x).reshaped(batch, seq, nHead, headDim).transposed(0, 2, 1, 3)
        let k = linearK(x).reshaped(batch, seq, nHead, headDim).transposed(0, 2, 1, 3)
        let v = linearV(x).reshaped(batch, seq, nHead, headDim).transposed(0, 2, 1, 3)
        let out = MLXFast.scaledDotProductAttention(
            queries: q, keys: k, values: v, scale: scale, mask: nil
        )
        return linearOut(out.transposed(0, 2, 1, 3).reshaped(batch, seq, nFeat))
    }
}

internal final class RelPositionMultiHeadAttention: ConformerAttention {
    @ModuleInfo(key: "linear_pos") var linearPos: Linear
    @ParameterInfo(key: "pos_bias_u") var posBiasU: MLXArray
    @ParameterInfo(key: "pos_bias_v") var posBiasV: MLXArray

    override init(nHead: Int, nFeat: Int, bias: Bool) {
        let headDim = nFeat / nHead
        self._linearPos.wrappedValue = Linear(nFeat, nFeat, bias: false)
        self._posBiasU.wrappedValue = MLXArray.zeros([nHead, headDim])
        self._posBiasV.wrappedValue = MLXArray.zeros([nHead, headDim])
        super.init(nHead: nHead, nFeat: nFeat, bias: bias)
    }

    private func relShift(_ x: MLXArray) -> MLXArray {
        let b = x.dim(0)
        let h = x.dim(1)
        let tq = x.dim(2)
        let posLen = x.dim(3)
        var shifted = padded(
            x,
            widths: [IntOrPair((0, 0)), IntOrPair((0, 0)), IntOrPair((0, 0)), IntOrPair((1, 0))]
        )
        shifted = shifted.reshaped(b, h, posLen + 1, tq)
        shifted = shifted[0..., 0..., 1..., 0...]
        return shifted.reshaped(b, h, tq, posLen)
    }

    override func callAsFunction(_ x: MLXArray, posEmb: MLXArray?) -> MLXArray {
        guard let posEmb else { return super.callAsFunction(x, posEmb: nil) }
        let batch = x.dim(0)
        let seq = x.dim(1)
        let posLen = posEmb.dim(1)

        let q = linearQ(x).reshaped(batch, seq, nHead, headDim)
        let k = linearK(x).reshaped(batch, seq, nHead, headDim).transposed(0, 2, 1, 3)
        let v = linearV(x).reshaped(batch, seq, nHead, headDim).transposed(0, 2, 1, 3)
        let p = linearPos(posEmb).reshaped(batch, posLen, nHead, headDim).transposed(0, 2, 1, 3)

        let qU = (q + posBiasU).transposed(0, 2, 1, 3)
        let qV = (q + posBiasV).transposed(0, 2, 1, 3)

        var matrixBD = matmul(qV, p.swappedAxes(-2, -1))
        matrixBD = relShift(matrixBD)
        matrixBD = matrixBD[0..., 0..., 0..., 0..<k.dim(-2)] * MLXArray(scale, dtype: x.dtype)

        let out = MLXFast.scaledDotProductAttention(
            queries: qU, keys: k, values: v, scale: scale, mask: matrixBD
        )
        return linearOut(out.transposed(0, 2, 1, 3).reshaped(batch, seq, nFeat))
    }
}

internal final class ConformerFeedForward: Module {
    @ModuleInfo(key: "linear1") var linear1: Linear
    @ModuleInfo(key: "linear2") var linear2: Linear

    init(dModel: Int, dFF: Int, bias: Bool) {
        self._linear1.wrappedValue = Linear(dModel, dFF, bias: bias)
        self._linear2.wrappedValue = Linear(dFF, dModel, bias: bias)
        super.init()
    }

    func callAsFunction(_ x: MLXArray) -> MLXArray {
        linear2(silu(linear1(x)))
    }
}

internal final class ConformerConvolution: Module {
    private let padAmount: Int

    @ModuleInfo(key: "pointwise_conv1") var pointwiseConv1: Conv1d
    @ModuleInfo(key: "depthwise_conv") var depthwiseConv: Conv1d
    @ModuleInfo(key: "batch_norm") var batchNorm: BatchNorm
    @ModuleInfo(key: "pointwise_conv2") var pointwiseConv2: Conv1d

    init(dModel: Int, kernelSize: Int, bias: Bool) {
        self.padAmount = (kernelSize - 1) / 2
        self._pointwiseConv1.wrappedValue = Conv1d(
            inputChannels: dModel, outputChannels: dModel * 2, kernelSize: 1, stride: 1, padding: 0, bias: bias
        )
        self._depthwiseConv.wrappedValue = Conv1d(
            inputChannels: dModel, outputChannels: dModel, kernelSize: kernelSize, stride: 1, padding: 0,
            groups: dModel, bias: bias
        )
        self._batchNorm.wrappedValue = BatchNorm(featureCount: dModel)
        self._pointwiseConv2.wrappedValue = Conv1d(
            inputChannels: dModel, outputChannels: dModel, kernelSize: 1, stride: 1, padding: 0, bias: bias
        )
        super.init()
    }

    func callAsFunction(_ x: MLXArray) -> MLXArray {
        var h = pointwiseConv1(x)
        h = glu(h, axis: 2)
        h = padded(h, widths: [IntOrPair((0, 0)), IntOrPair((padAmount, padAmount)), IntOrPair((0, 0))])
        h = depthwiseConv(h)
        h = batchNorm(h)
        h = silu(h)
        return pointwiseConv2(h)
    }
}

internal final class ConformerBlock: Module {
    @ModuleInfo(key: "norm_feed_forward1") var normFeedForward1: LayerNorm
    @ModuleInfo(key: "feed_forward1") var feedForward1: ConformerFeedForward
    @ModuleInfo(key: "norm_self_att") var normSelfAtt: LayerNorm
    @ModuleInfo(key: "self_attn") var selfAttn: ConformerAttention
    @ModuleInfo(key: "norm_conv") var normConv: LayerNorm
    @ModuleInfo(key: "conv") var conv: ConformerConvolution
    @ModuleInfo(key: "norm_feed_forward2") var normFeedForward2: LayerNorm
    @ModuleInfo(key: "feed_forward2") var feedForward2: ConformerFeedForward
    @ModuleInfo(key: "norm_out") var normOut: LayerNorm

    init(config: ParakeetConformerConfig) {
        let dModel = config.dModel
        let dFF = dModel * config.ffExpansionFactor
        self._normFeedForward1.wrappedValue = LayerNorm(dimensions: dModel)
        self._feedForward1.wrappedValue = ConformerFeedForward(dModel: dModel, dFF: dFF, bias: config.useBias)
        self._normSelfAtt.wrappedValue = LayerNorm(dimensions: dModel)
        if config.selfAttentionModel == "rel_pos" {
            self._selfAttn.wrappedValue = RelPositionMultiHeadAttention(
                nHead: config.nHeads, nFeat: dModel, bias: config.useBias
            )
        } else {
            self._selfAttn.wrappedValue = ConformerAttention(
                nHead: config.nHeads, nFeat: dModel, bias: true
            )
        }
        self._normConv.wrappedValue = LayerNorm(dimensions: dModel)
        self._conv.wrappedValue = ConformerConvolution(
            dModel: dModel, kernelSize: config.convKernelSize, bias: config.useBias
        )
        self._normFeedForward2.wrappedValue = LayerNorm(dimensions: dModel)
        self._feedForward2.wrappedValue = ConformerFeedForward(dModel: dModel, dFF: dFF, bias: config.useBias)
        self._normOut.wrappedValue = LayerNorm(dimensions: dModel)
        super.init()
    }

    func callAsFunction(_ x: MLXArray, posEmb: MLXArray?) -> MLXArray {
        let half = MLXArray(Float(0.5), dtype: x.dtype)
        var h = x + half * feedForward1(normFeedForward1(x))
        let normAtt = normSelfAtt(h)
        h = h + selfAttn(normAtt, posEmb: posEmb)
        h = h + conv(normConv(h))
        h = h + half * feedForward2(normFeedForward2(h))
        return normOut(h)
    }
}

private final class ParameterlessReLU: Module, UnaryLayer {
    func callAsFunction(_ x: MLXArray) -> MLXArray {
        relu(x)
    }
}

internal final class DwStridingSubsampling: Module {
    private let samplingNum: Int
    private let strideVal = 2
    private let kernelSize = 3
    private let padVal = 1

    @ModuleInfo(key: "conv") var conv: [UnaryLayer]
    @ModuleInfo(key: "out") var out: Linear

    init(config: ParakeetConformerConfig) {
        let channels = config.subsamplingConvChannels
        let stages = Int(round(Foundation.log2(Double(config.subsamplingFactor))))
        self.samplingNum = stages

        var finalFreqDim = config.featIn
        for _ in 0..<stages {
            finalFreqDim = (finalFreqDim + 2 * 1 - 3) / 2 + 1
        }

        var layers: [UnaryLayer] = [
            Conv2d(inputChannels: 1, outputChannels: channels, kernelSize: 3, stride: 2, padding: 1),
            ParameterlessReLU()
        ]
        for _ in 0..<(stages - 1) {
            layers.append(
                Conv2d(
                    inputChannels: channels, outputChannels: channels, kernelSize: 3, stride: 2, padding: 1,
                    groups: channels
                )
            )
            layers.append(
                Conv2d(
                    inputChannels: channels, outputChannels: channels, kernelSize: 1, stride: 1, padding: 0,
                    groups: 1
                )
            )
            layers.append(ParameterlessReLU())
        }
        self._conv.wrappedValue = layers
        self._out.wrappedValue = Linear(channels * finalFreqDim, config.dModel)
        super.init()
    }

    func callAsFunction(_ x: MLXArray, inputLength: Int) -> (MLXArray, Int) {
        var outLen = inputLength
        for _ in 0..<samplingNum {
            outLen = (outLen + 2 * padVal - kernelSize) / strideVal + 1
        }

        // Expand [B, T, F] -> [B, 1, T, F], then NHWC [B, T, F, 1] for MLX Conv2d.
        var h = expandedDimensions(x, axis: 1).transposed(0, 2, 3, 1)
        for layer in conv {
            h = layer(h)
        }
        // Match parakeet_mlx: transpose back to [B, C, T', F'], swapaxes(1, 2) -> [B, T', C, F'], flatten C*F'.
        h = h.transposed(0, 3, 1, 2).swappedAxes(1, 2)
        h = h.reshaped(h.dim(0), h.dim(1), -1)
        return (out(h), outLen)
    }
}

internal final class ConformerEncoder: Module {
    private let posEnc: RelPositionalEncoding?
    @ModuleInfo(key: "pre_encode") var preEncode: DwStridingSubsampling
    @ModuleInfo(key: "layers") var layers: [ConformerBlock]

    init(config: ParakeetConformerConfig) {
        if config.selfAttentionModel == "rel_pos" {
            self.posEnc = RelPositionalEncoding(
                dModel: config.dModel, maxLen: config.posEmbMaxLen, scaleInput: config.xscaling
            )
        } else {
            self.posEnc = nil
        }
        self._preEncode.wrappedValue = DwStridingSubsampling(config: config)
        self._layers.wrappedValue = (0..<config.nLayers).map { _ in ConformerBlock(config: config) }
        super.init()
    }

    func callAsFunction(_ x: MLXArray) -> (MLXArray, Int) {
        var (h, outLength) = preEncode(x, inputLength: x.dim(-2))
        var posEmb: MLXArray? = nil
        if let posEnc {
            let encoded = posEnc.encode(h)
            h = encoded.0
            posEmb = encoded.1
        }
        for layer in layers {
            h = layer(h, posEmb: posEmb)
        }
        return (h, outLength)
    }
}

// MARK: - RNNT / TDT Prediction & Joint Networks

internal final class StackedPredictLSTM: Module {
    @ModuleInfo(key: "lstm") var lstm: [LSTM]

    init(inputSize: Int, hiddenSize: Int, numLayers: Int) {
        self._lstm.wrappedValue = (0..<numLayers).map { i in
            LSTM(inputSize: i == 0 ? inputSize : hiddenSize, hiddenSize: hiddenSize, bias: true)
        }
        super.init()
    }

    func callAsFunction(
        _ x: MLXArray,
        state: (MLXArray, MLXArray)?
    ) -> (MLXArray, (MLXArray, MLXArray)) {
        // Match parakeet_mlx batch_first=True: transpose [B, L, D] -> [L, B, D]
        var outputs = x.transposed(1, 0, 2)
        var nextH: [MLXArray] = []
        var nextC: [MLXArray] = []
        nextH.reserveCapacity(lstm.count)
        nextC.reserveCapacity(lstm.count)

        for (i, layer) in lstm.enumerated() {
            let hInit = state.map { $0.0[i] }
            let cInit = state.map { $0.1[i] }
            let (allH, allC) = layer(outputs, hidden: hInit, cell: cInit)
            outputs = allH
            nextH.append(allH[-1])
            nextC.append(allC[-1])
        }

        let outBatchFirst = outputs.transposed(1, 0, 2)
        return (outBatchFirst, (stacked(nextH, axis: 0), stacked(nextC, axis: 0)))
    }
}

internal final class PredictContainer: Module {
    @ModuleInfo(key: "embed") var embed: Embedding
    @ModuleInfo(key: "dec_rnn") var decRNN: StackedPredictLSTM

    init(config: ParakeetPredictConfig) {
        let vocabCount = config.blankAsPad ? (config.vocabSize + 1) : config.vocabSize
        let predHidden = config.prednet.predHidden
        let rnnHidden = config.prednet.rnnHiddenSize ?? predHidden
        self._embed.wrappedValue = Embedding(embeddingCount: vocabCount, dimensions: predHidden)
        self._decRNN.wrappedValue = StackedPredictLSTM(
            inputSize: predHidden, hiddenSize: rnnHidden, numLayers: config.prednet.predRNNLayers
        )
        super.init()
    }
}

internal final class PredictNetwork: Module {
    private let predHidden: Int
    @ModuleInfo(key: "prediction") var prediction: PredictContainer

    init(config: ParakeetPredictConfig) {
        self.predHidden = config.prednet.predHidden
        self._prediction.wrappedValue = PredictContainer(config: config)
        super.init()
    }

    func step(
        token: Int?,
        state: (MLXArray, MLXArray)?,
        dtype: DType
    ) -> (MLXArray, (MLXArray, MLXArray)) {
        let embedded: MLXArray
        if let token {
            embedded = prediction.embed(MLXArray([Int32(token)], [1, 1]))
        } else {
            let batch = state.map { $0.0.dim(1) } ?? 1
            embedded = MLXArray.zeros([batch, 1, predHidden])
        }
        let (out, (h, c)) = prediction.decRNN(embedded, state: state)
        return (out.asType(dtype), (h.asType(dtype), c.asType(dtype)))
    }
}

private final class ParameterlessActivation: Module, UnaryLayer {
    let kind: String
    init(kind: String) {
        self.kind = kind.lowercased()
        super.init()
    }

    func callAsFunction(_ x: MLXArray) -> MLXArray {
        switch kind {
        case "sigmoid": return sigmoid(x)
        case "tanh": return tanh(x)
        default: return relu(x)
        }
    }
}

internal final class JointNetwork: Module {
    @ModuleInfo(key: "pred") var pred: Linear
    @ModuleInfo(key: "enc") var enc: Linear
    @ModuleInfo(key: "joint_net") var jointNet: [UnaryLayer]

    init(config: ParakeetJointConfig) {
        let numOutputs = config.numClasses + 1 + config.numExtraOutputs
        let j = config.jointnet
        self._pred.wrappedValue = Linear(j.predHidden, j.jointHidden)
        self._enc.wrappedValue = Linear(j.encoderHidden, j.jointHidden)
        self._jointNet.wrappedValue = [
            ParameterlessActivation(kind: j.activation),
            Identity(),
            Linear(j.jointHidden, numOutputs)
        ]
        super.init()
    }

    func combine(projectedEncStep: MLXArray, projectedPred: MLXArray) -> MLXArray {
        var x = expandedDimensions(projectedEncStep, axis: 2) + expandedDimensions(projectedPred, axis: 1)
        for layer in jointNet {
            x = layer(x)
        }
        return x
    }
}

// MARK: - Complete Parakeet TDT Model

internal final class ParakeetTDTModel: Module {
    let config: ParakeetModelConfig
    let preprocessor: ParakeetAudioPreprocessor
    let vocabulary: [String]
    let durations: [Int]
    let maxSymbols: Int?
    private let frameDurationSeconds: Double
    private let modelDType: DType

    @ModuleInfo(key: "encoder") var encoder: ConformerEncoder
    @ModuleInfo(key: "decoder") var decoder: PredictNetwork
    @ModuleInfo(key: "joint") var joint: JointNetwork

    init(config: ParakeetModelConfig, dtype: DType = .bfloat16) {
        self.config = config
        self.modelDType = dtype
        self.preprocessor = ParakeetAudioPreprocessor(config: config.preprocessor)
        self.vocabulary = config.joint.vocabulary
        self.durations = config.decoding.durations ?? config.modelDefaults?.tdtDurations ?? [0, 1, 2, 3, 4]
        self.maxSymbols = config.decoding.greedy?.maxSymbols
        self.frameDurationSeconds =
            Double(config.encoder.subsamplingFactor * config.preprocessor.hopLength)
            / Double(config.preprocessor.sampleRate)
        self._encoder.wrappedValue = ConformerEncoder(config: config.encoder)
        self._decoder.wrappedValue = PredictNetwork(config: config.decoder)
        self._joint.wrappedValue = JointNetwork(config: config.joint)
        super.init()
    }

    static func load(from directory: URL, dtype: DType = .bfloat16) throws -> ParakeetTDTModel {
        let configURL = directory.appendingPathComponent("config.json")
        // Do NOT call resolvingSymlinksInPath() on weightsURL: Hugging Face Hub symlinks
        // `model.safetensors -> ../../blobs/<sha256>` (extensionless), and MLX's `loadArrays(url:)`
        // dispatches on `url.pathExtension == "safetensors"` while POSIX open() follows the symlink.
        let weightsURL = directory.appendingPathComponent("model.safetensors")

        let configData = try Data(contentsOf: configURL)
        let config = try JSONDecoder().decode(ParakeetModelConfig.self, from: configData)

        let model = ParakeetTDTModel(config: config, dtype: dtype)
        // Use inference mode so BatchNorm applies running_mean / running_var.
        model.train(false)

        let rawWeights = try loadArrays(url: weightsURL)
        var castedWeights = [String: MLXArray](minimumCapacity: rawWeights.count)
        for (key, value) in rawWeights {
            // Skip optional auxiliary CTC head tensors present in hybrid checkpoints (e.g. Bark / TDT-CTC).
            if key.hasPrefix("ctc_decoder.") { continue }
            castedWeights[key] = value.dtype.isFloatingPoint ? value.asType(dtype) : value
        }

        try model.update(
            parameters: ModuleParameters.unflattened(castedWeights),
            verify: [.allModelKeysSet, .shapeMismatch]
        )
        eval(model)
        return model
    }

    func decodeTokens(_ samples: MLXArray) -> [ParakeetAlignedToken] {
        guard samples.dim(0) > 0 else { return [] }
        let mel = preprocessor.logMel(samples, outputDType: modelDType)
        let (features, encodedLength) = encoder(mel)
        guard encodedLength > 0 else { return [] }

        // Pre-project all encoder frames through `joint.enc` in one batched Metal GEMM
        // rather than launching `encodedLength` separate 1-frame GEMVs inside the decode loop.
        let projectedEnc = joint.enc(features[0..., 0..<encodedLength, 0...])
        eval(projectedEnc)

        let blankID = vocabulary.count
        var hypothesis: [ParakeetAlignedToken] = []
        var lastToken: Int? = nil
        var hiddenState: (MLXArray, MLXArray)? = nil

        // Cache prediction-network output + joint.pred projection across consecutive blank steps
        // (0-ULP mathematically identical to re-evaluating unchanged LSTM state on blank frames).
        var cachedProjPred: MLXArray? = nil
        var cachedNextState: (MLXArray, MLXArray)? = nil

        var stepIndex = 0
        var newSymbols = 0

        while stepIndex < encodedLength {
            let projPred: MLXArray
            let candidateState: (MLXArray, MLXArray)
            if let existingPred = cachedProjPred, let existingState = cachedNextState {
                projPred = existingPred
                candidateState = existingState
            } else {
                let (decOut, nextState) = decoder.step(token: lastToken, state: hiddenState, dtype: projectedEnc.dtype)
                let projected = joint.pred(decOut)
                eval(projected, nextState.0, nextState.1)
                cachedProjPred = projected
                cachedNextState = nextState
                projPred = projected
                candidateState = nextState
            }

            let encStep = projectedEnc[0..., stepIndex..<(stepIndex + 1), 0...]
            let logits = joint.combine(projectedEncStep: encStep, projectedPred: projPred)
            let flatLogits = logits[0, 0, 0]
            let predTokenArr = argMax(flatLogits[0..<(blankID + 1)])
            let decisionArr = argMax(flatLogits[(blankID + 1)...])
            eval(predTokenArr, decisionArr)

            let predToken = Int(predTokenArr.item(Int32.self))
            let decision = Int(decisionArr.item(Int32.self))
            let jump = durations[min(max(0, decision), durations.count - 1)]

            if predToken != blankID && predToken >= 0 && predToken < blankID {
                let piece = vocabulary[predToken].replacingOccurrences(of: "▁", with: " ")
                hypothesis.append(
                    ParakeetAlignedToken(
                        id: predToken,
                        text: piece,
                        start: Double(stepIndex) * frameDurationSeconds,
                        duration: Double(jump) * frameDurationSeconds
                    )
                )
                lastToken = predToken
                hiddenState = candidateState
                cachedProjPred = nil
                cachedNextState = nil
            }

            stepIndex += jump
            newSymbols += 1

            if jump != 0 {
                newSymbols = 0
            } else if let maxSymbols, newSymbols >= maxSymbols {
                stepIndex += 1
                newSymbols = 0
            }
        }

        return hypothesis
    }

    static func tokensToText(_ tokens: [ParakeetAlignedToken]) -> String {
        tokens.map(\.text).joined().trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
