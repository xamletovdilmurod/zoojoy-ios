import SwiftUI
import CoreTransferable
import AVFoundation
import Photos
import UniformTypeIdentifiers

/// A picked video as a STABLE on-disk file. PhotosUI vends a movie as a
/// security-scoped temp file that's deleted the instant the transfer closure
/// returns — and loading it as `Data` is unreliable/nil for HEVC, iCloud, or
/// large clips (the "видео не отправляется" bug). So we copy it into our own
/// caches dir inside the closure and hand back that durable URL.
struct Movie: Transferable {
    let url: URL

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(contentType: .movie) { movie in
            SentTransferredFile(movie.url)
        } importing: { received in
            let dir = VideoPrep.outboxDir
            let dest = dir.appendingPathComponent(UUID().uuidString + ".mov")
            try? FileManager.default.removeItem(at: dest)
            try FileManager.default.copyItem(at: received.file, to: dest)
            return Movie(url: dest)
        }
    }
}

enum VideoPrep {
    static var outboxDir: URL {
        let dir = URL.cachesDirectory.appendingPathComponent("zoojoy-outbox", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    /// Transcode a picked video to a network-friendly H.264 MP4 (≤720p) so it
    /// uploads reliably and plays everywhere (iPhone clips are often HEVC
    /// .mov, which the backend stores as the wrong type and some players
    /// can't decode). Returns nil on failure so the caller can fall back to
    /// the original file.
    static func transcodeToMP4(_ input: URL) async -> URL? {
        await transcode(AVURLAsset(url: input))
    }

    /// Turn any AVAsset (a picked file, a captured clip, or a Photos library
    /// `AVAsset`, possibly a non-URL composition) into a network-friendly MP4.
    /// First a re-encoded 720p H.264 (small, plays everywhere); if that export
    /// fails — HDR/Dolby/odd-dimension clips the encoder rejects, the old
    /// "video turns to ! after ~10s" bug — fall back to a PASSTHROUGH remux
    /// into MP4 (no re-encode) so the clip still sends. nil only when both
    /// fail (a genuinely unprocessable asset).
    static func transcode(_ asset: AVAsset) async -> URL? {
        // RE-ENCODE tiers first: they downsize, auto-tone-map HDR→SDR (H.264
        // presets do this automatically per Apple), AND are size-capped via
        // fileLengthLimit so even a long clip stays under the upload limit.
        // Two tiers because one preset can reject a given asset where another
        // succeeds. Only then a PASSTHROUGH remux (no compression) for clips
        // the encoder genuinely can't process.
        if let out = await export(asset, preset: AVAssetExportPreset1280x720, reencode: true) { return out }
        if let out = await export(asset, preset: AVAssetExportPresetMediumQuality, reencode: true) { return out }
        if let out = await export(asset, preset: AVAssetExportPresetPassthrough, reencode: false), usable(out) { return out }
        return nil
    }

    private static func export(_ asset: AVAsset, preset: String, reencode: Bool) async -> URL? {
        guard let export = AVAssetExportSession(asset: asset, presetName: preset) else { return nil }
        // Pick a container the asset ACTUALLY supports. Forcing .mp4 made
        // passthrough fail for HEVC/HDR/Dolby-Vision clips (the "one video in
        // the album turns to !" bug) — those remux into .mov but never .mp4.
        let supported = export.supportedFileTypes
        let fileType: AVFileType = supported.contains(.mp4) ? .mp4 : (supported.first ?? .mp4)
        let ext = fileType == .mov ? "mov" : "mp4"
        let out = outboxDir.appendingPathComponent(UUID().uuidString + "." + ext)
        try? FileManager.default.removeItem(at: out)
        export.outputURL = out
        export.outputFileType = fileType
        export.shouldOptimizeForNetworkUse = true
        // Keep a re-encode under the upload cap — a long 720p clip can otherwise
        // exceed 95MB and get rejected. The session lowers bitrate to fit.
        if reencode { export.fileLengthLimit = Int64(maxUploadBytes) - 5_000_000 }
        // Watchdog: a wedged export would otherwise never call its completion
        // handler and — since uploads run through a serial queue — stall EVERY
        // later send forever. Cancel after 180s; cancelExport() fires the
        // handler, so the continuation resumes exactly once.
        let watchdog = Task {
            try? await Task.sleep(nanoseconds: 180 * 1_000_000_000)
            export.cancelExport()
        }
        await withCheckedContinuation { (cont: CheckedContinuation<Void, Never>) in
            export.exportAsynchronously { cont.resume() }
        }
        watchdog.cancel()
        if export.status == .completed { return out }
        NSLog("Zoojoy transcode preset=\(preset) type=\(fileType.rawValue) status=\(export.status.rawValue) err=\(String(describing: export.error))")
        try? FileManager.default.removeItem(at: out)
        return nil
    }

    /// Copy a PHAsset's ORIGINAL video bytes into a durable, readable file in
    /// our outbox (handles iCloud download, security-scoping, and slow-mo
    /// compositions that have no live AVURLAsset). nil if there is no video
    /// resource or the write fails/times out.
    static func exportOriginal(_ asset: PHAsset) async -> URL? {
        let resources = PHAssetResource.assetResources(for: asset)
        guard let res = resources.first(where: { $0.type == .video })
                ?? resources.first(where: { $0.type == .fullSizeVideo })
                ?? resources.first(where: { $0.type == .pairedVideo }) else { return nil }
        let ext = (res.originalFilename as NSString).pathExtension
        let dest = outboxDir.appendingPathComponent(UUID().uuidString + "-orig." + (ext.isEmpty ? "mov" : ext))
        try? FileManager.default.removeItem(at: dest)
        let opts = PHAssetResourceRequestOptions()
        opts.isNetworkAccessAllowed = true
        return await withCheckedContinuation { (cont: CheckedContinuation<URL?, Never>) in
            // Resume EXACTLY once (write completion OR the watchdog) so a hung
            // iCloud pull can't wedge the serial upload queue.
            let resumed = ResumeOnce()
            let watchdog = Task {
                try? await Task.sleep(nanoseconds: 180 * 1_000_000_000)
                if resumed.tryResume() { cont.resume(returning: nil) }
            }
            PHAssetResourceManager.default().writeData(for: res, toFile: dest, options: opts) { error in
                watchdog.cancel()
                if resumed.tryResume() { cont.resume(returning: error == nil ? dest : nil) }
            }
        }
    }

    /// The FINAL upload file for a video: a transcoded clip when possible, else
    /// the original bytes — whichever is readable AND within the size cap. nil
    /// ONLY when there is genuinely no usable file (>95 MB or unreadable), so a
    /// transcode reject can never strand a perfectly uploadable video.
    static func prepareUpload(original: URL?) async -> URL? {
        if let original, let mp4 = await transcode(AVURLAsset(url: original)), usable(mp4) { return mp4 }
        if let original, usable(original) { return original }
        return nil
    }

    static let maxUploadBytes = 95_000_000

    static func usable(_ url: URL) -> Bool {
        guard FileManager.default.isReadableFile(atPath: url.path) else { return false }
        let size = fileSize(url)
        return size > 0 && size <= maxUploadBytes
    }

    static func fileSize(_ url: URL) -> Int {
        let values = try? url.resourceValues(forKeys: [.fileSizeKey])
        return values?.fileSize ?? 0
    }
}

/// The photo half of `VideoPrep`: turns a picked library asset (or raw picked
/// bytes) into a durable JPEG file in the outbox, off the main actor. Sends
/// upload a FILE, never in-memory bytes, so a photo that is still being sent
/// survives leaving the chat — and a replay in a later session can re-derive
/// exactly the same file from the asset id.
enum PhotoPrep {
    /// Full-size JPEG for a library photo. `isNetworkAccessAllowed` covers an
    /// iCloud-only original; the watchdog stops a stalled iCloud pull from
    /// wedging the serial upload queue. Library photos are often HEIC, so the
    /// bytes are re-encoded to JPEG when they aren't already one.
    static func exportJPEG(_ asset: PHAsset, quality: CGFloat = 0.9) async -> URL? {
        let opts = PHImageRequestOptions()
        opts.isNetworkAccessAllowed = true
        opts.deliveryMode = .highQualityFormat
        opts.isSynchronous = false
        let data: Data? = await withCheckedContinuation { (cont: CheckedContinuation<Data?, Never>) in
            let resumed = ResumeOnce()
            let watchdog = Task {
                try? await Task.sleep(nanoseconds: 120 * 1_000_000_000)
                if resumed.tryResume() { cont.resume(returning: nil) }
            }
            PHImageManager.default().requestImageDataAndOrientation(for: asset, options: opts) { data, _, _, _ in
                watchdog.cancel()
                if resumed.tryResume() { cont.resume(returning: data) }
            }
        }
        guard let data else { return nil }
        return await write(data, quality: quality)
    }

    /// Persist picked photo bytes as a JPEG in the outbox. Re-encoding a
    /// 12-megapixel HEIC is heavy, so it runs OFF the main actor (the sends
    /// are driven from a `@MainActor` view model). Returns nil rather than a
    /// half-written file, so the caller fails the send visibly instead of
    /// uploading garbage.
    static func write(_ data: Data, quality: CGFloat = 0.9) async -> URL? {
        await Task.detached(priority: .userInitiated) { () -> URL? in
            let jpeg = UIImage(data: data)?.jpegData(compressionQuality: quality) ?? data
            guard !jpeg.isEmpty else { return nil }
            let dest = VideoPrep.outboxDir.appendingPathComponent(UUID().uuidString + ".jpg")
            do {
                try jpeg.write(to: dest, options: .atomic)
                return dest
            } catch {
                return nil
            }
        }.value
    }
}

/// One-shot resume guard for bridging a callback into a continuation.
private final class ResumeOnce {
    private let lock = NSLock()
    private var done = false
    func tryResume() -> Bool {
        lock.lock(); defer { lock.unlock() }
        if done { return false }
        done = true
        return true
    }
}
