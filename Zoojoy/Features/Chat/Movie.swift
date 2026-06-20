import SwiftUI
import CoreTransferable
import AVFoundation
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
        if let out = await export(asset, preset: AVAssetExportPreset1280x720) { return out }
        return await export(asset, preset: AVAssetExportPresetPassthrough)
    }

    private static func export(_ asset: AVAsset, preset: String) async -> URL? {
        guard let export = AVAssetExportSession(asset: asset, presetName: preset) else { return nil }
        let out = outboxDir.appendingPathComponent(UUID().uuidString + ".mp4")
        try? FileManager.default.removeItem(at: out)
        export.outputURL = out
        export.outputFileType = .mp4
        export.shouldOptimizeForNetworkUse = true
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
        NSLog("Zoojoy transcode preset=\(preset) status=\(export.status.rawValue) err=\(String(describing: export.error))")
        try? FileManager.default.removeItem(at: out)
        return nil
    }

    static func fileSize(_ url: URL) -> Int {
        let values = try? url.resourceValues(forKeys: [.fileSizeKey])
        return values?.fileSize ?? 0
    }
}
