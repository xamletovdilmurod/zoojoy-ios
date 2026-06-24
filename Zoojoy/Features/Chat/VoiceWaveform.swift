import Foundation
import AVFoundation

/// Real audio waveform for voice bubbles — decoded once from the clip's PCM
/// samples (peak-per-bin, the way Telegram derives its bars), cached on disk +
/// in memory by the STABLE media key so re-entry paints instantly and a signed
/// URL rotating its token never forces a re-decode. Replaces the old hashed
/// (fake) bars, which looked identical for clips of the same length.
enum VoiceWaveform {
    /// Internal bucket count; the view down-samples this to however many bars
    /// fit its width (Telegram does the same peak-resample at render time).
    static let resolution = 200

    private static let mem = NSCache<NSString, NSArray>()
    private static let dir: URL = {
        let d = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("zoojoy-chat-waveforms", isDirectory: true)
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        return d
    }()

    /// Stable (cross-launch) filename — `String.hashValue` is per-launch salted,
    /// so an FNV-1a hash is used instead, matching how the audio/poster caches key.
    private static func file(_ key: String) -> URL {
        var h: UInt64 = 1469598103934665603
        for b in key.utf8 { h ^= UInt64(b); h = h &* 1099511628211 }
        return dir.appendingPathComponent(String(h, radix: 16) + ".wf")
    }

    /// Synchronous cache read (memory → disk). Nil until the clip has been
    /// decoded once. Safe to call from `onAppear` for an instant paint.
    static func cached(key: String) -> [Float]? {
        if let a = mem.object(forKey: key as NSString) as? [Float] { return a }
        guard let data = try? Data(contentsOf: file(key)), data.count >= 4 else { return nil }
        let floats = data.withUnsafeBytes { Array($0.bindMemory(to: Float.self)) }
        guard !floats.isEmpty else { return nil }
        mem.setObject(floats as NSArray, forKey: key as NSString)
        return floats
    }

    /// Decode the on-disk clip → normalized peaks, persist, return. Off the main
    /// thread; returns the cache immediately if already decoded.
    static func decode(fileURL: URL, key: String) async -> [Float]? {
        if let c = cached(key: key) { return c }
        guard let peaks = await Task.detached(priority: .utility, operation: {
            computePeaks(fileURL)
        }).value else { return nil }
        mem.setObject(peaks as NSArray, forKey: key as NSString)
        peaks.withUnsafeBytes { try? Data($0).write(to: file(key)) }
        return peaks
    }

    /// Down-sample the stored 200 peaks to `count` display bars by max-pooling
    /// adjacent buckets (Telegram's resample-by-peak), preserving transients.
    static func resample(_ peaks: [Float], to count: Int) -> [Float] {
        guard count > 0, peaks.count > count else { return peaks }
        var out = [Float](repeating: 0, count: count)
        for i in 0..<count {
            let lo = i * peaks.count / count
            let hi = max(lo + 1, (i + 1) * peaks.count / count)
            var peak: Float = 0
            for j in lo..<min(hi, peaks.count) where peaks[j] > peak { peak = peaks[j] }
            out[i] = peak
        }
        return out
    }

    private static func computePeaks(_ url: URL) -> [Float]? {
        let asset = AVURLAsset(url: url)
        guard let track = asset.tracks(withMediaType: .audio).first,
              let reader = try? AVAssetReader(asset: asset) else { return nil }
        let settings: [String: Any] = [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVLinearPCMBitDepthKey: 16,
            AVLinearPCMIsBigEndianKey: false,
            AVLinearPCMIsFloatKey: false,
            AVNumberOfChannelsKey: 1,
        ]
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: settings)
        output.alwaysCopiesSampleData = false
        guard reader.canAdd(output) else { return nil }
        reader.add(output)
        guard reader.startReading() else { return nil }

        let sampleRate: Double = track.formatDescriptions.first.flatMap { fmt in
            CMAudioFormatDescriptionGetStreamBasicDescription(fmt as! CMAudioFormatDescription)?.pointee.mSampleRate
        } ?? 44100
        let estTotal = max(1, Int(asset.duration.seconds * sampleRate))

        var bins = [Float](repeating: 0, count: resolution)
        var idx = 0
        while reader.status == .reading, let buf = output.copyNextSampleBuffer() {
            guard let block = CMSampleBufferGetDataBuffer(buf) else { continue }
            var length = 0
            var ptr: UnsafeMutablePointer<Int8>?
            CMBlockBufferGetDataPointer(block, atOffset: 0, lengthAtOffsetOut: nil,
                                        totalLengthOut: &length, dataPointerOut: &ptr)
            if let ptr {
                let n = length / MemoryLayout<Int16>.size
                ptr.withMemoryRebound(to: Int16.self, capacity: n) { samples in
                    for i in 0..<n {
                        let amp = Float(abs(Int(samples[i]))) / 32768.0
                        let bin = min(resolution - 1, idx * resolution / estTotal)
                        if amp > bins[bin] { bins[bin] = amp }
                        idx += 1
                    }
                }
            }
            CMSampleBufferInvalidate(buf)
        }
        guard idx > 0 else { return nil }

        let maxV = bins.max() ?? 1
        let inv: Float = maxV > 0 ? 1 / maxV : 1
        // Normalize, then a sqrt curve + floor so quiet passages still show a bar.
        return bins.map { 0.12 + 0.88 * (min(1, $0 * inv)).squareRoot() }
    }
}
