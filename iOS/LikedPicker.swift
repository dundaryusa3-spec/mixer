#if os(iOS)
import Foundation
import SwiftUI
import KodaCore
import AVFoundation
import AudioToolbox

struct LikedPicker: View {
    let rage: Bool
    let onPick: (URL, Song) -> Void
    @Environment(AppModel.self) private var app
    @Environment(KodaCore.Library.self) private var library
    @Environment(Downloads.self) private var downloads
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""
    @State private var selected: Song?
    @State private var start = 0.0
    @State private var job: Task<Void, Never>?
    @State private var focus: LikedMedia.Highlight?
    @State private var audition: AVAudioPlayer?
    @State private var playing: Task<Void, Never>?
    @State private var status = ""
    @State private var problem = ""
    @FocusState private var searching: Bool

    @Environment(\.colorScheme) private var scheme
    private var tint: Color {
        if scheme == .light {
            return rage ? Color(red: 0.78, green: 0.08, blue: 0.13) : Color(red: 0.01, green: 0.44, blue: 0.37)
        }
        return rage ? Color(red: 1, green: 0.23, blue: 0.26) : .mint
    }

    private var songs: [Song] {
        let text = query.trimmingCharacters(in: .whitespacesAndNewlines)
        return text.isEmpty ? library.liked : library.liked.filter {
            $0.title.localizedStandardContains(text) || $0.artistLine.localizedStandardContains(text)
        }
    }

    var body: some View {
        VStack(spacing: 16) {
            HStack(spacing: 12) {
                Image(systemName: "heart.fill").foregroundStyle(tint)
                    .frame(width: 44, height: 44).background(tint.opacity(0.14), in: Circle())
                VStack(alignment: .leading, spacing: 3) {
                    Text("Liked Songs").font(.title2.bold())
                    Text("\(library.liked.count) tracks · Studio source").font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                Button { job?.cancel(); dismiss() } label: {
                    Image(systemName: "xmark").frame(width: 42, height: 42)
                        .background(.thinMaterial, in: Circle())
                }.accessibilityLabel("Close")
            }
            HStack {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                TextField("Search songs and artists", text: $query)
                    .autocorrectionDisabled().focused($searching).submitLabel(.search)
                if !query.isEmpty {
                    Button { query = "" } label: { Image(systemName: "xmark.circle.fill") }
                        .accessibilityLabel("Clear search")
                }
            }.padding(14).background(.ultraThinMaterial, in: Capsule()).disabled(job != nil)

            let results = songs
            ScrollView {
                LazyVStack(spacing: 6) {
                    ForEach(results) { song in
                        Button {
                            searching = false
                            resetHighlight()
                            selected = song
                            start = 0
                            problem = ""
                        } label: { row(song) }.disabled(job != nil)
                    }
                }
                if results.isEmpty {
                    VStack(spacing: 12) {
                        Image(systemName: "heart.text.square").font(.largeTitle).foregroundStyle(tint)
                        Text(library.liked.isEmpty ? "Like a song in your library to use it here." : "Try a different title or artist.")
                            .multilineTextAlignment(.center).foregroundStyle(.secondary)
                    }.padding(.top, 54)
                }
            }.scrollDismissesKeyboard(.immediately)
            if let song = selected { selection(song) }
        }
        .padding(.horizontal, 18).padding(.vertical, 20)
        .background { MixerFrost().ignoresSafeArea() }
        .buttonStyle(.plain).tint(tint)
        .onDisappear { job?.cancel(); resetHighlight() }
    }

    private func row(_ song: Song) -> some View {
        let active = song.id == selected?.id
        return HStack(spacing: 12) {
            ArtworkView(artwork: song.artwork, size: 48, cornerRadius: 12)
            VStack(alignment: .leading, spacing: 5) {
                Text(song.title).font(.subheadline.weight(.semibold))
                Text(song.artistLine).font(.caption).foregroundStyle(.secondary)
            }.lineLimit(1)
            Spacer()
            if let seconds = song.duration { Text(clock(seconds)).font(.caption.monospacedDigit()).foregroundStyle(.secondary) }
            Image(systemName: active ? "checkmark.circle.fill" : "circle")
                .foregroundStyle(active ? tint : Color.primary.opacity(0.3))
        }
        .padding(9).background(active ? tint.opacity(0.14) : Color.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 18))
        .contentShape(Rectangle())
    }

