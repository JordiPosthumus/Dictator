import Foundation

internal struct StargateRemoteModel: Codable, Equatable, Identifiable, Sendable {
    let id: String
    let root: String?
    let ownedBy: String?
    let contextLength: Int?
    let isAliasOf: String?

    var isLiteModel: Bool {
        let lower = id.lowercased()
        return lower.contains("-lite") || lower.hasSuffix("lite")
    }

    var isPoolRouter: Bool {
        id.caseInsensitiveCompare("PoolModel") == .orderedSame
    }

    var pickerLabel: String {
        if isPoolRouter { return "\(id) (Pool Router)" }
        if isLiteModel { return "\(id) (Lite)" }
        if let aliasTarget = isAliasOf { return "\(id) (alias → \(aliasTarget))" }
        return id
    }
}

internal enum StargateStreamPhase: Equatable, Sendable {
    case connecting
    case thinking
    case writing
}

internal struct StargateStreamUpdate: Equatable, Sendable {
    let phase: StargateStreamPhase
    let respondedModel: String
    let nodeHeader: String?
    let note: String
    let partialUpgradedText: String
    let reasoningTrace: String
    let tokensPerSecond: Double
}

internal struct StargateCompletionResult: Equatable, Sendable {
    let requestedModel: String
    let respondedModel: String
    let nodeHeader: String?
    let note: String
    let upgradedText: String
    let isNoChange: Bool
    let reasoningTrace: String
    let latencySeconds: TimeInterval
    let tokensPerSecond: Double
    let promptTokens: Int
    let cachedPromptTokens: Int
    let usedVisionSnapshot: Bool
}

internal enum StargateError: LocalizedError, Equatable {
    case invalidBaseURL(String)
    case insecureRemoteHTTP(String)
    case httpStatus(Int, String)
    case emptyResponse

    var errorDescription: String? {
        switch self {
        case .invalidBaseURL(let url):
            return "Invalid Stargate URL: \(url)"
        case .insecureRemoteHTTP(let host):
            return "HTTPS is required for non-local endpoint '\(host)'"
        case .httpStatus(let code, let body):
            let scrubbed = SecretScrubber.scrub(body.trimmingCharacters(in: .whitespacesAndNewlines))
            return scrubbed.isEmpty ? "Stargate returned HTTP \(code)" : "Stargate HTTP \(code): \(scrubbed.prefix(140))"
        case .emptyResponse:
            return "Stargate returned an empty response"
        }
    }
}

internal enum StargateEndpointPreset: String, CaseIterable, Identifiable, Sendable {
    case localStargate = "http://127.0.0.1:30000/v1"
    case localOllama = "http://127.0.0.1:11434/v1"
    case localLMStudio = "http://127.0.0.1:1234/v1"
    case localMLX = "http://127.0.0.1:8080/v1"
    case openRouter = "https://openrouter.ai/api/v1"
    case openAI = "https://api.openai.com/v1"

    var id: String { rawValue }

    var label: String {
        switch self {
        case .localStargate: return "Local Stargate / vLLM (127.0.0.1:30000)"
        case .localOllama: return "Local Ollama (127.0.0.1:11434)"
        case .localLMStudio: return "Local LM Studio (127.0.0.1:1234)"
        case .localMLX: return "Local mlx_lm.server (127.0.0.1:8080)"
        case .openRouter: return "OpenRouter (HTTPS + API Key)"
        case .openAI: return "OpenAI (HTTPS + API Key)"
        }
    }
}

internal struct StargateService: Sendable {
    private static let sessionAffinityID = "dictator-\(UUID().uuidString.prefix(8))"
    /// Long reasoning must not be cut off by a short idle or resource deadline. This ceiling is
    /// effectively unbounded (about 68 years) while still giving URLSession a finite interval.
    /// Generation length itself is left to the model/server (no max_tokens cap).
    static let unboundedRequestTimeout: TimeInterval = TimeInterval(Int32.max)
    private static let unboundedSession: URLSession = {
        let configuration = URLSessionConfiguration.default
        configuration.timeoutIntervalForRequest = unboundedRequestTimeout
        configuration.timeoutIntervalForResource = unboundedRequestTimeout
        return URLSession(configuration: configuration)
    }()
    var session: URLSession = StargateService.unboundedSession

