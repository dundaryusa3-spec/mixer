#if os(iOS)
import Foundation
import SwiftUI
import UIKit
import CryptoKit
import KodaCore

struct MixerButton: View {
    var library = false
    @State private var open = false
    var body: some View {
        Button(library ? "My creations" : "Create music", systemImage: library ? "waveform" : "waveform.badge.plus") { open = true }
            .sheet(isPresented: $open) { MixerStudio(showTracks: library) }
    }
}

private nonisolated struct Weight: Decodable, Sendable {
    let name: String
    let url: URL
    let size: Int64
    let hash: String
}

private nonisolated enum Engine {
    static let folder = URL.applicationSupportDirectory.appending(path: "Models", directoryHint: .isDirectory)
    static let music = URL.documentsDirectory.appending(path: "Music", directoryHint: .isDirectory)
    static let words = URL.applicationSupportDirectory.appending(path: "MixerLyrics", directoryHint: .isDirectory)
    static func weights() throws -> [Weight] {
        guard let file = Bundle.main.url(forResource: "models", withExtension: "json") else { throw CocoaError(.fileNoSuchFile) }
        return try JSONDecoder().decode([Weight].self, from: Data(contentsOf: file)).filter { !$0.name.contains("-base-") && !$0.name.contains("-sft-") }
    }
    static func installed(_ item: Weight) -> Bool {
        let file = folder.appending(path: item.name)
        return (try? file.resourceValues(forKeys: [.fileSizeKey]).fileSize) == Int(item.size)
    }
    static func prepare(_ item: Weight) async throws {
        let fm = FileManager.default
        var directory = folder
        try fm.createDirectory(at: directory, withIntermediateDirectories: true)
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try directory.setResourceValues(values)
        if installed(item) { return }
        let (tmp,response) = try await URLSession.shared.download(from: item.url)
        defer { try? fm.removeItem(at: tmp) }
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
        let handle = try FileHandle(forReadingFrom: tmp)
        defer { try? handle.close() }
        var hash = SHA256()
        while let bytes = try handle.read(upToCount: 1_048_576), !bytes.isEmpty {
            try Task.checkCancellation()
            hash.update(data: bytes)
        }
        guard hash.finalize().map({String(format: "%02x", $0)}).joined() == item.hash else { throw CocoaError(.fileReadCorruptFile) }
        let dest = folder.appending(path: item.name)
        if fm.fileExists(atPath: dest.path) { try fm.removeItem(at: dest) }
        try fm.moveItem(at: tmp, to: dest)
    }
    static func render(json: String, file: URL, planning: Bool) throws {
        try FileManager.default.createDirectory(at: music, withIntermediateDirectories: true)
        let code = renderSong(folder.path, json, file.path, planning, "", "", "")
        guard code == 0 else {
            try? FileManager.default.removeItem(at: file)
            throw NSError(domain:"Mixer",code:Int(code),userInfo:[NSLocalizedDescriptionKey:"ACE-Step failed (\(code)). Try a shorter track."])
        }
    }
}