    private func clock(_ seconds: Double) -> String {
        let time = seconds.isFinite ? Int(min(max(seconds, 0), 86_400_000)) : 0
        return String(format: "%d:%02d", time / 60, time % 60)
    }

    private func selection(_ song: Song) -> some View {
        let length = max(0, song.duration ?? 0)
        let span = min(length, LikedMedia.limit)
        return VStack(alignment: .leading, spacing: 12) {
            Text(song.title).font(.headline).lineLimit(1)
            if let focus {
                dropControls(focus, song: song)
            } else if length > span && length.isFinite {
                HStack {
                    Text("Drag to choose 90 seconds")
                    Spacer()
                    Text("\(clock(start)) – \(clock(start + span))").monospacedDigit().foregroundStyle(tint)
                }.font(.caption)
                GeometryReader { geo in
                    let width = geo.size.width
                    let block = min(width, max(12, width * CGFloat(span / length)))
                    let travel = max(width - block, 1)
                    ZStack(alignment: .leading) {
                        Capsule().fill(Color.primary.opacity(0.09))
                        Capsule().fill(tint.gradient).frame(width: block)
                            .offset(x: travel * CGFloat(start / (length - span)))
                    }.frame(height: 16).frame(height: 40).contentShape(Rectangle())
                        .gesture(DragGesture(minimumDistance: 0).onChanged { drag in
                            let ratio = min(1, max(0, (drag.location.x - block / 2) / travel))
                            start = Double(ratio) * (length - span)
                        })
                }.frame(height: 40).disabled(job != nil)
                .accessibilityElement().accessibilityLabel("Clip start").accessibilityValue(clock(start))
                .accessibilityAdjustableAction { direction in
                    start = max(0, min(length - span, start + (direction == .increment ? 1 : -1)))
                }
            } else if length == 0 {
                Text("Imports up to the first 90 seconds.").font(.caption)
            }
            if !problem.isEmpty { Text(problem).font(.footnote).foregroundStyle(.orange) }
            if let job {
                HStack {
                    ProgressView().tint(tint)
                    Text(status).font(.footnote)
                    Spacer()
                    Button { job.cancel() } label: {
                        Text("Cancel").font(.subheadline.bold()).padding(12).background(.thinMaterial, in: Capsule())
                    }
                }
            } else if focus == nil {
                HStack(spacing: 8) {
                    Button { prepare(song, findDrop: true) } label: {
                        Label("Find drop", systemImage: "scope")
                            .foregroundStyle(tint).frame(maxWidth: .infinity)
                            .padding(.vertical, 14).background(tint.opacity(0.14), in: Capsule())
                    }
                    Button { prepare(song, findDrop: false) } label: {
                        Label("Use in Studio", systemImage: "waveform")
                            .foregroundStyle(scheme == .light ? Color.white : Color.black).frame(maxWidth: .infinity)
                            .padding(.vertical, 14).background(tint.gradient, in: Capsule())
                    }
                }.font(.subheadline.bold()).lineLimit(1).minimumScaleFactor(0.78)
            }
        }.padding(16).background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 23))
    }

    private func dropControls(_ result: LikedMedia.Highlight, song: Song) -> some View {
        VStack(spacing: 12) {
            HStack(spacing: 10) {
                Button { toggle(result.excerpt.url) } label: {
                    Image(systemName: audition == nil ? "play.fill" : "stop.fill")
                        .frame(width: 44, height: 44).background(tint.opacity(0.2), in: Circle())
                }.accessibilityLabel(audition == nil ? "Preview drop" : "Stop preview")
                VStack(alignment: .leading, spacing: 4) {
                    Text("Drop at \(clock(result.impact))").font(.subheadline.bold()).foregroundStyle(tint)
                    Text("Preview starts at \(clock(result.start))").font(.caption.monospacedDigit())
                }
                Spacer()
                Button { resetHighlight(); problem = "" } label: {
                    Image(systemName: "slider.horizontal.3").frame(width: 40, height: 40)
                        .background(.thinMaterial, in: Circle())
                }.accessibilityLabel("Return to manual selection")
            }
            HStack(spacing: 8) {
                Button { choose(result.excerpt, song) } label: {
                    Text("Use drop · \(Int(result.excerpt.duration.rounded()))s")
                        .foregroundStyle(scheme == .light ? Color.white : Color.black).frame(maxWidth: .infinity)
                        .padding(.vertical, 14).background(tint.gradient, in: Capsule())
                }
                Button { choose(result.context, song) } label: {
                    Text("Context · \(Int(result.context.duration.rounded()))s")
                        .foregroundStyle(tint).frame(maxWidth: .infinity)
                        .padding(.vertical, 14).background(tint.opacity(0.14), in: Capsule())
                }
            }.font(.subheadline.bold()).lineLimit(1).minimumScaleFactor(0.78)
        }
    }

    private func toggle(_ url: URL) {
        if audition != nil { stopPreview(); return }
        do {
            app.player.pause()
            let player = try AVAudioPlayer(contentsOf: url)
            guard player.play() else { throw SoundFailure("Check the audio output and try again.") }
            problem = ""
            audition = player
            playing = Task { @MainActor in
                while !Task.isCancelled, player.isPlaying {
                    try? await Task.sleep(for: .milliseconds(100))
                }
                if !Task.isCancelled { audition = nil; playing = nil }
            }
        } catch {
            problem = error.localizedDescription
        }
    }

    private func stopPreview() {
        playing?.cancel()
        playing = nil
        audition?.stop()
        audition = nil
    }

    private func resetHighlight(keeping url: URL? = nil) {
        stopPreview()
        focus?.discard(keeping: url)
        focus = nil
    }

    private func choose(_ clip: LikedMedia.Clip, _ song: Song) {
        resetHighlight(keeping: clip.url)
        var chosen = song
        chosen.duration = clip.duration
        onPick(clip.url, chosen)
        dismiss()
    }

    private func prepare(_ song: Song, findDrop: Bool) {
        guard job == nil else { return }
        problem = ""
        status = findDrop ? "Scanning the full song…" : "Opening audio…"
        let reader = LikedMedia()
        let offset: Double? = findDrop ? nil : start
        job = Task { @MainActor in
            defer { job = nil }
            do {
                let output: LikedMedia.Output
                if let file = LikedMedia.creation(song.id) {
                    output = try await reader.prepare(file, offset: offset)
                } else {
                    guard LikedMedia.isVideoID(song.id) else {
                        throw SoundFailure("This item has no playable source. Choose another song or import a local file.")
                    }
                    let cached = URL.applicationSupportDirectory.appending(path: "Koda/Audio/\(song.id).m4a")
                    if downloads.store.entry(song.id)?.isComplete == true,
                       let local = try? await reader.prepare(cached, offset: offset) {
                        output = local
                    } else {
                        try Task.checkCancellation()
                        status = "Finding the stream…"
                        let stream = try await app.music.stream(for: song.id)
                        try Task.checkCancellation()
                        status = findDrop ? "Loading and scanning the full song…" : "Preparing audio…"
                        output = try await reader.fetch(stream, cellular: downloads.allowsCellular, offset: offset)
                    }
                }
                switch output {
                case .single(let clip):
                    if Task.isCancelled { clip.discard(); return }
                    choose(clip, song)
                case .highlight(let result):
                    if Task.isCancelled { result.discard(); return }
                    focus = result
                    toggle(result.excerpt.url)
                }
            } catch {
                if !Task.isCancelled {
                    problem = error.localizedDescription + " Check the track in iKoda or import a local file."
                }
            }
        }
    }
}