    static func isTransientConnectionOffline(_ error: Error) -> Bool {
        let nsError = error as NSError
        guard nsError.domain == NSURLErrorDomain else { return false }
        let offlineCodes: Set<Int> = [
            NSURLErrorCannotConnectToHost,
            NSURLErrorCannotFindHost,
            NSURLErrorNotConnectedToInternet,
            NSURLErrorNetworkConnectionLost,
            NSURLErrorDNSLookupFailed
        ]
        return offlineCodes.contains(nsError.code)
    }

    static func applyAuthorizationHeader(to request: inout URLRequest, apiKey: String?) {
        guard let trimmed = apiKey?.trimmingCharacters(in: .whitespacesAndNewlines),
              !trimmed.isEmpty else {
            return
        }
        request.setValue("Bearer \(trimmed)", forHTTPHeaderField: "Authorization")
    }

    // MARK: - Model Discovery

    func fetchModels(
        baseURL: String,
        apiKey: String? = StargateKeychain.loadAPIKey()
    ) async throws -> [StargateRemoteModel] {
        let endpoint = try Self.makeURL(baseURL: baseURL, path: "models")
        var request = URLRequest(url: endpoint)
        request.httpMethod = "GET"
        request.timeoutInterval = 4.0
        Self.applyAuthorizationHeader(to: &request, apiKey: apiKey)

        let (data, response) = try await session.data(for: request)
        if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            let body = String(data: data, encoding: .utf8) ?? ""
            throw StargateError.httpStatus(http.statusCode, body)
        }
        return try Self.decodeModelsResponse(data)
    }

    static func decodeModelsResponse(_ data: Data) throws -> [StargateRemoteModel] {
        struct RawList: Decodable {
            struct Item: Decodable {
                let id: String
                let root: String?
                let owned_by: String?
                let context_length: Int?
                let max_model_len: Int?
            }
            let data: [Item]
        }
        let decoded = try JSONDecoder().decode(RawList.self, from: data)

        var canonicalByRoot: [String: String] = [:]
        for item in decoded.data {
            guard let root = item.root, !root.isEmpty, !isThinkingTierVariant(item.id) else { continue }
            if let existing = canonicalByRoot[root] {
                if preferredCanonicalRank(item.id) < preferredCanonicalRank(existing) {
                    canonicalByRoot[root] = item.id
                }
            } else {
                canonicalByRoot[root] = item.id
            }
        }

        let mapped: [StargateRemoteModel] = decoded.data.map { item in
            var aliasOf: String? = nil
            if let root = item.root,
               let canonical = canonicalByRoot[root],
               canonical != item.id,
               !isThinkingTierVariant(item.id) {
                aliasOf = canonical
            }
            return StargateRemoteModel(
                id: item.id,
                root: item.root,
                ownedBy: item.owned_by,
                contextLength: item.context_length ?? item.max_model_len,
                isAliasOf: aliasOf
            )
        }

        return mapped.sorted { modelSortRank($0) < modelSortRank($1) }
    }

    static func distinctHeavyModels(from models: [StargateRemoteModel]) -> [String] {
        let filtered = models.filter { !$0.isLiteModel && !$0.isPoolRouter && $0.isAliasOf == nil }
        if !filtered.isEmpty { return filtered.map(\.id) }
        let nonLite = models.filter { !$0.isLiteModel }
        return nonLite.isEmpty ? [AppDefaults.defaultStargateModel] : nonLite.map(\.id)
    }

    private static func isThinkingTierVariant(_ id: String) -> Bool {
        let lower = id.lowercased()
        return lower.hasSuffix("-lite") || lower.hasSuffix("-ultra")
    }

    private static func preferredCanonicalRank(_ id: String) -> Int {
        let slashPenalty = id.contains("/") ? 100 : 0
        let camelBonus = id.contains(where: { $0.isUppercase }) ? -10 : 0
        return slashPenalty + camelBonus + id.count
    }

    private static func modelSortRank(_ m: StargateRemoteModel) -> (Int, String) {
        if m.isLiteModel { return (4, m.id) }
        if m.isAliasOf != nil { return (3, m.id) }
        if m.isPoolRouter { return (2, m.id) }
        if m.id == "deepseek-v4.1-flash" { return (0, "0_\(m.id)") }
        if m.id == "NemoChonkFlash" { return (0, "1_\(m.id)") }
        return (1, m.id)
    }

    // MARK: - Streaming Multimodal + KV-Cache-Aware Chat Completion

    func streamCoAuthor(
        baseURL: String,
        model: String,
        payload: StargatePromptPayload,
        windowSnapshot: ActiveWindowSnapshot? = nil,
        apiKey: String? = StargateKeychain.loadAPIKey(),
        onUpdate: @escaping @Sendable (StargateStreamUpdate) async -> Void
    ) async throws -> StargateCompletionResult {
        if let snapshot = windowSnapshot {
            do {
                return try await performStreamRequest(
                    baseURL: baseURL,
                    model: model,
                    payload: payload,
                    windowSnapshot: snapshot,
                    apiKey: apiKey,
                    onUpdate: onUpdate
                )
            } catch StargateError.httpStatus(let code, _) where code == 400 || code == 415 || code == 422 {
                // Automatic silent fallback to text-only if an endpoint/model does not accept `image_url`.
                return try await performStreamRequest(
                    baseURL: baseURL,
                    model: model,
                    payload: payload,
                    windowSnapshot: nil,
                    apiKey: apiKey,
                    onUpdate: onUpdate
                )
            }
        }
        return try await performStreamRequest(
            baseURL: baseURL,
            model: model,
            payload: payload,
            windowSnapshot: nil,
            apiKey: apiKey,
            onUpdate: onUpdate
        )
    }

    private func performStreamRequest(
        baseURL: String,
        model: String,
        payload: StargatePromptPayload,
        windowSnapshot: ActiveWindowSnapshot?,
        apiKey: String?,
        onUpdate: @escaping @Sendable (StargateStreamUpdate) async -> Void
    ) async throws -> StargateCompletionResult {
        let endpoint = try Self.makeURL(baseURL: baseURL, path: "chat/completions")
        let startedAt = CFAbsoluteTimeGetCurrent()

        let request = Self.makeStreamingRequest(
            endpoint: endpoint,
            model: model,
            payload: payload,
            windowSnapshot: windowSnapshot,
            apiKey: apiKey,
            affinityID: Self.sessionAffinityID
        )

        let (bytes, response) = try await session.bytes(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw StargateError.emptyResponse
        }
        let nodeHeader = http.value(forHTTPHeaderField: "x-ds4-node")

        if !(200..<300).contains(http.statusCode) {
            var errorData = Data()
            for try await b in bytes {
                errorData.append(b)
                if errorData.count >= 1024 { break }
            }
            let errText = String(data: errorData, encoding: .utf8) ?? ""
            throw StargateError.httpStatus(http.statusCode, errText)
        }

        let contentType = (http.value(forHTTPHeaderField: "Content-Type") ?? "").lowercased()
        if !contentType.contains("event-stream") {
            var fullData = Data()
            for try await b in bytes { fullData.append(b) }
            let elapsed = max(0.01, CFAbsoluteTimeGetCurrent() - startedAt)
            return try Self.decodeNonStreamingCompletion(
                fullData,
                requestedModel: model,
                nodeHeader: nodeHeader,
                latencySeconds: elapsed,
                usedVisionSnapshot: windowSnapshot != nil
            )
        }

        var respondedModel = model
        var rawContent = ""
        var rawReasoning = ""
        var chunkTokenCount = 0
        var firstDeltaTime: CFAbsoluteTime?
        var promptTokens = 0
        var cachedPromptTokens = 0
        var completionTokensFromUsage = 0
        var lastEmitTime: CFAbsoluteTime = 0

        for try await line in bytes.lines {
            try Task.checkCancellation()
            let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
            guard trimmed.hasPrefix("data:") else { continue }
            let payloadStr = trimmed.dropFirst(5).trimmingCharacters(in: .whitespaces)
            if payloadStr == "[DONE]" { break }
            guard let jsonData = payloadStr.data(using: .utf8),
                  let chunk = try? JSONDecoder().decode(StreamChunk.self, from: jsonData) else {
                continue
            }

            if let chunkModel = chunk.model, !chunkModel.isEmpty {
                respondedModel = chunkModel
            }
            if let usage = chunk.usage {
                promptTokens = usage.prompt_tokens ?? promptTokens
                cachedPromptTokens = usage.prompt_tokens_details?.cached_tokens ?? cachedPromptTokens
                completionTokensFromUsage = usage.completion_tokens ?? completionTokensFromUsage
            }
            if let delta = chunk.choices.first?.delta {
                var sawToken = false
                if let r = delta.reasoning_content ?? delta.reasoning, !r.isEmpty {
                    rawReasoning.append(r)
                    sawToken = true
                }
                if let c = delta.content, !c.isEmpty {
                    rawContent.append(c)
                    sawToken = true
                }
                if sawToken {
                    chunkTokenCount += 1
                    if firstDeltaTime == nil {
                        firstDeltaTime = CFAbsoluteTimeGetCurrent()
                    }
                }
            }

            let now = CFAbsoluteTimeGetCurrent()
            if now - lastEmitTime >= (1.0 / 30.0) {
                lastEmitTime = now
                let parsed = StargateContextOrganizer.parseModelOutput(rawContent)
                let phase: StargateStreamPhase = rawContent.isEmpty ? .thinking : .writing
                let genDuration = firstDeltaTime.map { max(0.08, now - $0) } ?? max(0.08, now - startedAt)
                let tokPerSec = Double(chunkTokenCount) / genDuration
                await onUpdate(
                    StargateStreamUpdate(
                        phase: phase,
                        respondedModel: respondedModel,
                        nodeHeader: nodeHeader,
                        note: parsed.note,
                        partialUpgradedText: StargateOutputPunctuation.sanitizing(parsed.upgradedText),
                        reasoningTrace: rawReasoning,
                        tokensPerSecond: tokPerSec
                    )
                )
            }
        }

        let now = CFAbsoluteTimeGetCurrent()
        let elapsed = max(0.01, now - startedAt)
        let genDuration = firstDeltaTime.map { max(0.05, now - $0) } ?? elapsed
        let totalGenTokens = completionTokensFromUsage > 0 ? completionTokensFromUsage : chunkTokenCount
        let finalTokPerSec = Double(totalGenTokens) / genDuration

        let parsed = StargateContextOrganizer.parseModelOutput(rawContent)
        if !parsed.isNoChange && parsed.upgradedText.isEmpty {
            throw StargateError.emptyResponse
        }

        return StargateCompletionResult(
            requestedModel: model,
            respondedModel: respondedModel,
            nodeHeader: nodeHeader,
            note: parsed.note.isEmpty ? "Co-authored upgrade" : parsed.note,
            upgradedText: StargateOutputPunctuation.sanitizing(parsed.upgradedText, isFinal: true),
            isNoChange: parsed.isNoChange,
            reasoningTrace: rawReasoning.trimmingCharacters(in: .whitespacesAndNewlines),
            latencySeconds: elapsed,
            tokensPerSecond: finalTokPerSec,
            promptTokens: promptTokens,
            cachedPromptTokens: cachedPromptTokens,
            usedVisionSnapshot: windowSnapshot != nil
        )
    }

    static func encodeChatRequestJSON(
        model: String,
        payload: StargatePromptPayload,
        windowSnapshot: ActiveWindowSnapshot?
    ) -> Data {
        let userContent: Any
        if let snapshot = windowSnapshot {
            userContent = [
                ["type": "text", "text": payload.userPrompt],
                ["type": "image_url", "image_url": ["url": snapshot.dataURI]]
            ]
        } else {
            userContent = payload.userPrompt
        }

        let root: [String: Any] = [
            "model": model,
            "messages": [
                ["role": "system", "content": payload.systemPrompt],
                ["role": "user", "content": userContent]
            ],
            "stream": true,
            "stream_options": ["include_usage": true],
            "temperature": 0.35
        ]
        return (try? JSONSerialization.data(withJSONObject: root, options: [.withoutEscapingSlashes])) ?? Data()
    }

    static func makeStreamingRequest(
        endpoint: URL,
        model: String,
        payload: StargatePromptPayload,
        windowSnapshot: ActiveWindowSnapshot?,
        apiKey: String?,
        affinityID: String
    ) -> URLRequest {
        var request = URLRequest(url: endpoint)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("text/event-stream", forHTTPHeaderField: "Accept")
        request.setValue(affinityID, forHTTPHeaderField: "x-ds4-affinity")
        applyAuthorizationHeader(to: &request, apiKey: apiKey)
        request.timeoutInterval = unboundedRequestTimeout
        request.httpBody = encodeChatRequestJSON(
            model: model,
            payload: payload,
            windowSnapshot: windowSnapshot
        )
        return request
    }

    static func decodeNonStreamingCompletion(
        _ data: Data,
        requestedModel: String,
        nodeHeader: String?,
        latencySeconds: TimeInterval,
        usedVisionSnapshot: Bool = false
    ) throws -> StargateCompletionResult {
        struct NonStreamResponse: Decodable {
            struct Choice: Decodable {
                struct Message: Decodable {
                    let content: String?
                    let reasoning: String?
                    let reasoning_content: String?
                }
                let message: Message
            }
            struct Usage: Decodable {
                struct Details: Decodable {
                    let cached_tokens: Int?
                }
                let prompt_tokens: Int?
                let completion_tokens: Int?
                let prompt_tokens_details: Details?
            }
            let model: String?
            let choices: [Choice]
            let usage: Usage?
        }

        let decoded = try JSONDecoder().decode(NonStreamResponse.self, from: data)
        let responded = (decoded.model?.isEmpty == false) ? decoded.model! : requestedModel
        guard let msg = decoded.choices.first?.message else {
            throw StargateError.emptyResponse
        }
        let rawContent = msg.content ?? ""
        let reasoning = (msg.reasoning_content ?? msg.reasoning ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let parsed = StargateContextOrganizer.parseModelOutput(rawContent)
        if !parsed.isNoChange && parsed.upgradedText.isEmpty {
            throw StargateError.emptyResponse
        }
        let compTok = decoded.usage?.completion_tokens ?? 0
        let tokPerSec = latencySeconds > 0 ? Double(compTok) / latencySeconds : 0

        return StargateCompletionResult(
            requestedModel: requestedModel,
            respondedModel: responded,
            nodeHeader: nodeHeader,
            note: parsed.note.isEmpty ? "Co-authored upgrade" : parsed.note,
            upgradedText: StargateOutputPunctuation.sanitizing(parsed.upgradedText, isFinal: true),
            isNoChange: parsed.isNoChange,
            reasoningTrace: reasoning,
            latencySeconds: latencySeconds,
            tokensPerSecond: tokPerSec,
            promptTokens: decoded.usage?.prompt_tokens ?? 0,
            cachedPromptTokens: decoded.usage?.prompt_tokens_details?.cached_tokens ?? 0,
            usedVisionSnapshot: usedVisionSnapshot
        )
    }

    // MARK: - Transport Guard & SSE Types

    private struct StreamChunk: Decodable {
        struct Choice: Decodable {
            struct Delta: Decodable {
                let content: String?
                let reasoning: String?
                let reasoning_content: String?
            }
            let delta: Delta
        }
        struct Usage: Decodable {
            struct Details: Decodable {
                let cached_tokens: Int?
            }
            let prompt_tokens: Int?
            let completion_tokens: Int?
            let prompt_tokens_details: Details?
        }
        let model: String?
        let choices: [Choice]
        let usage: Usage?
    }

    static func makeURL(baseURL: String, path: String) throws -> URL {
        var cleaned = baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        if cleaned.isEmpty { cleaned = AppDefaults.defaultStargateBaseURL }
        while cleaned.hasSuffix("/") { cleaned.removeLast() }
        guard let url = URL(string: "\(cleaned)/\(path)"),
              let scheme = url.scheme?.lowercased(),
              scheme == "http" || scheme == "https",
              let host = url.host?.lowercased(), !host.isEmpty else {
            throw StargateError.invalidBaseURL(baseURL)
        }
        if scheme == "http" && !isLocalOrPrivateLANHost(host) {
            throw StargateError.insecureRemoteHTTP(host)
        }
        return url
    }

    static func isLocalOrPrivateLANHost(_ host: String) -> Bool {
        if host == "localhost" || host == "127.0.0.1" || host == "::1" || host == "[::1]" || host.hasSuffix(".local") {
            return true
        }
        if host.hasPrefix("192.168.") || host.hasPrefix("10.") || host.hasPrefix("100.") {
            return true
        }
        if host.hasPrefix("172.") {
            let parts = host.split(separator: ".")
            if parts.count >= 2, let second = Int(parts[1]), (16...31).contains(second) {
                return true
            }
        }
        return false
    }
}
