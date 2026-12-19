#if os(iOS)
import Foundation
import AVFoundation
import AudioToolbox
import CoreML
import CryptoKit

// dexxdean/htdemucs-coreml FP16, MIT. Original Demucs © Meta Platforms, Inc.
// Order in the converted model: vocals, drums, bass, other.
// Export order: vocals, bass, drums, melody (the "other" residual).
private nonisolated struct StemFailure: LocalizedError {
    let errorDescription: String?
    init(_ message: String) { errorDescription = message }
}

actor StemSeparator {
    private let fm = FileManager.default
    private let frames = 441_000
    private let overlap = 88_200
    private let limit = 90 * 44_100
    private var active = false
    private let revision = "8b4d48132d579d5aa53fb0569de605c64318a2af"
    private let manifest: [(String, Int64, String)] = [
        ("Manifest.json", 617, "14606502456a841e914dd1231cefd357eaf4cf3e2e7323c939543ab49f661b4c"),
        ("Data/com.apple.CoreML/model.mlmodel", 42_887_847,
         "307ddf24af60111ba821d4ad6bf2d1d987d6531ca2f487b6a95ec16a16a9c644"),
        ("Data/com.apple.CoreML/weights/weight.bin", 190_099_328,
         "efab790ad07d93faeb5a19b6e1eedad8c37ad351563a891a153fce307811c099")
    ]

    /// The compiled model is cacheable, not user data. Keep verified assets after interrupted installs.
    private func installedModel() async throws -> URL {
        let root = URL.cachesDirectory.appending(path: "Mixer-HTDemucs-" + revision)
        let compiled = root.appending(path: "Separator.mlmodelc")
        if fm.fileExists(atPath: compiled.path) { return compiled }
        let package = root.appending(path: "HTDemucs_CoreML_FP16.mlpackage")
        let endpoint = "https://huggingface.co/dexxdean/htdemucs-coreml/resolve/" + revision + "/HTDemucs_CoreML_FP16.mlpackage/"
        for (path, size, hash) in manifest {
            try Task.checkCancellation()
            let dst = package.appending(path: path)
            if try verified(dst, size, hash) { continue }
            try fm.createDirectory(at: dst.deletingLastPathComponent(), withIntermediateDirectories: true)
            guard let url = URL(string: endpoint + path) else { throw URLError(.badURL) }
            let (tmp, response) = try await URLSession.shared.download(from: url)
            defer { try? fm.removeItem(at: tmp) }
            guard (response as? HTTPURLResponse)?.statusCode == 200,
                  try verified(tmp, size, hash) else {
                throw StemFailure("The downloaded model file failed verification. Check your connection and retry.")
            }
            if fm.fileExists(atPath: dst.path) { try fm.removeItem(at: dst) }
            try fm.moveItem(at: tmp, to: dst)
        }
        try Task.checkCancellation()
        let result = try await MLModel.compileModel(at: package)
        defer { try? fm.removeItem(at: result) }
        try fm.moveItem(at: result, to: compiled)
        try? fm.removeItem(at: package)
        return compiled
    }

    private func verified(_ file: URL, _ size: Int64, _ expected: String) throws -> Bool {
        guard fm.fileExists(atPath: file.path),
              let bytes = try file.resourceValues(forKeys: [.fileSizeKey]).fileSize,
              Int64(bytes) == size else { return false }
        let handle = try FileHandle(forReadingFrom: file)
        defer { try? handle.close() }
        var digest = SHA256()
        while let data = try handle.read(upToCount: 1 << 20), !data.isEmpty {
            try Task.checkCancellation()
            digest.update(data: data)
        }
        return digest.finalize().map { String(format: "%02x", $0) }.joined() == expected
    }

    private func load(_ url: URL, units: MLComputeUnits) throws -> MLModel {
        let config = MLModelConfiguration()
        config.computeUnits = units
        return try MLModel(contentsOf: url, configuration: config)
    }

    func separate(input: URL, directory: URL) async throws -> [URL] {
        guard !active else { throw StemFailure("Separation is already running.") }
        active = true
        defer { active = false }
        let access = input.startAccessingSecurityScopedResource()
        defer { if access { input.stopAccessingSecurityScopedResource() } }

        var fileRef: ExtAudioFileRef?
        guard ExtAudioFileOpenURL(input as CFURL, &fileRef) == noErr, let src = fileRef else {
            throw StemFailure("Cannot open the selected audio file.")
        }
        defer { ExtAudioFileDispose(src) }
        var format = AudioStreamBasicDescription()
        var formatSize = UInt32(MemoryLayout<AudioStreamBasicDescription>.size)
        guard ExtAudioFileGetProperty(src, kExtAudioFileProperty_FileDataFormat, &formatSize, &format) == noErr,
              [1, 2].contains(Int(format.mChannelsPerFrame)), format.mSampleRate > 0 else {
            throw StemFailure("Select mono or stereo audio.")
        }
        var fileFrames: Int64 = 0
        var size = UInt32(MemoryLayout<Int64>.size)
        if ExtAudioFileGetProperty(src, kExtAudioFileProperty_FileLengthFrames, &size, &fileFrames) == noErr,
           Double(fileFrames) / format.mSampleRate > 90.001 {
            throw StemFailure("Select a clip of up to 90 seconds.")
        }
        // ExtAudioFile performs sample-rate conversion in the background worker.
        let channels = Int(format.mChannelsPerFrame)
        let bytes = format.mChannelsPerFrame * 4
        var target = AudioStreamBasicDescription(mSampleRate: 44_100, mFormatID: kAudioFormatLinearPCM,
            mFormatFlags: kAudioFormatFlagsNativeFloatPacked, mBytesPerPacket: bytes, mFramesPerPacket: 1,
            mBytesPerFrame: bytes, mChannelsPerFrame: format.mChannelsPerFrame, mBitsPerChannel: 32, mReserved: 0)
        guard ExtAudioFileSetProperty(src, kExtAudioFileProperty_ClientDataFormat,
            UInt32(MemoryLayout<AudioStreamBasicDescription>.size), &target) == noErr else {
            throw StemFailure("Failed to convert the input to 44.1 kHz.")
        }

        let compiled = try await installedModel()
        try Task.checkCancellation()
        var fallback = false
        var model: MLModel?
        do { model = try load(compiled, units: .all) }
        catch {
            fallback = true
            model = try load(compiled, units: .cpuAndGPU)
        }
        let run = directory.appending(path: UUID().uuidString)
        try fm.createDirectory(at: run, withIntermediateDirectories: true)
        var success = false
        defer { if !success { try? fm.removeItem(at: run) } }
        let urls = ["Vocals", "Bass", "Drums", "Melody"].map { run.appending(path: $0 + ".wav") }
        let settings: [String: Any] = [
            AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: 44_100.0,
            AVNumberOfChannelsKey: 2, AVLinearPCMBitDepthKey: 32, AVLinearPCMIsFloatKey: true,
            AVLinearPCMIsBigEndianKey: false, AVLinearPCMIsNonInterleaved: false
        ]
        let writers = try urls.map { try AVAudioFile(forWriting: $0, settings: settings) }
        guard let block = AVAudioPCMBuffer(pcmFormat: writers[0].processingFormat,
                                           frameCapacity: AVAudioFrameCount(frames)),
              let planes = block.floatChannelData else { throw StemFailure("Insufficient audio memory.") }
        let hop = frames - overlap
        let fade = (0..<overlap).map { i in Float(0.5 - 0.5 * cos(.pi * Double(i) / Double(overlap - 1))) }
        // One frame of lookahead distinguishes an exact multiple of the hop from a partial block.
        var inputPCM = [Float](repeating: 0, count: (frames + 1) * channels)
        var tails = [Float](repeating: 0, count: overlap * 8)
        var available = 0
        var emitted = 0
        while true {
            try Task.checkCancellation()
            while available < frames + 1 {
                var count = UInt32(frames + 1 - available)
                let status = inputPCM.withUnsafeMutableBufferPointer { raw -> OSStatus in
                    guard let base = raw.baseAddress else { return kAudio_ParamError }
                    var list = AudioBufferList(mNumberBuffers: 1,
                        mBuffers: AudioBuffer(mNumberChannels: UInt32(channels), mDataByteSize: count * bytes,
                                              mData: base.advanced(by: available * channels)))
                    return ExtAudioFileRead(src, &count, &list)
                }
                guard status == noErr else { throw StemFailure("Audio decoding failed (\(status)).") }
                if count == 0 { break }
                available += Int(count)
            }
            guard available > 0 else { throw StemFailure("No audio frames were found.") }
            guard available + emitted <= limit else { throw StemFailure("Select a clip of up to 90 seconds.") }
            let final = available <= frames
            let valid = min(frames, available)
            let writeCount = final ? valid : hop
            let result: [Float]
            do {
                guard let current = model else { throw StemFailure("The separation model is unavailable.") }
                result = try autoreleasepool {
                    try predict(current, inputPCM, channels, valid)
                }
            } catch {
                try Task.checkCancellation()
                guard !fallback else { throw error }
                // Some ANE/device combinations return invalid or silent tensors.
                // Re-run the same window without the ANE before committing any samples.
                model = nil
                let stable = try load(compiled, units: .cpuAndGPU)
                model = stable
                fallback = true
                result = try autoreleasepool { try predict(stable, inputPCM, channels, valid) }
            }
            try Task.checkCancellation()
            block.frameLength = AVAudioFrameCount(writeCount)
            for stem in 0..<4 {
                for channel in 0..<2 {
                    let plane = stem * 2 + channel
                    let offset = plane * frames
                    let prev = plane * overlap
                    let dest = planes[channel]
                    for i in 0..<writeCount {
                        let value = result[offset + i]
                        dest[i] = emitted > 0 && i < overlap
                            ? tails[prev + i] * (1 - fade[i]) + value * fade[i] : value
                    }
                    if !final {
                        for i in 0..<overlap { tails[prev+i] = result[offset + hop + i] }
                    }
                }
                try writers[stem].write(from: block)
            }
            emitted += writeCount
            if final { break }
            available -= hop
            for i in 0..<(available * channels) { inputPCM[i] = inputPCM[hop * channels + i] }
        }
        success = true
        return urls
    }

    private func predict(_ model: MLModel, _ source: [Float], _ channels: Int, _ count: Int) throws -> [Float] {
        let input = try MLMultiArray(shape: [1, 2, NSNumber(value: frames)], dataType: .float32)
        let inputStride = input.strides.map { $0.intValue }
        let x = input.dataPointer.assumingMemoryBound(to: Float.self)
        var sourceEnergy = 0.0
        for c in 0..<2 {
            for i in 0..<frames {
                let sample = i < count ? source[i * channels + min(c, channels - 1)] : 0
                guard sample.isFinite else { throw StemFailure("Non-finite input audio.") }
                x[c * inputStride[1] + i * inputStride[2]] = sample
                sourceEnergy += Double(sample) * Double(sample)
            }
        }
        var result = [Float](repeating: 0, count: frames * 8)
        if sourceEnergy < 1e-12 { return result }
        let values = try MLDictionaryFeatureProvider(dictionary: ["audio": MLFeatureValue(multiArray: input)])
        let out = try model.prediction(from: values)
        guard let y = out.featureValue(for: "sources")?.multiArrayValue,
              y.shape.map({ $0.intValue }) == [1, 4, 2, frames],
              y.dataType == .float16 || y.dataType == .float32 else {
            throw StemFailure("Unexpected HTDemucs output format.")
        }
        let strides = y.strides.map { $0.intValue }
        let data = y.dataPointer
        let order = [0, 2, 1, 3]
        for s in 0..<4 {
            for c in 0..<2 {
                let base = order[s] * strides[1] + c * strides[2]
                let dst = (s * 2 + c) * frames
                for i in 0..<count {
                    let index = base + i * strides[3]
                    let sample = y.dataType == .float16
                        ? Float(data.assumingMemoryBound(to: Float16.self)[index])
                        : data.assumingMemoryBound(to: Float.self)[index]
                    guard sample.isFinite, abs(sample) < 32 else { throw StemFailure("Invalid model output.") }
                    result[dst+i] = sample
                }
            }
        }
        // Reject silent, runaway or uncorrelated outputs before writing any part of this segment.
        var reconstructed = 0.0
        var residual = 0.0
        for c in 0..<2 {
            for i in 0..<count {
                let k = c * frames + i
                let sum = Double(result[k] + result[k+2*frames] + result[k+4*frames] + result[k+6*frames])
                let delta = sum - Double(source[i * channels + min(c,channels - 1)])
                reconstructed += sum * sum
                residual += delta * delta
            }
        }
        guard reconstructed > sourceEnergy * 0.001, residual < sourceEnergy * 0.95 else {
            throw StemFailure("Stem reconstruction failed validation. Try a different source or a shorter clip.")
        }
        return result
    }
}
#endif
