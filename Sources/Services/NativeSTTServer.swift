import Darwin
import Foundation
import Security
import os.log

/// Pure-Swift loopback (`127.0.0.1`) OpenAI-compatible HTTP STT server replacing `stt_server.py` + `PyAV`.
/// Uses CoreAudio `ExtAudioFile` (`loadAudio`) for hardware-assisted container decoding and shares
/// the in-process `ParakeetInferenceEngine` while yielding automatically to active dictation.
internal actor NativeSTTServer {
    static let shared = NativeSTTServer()

    static let modelID = "parakeet-tdt-0.6b-v2"
    static let maxBodyBytes = 100 * 1024 * 1024
    static let maxJobs = 4
    static let maxClients = 128

    struct Status: Sendable, Decodable, Equatable {
        let running: Bool
        let port: Int?
        let token_path: String
        let error: String?
    }

    private struct HTTPErrorResponse: Error {
        let status: Int
        let message: String
        let code: String?

        init(_ status: Int, _ message: String, code: String? = nil) {
            self.status = status
            self.message = message
            self.code = code
        }
    }

    private let logger = Logger(subsystem: AppBrand.bundleIdentifier, category: "NativeSTTServer")
    private let supportDir: URL
    private let engine: ParakeetInferenceEngine
    private let startedAt = ContinuousClock.now

    private var listenFD: Int32 = -1
    private var acceptSource: DispatchSourceRead?
    private let acceptQueue = DispatchQueue(label: "com.jordiposthumus.dictator.native-stt-accept", qos: .utility)
    private var boundPort: Int?
    private var requestedPort: Int?
    private var token: String = ""
    private var problem: String?
    private var origins: [String] = ["http://127.0.0.1:*", "http://localhost:*"]
    private var activeClients = 0
    private var activeJobs = 0

    init(
        supportDir: URL = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/\(AppBrand.supportDirectoryName)/stt", isDirectory: true),
        engine: ParakeetInferenceEngine = .shared
    ) {
        self.supportDir = supportDir
        self.engine = engine
    }

    func status() -> Status {
        Status(
            running: listenFD >= 0,
            port: boundPort,
            token_path: supportDir.appendingPathComponent("stt_server.token").path,
            error: problem
        )
    }

    func configure(enabled: Bool, port: Int, origins: [String]?) throws -> Status {
        guard (0...65535).contains(port) else {
            throw NSError(
                domain: "Dictator.STT",
                code: 400,
                userInfo: [NSLocalizedDescriptionKey: "Port must be between 0 and 65535"]
            )
        }
        if let origins {
            guard origins.allSatisfy(Self.isValidOriginRule) else {
                throw NSError(
                    domain: "Dictator.STT",
                    code: 400,
                    userInfo: [NSLocalizedDescriptionKey: "Origins must be http://localhost or http://127.0.0.1 with a port or :*"]
                )
            }
            self.origins = origins
        }

        if enabled, listenFD >= 0, requestedPort == port {
            return status()
        }

        stop()
        problem = nil

        guard enabled else {
            return status()
        }

        do {
            token = try Self.ensureTokenFile(at: supportDir.appendingPathComponent("stt_server.token"))
            let (fd, actualPort) = try Self.bindLoopbackSocket(port: UInt16(port))
            listenFD = fd
            boundPort = actualPort
            requestedPort = port

            let portFile = supportDir.appendingPathComponent("stt_server.port")
            try Data("\(actualPort)\n".utf8).write(to: portFile, options: .atomic)

            let source = DispatchSource.makeReadSource(fileDescriptor: fd, queue: acceptQueue)
            source.setEventHandler { [weak self] in
                guard let self else { return }
                var addr = sockaddr_in()
                var len = socklen_t(MemoryLayout<sockaddr_in>.size)
                let clientFD = withUnsafeMutablePointer(to: &addr) { ptr in
                    ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sa in
                        Darwin.accept(fd, sa, &len)
                    }
                }
                guard clientFD >= 0 else { return }
                // Prevent SIGPIPE on abrupt client disconnects
                var noSigPipe: Int32 = 1
                setsockopt(clientFD, SOL_SOCKET, SO_NOSIGPIPE, &noSigPipe, socklen_t(MemoryLayout<Int32>.size))
                Task { await self.handleClient(fd: clientFD) }
            }
            source.resume()
            acceptSource = source
        } catch {
            stop()
            problem = "Localhost API could not start: \(error.localizedDescription)"
        }

        return status()
    }

    func stop() {
        if let acceptSource {
            acceptSource.cancel()
            self.acceptSource = nil
        }
        if listenFD >= 0 {
            Darwin.close(listenFD)
            listenFD = -1
            try? FileManager.default.removeItem(at: supportDir.appendingPathComponent("stt_server.port"))
        }
        boundPort = nil
        requestedPort = nil
    }

    // MARK: - Socket & Token Setup

    private static func bindLoopbackSocket(port: UInt16) throws -> (fd: Int32, actualPort: Int) {
        let fd = Darwin.socket(AF_INET, SOCK_STREAM, IPPROTO_TCP)
        guard fd >= 0 else {
            throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
        }
        var flags = fcntl(fd, F_GETFL, 0)
        if flags >= 0 {
            _ = fcntl(fd, F_SETFL, flags | O_NONBLOCK)
        }

        var addr = sockaddr_in()
        addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = port.bigEndian
        addr.sin_addr = in_addr(s_addr: inet_addr("127.0.0.1"))

        let bindResult = withUnsafePointer(to: &addr) { ptr in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sa in
                Darwin.bind(fd, sa, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        if bindResult != 0 {
            let err = errno
            Darwin.close(fd)
            let msg = String(cString: strerror(err))
            throw NSError(domain: NSPOSIXErrorDomain, code: Int(err), userInfo: [NSLocalizedDescriptionKey: msg])
        }

        if Darwin.listen(fd, 128) != 0 {
            let err = errno
            Darwin.close(fd)
            let msg = String(cString: strerror(err))
            throw NSError(domain: NSPOSIXErrorDomain, code: Int(err), userInfo: [NSLocalizedDescriptionKey: msg])
        }

        var bound = sockaddr_in()
        var len = socklen_t(MemoryLayout<sockaddr_in>.size)
        let nameRes = withUnsafeMutablePointer(to: &bound) { ptr in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sa in
                Darwin.getsockname(fd, sa, &len)
            }
        }
        guard nameRes == 0 else {
            let err = errno
            Darwin.close(fd)
            throw POSIXError(POSIXErrorCode(rawValue: err) ?? .EIO)
        }

        return (fd, Int(UInt16(bigEndian: bound.sin_port)))
    }

    static func ensureTokenFile(at url: URL) throws -> String {
        let dir = url.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)

        var fd = Darwin.open(url.path, O_RDWR | O_NOFOLLOW | O_CREAT | O_EXCL, 0o600)
        if fd < 0 && errno == EEXIST {
            fd = Darwin.open(url.path, O_RDWR | O_NOFOLLOW)
        }
        guard fd >= 0 else {
            throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno), userInfo: [NSLocalizedDescriptionKey: "Cannot open token file"])
        }
        defer { Darwin.close(fd) }

        var st = stat()
        guard fstat(fd, &st) == 0, (st.st_mode & S_IFMT) == S_IFREG, st.st_uid == getuid() else {
            throw NSError(domain: "Dictator.STT", code: 1, userInfo: [NSLocalizedDescriptionKey: "Token must be a regular file owned by current user"])
        }
        _ = fchmod(fd, 0o600)

        var buf = [UInt8](repeating: 0, count: 4097)
        let n = Darwin.read(fd, &buf, buf.count)
        let existing = n > 0
            ? String(decoding: buf[0..<n], as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
            : ""
        if !existing.isEmpty {
            guard existing.count <= 4096, !existing.contains(where: \.isWhitespace) else {
                throw NSError(domain: "Dictator.STT", code: 2, userInfo: [NSLocalizedDescriptionKey: "Invalid token file"])
            }
            return existing
        }

        var randomBytes = [UInt8](repeating: 0, count: 32)
        _ = SecRandomCopyBytes(kSecRandomDefault, randomBytes.count, &randomBytes)
        let generated = Data(randomBytes).base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
        let payload = Array("\(generated)\n".utf8)
        _ = lseek(fd, 0, SEEK_SET)
        _ = ftruncate(fd, 0)
        _ = payload.withUnsafeBytes { raw in
            Darwin.write(fd, raw.baseAddress, raw.count)
        }
        return generated
    }

    // MARK: - HTTP Connection Handling

    private func handleClient(fd: Int32) async {
        let requestID = UUID().uuidString
        if activeClients >= Self.maxClients {
            Self.writeHTTPResponse(
                fd: fd,
                status: 429,
                body: Self.errorJSON(status: 429, message: "Too many connections"),
                requestID: requestID,
                origin: nil,
                queueMs: 0
            )
            Darwin.close(fd)
            return
        }
        activeClients += 1
        defer {
            activeClients -= 1
            Darwin.close(fd)
        }

        // Configure blocking socket with 15s read/write timeout on dedicated worker task
        let flags = fcntl(fd, F_GETFL, 0)
        if flags >= 0 { _ = fcntl(fd, F_SETFL, flags & ~O_NONBLOCK) }
        var tv = timeval(tv_sec: 30, tv_usec: 0)
        setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))
        setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))

        var originHeader: String? = nil
        var admittedJob = false
        defer {
            if admittedJob { activeJobs -= 1 }
        }

        do {
            let (method, path, headers, initialBody) = try await Task.detached(priority: .utility) {
                try Self.readRequestHeaders(fd: fd)
            }.value

            if let rawOrigin = headers["origin"] {
                guard isAllowedOrigin(rawOrigin) else {
                    throw HTTPErrorResponse(403, "Origin is not allowed")
                }
                originHeader = rawOrigin
            }

            if method == "OPTIONS", originHeader != nil, path.hasPrefix("/v1/") {
                Self.writeHTTPResponse(fd: fd, status: 204, body: Data(), requestID: requestID, origin: originHeader, queueMs: 0)
                return
            }

            if path == "/v1" || path.hasPrefix("/v1/") {
                let auth = headers["authorization"] ?? ""
                let parts = auth.split(separator: " ", maxSplits: 1, omittingEmptySubsequences: false)
                guard parts.count == 2,
                      parts[0].lowercased() == "bearer",
                      Self.constantTimeEquals(String(parts[1]), token) else {
                    throw HTTPErrorResponse(401, "A valid bearer token is required")
                }
            }

            if method == "GET" && path == "/healthz" {
                let loaded = await engine.hasResidentModel
                let elapsed = startedAt.duration(to: ContinuousClock.now).components.seconds
                let bodyObj: [String: Any] = [
                    "status": "ok",
                    "model_loaded": loaded,
                    "uptime_s": Int(max(0, elapsed)),
                    "version": VersionInfo.version
                ]
                let data = try JSONSerialization.data(withJSONObject: bodyObj)
                Self.writeHTTPResponse(fd: fd, status: 200, body: data, requestID: requestID, origin: originHeader, queueMs: 0)
                return
            }

            if method == "GET" && path == "/v1/models" {
                let loaded = await engine.hasResidentModel
                let models: [[String: Any]] = loaded
                    ? [["id": Self.modelID, "object": "model", "owned_by": "dictator"]]
                    : []
                let data = try JSONSerialization.data(withJSONObject: ["object": "list", "data": models])
                Self.writeHTTPResponse(fd: fd, status: 200, body: data, requestID: requestID, origin: originHeader, queueMs: 0)
                return
            }

            if method == "POST" && path == "/v1/audio/transcriptions" {
                if let cl = headers["content-length"], let len = Int(cl), len > Self.maxBodyBytes {
                    throw HTTPErrorResponse(413, "Upload exceeds 100 MB")
                }
                guard await engine.hasResidentModel else {
                    throw HTTPErrorResponse(503, "Speech model is not loaded; use dictation to load it")
                }
                guard activeJobs < Self.maxJobs else {
                    throw HTTPErrorResponse(429, "Transcription queue is full; retry shortly")
                }
                activeJobs += 1
                admittedJob = true

                if headers["expect"]?.lowercased() == "100-continue" {
                    let cont = Array("HTTP/1.1 100 Continue\r\n\r\n".utf8)
                    _ = cont.withUnsafeBytes { Darwin.write(fd, $0.baseAddress, $0.count) }
                }

                let bodyData = try await Task.detached(priority: .utility) {
                    try Self.readRequestBody(fd: fd, headers: headers, initial: initialBody)
                }.value

                let parsed = try Self.parseMultipart(contentType: headers["content-type"] ?? "", body: bodyData)
                let requestedModel = parsed.fields["model"] ?? Self.modelID
                guard requestedModel == Self.modelID
                    || requestedModel == "dictator-parakeet"
                    || requestedModel == "scribekit-parakeet" else {
                    throw HTTPErrorResponse(400, "unknown model", code: "model_not_found")
                }
                let responseFormat = parsed.fields["response_format"] ?? "json"
                guard responseFormat == "json" || responseFormat == "verbose_json" else {
                    throw HTTPErrorResponse(400, "response_format must be json or verbose_json")
                }

                let ext = parsed.fileExtension.isEmpty ? "wav" : parsed.fileExtension
                let tempURL = FileManager.default.temporaryDirectory
                    .appendingPathComponent("dictator-stt-\(UUID().uuidString).\(ext)")
                defer { try? FileManager.default.removeItem(at: tempURL) }
                try parsed.fileData.write(to: tempURL)

                let samples: [Float]
                do {
                    samples = try await Task.detached(priority: .utility) {
                        try loadAudio(url: tempURL, samplingRate: ParakeetInferenceEngine.sampleRate)
                    }.value
                } catch {
                    throw HTTPErrorResponse(400, "Cannot decode audio; use wav, mp3, m4a/aac, flac, aiff, or caf")
                }

                let (rawText, queueMs) = try await engine.transcribeAPISamples(samples)
                let data = try JSONSerialization.data(withJSONObject: ["text": rawText])
                Self.writeHTTPResponse(
                    fd: fd,
                    status: 200,
                    body: data,
                    requestID: requestID,
                    origin: originHeader,
                    queueMs: Int(queueMs)
                )
                return
            }

            throw HTTPErrorResponse(404, "Endpoint not found")
        } catch let err as HTTPErrorResponse {
            Self.writeHTTPResponse(
                fd: fd,
                status: err.status,
                body: Self.errorJSON(status: err.status, message: err.message, code: err.code),
                requestID: requestID,
                origin: originHeader,
                queueMs: 0
            )
        } catch let err as NativeMLXError {
            let status: Int
            switch err {
            case .modelNotAvailable: status = 503
            case .durationTooShort, .durationTooLong: status = 400
            default: status = 500
            }
            Self.writeHTTPResponse(
                fd: fd,
                status: status,
                body: Self.errorJSON(status: status, message: err.localizedDescription),
                requestID: requestID,
                origin: originHeader,
                queueMs: 0
            )
        } catch {
            Self.writeHTTPResponse(
                fd: fd,
                status: 500,
                body: Self.errorJSON(status: 500, message: "Transcription failed"),
                requestID: requestID,
                origin: originHeader,
                queueMs: 0
            )
        }
    }

    // MARK: - HTTP Parsing & Serialization Helpers

    nonisolated private static func readRequestHeaders(
        fd: Int32
    ) throws -> (method: String, path: String, headers: [String: String], leftover: Data) {
        var buffer = Data()
        var chunk = [UInt8](repeating: 0, count: 4096)
        let delimiter = Data("\r\n\r\n".utf8)

        while true {
            if let range = buffer.range(of: delimiter) {
                let headerBytes = buffer.subdata(in: 0..<range.lowerBound)
                let leftover = buffer.subdata(in: range.upperBound..<buffer.count)
                guard let headerText = String(data: headerBytes, encoding: .isoLatin1) else {
                    throw HTTPErrorResponse(400, "Invalid header encoding")
                }
                let lines = headerText.components(separatedBy: "\r\n")
                guard let firstLine = lines.first else {
                    throw HTTPErrorResponse(400, "Invalid request line")
                }
                let parts = firstLine.split(separator: " ", omittingEmptySubsequences: false)
                guard parts.count == 3 else {
                    throw HTTPErrorResponse(400, "Invalid request line")
                }
                let proto = String(parts[2])
                guard proto == "HTTP/1.0" || proto == "HTTP/1.1" else {
                    throw HTTPErrorResponse(400, "Unsupported HTTP version")
                }

                var headers: [String: String] = [:]
                for line in lines.dropFirst() where !line.isEmpty {
                    guard let colon = line.firstIndex(of: ":") else {
                        throw HTTPErrorResponse(400, "Invalid header")
                    }
                    let rawKey = String(line[..<colon])
                    let key = rawKey.lowercased()
                    guard rawKey.trimmingCharacters(in: .whitespaces) == rawKey, headers[key] == nil else {
                        throw HTTPErrorResponse(400, "Invalid or duplicate header")
                    }
                    let val = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
                    headers[key] = val
                }
                return (String(parts[0]), String(parts[1]), headers, leftover)
            }

            if buffer.count > 16_384 {
                throw HTTPErrorResponse(400, "Headers too large")
            }
            let n = Darwin.read(fd, &chunk, chunk.count)
            if n <= 0 {
                throw HTTPErrorResponse(408, "Invalid or incomplete request")
            }
            buffer.append(contentsOf: chunk[0..<n])
        }
    }

    nonisolated private static func readRequestBody(
        fd: Int32,
        headers: [String: String],
        initial: Data
    ) throws -> Data {
        let transfer = headers["transfer-encoding"]
        let lengthHeader = headers["content-length"]
        if transfer != nil && lengthHeader != nil {
            throw HTTPErrorResponse(400, "Ambiguous body framing")
        }

        if let transfer {
            guard transfer.lowercased() == "chunked" else {
                throw HTTPErrorResponse(400, "Unsupported transfer encoding")
            }
            var raw = initial
            var output = Data()
            var readBuf = [UInt8](repeating: 0, count: 65_536)
            let crlf = Data("\r\n".utf8)

            func ensureBytes(_ count: Int) throws {
                while raw.count < count {
                    let n = Darwin.read(fd, &readBuf, readBuf.count)
                    if n <= 0 { throw HTTPErrorResponse(400, "Incomplete chunked body") }
                    raw.append(contentsOf: readBuf[0..<n])
                }
            }

            while true {
                while raw.range(of: crlf) == nil {
                    if raw.count > 128 { throw HTTPErrorResponse(400, "Invalid chunk header") }
                    let n = Darwin.read(fd, &readBuf, readBuf.count)
                    if n <= 0 { throw HTTPErrorResponse(400, "Incomplete chunk header") }
                    raw.append(contentsOf: readBuf[0..<n])
                }
                let lineRange = raw.range(of: crlf)!
                let lineStr = String(decoding: raw[0..<lineRange.lowerBound], as: UTF8.self)
                raw.removeSubrange(0..<lineRange.upperBound)
                let hexPart = lineStr.split(separator: ";", maxSplits: 1).first.map(String.init) ?? ""
                guard let chunkSize = Int(hexPart.trimmingCharacters(in: .whitespaces), radix: 16), chunkSize >= 0 else {
                    throw HTTPErrorResponse(400, "Invalid chunk size")
                }
                if chunkSize == 0 {
                    try ensureBytes(2)
                    guard raw.prefix(2) == crlf else {
                        throw HTTPErrorResponse(400, "Chunk trailers are not supported")
                    }
                    break
                }
                if output.count + chunkSize > maxBodyBytes {
                    throw HTTPErrorResponse(413, "Upload exceeds 100 MB")
                }
                try ensureBytes(chunkSize + 2)
                output.append(raw.prefix(chunkSize))
                let trail = raw.subdata(in: chunkSize..<(chunkSize + 2))
                guard trail == crlf else {
                    throw HTTPErrorResponse(400, "Invalid chunk delimiter")
                }
                raw.removeSubrange(0..<(chunkSize + 2))
            }
            return output
        }

        guard let lengthHeader, lengthHeader.allSatisfy(\.isNumber), let totalLength = Int(lengthHeader) else {
            throw HTTPErrorResponse(400, "Content-Length or chunked transfer encoding is required")
        }
        if totalLength > maxBodyBytes {
            throw HTTPErrorResponse(413, "Upload exceeds 100 MB")
        }
        var output = initial.prefix(totalLength)
        var readBuf = [UInt8](repeating: 0, count: 65_536)
        while output.count < totalLength {
            let remaining = min(readBuf.count, totalLength - output.count)
            let n = Darwin.read(fd, &readBuf, remaining)
            if n <= 0 {
                throw HTTPErrorResponse(400, "Incomplete request body")
            }
            output.append(contentsOf: readBuf[0..<n])
        }
        return Data(output)
    }

    private struct MultipartPayload {
        let fileData: Data
        let fileExtension: String
        let fields: [String: String]
    }

    nonisolated private static func parseMultipart(contentType: String, body: Data) throws -> MultipartPayload {
        let segments = contentType.split(separator: ";").map { $0.trimmingCharacters(in: .whitespaces) }
        guard let media = segments.first?.lowercased(), media == "multipart/form-data" else {
            throw HTTPErrorResponse(400, "Expected multipart/form-data with a boundary")
        }
        var boundary: String? = nil
        for seg in segments.dropFirst() {
            if seg.lowercased().hasPrefix("boundary=") {
                var val = String(seg.dropFirst("boundary=".count))
                if val.hasPrefix("\"") && val.hasSuffix("\"") && val.count >= 2 {
                    val = String(val.dropFirst().dropLast())
                }
                boundary = val
            }
        }
        guard let boundary, !boundary.isEmpty, boundary.count <= 200,
              let marker = "--\(boundary)".data(using: .ascii) else {
            throw HTTPErrorResponse(400, "Expected multipart/form-data with a boundary")
        }

        let firstPrefix = marker + Data("\r\n".utf8)
        guard body.starts(with: firstPrefix) else {
            throw HTTPErrorResponse(400, "Invalid multipart body")
        }

        let headerEndSep = Data("\r\n\r\n".utf8)
        let partDelimiter = Data("\r\n".utf8) + marker
        var cursor = firstPrefix.count
        var fileData: Data? = nil
        var fileExt = ""
        var fields: [String: String] = [:]
        var partCount = 0

        while cursor < body.count {
            guard let hdrEnd = body.range(of: headerEndSep, options: [], in: cursor..<body.count) else {
                throw HTTPErrorResponse(400, "Malformed multipart part headers")
            }
            if hdrEnd.lowerBound - cursor > 8192 {
                throw HTTPErrorResponse(400, "Multipart headers too large")
            }
            let hdrStr = String(decoding: body[cursor..<hdrEnd.lowerBound], as: UTF8.self)
            var partHeaders: [String: String] = [:]
            for line in hdrStr.components(separatedBy: "\r\n") where !line.isEmpty {
                guard let colon = line.firstIndex(of: ":") else {
                    throw HTTPErrorResponse(400, "Invalid multipart header")
                }
                let k = line[..<colon].lowercased()
                partHeaders[k] = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
            }

            let disp = partHeaders["content-disposition"] ?? ""
            guard let fieldName = extractParam("name", from: disp) else {
                throw HTTPErrorResponse(400, "Invalid multipart field")
            }
            partCount += 1
            if partCount > 32 || fields[fieldName] != nil || (fieldName == "file" && fileData != nil) {
                throw HTTPErrorResponse(400, "Invalid or duplicate multipart field")
            }

            let dataStart = hdrEnd.upperBound
            var searchFrom = dataStart
            var foundEnd: Range<Data.Index>? = nil
            var isFinal = false

            while let cand = body.range(of: partDelimiter, options: [], in: searchFrom..<body.count) {
                let after = cand.upperBound
                guard after + 2 <= body.count else { break }
                let suffix = body.subdata(in: after..<(after + 2))
                if suffix == Data("--".utf8) {
                    foundEnd = cand
                    isFinal = true
                    break
                } else if suffix == Data("\r\n".utf8) {
                    foundEnd = cand
                    isFinal = false
                    break
                } else {
                    searchFrom = cand.lowerBound + 2
                }
            }

            guard let partEnd = foundEnd else {
                throw HTTPErrorResponse(400, "Incomplete multipart body")
            }

            let payload = body.subdata(in: dataStart..<partEnd.lowerBound)
            if fieldName == "file" {
                fileData = payload
                if let fname = extractParam("filename", from: disp) {
                    fileExt = URL(fileURLWithPath: fname).pathExtension.lowercased()
                }
            } else {
                if payload.count > 4096 {
                    throw HTTPErrorResponse(400, "Multipart field too large")
                }
                guard let textVal = String(data: payload, encoding: .utf8) else {
                    throw HTTPErrorResponse(400, "Multipart text fields must be UTF-8")
                }
                fields[fieldName] = textVal
            }

            if isFinal {
                guard let fileData else {
                    throw HTTPErrorResponse(400, "A complete multipart file field is required")
                }
                return MultipartPayload(fileData: fileData, fileExtension: fileExt, fields: fields)
            }
            cursor = partEnd.upperBound + 2
        }

        throw HTTPErrorResponse(400, "A complete multipart file field is required")
    }

    nonisolated private static func extractParam(_ name: String, from header: String) -> String? {
        for part in header.split(separator: ";").map({ $0.trimmingCharacters(in: .whitespaces) }) {
            if part.lowercased().hasPrefix("\(name)=") {
                var val = String(part.dropFirst(name.count + 1))
                if val.hasPrefix("\"") && val.hasSuffix("\"") && val.count >= 2 {
                    val = String(val.dropFirst().dropLast())
                }
                return val
            }
        }
        return nil
    }

    nonisolated private static func errorJSON(status: Int, message: String, code: String? = nil) -> Data {
        let obj: [String: Any] = [
            "error": [
                "message": message,
                "type": status < 500 ? "invalid_request_error" : "server_error",
                "code": code ?? String(status)
            ]
        ]
        return (try? JSONSerialization.data(withJSONObject: obj)) ?? Data("{}".utf8)
    }

    nonisolated private static func writeHTTPResponse(
        fd: Int32,
        status: Int,
        body: Data,
        requestID: String,
        origin: String?,
        queueMs: Int
    ) {
        let reason: String = switch status {
        case 200: "OK"
        case 204: "No Content"
        case 400: "Bad Request"
        case 401: "Unauthorized"
        case 403: "Forbidden"
        case 404: "Not Found"
        case 408: "Request Timeout"
        case 413: "Payload Too Large"
        case 429: "Too Many Requests"
        case 503: "Service Unavailable"
        default: "Internal Server Error"
        }

        let payload = status == 204 ? Data() : body
        var headers = [
            "HTTP/1.1 \(status) \(reason)",
            "Content-Type: application/json",
            "Content-Length: \(payload.count)",
            "Connection: close",
            "Cache-Control: no-store",
            "X-Request-Id: \(requestID)",
            "X-Dictator-Queue: \(queueMs)"
        ]
        if status == 429 || status == 503 {
            headers.append("Retry-After: 1")
        }
        if status == 401 {
            headers.append("WWW-Authenticate: Bearer realm=\"Dictator\"")
        }
        if let origin {
            headers.append(contentsOf: [
                "Access-Control-Allow-Origin: \(origin)",
                "Vary: Origin",
                "Access-Control-Allow-Methods: GET, POST, OPTIONS",
                "Access-Control-Allow-Headers: Authorization, Content-Type",
                "Access-Control-Expose-Headers: X-Request-Id, X-Dictator-Queue, Retry-After"
            ])
        }

        var raw = Data((headers.joined(separator: "\r\n") + "\r\n\r\n").utf8)
        raw.append(payload)
        raw.withUnsafeBytes { ptr in
            var sent = 0
            while sent < ptr.count {
                let n = Darwin.write(fd, ptr.baseAddress!.advanced(by: sent), ptr.count - sent)
                if n <= 0 { break }
                sent += n
            }
        }
    }

    // MARK: - Origin & Auth Validation

    static func isValidOriginRule(_ origin: String) -> Bool {
        if origin == "http://127.0.0.1:*" || origin == "http://localhost:*" {
            return true
        }
        guard origin.range(of: #"^http://(?:127\.0\.0\.1|localhost)(?::[0-9]+)?$"#, options: .regularExpression) != nil,
              let comps = URLComponents(string: origin),
              comps.scheme == "http",
              (comps.host == "127.0.0.1" || comps.host == "localhost"),
              comps.user == nil,
              comps.password == nil,
              comps.path.isEmpty,
              comps.query == nil,
              comps.fragment == nil else {
            return false
        }
        if let p = comps.port, !(1...65535).contains(p) {
            return false
        }
        return true
    }

    private func isAllowedOrigin(_ origin: String) -> Bool {
        guard !origin.isEmpty, !origin.contains("*"), Self.isValidOriginRule(origin) else {
            return false
        }
        if origins.contains(origin) { return true }
        if let host = URLComponents(string: origin)?.host, origins.contains("http://\(host):*") {
            return true
        }
        return false
    }

    nonisolated private static func constantTimeEquals(_ a: String, _ b: String) -> Bool {
        let aBytes = Array(a.utf8)
        let bBytes = Array(b.utf8)
        guard aBytes.count == bBytes.count else { return false }
        var diff: UInt8 = 0
        for i in 0..<aBytes.count {
            diff |= aBytes[i] ^ bBytes[i]
        }
        return diff == 0
    }
}
