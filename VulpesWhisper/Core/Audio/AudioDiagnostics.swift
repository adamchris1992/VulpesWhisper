import AVFoundation
import Foundation

/// Live telemetry snapshot for diagnosing audio capture, model load timings, and inference speed.
struct DiagnosticTelemetry: Sendable {
    var configInitSeconds: TimeInterval = 0
    var modelLoadSeconds: TimeInterval = 0
    var streamStartSeconds: TimeInterval = 0
    var sessionSampleRate: Double = 0
    var sessionInputChannels: Int = 0
    var sessionRouteSummary: String = "Unknown"
    var sampleCount: Int = 0
    var rmsLevel: Float = 0
    var lastWAVPath: URL?
}

/// Utilities for computing RMS levels and dumping 16 kHz mono Float32 samples to standard PCM WAV files.
enum AudioDiagnostics {
    static var diagnosticAudioDirectory: URL {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first!
        let dir = docs.appendingPathComponent("DiagnosticAudio", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    @MainActor
    static func currentAudioSessionInfo() -> (sampleRate: Double, channels: Int, route: String) {
        let session = AVAudioSession.sharedInstance()
        let inputs = session.currentRoute.inputs.map(\.portName).joined(separator: ", ")
        let route = inputs.isEmpty ? "No Input" : inputs
        return (session.sampleRate, session.inputNumberOfChannels, route)
    }

    static func computeRMS(_ samples: [Float]) -> Float {
        guard !samples.isEmpty else { return 0 }
        var sum: Float = 0
        for s in samples {
            sum += s * s
        }
        return sqrt(sum / Float(samples.count))
    }

    /// Writes normalized Float32 [-1, 1] mono samples at 16 kHz to a 16-bit PCM `.wav` file.
    static func write16kHzMonoWAV(samples: [Float], filename: String = "last_capture.wav") throws -> URL {
        let url = diagnosticAudioDirectory.appendingPathComponent(filename)
        if FileManager.default.fileExists(atPath: url.path) {
            try FileManager.default.removeItem(at: url)
        }

        let sampleRate: UInt32 = 16_000
        let channels: UInt16 = 1
        let bitsPerSample: UInt16 = 16
        let byteRate: UInt32 = sampleRate * UInt32(channels) * UInt32(bitsPerSample / 8)
        let blockAlign: UInt16 = channels * (bitsPerSample / 8)
        let dataSize = UInt32(samples.count * 2)
        let chunkSize = 36 + dataSize

        var data = Data(capacity: Int(44 + dataSize))
        data.append(contentsOf: "RIFF".utf8)
        data.appendLittleEndian(chunkSize)
        data.append(contentsOf: "WAVE".utf8)
        data.append(contentsOf: "fmt ".utf8)
        data.appendLittleEndian(UInt32(16)) // PCM subchunk size
        data.appendLittleEndian(UInt16(1))  // PCM format
        data.appendLittleEndian(channels)
        data.appendLittleEndian(sampleRate)
        data.appendLittleEndian(byteRate)
        data.appendLittleEndian(blockAlign)
        data.appendLittleEndian(bitsPerSample)
        data.append(contentsOf: "data".utf8)
        data.appendLittleEndian(dataSize)

        for sample in samples {
            let clamped = max(-1.0, min(1.0, sample))
            let int16Sample = Int16(clamped * Float(Int16.max))
            data.appendLittleEndian(int16Sample)
        }

        try data.write(to: url, options: .atomic)
        return url
    }
}

private extension Data {
    mutating func appendLittleEndian<T: FixedWidthInteger>(_ value: T) {
        var little = value.littleEndian
        Swift.withUnsafeBytes(of: &little) { bytes in
            append(bytes.bindMemory(to: UInt8.self))
        }
    }
}