private actor LikedMedia {
    nonisolated static let limit = 90.0
    nonisolated struct Clip: Sendable {
        let url: URL
        let duration: Double
        func discard() { try? FileManager.default.removeItem(at: url) }
    }

    nonisolated struct Highlight: Sendable {
        let start: Double
        let impact: Double
        let excerpt: Clip
        let context: Clip

        func discard(keeping url: URL? = nil) {
            if excerpt.url != url { excerpt.discard() }
            if context.url != url { context.discard() }
        }
    }

    nonisolated enum Output: Sendable {
        case single(Clip)
        case highlight(Highlight)
    }

    nonisolated static func isVideoID(_ id: String) -> Bool {
        id.utf8.count == 11 && id.utf8.allSatisfy {
            (48...57).contains($0) || (65...90).contains($0) || (97...122).contains($0) || $0 == 45 || $0 == 95
        }
    }

    nonisolated static func creation(_ id: String) -> URL? {
        guard id.hasPrefix("mixer-") else { return nil }
        let name = String(id.dropFirst(6))
        let url = Engine.music.appending(path: name)
        guard name == url.lastPathComponent, ["wav", "mp3"].contains(url.pathExtension),
              UUID(uuidString: url.deletingPathExtension().lastPathComponent) != nil else { return nil }
        return url
    }

    func fetch(_ stream: ResolvedStream, cellular: Bool, offset: Double?) async throws -> Output {
        let temp = URL.temporaryDirectory.appending(path: UUID().uuidString + ".m4a")
        defer { try? FileManager.default.removeItem(at: temp) }
        let maxSize: Int64 = 160 * 1024 * 1024
        guard let length = stream.contentLength, length > 0 else {
            var request = URLRequest(url: stream.url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 30)
            request.allowsCellularAccess = cellular
            request.setValue(stream.userAgent, forHTTPHeaderField: "User-Agent")
            let (file, response) = try await URLSession.shared.download(for: request)
            defer { try? FileManager.default.removeItem(at: file) }
            guard (response as? HTTPURLResponse)?.statusCode == 200,
                  let size = try file.resourceValues(forKeys: [.fileSizeKey]).fileSize,
                  size > 0, size <= Int(maxSize) else {
                throw SoundFailure("The complete stream is unavailable. Try an offline copy.")
            }
            try FileManager.default.moveItem(at: file, to: temp)
            return try prepare(temp, offset: offset)
        }
        guard length <= maxSize else {
            throw SoundFailure("Downloads over 160 MB need an offline copy.")
        }
        guard FileManager.default.createFile(atPath: temp.path, contents: nil) else {
            throw SoundFailure("Free some storage and try again.")
        }
        let file = try FileHandle(forWritingTo: temp)
        do {
            var cursor: Int64 = 0
            while cursor < length {
                try Task.checkCancellation()
                let end = min(length, cursor + 1_048_576)
                var request = URLRequest(url: stream.url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 30)
                request.allowsCellularAccess = cellular
                request.setValue(stream.userAgent, forHTTPHeaderField: "User-Agent")
                request.setValue("bytes=\(cursor)-\(end - 1)", forHTTPHeaderField: "Range")
                let (piece, response) = try await URLSession.shared.download(for: request)
                defer { try? FileManager.default.removeItem(at: piece) }
                guard let http = response as? HTTPURLResponse else { throw URLError(.badServerResponse) }
                let complete = http.statusCode == 200 && cursor == 0
                let range = http.value(forHTTPHeaderField: "Content-Range")
                guard complete || (http.statusCode == 206 && range == "bytes \(cursor)-\(end - 1)/\(length)") else {
                    throw SoundFailure("Stream unavailable (HTTP \(http.statusCode)).")
                }
                let expected = complete ? length : end - cursor
                let size = try piece.resourceValues(forKeys: [.fileSizeKey]).fileSize
                guard size == Int(expected) else { throw URLError(.cannotDecodeContentData) }
                let chunk = try FileHandle(forReadingFrom: piece)
                defer { try? chunk.close() }
                var read: Int64 = 0
                while let data = try chunk.read(upToCount: 128 * 1024), !data.isEmpty {
                    try Task.checkCancellation()
                    try file.write(contentsOf: data)
                    read += Int64(data.count)
                }
                guard read == expected else { throw URLError(.networkConnectionLost) }
                cursor += read
            }
            try file.close()
        } catch {
            try? file.close()
            throw error
        }
        return try prepare(temp, offset: offset)
    }

    func prepare(_ source: URL, offset: Double?) throws -> Output {
        if let offset { return .single(try convert(source, offset: offset, duration: Self.limit)) }
        try Task.checkCancellation()
        let region = try DropFinder.scan(source)
        guard region.start.isFinite, region.impact.isFinite, region.end.isFinite,
              region.start >= 0, region.end > region.start else {
            throw SoundFailure("No clear drop found. Choose a section manually.")
        }
        let input = try AVAudioFile(forReading: source)
        let length = Double(input.length) / input.processingFormat.sampleRate
        let excerpt = try convert(source, offset: region.start, duration: min(15, region.end - region.start))
        do {
            let start = max(0, min(length - Self.limit, region.impact - Self.limit / 2))
            let context = try convert(source, offset: start, duration: Self.limit)
            return .highlight(Highlight(start: region.start, impact: region.impact, excerpt: excerpt, context: context))
        } catch {
            excerpt.discard()
            throw error
        }
    }

    private func convert(_ source: URL, offset: Double, duration: Double) throws -> Clip {
        try Task.checkCancellation()
        var handle: ExtAudioFileRef?
        guard ExtAudioFileOpenURL(source as CFURL, &handle) == noErr, let audio = handle else {
            throw SoundFailure("The audio is missing, protected or unsupported.")
        }
        defer { ExtAudioFileDispose(audio) }
        var format = AudioStreamBasicDescription(mSampleRate: 48_000, mFormatID: kAudioFormatLinearPCM,
            mFormatFlags: kAudioFormatFlagsNativeFloatPacked, mBytesPerPacket: 8, mFramesPerPacket: 1,
            mBytesPerFrame: 8, mChannelsPerFrame: 2, mBitsPerChannel: 32, mReserved: 0)
        var size = UInt32(MemoryLayout<AudioStreamBasicDescription>.size)
        guard ExtAudioFileSetProperty(audio, kExtAudioFileProperty_ClientDataFormat, size, &format) == noErr else {
            throw SoundFailure("The audio cannot be converted to stereo PCM.")
        }
        if offset > 0 {
            var native = AudioStreamBasicDescription()
            guard ExtAudioFileGetProperty(audio, kExtAudioFileProperty_FileDataFormat, &size, &native) == noErr,
                  (8_000...384_000).contains(native.mSampleRate), offset.isFinite, offset < 86_400_000,
                  ExtAudioFileSeek(audio, Int64(native.mSampleRate * offset)) == noErr else {
                throw SoundFailure("Choose an earlier start time.")
            }
        }
        let output = URL.temporaryDirectory.appending(path: "Liked-\(UUID().uuidString).wav")
        var finished = false
        defer { if !finished { try? FileManager.default.removeItem(at: output) } }
        let frames = Int((duration * 48_000).rounded())
        var pcm = [Float]()
        var buffer = [Float](repeating: 0, count: 16_384)
        while pcm.count / 2 < frames {
            try Task.checkCancellation()
            var count = UInt32(min(8_192, frames - pcm.count / 2))
            let code = buffer.withUnsafeMutableBytes { bytes in
                var list = AudioBufferList(mNumberBuffers: 1, mBuffers: AudioBuffer(
                    mNumberChannels: 2, mDataByteSize: UInt32(bytes.count), mData: bytes.baseAddress))
                return ExtAudioFileRead(audio, &count, &list)
            }
            guard code == noErr else { throw SoundFailure("Audio decoding failed (\(code)).") }
            if count == 0 { break }
            pcm.append(contentsOf: buffer.prefix(Int(count) * 2))
        }
        guard !pcm.isEmpty else { throw SoundFailure("This section is empty. Try an earlier start time.") }
        // A 12 ms raised cosine at the edit edges prevents clicks during repeated previews.
        let fade = min(576, pcm.count / 4)
        for i in 0..<fade {
            let gain = Float(0.5 - 0.5 * cos(Double.pi * Double(i) / Double(fade)))
            let last = pcm.count - 2 - 2 * i
            pcm[2 * i] *= gain
            pcm[2 * i + 1] *= gain
            pcm[last] *= gain
            pcm[last + 1] *= gain
        }
        try StudioPCM.write(pcm, output)
        try Task.checkCancellation()
        let check = try AVAudioFile(forReading: output)
        guard check.length == Int64(pcm.count / 2) else { throw SoundFailure("Incomplete WAV file.") }
        finished = true
        return Clip(url: output, duration: Double(check.length) / 48_000)
    }
}
#endif
