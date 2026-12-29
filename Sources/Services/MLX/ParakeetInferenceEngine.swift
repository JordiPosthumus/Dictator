import Foundation
import MLX
import os.log

internal enum NativeMLXError: Error, LocalizedError, Equatable {
    case fileNotFound(String)
    case unreadableFile(String)
    case durationTooShort
    case durationTooLong
    case modelNotAvailable(String)
    case downloadFailed(String)

    var errorDescription: String? {
        switch self {
        case .fileNotFound(let path):
            return "PCM file not found: \(path)"
        case .unreadableFile(let path):
            return "Cannot read PCM file: \(path)"
        case .durationTooShort:
            return "Audio must contain at least 0.1 seconds of decoded sound"
        case .durationTooLong:
            return "Audio exceeds the maximum duration of 2 hours"
        case .modelNotAvailable(let detail):
            return "Model not available offline: \(detail)"
        case .downloadFailed(let detail):
            return "Speech model download failed: \(detail)"
        }
    }
}

/// Native in-process Apple Silicon MLX speech engine with:
/// - Single cached resident model (`MAX_CACHED_MODELS = 1`) + bounded Metal allocator cache
/// - Rolling 8-second full-attention live preview with RMS silence skipping
/// - Tail-only instant finalization on key release (reusing committed preview tokens instead of re-decoding from 0:00)
/// - Dictation-first priority scheduling over localhost HTTP transcription chunks
internal actor ParakeetInferenceEngine {
    static let shared = ParakeetInferenceEngine()

    static let sampleRate = 16_000
    static let maxSeconds = 7_200
    static let minSeconds = 0.1
    static let singlePassMaxSeconds = 120
    static let previewWindowSamples = 16_000 * 8
    static let silenceRMSThreshold: Float = 0.0025

    struct PreviewOutput: Sendable, Equatable {
        let active: Bool
        let stable: String
        let draft: String
    }

    private struct PreviewSessionState {
        var sessionID: UUID
        var repo: String
        var ring: [Float] = []
        var samplesSeen: Int = 0
        var tokens: [ParakeetAlignedToken] = []
        var sequence: Int = 0
        var committedCount: Int = 0
        var committedText: String = ""
        var heardSpeech: Bool = false
        var trailingQuietDecoded: Bool = false
    }

    private let logger = Logger(subsystem: "com.audiowhisper.app", category: "ParakeetInferenceEngine")
    private let cacheRoot: URL
    private var configuredMemoryLimits = false
    private var cachedRepoKey: String?
    private var cachedModel: ParakeetTDTModel?
    private var previewSession: PreviewSessionState?
    private var lastCompletedPreview: PreviewSessionState?
    private var recordingActive = false

    #if DEBUG
    private var testTranscriber: (@Sendable (String, String) throws -> String)?
    #endif

    init(
        cacheRoot: URL = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".cache/huggingface/hub")
    ) {
        self.cacheRoot = cacheRoot
    }

    #if DEBUG
    func setTestTranscriber(_ block: (@Sendable (String, String) throws -> String)?) {
        self.testTranscriber = block
    }
    #endif

    // MARK: - Memory & Model Residency

    private func configureMemoryLimitsIfNeeded() {
        guard !configuredMemoryLimits else { return }
        configuredMemoryLimits = true
        // 512 MiB Metal buffer pool keeps Conformer working activations hot across
        // live-preview and finalization passes (~0 ms allocation overhead) without RSS bloat.
        Memory.cacheLimit = 512 * 1024 * 1024
    }

    var hasResidentModel: Bool {
        cachedModel != nil
    }

    func setRecordingActive(_ active: Bool) {
        recordingActive = active
    }

    func warmup(repo: String) throws {
        let wasAlreadyLoaded = (cachedRepoKey == repo && cachedModel != nil)
        let model = try loadModel(repo: repo)
        if !wasAlreadyLoaded {
            // Pre-compile all Metal kernels (rfft, Conv2d, Conv1d, BatchNorm, SDPA, LSTM, Linear)
            // at startup so the user's very first dictation finishes at warm GPU speed (<60 ms).
            let dummy = MLXArray([Float](repeating: 0, count: Self.sampleRate / 2))
            _ = model.decodeTokens(dummy)
        }
    }

    func unloadModel() {
        previewSession = nil
        lastCompletedPreview = nil
        let hadModel = cachedModel != nil
        cachedModel = nil
        cachedRepoKey = nil
        if hadModel {
            Memory.clearCache()
        }
    }

    private func resolveSnapshotDirectory(for repo: String) throws -> URL {
        var isDir: ObjCBool = false
        let directURL = URL(fileURLWithPath: repo)
        if FileManager.default.fileExists(atPath: directURL.path, isDirectory: &isDir), isDir.boolValue {
            return directURL
        }

        let escaped = repo.replacingOccurrences(of: "/", with: "--")
        let base = cacheRoot.appendingPathComponent("models--\(escaped)")
        let refsMain = base.appendingPathComponent("refs/main")
        guard let rev = try? String(contentsOf: refsMain, encoding: .utf8)
            .trimmingCharacters(in: .whitespacesAndNewlines),
              !rev.isEmpty else {
            throw NativeMLXError.modelNotAvailable("Missing cached snapshot ref for \(repo)")
        }
        let snapshot = base.appendingPathComponent("snapshots/\(rev)")
        guard FileManager.default.fileExists(atPath: snapshot.path, isDirectory: &isDir), isDir.boolValue else {
            throw NativeMLXError.modelNotAvailable("Snapshot directory missing for \(repo)")
        }
        return snapshot
    }

    private func loadModel(repo: String) throws -> ParakeetTDTModel {
        configureMemoryLimitsIfNeeded()
        if cachedRepoKey == repo, let cachedModel {
            return cachedModel
        }

        let snapshot = try resolveSnapshotDirectory(for: repo)
        // Evict previous model first so two 0.6B checkpoints never coexist in unified RAM.
        if cachedModel != nil {
            cachedModel = nil
            cachedRepoKey = nil
            Memory.clearCache()
        }

        do {
            let model = try ParakeetTDTModel.load(from: snapshot, dtype: .bfloat16)
            cachedRepoKey = repo
            cachedModel = model
            return model
        } catch {
            throw NativeMLXError.modelNotAvailable(error.localizedDescription)
        }
    }

    // MARK: - First-Run Native Model Download & Verification

    func prepareDefaultModel(repo: String = ParakeetModel.v2English.rawValue) async throws {
        if (try? resolveSnapshotDirectory(for: repo)) != nil {
            let snap = try resolveSnapshotDirectory(for: repo)
            let ready = ["config.json", "model.safetensors"].allSatisfy { name in
                let url = snap.appendingPathComponent(name).resolvingSymlinksInPath()
                let size = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
                return size > 0 && FileManager.default.isReadableFile(atPath: url.path)
            }
            if ready { return }
        }

        let escaped = repo.replacingOccurrences(of: "/", with: "--")
        let base = cacheRoot.appendingPathComponent("models--\(escaped)", isDirectory: true)
        let revision = "main-local"
        let snapshot = base.appendingPathComponent("snapshots/\(revision)", isDirectory: true)
        let refs = base.appendingPathComponent("refs", isDirectory: true)
        try FileManager.default.createDirectory(at: snapshot, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: refs, withIntermediateDirectories: true)

        for filename in ["config.json", "model.safetensors"] {
            try Task.checkCancellation()
            guard let remoteURL = URL(string: "https://huggingface.co/\(repo)/resolve/main/\(filename)") else {
                throw NativeMLXError.downloadFailed("Invalid URL for \(filename)")
            }
            let destination = snapshot.appendingPathComponent(filename)
            if let size = try? destination.resourceValues(forKeys: [.fileSizeKey]).fileSize, size > 0 {
                continue
            }
            let (tempURL, response) = try await URLSession.shared.download(from: remoteURL)
            if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
                throw NativeMLXError.downloadFailed("HTTP \(http.statusCode) downloading \(filename)")
            }
            try? FileManager.default.removeItem(at: destination)
            try FileManager.default.moveItem(at: tempURL, to: destination)
        }

        try Data("\(revision)\n".utf8).write(to: refs.appendingPathComponent("main"), options: .atomic)
    }

    func verifySetup(repo: String = ParakeetModel.v2English.rawValue) throws {
        let model = try loadModel(repo: repo)
        let silence = MLXArray([Float](repeating: 0, count: Self.sampleRate))
        _ = model.decodeTokens(silence)
    }

    // MARK: - Rolling Live Preview

    func startPreview(sessionID: UUID, repo: String) throws {
        _ = try loadModel(repo: repo)
        var state = PreviewSessionState(sessionID: sessionID, repo: repo)
        state.ring.reserveCapacity(Self.previewWindowSamples)
        previewSession = state
        lastCompletedPreview = nil
    }

    func appendPreview(sessionID: UUID, sequence: Int, pcmData: Data) throws -> PreviewOutput {
        guard var state = previewSession, state.sessionID == sessionID, let model = cachedModel else {
            return PreviewOutput(active: false, stable: "", draft: "")
        }
        guard sequence == state.sequence else {
            throw NativeMLXError.unreadableFile("Preview audio arrived out of order")
        }
        guard !pcmData.isEmpty, pcmData.count % 4 == 0, pcmData.count <= Self.previewWindowSamples * 4 else {
            throw NativeMLXError.unreadableFile("Invalid preview PCM frame size")
        }

        let incoming: [Float] = pcmData.withUnsafeBytes { raw in
            Array(raw.bindMemory(to: Float.self))
        }
        guard incoming.allSatisfy(\.isFinite) else {
            throw NativeMLXError.unreadableFile("Preview audio contains non-finite samples")
        }

        if incoming.count >= Self.previewWindowSamples {
            state.ring = Array(incoming.suffix(Self.previewWindowSamples))
        } else if state.ring.count + incoming.count <= Self.previewWindowSamples {
            state.ring.append(contentsOf: incoming)
        } else {
            let dropCount = (state.ring.count + incoming.count) - Self.previewWindowSamples
            state.ring.removeFirst(dropCount)
            state.ring.append(contentsOf: incoming)
        }

        state.samplesSeen += incoming.count
        let offsetSeconds = Double(max(0, state.samplesSeen - state.ring.count)) / Double(Self.sampleRate)

        var sumSquares: Float = 0
        for s in incoming { sumSquares += s * s }
        let rms = sqrt(sumSquares / Float(max(1, incoming.count)))
        let isQuiet = rms < Self.silenceRMSThreshold

        if !isQuiet {
            state.heardSpeech = true
            state.trailingQuietDecoded = false
        } else if !state.heardSpeech || state.trailingQuietDecoded {
            state.sequence += 1
            let (stable, draft) = Self.splitPreviewText(&state, offset: offsetSeconds)
            previewSession = state
            return PreviewOutput(
                active: true,
                stable: stable,
                draft: stable.isEmpty ? String(draft.drop(while: \.isWhitespace)) : draft
            )
        } else {
            state.trailingQuietDecoded = true
        }

        let windowArray = MLXArray(state.ring, [state.ring.count])
        let decoded = model.decodeTokens(windowArray).map { tok in
            ParakeetAlignedToken(
                id: tok.id,
                text: tok.text,
                start: tok.start + offsetSeconds,
                duration: tok.duration
            )
        }

        state.tokens = Self.mergePreviewTokens(
            previous: state.tokens,
            incoming: decoded,
            windowStart: offsetSeconds
        )
        let (stable, draft) = Self.splitPreviewText(&state, offset: offsetSeconds)
        state.sequence += 1
        previewSession = state

        return PreviewOutput(
            active: true,
            stable: stable,
            draft: stable.isEmpty ? String(draft.drop(while: \.isWhitespace)) : draft
        )
    }

    func endPreview(sessionID: UUID) {
        if let active = previewSession, active.sessionID == sessionID {
            // Snapshot the settled preview state briefly so the immediately following
            // finalization pass can decode ONLY the uncommitted tail instead of re-decoding 0:00..end!
            lastCompletedPreview = active
            previewSession = nil
        }
    }

    // MARK: - Final Dictation Transcription (with Tail-Only Fast Path!)

    func transcribe(repo: String, pcmPath: String) throws -> String {
        #if DEBUG
        if let testTranscriber {
            return try testTranscriber(repo, pcmPath)
        }
        #endif

        guard FileManager.default.fileExists(atPath: pcmPath) else {
            throw NativeMLXError.fileNotFound(pcmPath)
        }
        guard FileManager.default.isReadableFile(atPath: pcmPath) else {
            throw NativeMLXError.unreadableFile(pcmPath)
        }

        // Snapshot any active or just-ended preview session before clearing it.
        let priorPreview: PreviewSessionState? = {
            if let active = previewSession, active.repo == repo {
                return active
            }
            if let ended = lastCompletedPreview, ended.repo == repo {
                return ended
            }
            return nil
        }()
        previewSession = nil
        lastCompletedPreview = nil

        let url = URL(fileURLWithPath: pcmPath)
        let (byteOffset, totalSamples) = try Self.pcmSlice(url: url)

        if totalSamples > Self.maxSeconds * Self.sampleRate {
            throw NativeMLXError.durationTooLong
        }
        if totalSamples < Int(Self.minSeconds * Double(Self.sampleRate)) {
            throw NativeMLXError.durationTooShort
        }

        let model = try loadModel(repo: repo)

        // FAST PATH: Tail-only finalization for medium/long dictations (> 10 s) when live preview
        // already decoded and anchored the earlier audio with the exact same full-attention model!
        if let prior = priorPreview,
           totalSamples > 10 * Self.sampleRate,
           totalSamples <= Self.singlePassMaxSeconds * Self.sampleRate,
           prior.samplesSeen >= 8 * Self.sampleRate,
           prior.tokens.count >= 6,
           prior.samplesSeen <= totalSamples + Self.sampleRate {
            // Re-decode from 2.5 s before the preview window's start through the very end of the WAV
            // so we have a clean token overlap anchor AND cover every trailing sample captured after preview stopped.
            let previewWindowStartSample = max(0, prior.samplesSeen - prior.ring.count)
            let overlapLeadSamples = Int(2.5 * Double(Self.sampleRate))
            let tailStartSample = max(0, previewWindowStartSample - overlapLeadSamples)

            // Only worthwhile when tailStartSample skips at least 4 seconds of already-decoded prefix.
            if tailStartSample >= 4 * Self.sampleRate && (totalSamples - tailStartSample) <= 25 * Self.sampleRate {
                let tailCount = totalSamples - tailStartSample
                let tailSamples = try Self.readFloat32Samples(
                    url: url,
                    byteOffset: byteOffset + tailStartSample * 4,
                    sampleCount: tailCount
                )
                let tailStartSeconds = Double(tailStartSample) / Double(Self.sampleRate)
                let tailTokens = model.decodeTokens(MLXArray(tailSamples, [tailSamples.count])).map { tok in
                    ParakeetAlignedToken(
                        id: tok.id,
                        text: tok.text,
                        start: tok.start + tailStartSeconds,
                        duration: tok.duration
                    )
                }

                if let anchoredMerged = Self.tryStrictAnchorMerge(
                    previous: prior.tokens,
                    incoming: tailTokens,
                    windowStart: tailStartSeconds
                ) {
                    return ParakeetTDTModel.tokensToText(anchoredMerged)
                }
                logger.debug("Tail-only anchor had <2 matching tokens; falling back to full pass")
            }
        }

        // Standard single-pass for short recordings (<= 120 s)
        if totalSamples <= Self.singlePassMaxSeconds * Self.sampleRate {
            let samples = try Self.readFloat32Samples(url: url, byteOffset: byteOffset, sampleCount: totalSamples)
            let tokens = model.decodeTokens(MLXArray(samples, [samples.count]))
            return ParakeetTDTModel.tokensToText(tokens)
        }

        // Bounded 20-25 s chunking for recordings > 120 s
        var text = ""
        for chunk in try Self.audioChunks(url: url, byteOffset: byteOffset, totalSamples: totalSamples) {
            try Task.checkCancellation()
            let tokens = model.decodeTokens(MLXArray(chunk.samples, [chunk.samples.count]))
            let piece = ParakeetTDTModel.tokensToText(tokens)
            text = Self.joinChunkText(previous: text, incoming: piece, hasOverlap: chunk.overlap)
        }
        return text
    }

    // MARK: - Localhost HTTP API Chunked Transcription (yields to active dictation)

    func transcribeAPISamples(_ allSamples: [Float]) async throws -> (text: String, queueMs: Double) {
        guard let _ = cachedModel else {
            throw NativeMLXError.modelNotAvailable("Speech model is not loaded; use dictation to load it")
        }
        if allSamples.count > Self.maxSeconds * Self.sampleRate {
            throw NativeMLXError.durationTooLong
        }
        if allSamples.count < Int(Self.minSeconds * Double(Self.sampleRate)) {
            throw NativeMLXError.durationTooShort
        }

        var text = ""
        var totalWaitMs = 0.0

        for chunk in Self.sliceSamplesIntoChunks(allSamples) {
            try Task.checkCancellation()
            let waitStart = ContinuousClock.now
            while recordingActive {
                try Task.checkCancellation()
                try await Task.sleep(for: .milliseconds(25))
            }
            let waited = waitStart.duration(to: ContinuousClock.now)
            totalWaitMs += Double(waited.components.seconds) * 1000.0
                + Double(waited.components.attoseconds) / 1e15

            guard let model = cachedModel else {
                throw NativeMLXError.modelNotAvailable("Speech model is not loaded; use dictation to load it")
            }
            let tokens = model.decodeTokens(MLXArray(chunk.samples, [chunk.samples.count]))
            let piece = ParakeetTDTModel.tokensToText(tokens)
            text = Self.joinChunkText(previous: text, incoming: piece, hasOverlap: chunk.overlap)
        }

        return (text, totalWaitMs)
    }

    // MARK: - Token Merging & Chunking Helpers

    static func mergePreviewTokens(
        previous: [ParakeetAlignedToken],
        incoming: [ParakeetAlignedToken],
        windowStart: Double
    ) -> [ParakeetAlignedToken] {
        guard !incoming.isEmpty else { return previous }
        guard !previous.isEmpty, windowStart > 0 else { return incoming }
        if previous[previous.count - 1].end <= incoming[0].start {
            return previous + incoming
        }
        if let anchored = tryStrictAnchorMerge(previous: previous, incoming: incoming, windowStart: windowStart) {
            return anchored
        }
        let cutoff = (previous[previous.count - 1].end + incoming[0].start) / 2.0
        return previous.filter { $0.end <= cutoff } + incoming.filter { $0.end > cutoff }
    }

    /// Requires at least a 2-token exact ID + timestamp alignment before trusting a splice.
    static func tryStrictAnchorMerge(
        previous: [ParakeetAlignedToken],
        incoming: [ParakeetAlignedToken],
        windowStart: Double
    ) -> [ParakeetAlignedToken]? {
        guard !previous.isEmpty, !incoming.isEmpty else { return nil }
        var first = previous.count
        while first > 0 && previous[first - 1].end > windowStart - 1.0 {
            first -= 1
        }
        var bestRun = 0
        var bestI = 0
        var bestJ = 0

        for i in first..<previous.count {
            if previous[i].end < windowStart { continue }
            for j in 0..<incoming.count {
                var run = 0
                while (i + run) < previous.count && (j + run) < incoming.count {
                    let a = previous[i + run]
                    let b = incoming[j + run]
                    if a.id != b.id || abs(a.start - b.start) > 0.6 {
                        break
                    }
                    run += 1
                }
                if run > bestRun {
                    bestRun = run
                    bestI = i
                    bestJ = j
                }
            }
        }
        guard bestRun >= 2 else { return nil }
        return Array(previous[..<bestI]) + Array(incoming[bestJ...])
    }

    private static func splitPreviewText(
        _ state: inout PreviewSessionState,
        offset: Double
    ) -> (String, String) {
        let safeBoundary = max(0.0, offset - 1.0)
        if state.committedCount > state.tokens.count {
            state.committedCount = 0
            state.committedText = ""
        }
        var newlyCommitted = ""
        while state.committedCount < state.tokens.count && state.tokens[state.committedCount].end <= safeBoundary {
            newlyCommitted += state.tokens[state.committedCount].text
            state.committedCount += 1
        }
        if !newlyCommitted.isEmpty {
            state.committedText += newlyCommitted
        }

        var tailStable = ""
        var draft = ""
        for token in state.tokens[state.committedCount...] {
            if token.end <= offset {
                tailStable += token.text
            } else {
                draft += token.text
            }
        }
        return (state.committedText + tailStable, draft)
    }

    // MARK: - Direct WAV / Raw Float32 PCM Readers

    static func pcmSlice(url: URL) throws -> (byteOffset: Int, sampleCount: Int) {
        let attrs = try FileManager.default.attributesOfItem(atPath: url.path)
        let fileSize = (attrs[.size] as? Int) ?? 0
        if fileSize >= 44, let handle = try? FileHandle(forReadingFrom: url) {
            defer { try? handle.close() }
            if let head = try? handle.read(upToCount: 12),
               head.count == 12,
               head[0..<4].elementsEqual("RIFF".utf8),
               head[8..<12].elementsEqual("WAVE".utf8) {
                var isExpectedFmt = false
                while let chunkHdr = try? handle.read(upToCount: 8), chunkHdr.count == 8 {
                    let chunkID = String(decoding: chunkHdr[0..<4], as: UTF8.self)
                    let chunkSize = Int(chunkHdr.subdata(in: 4..<8).withUnsafeBytes {
                        $0.load(as: UInt32.self).littleEndian
                    })
                    if chunkID == "fmt " && chunkSize >= 16 {
                        if let fmt = try? handle.read(upToCount: 16), fmt.count == 16 {
                            let audioFmt = fmt.subdata(in: 0..<2).withUnsafeBytes { $0.load(as: UInt16.self).littleEndian }
                            let channels = fmt.subdata(in: 2..<4).withUnsafeBytes { $0.load(as: UInt16.self).littleEndian }
                            let rate = fmt.subdata(in: 4..<8).withUnsafeBytes { $0.load(as: UInt32.self).littleEndian }
                            let bits = fmt.subdata(in: 14..<16).withUnsafeBytes { $0.load(as: UInt16.self).littleEndian }
                            isExpectedFmt = (audioFmt == 3 && channels == 1 && Int(rate) == sampleRate && bits == 32)
                        }
                        let rem = chunkSize - 16
                        if rem > 0 { try? handle.seek(toOffset: handle.offsetInFile + UInt64(rem)) }
                    } else if chunkID == "data" {
                        if isExpectedFmt {
                            let offset = Int(handle.offsetInFile)
                            let available = max(0, min(chunkSize, fileSize - offset))
                            return (offset, available / 4)
                        }
                        break
                    } else if chunkSize > 0 {
                        try? handle.seek(toOffset: handle.offsetInFile + UInt64(chunkSize))
                    }
                    if chunkSize % 2 == 1 {
                        try? handle.seek(toOffset: handle.offsetInFile + 1)
                    }
                }
            }
        }
        return (0, fileSize / 4)
    }

    static func readFloat32Samples(url: URL, byteOffset: Int, sampleCount: Int) throws -> [Float] {
        guard sampleCount > 0 else { return [] }
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        if byteOffset > 0 {
            try handle.seek(toOffset: UInt64(byteOffset))
        }
        guard let data = try handle.read(upToCount: sampleCount * 4), data.count >= 4 else {
            return []
        }
        let count = data.count / 4
        return data.withUnsafeBytes { raw in
            Array(raw.bindMemory(to: Float.self).prefix(count))
        }
    }

    struct AudioChunk {
        let samples: [Float]
        let overlap: Bool
    }

    static func audioChunks(url: URL, byteOffset: Int, totalSamples: Int) throws -> [AudioChunk] {
        let all = try readFloat32Samples(url: url, byteOffset: byteOffset, sampleCount: totalSamples)
        return sliceSamplesIntoChunks(all)
    }

    static func sliceSamplesIntoChunks(_ all: [Float]) -> [AudioChunk] {
        let total = all.count
        var chunks: [AudioChunk] = []
        var start = 0
        var overlap = false

        while start < total {
            let remaining = total - start
            let toRead = min(25 * sampleRate, remaining)
            var end = start + toRead
            var nextOverlap = false

            if end < total && toRead > 20 * sampleRate {
                let tailStart = start + 20 * sampleRate
                let tailLen = end - tailStart
                let frameWidth = 640 // 40 ms at 16 kHz
                let frameCount = tailLen / frameWidth
                if frameCount > 0 {
                    var energies = [Float](repeating: 0, count: frameCount)
                    var minEnergy = Float.greatestFiniteMagnitude
                    var minIndex = 0
                    for f in 0..<frameCount {
                        let base = tailStart + f * frameWidth
                        var sum: Float = 0
                        for k in 0..<frameWidth {
                            let s = all[base + k]
                            sum += s * s
                        }
                        let e = sum / Float(frameWidth)
                        energies[f] = e
                        if e < minEnergy {
                            minEnergy = e
                            minIndex = f
                        }
                    }
                    let sorted = energies.sorted()
                    let median = sorted[sorted.count / 2]
                    let adaptiveQuiet = minEnergy < 0.001 && median > 0 && minEnergy < median * 0.05
                    if minEnergy < 0.0001 || adaptiveQuiet {
                        let cutOffset = 20 * sampleRate + minIndex * frameWidth + frameWidth / 2
                        end = start + cutOffset
                    } else {
                        nextOverlap = true
                    }
                }
            }

            chunks.append(AudioChunk(samples: Array(all[start..<end]), overlap: overlap))
            start = end - (nextOverlap ? sampleRate : 0)
            overlap = nextOverlap
        }

        return chunks
    }

    static func joinChunkText(previous: String, incoming: String, hasOverlap: Bool) -> String {
        var trimmed = incoming.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return previous }
        guard !previous.isEmpty else { return trimmed }

        if hasOverlap {
            let oldWords = previous.split(whereSeparator: \.isWhitespace).map(String.init)
            let newWords = trimmed.split(whereSeparator: \.isWhitespace).map(String.init)
            func norm(_ word: String) -> String {
                word.unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) }
                    .map(String.init).joined().lowercased()
            }
            let maxOverlap = min(12, min(oldWords.count, newWords.count))
            if maxOverlap >= 1 {
                for size in stride(from: maxOverlap, through: 1, by: -1) {
                    let oldTail = oldWords.suffix(size).map(norm)
                    let newHead = newWords.prefix(size).map(norm)
                    if oldTail == newHead {
                        trimmed = newWords.dropFirst(size).joined(separator: " ")
                        break
                    }
                }
            }
        }

        return trimmed.isEmpty ? previous : "\(previous) \(trimmed)"
    }
}
