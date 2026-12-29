import XCTest
import Foundation
@testable import Dictator

final class NativeParakeetTests: XCTestCase {
    func testPreprocessConfigDefaultsPreemphWhenOmittedAndHonorsExplicitNull() throws {
        let omittedJSON = """
        {
          "sample_rate": 16000,
          "normalize": "per_feature",
          "window_size": 0.025,
          "window_stride": 0.01,
          "window": "hann",
          "features": 128,
          "n_fft": 512
        }
        """.data(using: .utf8)!
        let omitted = try JSONDecoder().decode(ParakeetPreprocessConfig.self, from: omittedJSON)
        XCTAssertEqual(omitted.preemph, 0.97)
        XCTAssertEqual(omitted.magPower, 2.0)
        XCTAssertEqual(omitted.winLength, 400)
        XCTAssertEqual(omitted.hopLength, 160)

        let nullJSON = """
        {
          "sample_rate": 16000,
          "preemph": null,
          "mag_power": 1.0
        }
        """.data(using: .utf8)!
        let explicitNull = try JSONDecoder().decode(ParakeetPreprocessConfig.self, from: nullJSON)
        XCTAssertNil(explicitNull.preemph)
        XCTAssertEqual(explicitNull.magPower, 1.0)
    }

    func testSlaneyMelFilterbankMatchesLibrosaAnchors() {
        // librosa.hz_to_mel(60) == 0.9, librosa.hz_to_mel(1000) == 15.0, librosa.mel_to_hz(3) == 200.0
        XCTAssertEqual(SlaneyMelFilterbank.hzToMel(60.0), 0.9, accuracy: 1e-9)
        XCTAssertEqual(SlaneyMelFilterbank.hzToMel(1000.0), 15.0, accuracy: 1e-9)
        XCTAssertEqual(SlaneyMelFilterbank.melToHz(3.0), 200.0, accuracy: 1e-9)
        XCTAssertEqual(SlaneyMelFilterbank.melToHz(SlaneyMelFilterbank.hzToMel(4200.0)), 4200.0, accuracy: 1e-7)

        let fb = SlaneyMelFilterbank.build(sampleRate: 16_000, nFFT: 512, nMels: 128)
        XCTAssertEqual(fb.count, 128 * 257)
        XCTAssertTrue(fb.allSatisfy { $0 >= 0 && $0.isFinite })

        // Every mel filter must have positive response
        for m in 0..<128 {
            let row = fb[(m * 257)..<((m + 1) * 257)]
            XCTAssertGreaterThan(row.max() ?? 0, 0, "Mel channel \(m) should be non-empty")
        }

        let hann = SlaneyMelFilterbank.periodicWindow(kind: "hann", winLength: 400, nFFT: 512)
        XCTAssertEqual(hann.count, 512)
        XCTAssertEqual(hann[0], 0.0, accuracy: 1e-6)
        XCTAssertEqual(hann[200], 1.0, accuracy: 1e-6) // Midpoint of periodic 400-pt Hann
        XCTAssertTrue(hann[400..<512].allSatisfy { $0 == 0 }, "Trailing 112 samples must be zero-padded")
    }

    func testStrictTailAnchorMergeSplicesCommittedPrefixAndTailCleanly() {
        let committed: [ParakeetAlignedToken] = [
            ParakeetAlignedToken(id: 10, text: " Hello", start: 0.2, duration: 0.3),
            ParakeetAlignedToken(id: 11, text: " from", start: 0.6, duration: 0.3),
            ParakeetAlignedToken(id: 12, text: " Scribe", start: 5.8, duration: 0.3),
            ParakeetAlignedToken(id: 13, text: "Kitt", start: 6.1, duration: 0.3),
            ParakeetAlignedToken(id: 14, text: " draft", start: 6.5, duration: 0.3)
        ]
        let tailPass: [ParakeetAlignedToken] = [
            ParakeetAlignedToken(id: 12, text: " Scribe", start: 5.82, duration: 0.3),
            ParakeetAlignedToken(id: 13, text: "Kitt", start: 6.12, duration: 0.3),
            ParakeetAlignedToken(id: 15, text: " native", start: 6.55, duration: 0.3),
            ParakeetAlignedToken(id: 16, text: " Metal.", start: 6.90, duration: 0.3)
        ]

        let merged = ParakeetInferenceEngine.tryStrictAnchorMerge(
            previous: committed,
            incoming: tailPass,
            windowStart: 5.5
        )
        XCTAssertNotNil(merged)
        XCTAssertEqual(ParakeetTDTModel.tokensToText(merged ?? []), "Hello from ScribeKitt native Metal.")
    }

