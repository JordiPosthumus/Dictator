import Foundation
import os.log

internal enum MLDaemonError: Error, LocalizedError {
    case daemonUnavailable(String)
    case invalidResponse(String)
    case remoteError(String)

    var errorDescription: String? {
        switch self {
        case .daemonUnavailable(let reason):
            return "Speech engine unavailable: \(reason)"
        case .invalidResponse(let reason):
            return "Invalid response from speech engine: \(reason)"
        case .remoteError(let message):
            return "Speech engine error: \(message)"
        }
    }
}

/// Zero-Python in-process coordinator bridging ScribeKitt's dictation, live preview,
/// and localhost HTTP STT API directly to `ParakeetInferenceEngine` and `NativeSTTServer`.
internal actor MLDaemonManager {
    static let shared = MLDaemonManager()

    private let logger = Logger(subsystem: "com.audiowhisper.app", category: "MLDaemon")
    private let engine: ParakeetInferenceEngine
    private let sttServer: NativeSTTServer

    #if DEBUG
    private var testResponder: ((String, [String: Any]) throws -> Any)?
    #endif

    init(
        engine: ParakeetInferenceEngine = .shared,
        sttServer: NativeSTTServer = .shared
    ) {
        self.engine = engine
        self.sttServer = sttServer
    }

    // MARK: - Public API

    typealias STTStatus = NativeSTTServer.Status

    struct PreviewResult: Decodable, Equatable, Sendable {
        let active: Bool
        let stable: String
        let draft: String
    }

    func configureSTT(enabled: Bool, port: Int, origins: [String]) async throws -> STTStatus {
        #if DEBUG
        if testResponder != nil {
            return try decodeTestResponse(method: "stt_configure", params: [
                "enabled": enabled, "port": port, "origins": origins
            ])
        }
        #endif
        return try await sttServer.configure(enabled: enabled, port: port, origins: origins)
    }

    func sttStatus() async throws -> STTStatus {
        #if DEBUG
        if testResponder != nil {
            return try decodeTestResponse(method: "stt_status", params: [:])
        }
        #endif
        return await sttServer.status()
    }

    func setRecordingActive(_ active: Bool) async {
        #if DEBUG
        if testResponder != nil {
            struct Result: Decodable { let success: Bool }
            let _: Result? = try? decodeTestResponse(method: "recording_state", params: ["active": active])
            return
        }
        #endif
        await engine.setRecordingActive(active)
    }

    func prepareRuntime() async throws {
        #if DEBUG
        if testResponder != nil {
            struct Result: Decodable { let pong: Bool }
            let result: Result = try decodeTestResponse(method: "ping", params: [:])
            guard result.pong else { throw MLDaemonError.daemonUnavailable("Runtime did not respond") }
            return
        }
        #endif
        guard Arch.isAppleSilicon else {
            throw MLDaemonError.daemonUnavailable("Apple Silicon required")
        }
    }

    func prepareModel() async throws {
        #if DEBUG
        if testResponder != nil {
            struct Result: Decodable { let success: Bool }
            let result: Result = try decodeTestResponse(method: "prepare_model", params: [:])
            guard result.success else { throw MLDaemonError.remoteError("Model setup did not finish") }
            return
        }
        #endif
        try await engine.prepareDefaultModel()
    }

    func verifySetup() async throws {
        #if DEBUG
        if testResponder != nil {
            struct Result: Decodable { let success: Bool }
            let result: Result = try decodeTestResponse(method: "verify_setup", params: [:])
            guard result.success else { throw MLDaemonError.remoteError("Offline model verification failed") }
            return
        }
        #endif
        try await engine.verifySetup()
    }

    func startPreview(sessionID: UUID) async throws {
        let repo = ParakeetModel.selected().repoPath
        #if DEBUG
        if testResponder != nil {
            struct Result: Decodable { let success: Bool }
            let result: Result = try decodeTestResponse(method: "preview_start", params: [
                "session_id": sessionID.uuidString, "repo": repo
            ])
            guard result.success else { throw MLDaemonError.remoteError("Preview could not start") }
            return
        }
        #endif
        do {
            try await engine.startPreview(sessionID: sessionID, repo: repo)
        } catch {
            throw MLDaemonError.remoteError(error.localizedDescription)
        }
    }

    func appendPreview(sessionID: UUID, sequence: Int, pcm: Data) async throws -> PreviewResult {
        #if DEBUG
        if testResponder != nil {
            return try decodeTestResponse(method: "preview_audio", params: [
                "session_id": sessionID.uuidString,
                "sequence": sequence,
                "audio_b64": pcm.base64EncodedString()
            ])
        }
        #endif
        do {
            let output = try await engine.appendPreview(sessionID: sessionID, sequence: sequence, pcmData: pcm)
            return PreviewResult(active: output.active, stable: output.stable, draft: output.draft)
        } catch {
            throw MLDaemonError.remoteError(error.localizedDescription)
        }
    }

    func endPreview(sessionID: UUID) async {
        #if DEBUG
        if testResponder != nil {
            struct Result: Decodable { let success: Bool }
            let _: Result? = try? decodeTestResponse(method: "preview_end", params: ["session_id": sessionID.uuidString])
            return
        }
        #endif
        await engine.endPreview(sessionID: sessionID)
    }

    func transcribe(repo: String, pcmPath: String) async throws -> String {
        #if DEBUG
        if testResponder != nil {
            struct TranscribeResult: Decodable { let success: Bool; let text: String; let error: String? }
            let result: TranscribeResult = try decodeTestResponse(
                method: "transcribe",
                params: ["repo": repo, "pcm_path": pcmPath]
            )
            guard result.success else { throw MLDaemonError.remoteError(result.error ?? "Transcription failed") }
            return result.text
        }
        #endif
        do {
            return try await engine.transcribe(repo: repo, pcmPath: pcmPath)
        } catch {
            throw MLDaemonError.remoteError(error.localizedDescription)
        }
    }

    func warmup(type: String, repo: String) async throws {
        #if DEBUG
        if testResponder != nil {
            struct WarmupResult: Decodable { let success: Bool; let error: String? }
            let result: WarmupResult = try decodeTestResponse(method: "warmup", params: ["type": type, "repo": repo])
            guard result.success else { throw MLDaemonError.remoteError(result.error ?? "Warmup failed") }
            return
        }
        #endif
        guard type == "parakeet" else {
            throw MLDaemonError.invalidResponse("Unknown warmup type: \(type)")
        }
        do {
            try await engine.warmup(repo: repo)
        } catch {
            throw MLDaemonError.remoteError(error.localizedDescription)
        }
    }

    func ping() async -> Bool {
        #if DEBUG
        if testResponder != nil {
            struct PingResult: Decodable { let pong: Bool }
            return (try? decodeTestResponse(method: "ping", params: [:]) as PingResult)?.pong ?? false
        }
        #endif
        return true
    }

    func shutdown() async {
        await sttServer.stop()
        await engine.unloadModel()
    }

    func allowRestart() {}

    #if DEBUG
    func setTestResponder(_ responder: ((String, [String: Any]) throws -> Any)?) {
        self.testResponder = responder
    }

    func resetForTesting() async {
        self.testResponder = nil
        await sttServer.stop()
    }

    private func decodeTestResponse<Response: Decodable>(
        method: String,
        params: [String: Any]
    ) throws -> Response {
        guard let responder = testResponder else {
            throw MLDaemonError.daemonUnavailable("No test responder")
        }
        let payload = try responder(method, params)
        guard JSONSerialization.isValidJSONObject(payload) else {
            throw MLDaemonError.invalidResponse("Non-JSON response object")
        }
        let data = try JSONSerialization.data(withJSONObject: payload)
        do {
            return try JSONDecoder().decode(Response.self, from: data)
        } catch {
            throw MLDaemonError.invalidResponse(error.localizedDescription)
        }
    }
    #endif
}
