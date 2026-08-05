import Foundation

/// Thin async/await client over the Zoojoy Django REST API.
///
/// Mirrors the React Native `lib/api/client.ts` contract:
///   • base URL https://www.zoojoy.uz/api/v1, uploads via upload.zoojoy.uz
///   • JWT `Authorization: Bearer <access>` on every request
///   • on HTTP 401, refresh once via /auth/token/refresh/ and retry;
///     only a 401 *from the refresh endpoint* means "really logged out"
///     — everything else is transient and keeps the session.
///
/// It's an `actor` so the single-flight token refresh needs no locks:
/// concurrent 401s await the same in-flight refresh.
actor APIClient {
    static let shared = APIClient()

    // The HTTP API runs on the DIRECT origin host (upload.zoojoy.uz), not the
    // Cloudflare-proxied www: from some regions (e.g. Uzbekistan) the direct
    // route is markedly faster + more reliable than Cloudflare's edge, which
    // was making sends feel slow. Media already uses this host. Websockets
    // stay on the Cloudflare host (only there is /ws/ proxied to Daphne) —
    // see `wsHost`.
    static let baseURL = URL(string: "https://upload.zoojoy.uz/api/v1")!
    static let uploadBaseURL = URL(string: "https://upload.zoojoy.uz/api/v1")!
    /// Host for websocket connections (chat + user stream). Kept on the
    /// Cloudflare host because that's the only vhost wired to proxy `/ws/`
    /// through to the Daphne ASGI server.
    static let wsHost = "www.zoojoy.uz"

    private let session: URLSession
    private let tokens = TokenStore.shared
    private var refreshTask: Task<Bool, Never>?

    /// Set by AuthStore so a dead refresh token can tear the session down.
    var onAuthFailed: (@Sendable () async -> Void)?
    func setOnAuthFailed(_ handler: @escaping @Sendable () async -> Void) {
        onAuthFailed = handler
    }

    init() {
        let config = URLSessionConfiguration.default
        // 120s request idle + 10min resource ceiling: a big video upload on a
        // slow link trickles bytes, and a 60s idle cap was tripping mid-upload
        // ("Не отправлено"). Media uploads are also serialized one-at-a-time by
        // the chat view model, so this longer cap can't pile up.
        config.timeoutIntervalForRequest = 120
        config.timeoutIntervalForResource = 600
        config.waitsForConnectivity = true
        // Sends + media downloads share this session; the default 6
        // connections/host let a flood of circle-video downloads queue a tiny
        // text send behind them. More headroom keeps sends snappy.
        config.httpMaximumConnectionsPerHost = 12
        session = URLSession(configuration: config)
    }

    // MARK: - Public request surface

    enum Method: String { case get = "GET", post = "POST", patch = "PATCH", put = "PUT", delete = "DELETE" }

    /// Decodes the JSON body into `T`. Pass `authed: false` for the
    /// public endpoints (login, captcha, version) that need no token.
    func request<T: Decodable>(
        _ path: String,
        method: Method = .get,
        query: [String: String?] = [:],
        body: Encodable? = nil,
        authed: Bool = true,
        upload: Bool = false
    ) async throws -> T {
        let data = try await requestData(path, method: method, query: query, body: body, authed: authed, upload: upload)
        if T.self == EmptyResponse.self { return EmptyResponse() as! T }
        do {
            return try Self.decoder.decode(T.self, from: data)
        } catch {
            throw APIError.decoding(error)
        }
    }

    /// Raw-data variant for endpoints whose body we don't decode.
    @discardableResult
    func requestData(
        _ path: String,
        method: Method = .get,
        query: [String: String?] = [:],
        body: Encodable? = nil,
        authed: Bool = true,
        upload: Bool = false
    ) async throws -> Data {
        let request = try buildRequest(path, method: method, query: query, body: body, authed: authed, upload: upload)

        let (data, response) = try await send(request)
        guard let http = response as? HTTPURLResponse else {
            throw APIError.server(status: -1, message: nil)
        }

        if http.statusCode == 401, authed {
            // Single-flight refresh, then retry exactly once.
            if await refreshAccessToken() {
                // buildRequest re-reads the now-refreshed access token.
                let retry = try buildRequest(path, method: method, query: query, body: body, authed: authed, upload: upload)
                let (rData, rResponse) = try await send(retry)
                guard let rHttp = rResponse as? HTTPURLResponse else {
                    throw APIError.server(status: -1, message: nil)
                }
                try Self.throwIfError(rHttp, rData)
                return rData
            }
            // Refresh returned false. Two very different cases:
            //   • FORCED LOGOUT — the refresh endpoint itself answered 401, so
            //     refreshAccessToken already cleared the Keychain (isLoggedIn
            //     is now false). Fall through to throwIfError(401) as a real
            //     auth failure; AuthStore has already been told to sign out.
            //   • TRANSIENT — refresh failed on a 5xx/proxy munge/offline, so
            //     the tokens are intact. Surface the *original* 401 as a typed
            //     retryable server error so the boot loader can offer Retry
            //     instead of nuking the session.
            if tokens.isLoggedIn {
                throw APIError.server(status: 401, message: nil)
            }
        }

        try Self.throwIfError(http, data)
        return data
    }

    /// Proactively refresh the access token if it is missing or about to
    /// expire (per `TokenStore.accessTokenIsExpired`), so the boot path's
    /// first authed request doesn't have to eat a 401 first. Reuses the
    /// existing single-flight refresh, so a concurrent 401 awaits the same
    /// in-flight refresh. No-op when the token is still valid.
    func ensureValidAccessToken() async {
        guard tokens.accessTokenIsExpired else { return }
        _ = await refreshAccessToken()
    }

    /// Refresh NOW regardless of the local expiry estimate. The background
    /// upload session stamps its Authorization header when the task is
    /// created, so a token that goes stale while the transfer sits in the
    /// system queue comes back as a 401 the local clock never predicted.
    /// Uses the same single-flight refresh as everything else.
    @discardableResult
    func refreshAccessTokenNow() async -> Bool {
        await refreshAccessToken()
    }

    // MARK: - List endpoints (envelope-or-array tolerant, per-row safe)

    /// Fetch a list endpoint that may return EITHER a bare JSON array or a
    /// DRF paginated envelope {count,next,previous,results:[...]}. Rows are
    /// decoded individually and any that fail are skipped — so one bad row
    /// (or the wrong top-level shape) can never blank a whole screen.
    /// Also returns the raw bytes so callers can persist them to the cache.
    func requestList<T: Decodable>(
        _ path: String,
        query: [String: String?] = [:],
        authed: Bool = true
    ) async throws -> [T] {
        let data = try await requestData(path, method: .get, query: query, authed: authed)
        return Self.decodeList(data)
    }

    /// Decode a list payload (array or {results:[...]}) leniently, skipping
    /// un-decodable rows. Static so cache reloads can reuse it synchronously.
    static func decodeList<T: Decodable>(_ data: Data) -> [T] {
        let rawRows: [Any]
        if let arr = try? JSONSerialization.jsonObject(with: data) as? [Any] {
            rawRows = arr
        } else if let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let results = obj["results"] as? [Any] {
            rawRows = results
        } else {
            rawRows = []
        }
        return rawRows.compactMap { row in
            guard let rowData = try? JSONSerialization.data(withJSONObject: row) else { return nil }
            return try? decoder.decode(T.self, from: rowData)
        }
    }

    /// Decode a single object from cached bytes (nil on failure).
    static func decodeObject<T: Decodable>(_ data: Data) -> T? {
        try? decoder.decode(T.self, from: data)
    }

    /// Cache-aware list fetch: hits the network, persists the raw bytes to
    /// ResponseCache under `cacheKey`, returns the leniently-decoded rows.
    /// Read the cached copy instantly on appear via `ResponseCache.shared.list(for:)`.
    func requestListCached<T: Decodable>(
        _ path: String,
        query: [String: String?] = [:],
        cacheKey: String,
        authed: Bool = true
    ) async throws -> [T] {
        let data = try await requestData(path, method: .get, query: query, authed: authed)
        ResponseCache.shared.store(data, for: cacheKey)
        return Self.decodeList(data)
    }

    /// Cache-aware single-object fetch (persists raw bytes under `cacheKey`).
    func requestObjectCached<T: Decodable>(
        _ path: String,
        query: [String: String?] = [:],
        cacheKey: String,
        authed: Bool = true
    ) async throws -> T {
        let data = try await requestData(path, method: .get, query: query, authed: authed)
        ResponseCache.shared.store(data, for: cacheKey)
        if let obj = Self.decodeObject(data) as T? { return obj }
        throw APIError.decoding(NSError(domain: "decode", code: 0))
    }

    // MARK: - Multipart upload (photos, voice, video, files)

    struct MultipartFile {
        let field: String
        let filename: String
        let mime: String
        let data: Data
    }

    /// Posts a multipart/form-data body (text fields + files) and decodes
    /// the JSON response. Uses the Cloudflare-bypass upload host by
    /// default (large bodies), attaches the bearer token, and refreshes
    /// once on 401. Mirrors the RN `uploadApi` instance.
    func upload<T: Decodable>(
        _ path: String,
        fields: [String: String] = [:],
        files: [MultipartFile] = [],
        method: Method = .post,
        useUploadHost: Bool = true,
        onProgress: (@Sendable (Double) -> Void)? = nil
    ) async throws -> T {
        let data = try await uploadData(path, fields: fields, files: files, method: method,
                                        useUploadHost: useUploadHost, onProgress: onProgress)
        if T.self == EmptyResponse.self { return EmptyResponse() as! T }
        do { return try Self.decoder.decode(T.self, from: data) }
        catch { throw APIError.decoding(error) }
    }

    @discardableResult
    func uploadData(
        _ path: String,
        fields: [String: String] = [:],
        files: [MultipartFile] = [],
        method: Method = .post,
        useUploadHost: Bool = true,
        onProgress: (@Sendable (Double) -> Void)? = nil
    ) async throws -> Data {
        let base = (useUploadHost ? Self.uploadBaseURL : Self.baseURL).absoluteString
        var cleanPath = path.hasPrefix("/") ? String(path.dropFirst()) : path
        if !cleanPath.hasSuffix("/") { cleanPath += "/" }
        guard let url = URLComponents(string: base + "/" + cleanPath)?.url else {
            throw APIError.invalidURL
        }
        let boundary = "Boundary-\(UUID().uuidString)"
        var body = Data()
        func append(_ s: String) { body.append(Data(s.utf8)) }
        for (key, value) in fields {
            append("--\(boundary)\r\n")
            append("Content-Disposition: form-data; name=\"\(key)\"\r\n\r\n")
            append("\(value)\r\n")
        }
        for file in files {
            append("--\(boundary)\r\n")
            append("Content-Disposition: form-data; name=\"\(file.field)\"; filename=\"\(file.filename)\"\r\n")
            append("Content-Type: \(file.mime)\r\n\r\n")
            body.append(file.data)
            append("\r\n")
        }
        append("--\(boundary)--\r\n")

        func makeRequest() -> URLRequest {
            var req = URLRequest(url: url)
            req.httpMethod = method.rawValue
            req.timeoutInterval = 300
            req.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
            if let header = tokens.bearerHeader() { req.setValue(header, forHTTPHeaderField: "Authorization") }
            return req
        }

        // With a progress callback, use an upload task (reports
        // didSendBodyData for real-time progress); otherwise a plain
        // data task. Body is passed separately so the task can stream it.
        func runUpload() async throws -> (Data, URLResponse) {
            do {
                if let onProgress {
                    return try await session.upload(for: makeRequest(), from: body,
                                                    delegate: UploadProgressDelegate(onProgress))
                } else {
                    var req = makeRequest(); req.httpBody = body
                    return try await session.data(for: req)
                }
            } catch {
                throw APIError.transport(error)
            }
        }

        var (data, response) = try await runUpload()
        guard var http = response as? HTTPURLResponse else { throw APIError.server(status: -1, message: nil) }
        if http.statusCode == 401, await refreshAccessToken() {
            (data, response) = try await runUpload()
            guard let retryHttp = response as? HTTPURLResponse else { throw APIError.server(status: -1, message: nil) }
            http = retryHttp
        }
        try Self.throwIfError(http, data)
        return data
    }

    // MARK: - Token refresh (single-flight)

    private func refreshAccessToken() async -> Bool {
        if let task = refreshTask { return await task.value }
        let task = Task<Bool, Never> { [tokens, session] in
            guard let refresh = tokens.refresh else {
                await self.handleAuthFailed()
                return false
            }
            var req = URLRequest(url: Self.baseURL.appendingPathComponent("auth/token/refresh/"))
            req.httpMethod = "POST"
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            req.httpBody = try? JSONSerialization.data(withJSONObject: ["refresh": refresh])
            req.timeoutInterval = 15
            do {
                let (data, response) = try await session.data(for: req)
                let status = (response as? HTTPURLResponse)?.statusCode ?? -1
                if status == 401 {
                    await self.handleAuthFailed()
                    return false
                }
                guard status == 200,
                      let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                      let access = json["access"] as? String else {
                    // Transient (5xx, proxy munge, …) — keep the session.
                    return false
                }
                tokens.access = access
                return true
            } catch {
                // Network/offline — transient, keep the session.
                return false
            }
        }
        refreshTask = task
        let result = await task.value
        refreshTask = nil
        return result
    }

    private func handleAuthFailed() async {
        tokens.clear()
        await onAuthFailed?()
    }

    // MARK: - Plumbing

    private func send(_ request: URLRequest) async throws -> (Data, URLResponse) {
        do {
            return try await session.data(for: request)
        } catch {
            throw APIError.transport(error)
        }
    }

    private func buildRequest(
        _ path: String,
        method: Method,
        query: [String: String?],
        body: Encodable?,
        authed: Bool,
        upload: Bool
    ) throws -> URLRequest {
        // Django requires a trailing slash. Without it the server sends a
        // 301 redirect, and URLSession follows it dropping the POST body —
        // which silently breaks login and every other write. `appendingPathComponent`
        // strips trailing slashes, so build the URL by hand and guarantee the slash.
        let base = (upload ? Self.uploadBaseURL : Self.baseURL).absoluteString
        var cleanPath = path.hasPrefix("/") ? String(path.dropFirst()) : path
        if !cleanPath.contains("?"), !cleanPath.hasSuffix("/") { cleanPath += "/" }
        guard var components = URLComponents(string: base + "/" + cleanPath) else { throw APIError.invalidURL }

        let items = query.compactMap { key, value -> URLQueryItem? in
            guard let value else { return nil }
            return URLQueryItem(name: key, value: value)
        }
        if !items.isEmpty { components.queryItems = items }
        guard let url = components.url else { throw APIError.invalidURL }

        var request = URLRequest(url: url)
        request.httpMethod = method.rawValue
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        // Stable device identity so the server can remember this device across
        // logout/login and label it properly (fixes "Browser · Unknown OS").
        request.setValue(DeviceIdentity.id, forHTTPHeaderField: "X-Device-Id")
        request.setValue(DeviceIdentity.label, forHTTPHeaderField: "X-Device-Label")
        if authed, let header = tokens.bearerHeader() {
            request.setValue(header, forHTTPHeaderField: "Authorization")
        }
        if let body {
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try Self.encoder.encode(AnyEncodable(body))
        }
        return request
    }

    private static func throwIfError(_ http: HTTPURLResponse, _ data: Data) throws {
        guard !(200...299).contains(http.statusCode) else { return }
        let message = (try? decoder.decode(APIErrorBody.self, from: data))?.message
        throw APIError.server(status: http.statusCode, message: message)
    }

    // MARK: - Coders

    static let decoder: JSONDecoder = {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        // Never throw on an unrecognized date — a single odd timestamp must
        // not fail the whole response. Fall back to distantPast.
        decoder.dateDecodingStrategy = .custom { decoder in
            let container = try decoder.singleValueContainer()
            guard let string = try? container.decode(String.self), !string.isEmpty else {
                return Date.distantPast
            }
            return APIClient.isoFractional.date(from: string)
                ?? APIClient.isoPlain.date(from: string)
                ?? APIClient.dateOnly.date(from: string)
                ?? Date.distantPast
        }
        return decoder
    }()

    static let encoder: JSONEncoder = {
        let encoder = JSONEncoder()
        encoder.keyEncodingStrategy = .convertToSnakeCase
        return encoder
    }()

    private static let isoFractional: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f
    }()
    private static let isoPlain = ISO8601DateFormatter()
    private static let dateOnly: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone(identifier: "UTC")
        f.dateFormat = "yyyy-MM-dd"
        return f
    }()
}

/// Returned for endpoints with no useful body (logout, save toggles we ignore).
struct EmptyResponse: Decodable {}

/// Lets `request(body:)` take any `Encodable` without a generic param.
private struct AnyEncodable: Encodable {
    private let encodeFunc: (Encoder) throws -> Void
    init(_ wrapped: Encodable) { encodeFunc = wrapped.encode }
    func encode(to encoder: Encoder) throws { try encodeFunc(encoder) }
}

/// Per-task delegate that forwards an upload task's byte-send progress
/// (0…1) to a closure — drives the real-time upload ring on media sends.
/// The closure may be invoked on a background queue; hop to the main
/// actor before touching UI state.
final class UploadProgressDelegate: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    private let onProgress: @Sendable (Double) -> Void
    init(_ onProgress: @escaping @Sendable (Double) -> Void) { self.onProgress = onProgress }

    func urlSession(_ session: URLSession, task: URLSessionTask,
                    didSendBodyData bytesSent: Int64,
                    totalBytesSent: Int64, totalBytesExpectedToSend: Int64) {
        guard totalBytesExpectedToSend > 0 else { return }
        onProgress(min(1, Double(totalBytesSent) / Double(totalBytesExpectedToSend)))
    }
}
