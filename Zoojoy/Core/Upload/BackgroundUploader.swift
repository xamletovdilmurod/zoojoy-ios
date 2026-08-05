import Foundation

/// The only thing in the app that puts chat media on the wire.
///
/// Transfers run on a URLSession with a BACKGROUND configuration, so iOS keeps
/// pushing the bytes while the app is off screen, suspended, or has been
/// terminated — and relaunches the app to hand over the result. Three
/// consequences the rest of the upload path is built around:
///
///   • a background task can only upload FROM A FILE, never from in-memory
///     `Data`, so every send is written out as a complete multipart body file
///     first and that file is kept until the transfer reaches a terminal
///     state;
///   • the task→send binding has to survive the process, so the clientId
///     rides in `taskDescription`, which URLSession restores along with the
///     task when the session is recreated by identifier;
///   • the app can be relaunched purely to finish this work, so the app
///     delegate stores the system's completion handler here and
///     `urlSessionDidFinishEvents` calls it once the queue is quiet.
final class BackgroundUploader: NSObject, @unchecked Sendable {
    static let shared = BackgroundUploader()
    static let sessionIdentifier = "com.zoojoy.chat.upload"

    /// Stashed by the app delegate when iOS wakes us only to deliver upload
    /// results; must be called once the session says it is done.
    var backgroundCompletionHandler: (() -> Void)?

    /// Bytes-sent fraction for one send. Fired on the delegate queue.
    var onProgress: (@Sendable (String, Double) -> Void)?
    /// Terminal result: clientId, HTTP status (-1 for a transport error), body.
    var onFinished: (@Sendable (String, Int, Data) -> Void)?

    private var responses: [Int: Data] = [:]
    /// Last fraction reported per send. `didSendBodyData` fires per chunk, and
    /// forwarding every one of them would spin up a main-actor hop hundreds of
    /// times per upload for changes no one can see.
    private var lastReported: [String: Double] = [:]

    private lazy var session: URLSession = {
        let config = URLSessionConfiguration.background(withIdentifier: Self.sessionIdentifier)
        // Relaunch the app to deliver results, and do not let the system defer
        // a user-initiated send to "a good time" — the user is watching a ring.
        config.sessionSendsLaunchEvents = true
        config.isDiscretionary = false
        config.allowsCellularAccess = true
        config.waitsForConnectivity = true
        config.timeoutIntervalForRequest = 180
        // A week: a background transfer may legitimately be paused for a long
        // time (no signal, low power) and must not be abandoned for it.
        config.timeoutIntervalForResource = 7 * 24 * 3600
        // Two parts at a time. A phone's uplink is the bottleneck, so racing
        // all ten members of an album only makes each one slower and more
        // timeout-prone; two keeps the link busy without starving anything.
        // The remaining parts sit inside the session — owned by the system,
        // so they keep going even with the app dead.
        config.httpMaximumConnectionsPerHost = 2
        let queue = OperationQueue()
        queue.maxConcurrentOperationCount = 1
        queue.name = "com.zoojoy.chat.upload.delegate"
        return URLSession(configuration: config, delegate: self, delegateQueue: queue)
    }()

    /// Create (or rejoin) the session. Calling this on launch is what makes
    /// the OS deliver the results of transfers that completed while the app
    /// was not running.
    func activate() { _ = session }

    // MARK: - Body staging