    func testStrictTailAnchorMergeRejectsUnanchoredOverlapForSafeFullPassFallback() {
        let committed = [
            ParakeetAlignedToken(id: 1, text: " One", start: 0.2, duration: 0.3),
            ParakeetAlignedToken(id: 2, text: " two", start: 6.0, duration: 0.3)
        ]
        let unalignedTail = [
            ParakeetAlignedToken(id: 99, text: " completely", start: 6.1, duration: 0.3),
            ParakeetAlignedToken(id: 100, text: " different", start: 6.5, duration: 0.3)
        ]

        XCTAssertNil(
            ParakeetInferenceEngine.tryStrictAnchorMerge(
                previous: committed,
                incoming: unalignedTail,
                windowStart: 5.5
            )
        )
    }

    func testPCMSliceParsesDirectFloat32WAVAndRawPCM() throws {
        let wavURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("native_slice_\(UUID().uuidString).wav")
        defer { try? FileManager.default.removeItem(at: wavURL) }

        let writer = try Float32WAVWriter(url: wavURL)
        let samples = [Float](repeating: 0.25, count: 3_200)
        try samples.withUnsafeBytes { try writer.append(Data($0)) }
        writer.finish()

        let (offset, count) = try ParakeetInferenceEngine.pcmSlice(url: wavURL)
        XCTAssertEqual(offset, 44)
        XCTAssertEqual(count, 3_200)

        let readBack = try ParakeetInferenceEngine.readFloat32Samples(url: wavURL, byteOffset: offset, sampleCount: count)
        XCTAssertEqual(readBack.count, 3_200)
        XCTAssertEqual(readBack.first, 0.25)
    }

    func testNativeSTTServerOriginRulesAndTokenCreation() throws {
        XCTAssertTrue(NativeSTTServer.isValidOriginRule("http://127.0.0.1:*"))
        XCTAssertTrue(NativeSTTServer.isValidOriginRule("http://localhost:*"))
        XCTAssertTrue(NativeSTTServer.isValidOriginRule("http://127.0.0.1:3000"))
        XCTAssertTrue(NativeSTTServer.isValidOriginRule("http://localhost:8080"))
        XCTAssertFalse(NativeSTTServer.isValidOriginRule("https://evil.example.com"))
        XCTAssertFalse(NativeSTTServer.isValidOriginRule("http://0.0.0.0:8000"))

        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("NativeSTTToken-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }
        let tokenURL = tempDir.appendingPathComponent("stt_server.token")
        let token1 = try NativeSTTServer.ensureTokenFile(at: tokenURL)
        XCTAssertGreaterThanOrEqual(token1.count, 32)
        let token2 = try NativeSTTServer.ensureTokenFile(at: tokenURL)
        XCTAssertEqual(token1, token2, "Existing token must be preserved across restarts")
    }

    func testRealGPUModelParityWhenRequested() async throws {
        let env = ProcessInfo.processInfo.environment
        guard env["SCRIBE_RUN_GPU_PARITY"] == "1",
              let audioPath = env["SCRIBE_TEST_WAV"] else {
            throw XCTSkip("Set SCRIBE_RUN_GPU_PARITY=1 and SCRIBE_TEST_WAV to run Metal GPU verification")
        }

        let engine = ParakeetInferenceEngine()
        let t0 = ContinuousClock.now
        try await engine.warmup(repo: ParakeetModel.v2English.rawValue)
        let loadElapsed = t0.duration(to: ContinuousClock.now)

        let t1 = ContinuousClock.now
        let rawTranscript = try await engine.transcribe(repo: ParakeetModel.v2English.rawValue, pcmPath: audioPath)
        let inferElapsed = t1.duration(to: ContinuousClock.now)

        let t2 = ContinuousClock.now
        let secondTranscript = try await engine.transcribe(repo: ParakeetModel.v2English.rawValue, pcmPath: audioPath)
        let secondElapsed = t2.duration(to: ContinuousClock.now)
        XCTAssertEqual(rawTranscript, secondTranscript)
        let normalized = SpokenNumberNormalizer.normalize(rawTranscript)

        let loadMs = Double(loadElapsed.components.seconds) * 1000.0 + Double(loadElapsed.components.attoseconds) / 1e15
        let inferMs = Double(inferElapsed.components.seconds) * 1000.0 + Double(inferElapsed.components.attoseconds) / 1e15
        let warm2Ms = Double(secondElapsed.components.seconds) * 1000.0 + Double(secondElapsed.components.attoseconds) / 1e15
        print("NATIVE_MLX_WARMUP_MS=\(String(format: "%.1f", loadMs))")
        print("NATIVE_MLX_INFER1_MS=\(String(format: "%.1f", inferMs))")
        print("NATIVE_MLX_INFER2_MS=\(String(format: "%.1f", warm2Ms))")
        print("NATIVE_MLX_RAW=\(rawTranscript)")
        print("NATIVE_MLX_ITN=\(normalized)")

        XCTAssertFalse(rawTranscript.isEmpty)
        if let expected = env["SCRIBE_EXPECTED_RAW"], !expected.isEmpty {
            XCTAssertEqual(rawTranscript, expected)
        }
    }
}
