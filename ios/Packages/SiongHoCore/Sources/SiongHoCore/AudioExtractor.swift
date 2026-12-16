import AVFoundation
import Foundation

public enum AudioError: LocalizedError {
    case noAudioTrack
    case readFailed(String)
    case empty

    public var errorDescription: String? {
        switch self {
        case .noAudioTrack: return "這支影片沒有聲音軌。"
        case .readFailed: return "無法讀取影片的聲音，請換一支影片試試。"
        case .empty: return "影片的聲音是空的。"
        }
    }
}

/// The audio a pipeline run works from: 16 kHz mono samples for the
/// alignment model, plus a small AAC file for transcription and playback.
/// Stands in for transcribe.py's ffmpeg step (`-ac 1 -ar 16000`).
public struct ExtractedAudio: Sendable {
    public let samples: [Float]
    public let fileURL: URL

    public var duration: Double { Double(samples.count) / Double(ForcedAligner.sampleRate) }
}

public enum AudioExtractor {
    /// Reads the first audio track, downmixed to mono and resampled to
    /// 16 kHz, and writes it to `output` as AAC (.m4a).
    public static func extract(from video: URL, to output: URL) async throws -> ExtractedAudio {
        let asset = AVURLAsset(url: video)
        guard let track = try await asset.loadTracks(withMediaType: .audio).first else {
            throw AudioError.noAudioTrack
        }

        let reader = try AVAssetReader(asset: asset)
        let settings: [String: Any] = [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVSampleRateKey: ForcedAligner.sampleRate,
            AVNumberOfChannelsKey: 1,
            AVLinearPCMBitDepthKey: 32,
            AVLinearPCMIsFloatKey: true,
            AVLinearPCMIsBigEndianKey: false,
            AVLinearPCMIsNonInterleaved: false,
        ]
        let trackOutput = AVAssetReaderTrackOutput(track: track, outputSettings: settings)
        trackOutput.alwaysCopiesSampleData = false
        reader.add(trackOutput)
        guard reader.startReading() else {
            throw AudioError.readFailed(reader.error?.localizedDescription ?? "startReading")
        }

        var samples: [Float] = []
        while let buffer = trackOutput.copyNextSampleBuffer() {
            try Task.checkCancellation()
            guard let block = CMSampleBufferGetDataBuffer(buffer) else { continue }
            let length = CMBlockBufferGetDataLength(block)
            var chunk = [Float](repeating: 0, count: length / MemoryLayout<Float>.size)
            chunk.withUnsafeMutableBytes { raw in
                _ = CMBlockBufferCopyDataBytes(block, atOffset: 0, dataLength: length, destination: raw.baseAddress!)
            }
            samples += chunk
        }
        if reader.status == .failed {
            throw AudioError.readFailed(reader.error?.localizedDescription ?? "read")
        }
        if samples.isEmpty { throw AudioError.empty }

        // whisperx reads ffmpeg's 16-bit output (int16 / 32768), so the
        // model saw 16-bit-quantised audio; do the same.
        for i in samples.indices {
            let q = (samples[i] * 32768).rounded()
            samples[i] = max(-32768, min(32767, q)) / 32768
        }

        try writeAAC(samples, to: output)
        return ExtractedAudio(samples: samples, fileURL: output)
    }

    /// Mono 16 kHz AAC at 32 kbps (the encoder refuses higher rates at
    /// 16 kHz): about 0.24 MB a minute, so up to roughly 100 minutes stays
    /// under OpenAI's 25 MB upload limit. Plenty for speech.
    static func writeAAC(_ samples: [Float], to url: URL) throws {
        try? FileManager.default.removeItem(at: url)
        let format = AVAudioFormat(standardFormatWithSampleRate: Double(ForcedAligner.sampleRate), channels: 1)!
        let file = try AVAudioFile(forWriting: url, settings: [
            AVFormatIDKey: kAudioFormatMPEG4AAC,
            AVSampleRateKey: ForcedAligner.sampleRate,
            AVNumberOfChannelsKey: 1,
            AVEncoderBitRateKey: 32_000,
        ], commonFormat: .pcmFormatFloat32, interleaved: false)

        let frameCapacity = 16_000 * 10
        var offset = 0
        while offset < samples.count {
            let count = min(frameCapacity, samples.count - offset)
            let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(count))!
            buffer.frameLength = AVAudioFrameCount(count)
            samples.withUnsafeBufferPointer { src in
                buffer.floatChannelData![0].update(from: src.baseAddress! + offset, count: count)
            }
            try file.write(from: buffer)
            offset += count
        }
    }
}