    /// Multipart bodies live in Application Support, NOT Caches: the OS may
    /// reap Caches under pressure, and losing the body mid-transfer would turn
    /// a perfectly good send into a failure.
    private static let bodyDir: URL = {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let dir = base.appendingPathComponent("zoojoy-upload-bodies", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        var mutable = dir
        try? mutable.setResourceValues(values)
        return dir
    }()

    /// Deterministic per send, so a body written before a relaunch can still
    /// be found and cleaned up afterwards.
    private static func bodyFile(for clientId: String) -> URL {
        let safe = clientId.replacingOccurrences(of: "/", with: "_")
        return bodyDir.appendingPathComponent("\(safe).multipart")
    }

    /// Drop the staged body once the send has finished for good.
    func discardBody(clientId: String) {
        try? FileManager.default.removeItem(at: Self.bodyFile(for: clientId))
    }

    /// Delete staged bodies that belong to no live send — debris from a
    /// process that died between writing the body and finishing the transfer.
    func sweepBodies(keeping liveClientIds: Set<String>) {
        let fm = FileManager.default
        let files = (try? fm.contentsOfDirectory(at: Self.bodyDir, includingPropertiesForKeys: nil)) ?? []
        for file in files where file.pathExtension == "multipart" {
            let clientId = file.deletingPathExtension().lastPathComponent
            if !liveClientIds.contains(clientId) { try? fm.removeItem(at: file) }
        }
    }

    // MARK: - Submitting

    struct Part: Sendable {
        let field: String
        let filename: String
        let mime: String
        let fileURL: URL
    }

    /// Stage the multipart body on disk and hand the transfer to the OS.
    /// Throws only when the body could not be written — a network problem is
    /// reported later through `onFinished`.
    func submit(clientId: String,
                url: URL,
                authorization: String?,
                fields: [String: String],
                part: Part) throws {
        let body = Self.bodyFile(for: clientId)
        let boundary = "Boundary-\(UUID().uuidString)"
        try MultipartBodyFile.write(fields: fields, part: part, boundary: boundary, to: body)

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue(DeviceIdentity.id, forHTTPHeaderField: "X-Device-Id")
        request.setValue(DeviceIdentity.label, forHTTPHeaderField: "X-Device-Label")
        if let authorization { request.setValue(authorization, forHTTPHeaderField: "Authorization") }

        let task = session.uploadTask(with: request, fromFile: body)
        task.taskDescription = clientId
        task.resume()
    }

    /// Stop a transfer the user cancelled and drop its body.
    func cancel(clientId: String) {
        session.getAllTasks { tasks in
            for task in tasks where task.taskDescription == clientId { task.cancel() }
        }
        discardBody(clientId: clientId)
    }

    /// clientIds the OS is still carrying for us — the transfers that survived
    /// the app being suspended or killed.
    func restoredClientIds() async -> Set<String> {
        let tasks = await session.allTasks
        return Set(tasks.compactMap { task -> String? in
            guard task.state == .running || task.state == .suspended else { return nil }
            return task.taskDescription
        })
    }
}

// MARK: - Delegate

extension BackgroundUploader: URLSessionDataDelegate {

    func urlSession(_ session: URLSession, task: URLSessionTask,
                    didSendBodyData bytesSent: Int64,
                    totalBytesSent: Int64, totalBytesExpectedToSend: Int64) {
        guard totalBytesExpectedToSend > 0, let clientId = task.taskDescription else { return }
        let fraction = min(1, Double(totalBytesSent) / Double(totalBytesExpectedToSend))
        let last = lastReported[clientId] ?? -1
        guard fraction >= 1 || fraction - last >= 0.01 else { return }
        lastReported[clientId] = fraction
        onProgress?(clientId, fraction)
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        responses[dataTask.taskIdentifier, default: Data()].append(data)
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        let body = responses.removeValue(forKey: task.taskIdentifier) ?? Data()
        guard let clientId = task.taskDescription else { return }
        lastReported.removeValue(forKey: clientId)
        let status = (task.response as? HTTPURLResponse)?.statusCode ?? -1
        // A transport error with no response at all is reported as -1, which
        // the center reads as "transient, go again" — never as a reject.
        if error != nil, task.response == nil {
            onFinished?(clientId, -1, Data())
        } else {
            onFinished?(clientId, status, body)
        }
    }

    /// Every event for this session has been delivered — let the system put
    /// the app back to sleep.
    func urlSessionDidFinishEvents(forBackgroundURLSession session: URLSession) {
        let handler = backgroundCompletionHandler
        backgroundCompletionHandler = nil
        DispatchQueue.main.async { handler?() }
    }
}

// MARK: - Multipart body written straight to disk

/// Builds a `multipart/form-data` body as a FILE, streaming the payload in
/// chunks. A background upload task can only read from a file, and a 90 MB
/// video must never be held in memory to get there.
enum MultipartBodyFile {
    private static let chunk = 1 << 20   // 1 MB

    static func write(fields: [String: String],
                      part: BackgroundUploader.Part,
                      boundary: String,
                      to destination: URL) throws {
        let fm = FileManager.default
        try? fm.removeItem(at: destination)
        guard fm.createFile(atPath: destination.path, contents: nil) else {
            throw CocoaError(.fileWriteUnknown)
        }
        let handle = try FileHandle(forWritingTo: destination)
        defer { try? handle.close() }

        var preamble = ""
        for (key, value) in fields {
            preamble += "--\(boundary)\r\n"
            preamble += "Content-Disposition: form-data; name=\"\(key)\"\r\n\r\n"
            preamble += "\(value)\r\n"
        }
        preamble += "--\(boundary)\r\n"
        preamble += "Content-Disposition: form-data; name=\"\(part.field)\"; filename=\"\(part.filename)\"\r\n"
        preamble += "Content-Type: \(part.mime)\r\n\r\n"
        try handle.write(contentsOf: Data(preamble.utf8))

        let source = try FileHandle(forReadingFrom: part.fileURL)
        defer { try? source.close() }
        while true {
            let slice = try source.read(upToCount: chunk) ?? Data()
            if slice.isEmpty { break }
            try handle.write(contentsOf: slice)
        }

        try handle.write(contentsOf: Data("\r\n--\(boundary)--\r\n".utf8))
    }
}