@MainActor @Observable private final class StudioState {
    static let shared = StudioState()
    var songs = [Song]()
    var title = ""
    var style = ""
    var lyrics = ""
    var format = "mp3"
    var duration = 30
    var bpm = 0
    var planning = true
    var busy = false
    var message = ""
    var ready = (try? Engine.weights().allSatisfy(Engine.installed)) == true
    private let index = URL.applicationSupportDirectory.appending(path: "MixerSongs.json")
    init() {
        songs = (try? JSONDecoder().decode([Song].self, from: Data(contentsOf:index))) ?? []
        refresh()
    }
    func refresh() {
        let urls = (try? FileManager.default.contentsOfDirectory(at: Engine.music, includingPropertiesForKeys: [.creationDateKey])) ?? []
        let ids = Set(urls.map { "mixer-" + $0.lastPathComponent })
        songs.removeAll { !ids.contains($0.id) }
        for url in urls where ["wav","mp3"].contains(url.pathExtension) && UUID(uuidString:url.deletingPathExtension().lastPathComponent) != nil {
            let id = "mixer-" + url.lastPathComponent
            if !songs.contains(where: { $0.id == id }) {
                songs.append(Song(id:id,title:"Track " + String(url.lastPathComponent.prefix(8)),artistLine:"Mixer"))
            }
        }
    }
    func file(_ song: Song) -> URL { Engine.music.appending(path: String(song.id.dropFirst(6))) }
    func save() throws { try JSONEncoder().encode(songs).write(to:index, options:.atomic) }
    func remove(_ song: Song) {
        do {
            try FileManager.default.removeItem(at:file(song))
            try? FileManager.default.removeItem(at:Engine.words.appending(path:file(song).deletingPathExtension().lastPathComponent + ".txt"))
            songs.removeAll { $0.id == song.id }
            try save()
        } catch { message = error.localizedDescription }
    }
    func run() {
        guard !busy else { return }
        busy = true
        UIApplication.shared.isIdleTimerDisabled = true
        Task {
            defer { busy = false; UIApplication.shared.isIdleTimerDisabled = false }
            do {
                let items = try Engine.weights()
                if !items.allSatisfy(Engine.installed) {
                    for (i,item) in items.enumerated() where !Engine.installed(item) {
                        message = "Installing model \(i+1) of \(items.count). Keep Mixer open."
                        try await Task.detached(priority:.utility) { try await Engine.prepare(item) }.value
                    }
                    ready = true
                    message = "Models installed. You can generate offline."
                    return
                }
                let prompt = style.trimmingCharacters(in:.whitespacesAndNewlines)
                guard !prompt.isEmpty else { message = "Enter a music style."; return }
                let base = UUID().uuidString
                let output = Engine.music.appending(path:base + "." + format)
                let plan = planning
                let body: [String:Any] = ["caption":prompt,"lyrics":lyrics.isEmpty ? "[Instrumental]" : lyrics,
                    "duration":duration,"bpm":bpm,"inference_steps":8,"shift":3,"seed":-1,"output_format":format == "wav" ? "wav16" : "mp3"]
                let json = String(decoding:try JSONSerialization.data(withJSONObject:body),as:UTF8.self)
                guard json.utf8.count <= 32768 else { message = "Shorten the prompt or lyrics."; return }
                message = "Generating on iPhone. Keep Mixer open."
                try await Task.detached(priority:.userInitiated) { try Engine.render(json:json,file:output,planning:plan) }.value
                let song = Song(id:"mixer-" + output.lastPathComponent,title:title.isEmpty ? String(prompt.prefix(48)) : title,artistLine:prompt,duration:Double(duration))
                songs.insert(song,at:0)
                try save()
                if !lyrics.isEmpty {
                    try FileManager.default.createDirectory(at:Engine.words,withIntermediateDirectories:true)
                    try lyrics.write(to:Engine.words.appending(path:base + ".txt"),atomically:true,encoding:.utf8)
                }
                message = "Saved to My creations."
            } catch { message = error.localizedDescription }
        }
    }
}

private struct MixerStudio: View {
    @Environment(Player.self) private var player
    @Environment(\.dismiss) private var dismiss
    @State private var state = StudioState.shared
    @State private var pending: Song?
    @State var showTracks: Bool
    var body: some View {
        @Bindable var editor = state
        NavigationStack {
            Form {
                Picker("Studio",selection:$showTracks) {
                    Text("Create").tag(false)
                    Text("My creations").tag(true)
                }.pickerStyle(.segmented)
                if showTracks {
                    if state.songs.isEmpty {
                        ContentUnavailableView("No creations yet",systemImage:"waveform")
                    }
                    ForEach(state.songs) { song in
                        SongRow(song:song) {
                            player.play(state.songs,startAt:state.songs.firstIndex(of:song) ?? 0)
                            dismiss()
                        }.swipeActions {
                            Button("Delete",systemImage:"trash",role:.destructive) { pending = song }
                            ShareLink(item:state.file(song)).tint(.blue)
                        }
                    }
                } else {
                    Section("Song") {
                        TextField("Title",text:$editor.title)
                        TextField("Style, instruments and mood",text:$editor.style,axis:.vertical).lineLimit(2...5)
                        TextField("Lyrics · leave blank for instrumental",text:$editor.lyrics,axis:.vertical).lineLimit(3...9)
                    }.disabled(state.busy)
                    Section("Audio") {
                        Stepper("Duration · \(state.duration)s",value:$editor.duration,in:1...120)
                        Picker("BPM",selection:$editor.bpm) {
                            Text("Auto").tag(0)
                            ForEach(30...300,id:\.self) { Text(String($0)).tag($0) }
                        }
                        Picker("Format",selection:$editor.format) {
                            Text("MP3").tag("mp3")
                            Text("WAV").tag("wav")
                        }
                        Toggle("AI planning",isOn:$editor.planning)
                    }.disabled(state.busy)
                    Section {
                        Button(state.ready ? "Generate track" : "Download models · 3.8 GB") { state.run() }
                            .disabled(state.busy)
                    } footer: {
                        Text("ACE-Step 1.5 · Turbo Q6_K. Generation runs on this iPhone.")
                    }
                }
                if !state.message.isEmpty {
                    HStack { if state.busy { ProgressView() }; Text(state.message) }
                }
            }
            .navigationTitle("Studio")
            .toolbar { ToolbarItem(placement:.confirmationAction) { Button("Done") { dismiss() } } }
            .onAppear { if !state.busy { state.refresh() } }
            .alert("Delete this audio file?",isPresented:Binding(get:{pending != nil},set:{ if !$0 { pending = nil } })) {
                Button("Delete",role:.destructive) { if let song = pending { state.remove(song) } }
                Button("Cancel",role:.cancel) {}
            }
        }
    }
}
#endif
