#if os(iOS)
import Foundation
import SwiftUI
import UIKit
import CryptoKit
import AVFoundation
import UniformTypeIdentifiers
import SafariServices
import KodaCore

struct MixerButton: View {
    var library = false
    @State private var open = false
    var body: some View {
        Button(library ? "My creations" : "Create music", systemImage: library ? "waveform" : "waveform.badge.plus") { open = true }
            .fullScreenCover(isPresented: $open) { if library { MixerStudio(showTracks:true) } else { TouchStudio() } }
    }
}

nonisolated struct Weight: Decodable, Sendable {
    let name: String
    let url: URL
    let size: Int64
    let hash: String
}

nonisolated enum Engine {
    static let folder = URL.applicationSupportDirectory.appending(path: "Models", directoryHint: .isDirectory)
    static let music = URL.documentsDirectory.appending(path: "Music", directoryHint: .isDirectory)
    static let words = URL.applicationSupportDirectory.appending(path: "MixerLyrics", directoryHint: .isDirectory)
    private static let manifest: Result<[Weight],Error> = Result { try readWeights() }
    static func weights() throws -> [Weight] { try manifest.get() }
    private static func readWeights() throws -> [Weight] {
        guard let file = Bundle.main.url(forResource: "models", withExtension: "json") else { throw CocoaError(.fileNoSuchFile) }
        return try JSONDecoder().decode([Weight].self, from: Data(contentsOf: file))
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
    static func render(json: String, file: URL, planning: Bool, source: String, reference: String, adapter: String) throws {
        try FileManager.default.createDirectory(at: music, withIntermediateDirectories: true)
        try Task.checkCancellation()
        let code = autoreleasepool { renderSong(folder.path, json, file.path, planning, source, reference, adapter) }
        guard code == 0 else {
            try? FileManager.default.removeItem(at: file)
            throw NSError(domain:"Mixer",code:Int(code),userInfo:[NSLocalizedDescriptionKey:"ACE-Step failed (\(code)). Try a shorter track."])
        }
    }
}

@MainActor @Observable final class StudioState {
    static let shared = StudioState()
    var songs = [Song]()
    var title = ""
    var style = ""
    var timing = ""
    var lyrics = ""
    private var automaticDraft = ""
    private var draftStyle = ""
    private var draftLanguage = ""
    var isAutomaticLyrics:Bool { !lyrics.isEmpty && lyrics == automaticDraft }
    var needsLyrics:Bool {
        guard !options.instrumental, options.mode == "text2music", !style.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty else {return false}
        if lyrics.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty {return true}
        return lyrics == automaticDraft && (style != draftStyle || options.language != draftLanguage)
    }
    func previewLyrics() {
        guard needsLyrics, !busy, missing.isEmpty else { return }
        run("lyrics")
    }
    private func draftWords() async throws {
        let before = lyrics, caption = style, language = options.language
        var plan = options
        plan.tempo = 0; plan.meter = ""; plan.seconds = duration; plan.gridTiming = nil
        let url = URL.temporaryDirectory.appending(path:UUID().uuidString+".json")
        defer { try? FileManager.default.removeItem(at:url) }
        let json = try plan.json(caption,"","inspire")
        message = "Writing lyrics for your style…"
        try await Task.detached(priority:.userInitiated) {
            try Engine.render(json:json,file:url,planning:true,source:"",reference:"",adapter:"")
        }.value
        try Task.checkCancellation()
        guard lyrics == before, style == caption, options.language == language, needsLyrics else {
            throw MixError("Song settings changed. Your edits were kept.")
        }
        let info = try JSONSerialization.jsonObject(with:Data(contentsOf:url)) as? [String:Any]
        guard let words=(info?["lyrics"] as? String)?.trimmingCharacters(in:.whitespacesAndNewlines),
              !words.isEmpty,words.lowercased() != "[instrumental]" else {
            throw MixError("No vocal lines returned. Add a vocal description or enter lyrics.")
        }
        lyrics=words; automaticDraft=words; draftStyle=caption; draftLanguage=language; timing=""
        bpm=(info?["bpm"] as? Int).flatMap { (30...300).contains($0) ? $0 : nil } ?? 0
        message="Lyrics ready."
    }
    var format = "mp3"
    var duration = 30
    var bpm = 0
    var planning = true
    var busy = false
    var message = ""
    private let index = URL.applicationSupportDirectory.appending(path: "MixerSongs.json")
    init() {
        songs = (try? JSONDecoder().decode([Song].self, from: Data(contentsOf:index))) ?? []
        if UserDefaults.standard.bool(forKey:"mixer.rage.max") {setRageMax()} else if UserDefaults.standard.bool(forKey:"mixer.rage") {setRage()}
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
        guard !busy else { return }
        do {
            try FileManager.default.removeItem(at:file(song))
            try? FileManager.default.removeItem(at:Engine.words.appending(path:file(song).deletingPathExtension().lastPathComponent + ".txt"))
            songs.removeAll { $0.id == song.id }
            try save()
        } catch { message = error.localizedDescription }
    }
    var options = MixOptions()
    var source: URL?
    var reference: URL?
    var adapter: URL?
    var importing = "source"
    var operation: Task<Void,Never>?
    var phase = ""
    var items: [Weight] {
        let model = "v15-" + options.model + "-"
        let lm = options.pro ? "1.7B" : "0.6B"
        return ((try? Engine.weights()) ?? []).filter { w in
            if w.name.contains("v15-") { return w.name.contains(model) }
            if w.name.contains("5Hz-lm") { return w.name.contains(lm) }
            return true
        }
    }
    var missing: [Weight] { items.filter { !Engine.installed($0) } }
    var actionTitle: String {
        if busy { return "Working…" }
        let bytes = missing.reduce(Int64(0)) { $0 + $1.size }
        if bytes > 0 { return String(format:"Download models · %.2f GB",Double(bytes)/1e9) }
        return options.mode == "edit" ? "Save edited copy" : "Generate · " + options.label
    }
    func load(_ url:URL) {
        guard !busy else { return }
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        do {
            let dir = URL.temporaryDirectory.appending(path:UUID().uuidString)
            try FileManager.default.createDirectory(at:dir,withIntermediateDirectories:true)
            let target = dir.appending(path:url.lastPathComponent)
            if importing == "adapter" && url.pathExtension.lowercased() != "safetensors" { throw MixError("Select a .safetensors LoRA file.") }
            try FileManager.default.copyItem(at:url,to:target)
            if importing == "adapter" { adapter = target }
            else {
                let a = try AVAudioFile(forReading:target)
                let seconds = Int(Double(a.length)/a.processingFormat.sampleRate)
                if importing == "source" {
                    source = target; options.trim = 0
                    duration = min(300,max(1,seconds))
                    options.end = min(10,duration)
                } else { reference = target }
            }
            message = ""
        } catch { message = error.localizedDescription }
    }
    func restore(_ song:Song) {
        guard !busy else { return }
        automaticDraft = ""; draftStyle = ""; draftLanguage = ""
        style = song.artistLine; title = song.title
        let key = file(song).deletingPathExtension().lastPathComponent
        lyrics = (try? String(contentsOf:Engine.words.appending(path:key+".txt"),encoding:.utf8)) ?? ""
        if let data = try? Data(contentsOf:Engine.words.appending(path:key+".json")),
           let old = try? JSONDecoder().decode(MixOptions.self,from:data) {
            options=old; UserDefaults.standard.set(rage,forKey:"mixer.rage"); UserDefaults.standard.set(rageMax,forKey:"mixer.rage.max"); timing=old.gridTiming ?? ""; bpm=old.tempo; duration=old.seconds; format=old.output; planning=old.plan
        }
        source=nil;reference=nil;adapter=nil
        message = "Settings restored. Select any external audio or LoRA files again."
    }
    func setPro(_ on:Bool) {
        options.rage=false
        options.rageMax=false
        options.batch=1
        UserDefaults.standard.set(false,forKey:"mixer.rage.max")
        UserDefaults.standard.set(false,forKey:"mixer.rage")
        options.shift=on ? 1:3
        options.topK=0;options.topP=0.9
        options.pro=on
        options.model=options.stems ? "base":(on ? "sft":"turbo")
        options.steps=on || options.stems ? 50:8
        options.scale=on ? 5:1
        options.temperature=on ? 0.72:0.85
        options.solver=on ? "dpm3m":"euler"
        format=on ? "wav24":"mp3"
        planning=true
    }
    func run(_ purpose:String = "generate") {
        guard !busy else { return }
        guard (1...300).contains(duration) else { message="Choose a duration between 1 and 300 seconds."; return }
        if purpose == "generate" && options.mode != "edit" && style.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty && missing.isEmpty {
            message="Describe your sound first."; return
        }
        busy = true
        message = "Preparing…"
        resetMixer()
        UIApplication.shared.isIdleTimerDisabled = true
        operation = Task {
            defer { busy=false; operation=nil; phase=""; UIApplication.shared.isIdleTimerDisabled=false }
            do {
                try Task.checkCancellation()
                if options.mode != "edit" || purpose != "generate" {
                    guard items.count == 4 else { throw MixError("Model list is missing.") }
                    let needed=missing
                    if !needed.isEmpty {
                        for (i,item) in needed.enumerated() {
                            message="Downloading \(i+1) of \(needed.count) · \(item.name)"
                            let task=Task.detached(priority:.utility) { try await Engine.prepare(item) }
                            try await withTaskCancellationHandler(operation:{try await task.value},onCancel:{task.cancel()})
                        }
                        message="Models verified. Ready to generate."
                        return
                    }
                }
                try Task.checkCancellation()
                await ImagePipeline.shared.releaseDecodedArtForRender()
                let monitor = Task.detached(priority:.utility) { await RenderDiagnostics.monitor() }
                defer { monitor.cancel() }
                try Task.checkCancellation()
                if (purpose == "generate" || purpose == "lyrics") && needsLyrics { try await draftWords() }
                if purpose == "lyrics" { return }
                try await produce(purpose)
            } catch { message=Task.isCancelled ? "Cancelled" : error.localizedDescription }
        }
    }
    func produce(_ purpose:String) async throws {
        let prompt=style.trimmingCharacters(in:.whitespacesAndNewlines)
        var cfg=options
        if cfg.rage==true { cfg.steps=100;cfg.pro=true;cfg.model=cfg.stems ? "base":"sft" }
        if cfg.rageMax==true { cfg.batch=max(3,cfg.batch);cfg.solver="dpm3m" }
        cfg.gridTiming=timing
        cfg.seconds=duration;cfg.output=format;cfg.tempo=0;cfg.meter="";cfg.plan=true
        cfg.batch = cfg.rageMax == true ? 3 : 1
        cfg.fade=0;cfg.gain=1
        if cfg.mode.hasPrefix("cover") { cfg.noise = cfg.mode == "cover" ? 0.3 : 0.05 }
        let work=URL.temporaryDirectory.appending(path:UUID().uuidString)
        try FileManager.default.createDirectory(at:work,withIntermediateDirectories:true)
        defer { try? FileManager.default.removeItem(at:work) }
        var input="", ref=""
        if cfg.mode != "text2music" && purpose=="generate" {
            guard let src=source else { throw MixError("Select source audio.") }
            if cfg.mode=="repaint" && (cfg.end<=cfg.start || cfg.end>duration) { throw MixError("Choose a region inside the selected clip.") }
            message="Preparing source audio…"
            let clip=work.appending(path:"source.wav")
            let config=cfg
            let actual=try await Task.detached { try Engine.clip(src,to:clip,config:config) }.value
            if cfg.mode=="repaint" && Double(cfg.end)>actual+0.05 { throw MixError("Repaint end exceeds the source length.") }
            cfg.seconds=max(1,Int(actual.rounded()))
            input=clip.path
        }
        if cfg.mode != "edit" && prompt.isEmpty { throw MixError("Describe the music first.") }
        if let refFile=reference, purpose=="generate",cfg.mode != "edit" {
            let target=work.appending(path:"ref.wav")
            _ = try await Task.detached { try Engine.clip(refFile,to:target,config:MixOptions()) }.value
            ref=target.path
        }
        let total = purpose=="generate" && cfg.mode != "edit" ? cfg.batch : 1
        let srcPath=input,refPath=ref,adapterPath=adapter?.path ?? ""
        let preferred=cfg.seed.isEmpty ? Int.random(in:1...2_000_000_000) : Int(cfg.seed)
        guard let preferred, (0...4294967290).contains(preferred) else {throw MixError("Invalid seed.")}
        for n in 0..<total {
            try Task.checkCancellation()
            let base=UUID().uuidString
            cfg.seed=String(preferred+n)
            let ext=cfg.mode=="edit" ? "wav" : (format=="mp3" ? "mp3":"wav")
            let output=Engine.music.appending(path:base+"."+ext)
            let result=work.appending(path:purpose=="generate" ? base+"."+ext : "plan.json")
            if cfg.mode=="edit" && purpose=="generate" {
                try FileManager.default.copyItem(atPath:input,toPath:result.path)
            } else {
                let json=try cfg.json(prompt,lyrics,purpose)
                let think=cfg.plan && cfg.mode=="text2music"
                phase="\(n+1) / \(total)"
                message="Starting · "+phase
                try await Task.detached(priority:.userInitiated) {
                    try Engine.render(json:json,file:result,planning:think,source:srcPath,reference:refPath,adapter:adapterPath)
                }.value
                try Task.checkCancellation()
                if purpose != "generate" {
                    let data=try Data(contentsOf:result)
                    let obj=try JSONSerialization.jsonObject(with:data) as? [String:Any]
                    if let text=obj?["caption"] as? String,!text.isEmpty {style=text}
                    if let text=obj?["lyrics"] as? String,!text.isEmpty {lyrics=text}
                    if let tempo=obj?["bpm"] as? Int,(30...300).contains(tempo) {bpm=tempo}
                    options.key=obj?["keyscale"] as? String ?? options.key
                    message="Review the AI suggestion before generating."
                    return
                }
            }
            try Task.checkCancellation()
            let metadata = cfg, words = lyrics
            let seconds = try await Task.detached(priority:.userInitiated) {
                try autoreleasepool {
                    let fm = FileManager.default
                    try fm.createDirectory(at:Engine.music,withIntermediateDirectories:true)
                    let check = try AVAudioFile(forReading:result)
                    let rate = check.processingFormat.sampleRate
                    guard check.length>0,rate.isFinite,rate>0 else {throw MixError("No audio produced.")}
                    try fm.createDirectory(at:Engine.words,withIntermediateDirectories:true)
                    try JSONEncoder().encode(metadata).write(to:Engine.words.appending(path:base+".json"),options:.atomic)
                    if !words.isEmpty && !metadata.instrumental {
                        try words.write(to:Engine.words.appending(path:base+".txt"),atomically:true,encoding:.utf8)
                    }
                    try fm.moveItem(at:result,to:output)
                    return Double(check.length)/rate
                }
            }.value
            let songTitle=title.isEmpty ? (prompt.isEmpty ? "Edited audio" : String(prompt.prefix(48))) : title
            let cover = await Task.detached(priority:.utility) { try? Engine.cover(base) }.value
            let song=Song(id:"mixer-"+output.lastPathComponent,title:songTitle+(total>1 ? " · \(n+1)" : ""),artistLine:prompt.isEmpty ? "Mixer" : prompt,duration:seconds,artwork:cover)
            songs.insert(song,at:0)
            let snapshot = songs, destination = index
            try await Task.detached(priority:.utility) {
                try JSONEncoder().encode(snapshot).write(to:destination,options:.atomic)
            }.value
        }
        message="Saved to My creations."
    }
}

nonisolated struct MixError: LocalizedError {
    let errorDescription:String?
    init(_ text:String){errorDescription=text}
}
nonisolated struct MixOptions: Codable, Sendable {
    static let modes=["text2music","cover","cover-nofsq","repaint","lego","extract","complete","edit"]
    static let titles=["Song","AI Remix","Cover","Repaint","Add stem","Extract stem","Complete","Audio editor"]
    var morphCaption:String?
    var morphX:Double?
    var morphY:Double?
    var gridTiming:String?
    var rage:Bool?
    var rageMax:Bool?
    var direction:Direction?
    var morphZ:Double?
    var stereo:Double?
    var motion:MorphLane?
    var mode="text2music"
    var label:String { Self.titles[Self.modes.firstIndex(of:mode) ?? 0] }
    var stems:Bool { ["lego","extract","complete"].contains(mode) }
    var pro=false
    var model="turbo"
    var instrumental=false
    var strength=0.72
    var noise=0.25
    var track="vocals"
    var trim=0
    var start=0
    var end=10
    var fade=0.0
    var gain=1.0
    var key=""
    var meter=""
    var language=""
    var solver="euler"
    var steps=8
    var scale=1.0
    var shift=3.0
    var temperature=0.85
    var topP=0.9
    var topK=0
    var negative=""
    var seed=""
    var batch=1
    var adapterScale=1.0
    var seconds=30
    var tempo=0
    var output="mp3"
    var plan=true
    func json(_ caption:String,_ words:String,_ purpose:String)throws->String {
        var body:[String:Any]=["caption":caption,"lyrics":instrumental ? "[Instrumental]" : words,
            "task_type":purpose=="generate" ? mode : "text2music","track":track,"duration":seconds,"bpm":tempo,
            "keyscale":key,"timesignature":meter,"vocal_language":language,"audio_cover_strength":strength,
            "cover_noise_strength":noise,"repainting_start":start,"repainting_end":mode=="repaint" ? end : -1,
            "lm_mode":purpose,"lm_model":pro ? "pro":"standard","synth_model":model,
            "lm_temperature":temperature,"lm_top_p":topP,"lm_top_k":topK,"lm_negative_prompt":negative,
            "seed":Int(seed) ?? -1,"lm_seed":Int(seed) ?? -1,"solver":solver,"inference_steps":steps,
            "guidance_scale":scale,"shift":shift,"adapter_scale":adapterScale,"output_format":output,"mp3_bitrate":pro ? 320:192]
        if let d=direction {
            body["caption"]=d.prompt(caption)
            body["lm_temperature"]=0.45+0.79*d.creative
            body["lm_top_p"]=0.77+0.22*d.creative
            body["lm_top_k"]=Int(12+78*d.creative)
            if model != "turbo" {body["guidance_scale"]=max(1,min(10,scale+1.5*(d.drive-0.5)))}
        }
        if ["text2music","cover","cover-nofsq"].contains(mode),purpose=="generate" {
            let alt=(morphCaption ?? "").trimmingCharacters(in:.whitespacesAndNewlines)
            body["morphCaption"]=alt.isEmpty ? "":(direction?.prompt(alt) ?? alt)
            body["morphZ"]=morphZ ?? 0
            body["morphWidth"]=stereo ?? 0.5
            if let lane=motion,lane.duration>0 {
                let n=min(300,max(1,Int(ceil(lane.duration*30))))
                var keys=[UInt32]()
                func byte(_ a:Double)->UInt32 { UInt32((min(1,max(0,a))*255).rounded()) }
                for i in 0...n {
                    let p=lane.sample(lane.duration*Double(i)/Double(n))
                    let xy=(byte(p.x)<<24) | (byte(p.y)<<16)
                    keys.append(xy | (byte(p.z)<<8) | byte(p.width))
                }
                body["motionSeconds"]=lane.duration
                body["motionKeys"]=keys
            }
            body["morphX"]=morphX ?? 0.5
            body["morphY"]=morphY ?? 0.5
        }
        let data=try JSONSerialization.data(withJSONObject:body)
        guard data.count<32768 else {throw MixError("Shorten the lyrics or prompt.")}
        return String(decoding:data,as:UTF8.self)
    }
}

extension Engine {
    nonisolated static func clip(_ input:URL,to output:URL,config:MixOptions)throws->Double {
        let file=try AVAudioFile(forReading:input)
        let rate=file.processingFormat.sampleRate
        let channels=Int(file.processingFormat.channelCount)
        guard channels==1 || channels==2, rate>=8000,rate<=192000 else {throw MixError("Choose mono or stereo audio.")}
        let offset=Int64(Double(config.trim)*rate)
        let count=min(file.length-offset,Int64(Double(config.seconds)*rate))
        guard count>=Int64(rate*0.25) else {throw MixError("Clip starts outside the song.")}
        file.framePosition=offset
        let settings:[String:Any]=[AVFormatIDKey:kAudioFormatLinearPCM,AVSampleRateKey:rate,AVNumberOfChannelsKey:channels,AVLinearPCMBitDepthKey:16,AVLinearPCMIsFloatKey:false,AVLinearPCMIsBigEndianKey:false,AVLinearPCMIsNonInterleaved:false]
        let out=try AVAudioFile(forWriting:output,settings:settings)
        guard let buffer=AVAudioPCMBuffer(pcmFormat:file.processingFormat,frameCapacity:8192) else {throw MixError("Unsupported audio.")}
        var done:Int64=0
        let fade=min(Double(count)/2,rate*config.fade)
        while done<count {
            try file.read(into:buffer,frameCount:AVAudioFrameCount(min(count-done,8192)))
            guard buffer.frameLength>0,let data=buffer.floatChannelData else {break}
            for j in 0..<Int(buffer.frameLength){
                let at=done+Int64(j)
                let v=fade>0 ? min(1,Double(min(at,count-at-1))/fade) : 1
                for c in 0..<channels { data[c][j]=max(-1,min(1,data[c][j]*Float(v*config.gain))) }
            }
            try out.write(from:buffer)
            done+=Int64(buffer.frameLength)
        }
        guard done>0 else {throw MixError("Audio decoding failed.")}
        return Double(done)/rate
    }
    nonisolated static func cover(_ base:String)throws->Artwork {
        let dir=URL.applicationSupportDirectory.appending(path:"MixerCovers")
        try FileManager.default.createDirectory(at:dir,withIntermediateDirectories:true)
        let hue=CGFloat.random(in:0...1)
        let image=UIGraphicsImageRenderer(size:CGSize(width:320,height:320)).image { ctx in
            let colors=[UIColor(hue:hue,saturation:0.55,brightness:1,alpha:1).cgColor,UIColor(hue:(hue+0.2).truncatingRemainder(dividingBy:1),saturation:0.92,brightness:0.38,alpha:1).cgColor]
            if let gradient=CGGradient(colorsSpace:CGColorSpaceCreateDeviceRGB(),colors:colors as CFArray,locations:nil){
                ctx.cgContext.drawLinearGradient(gradient,start:.zero,end:CGPoint(x:320,y:320),options:[])
            }
            ctx.cgContext.setStrokeColor(UIColor.white.withAlphaComponent(0.42).cgColor)
            for i in 0..<34 {
                ctx.cgContext.strokeEllipse(in:CGRect(x:CGFloat(i)*4-32,y:CGFloat(i)*2+56,width:260,height:188))
            }
        }
        try image.jpegData(compressionQuality:0.91)?.write(to:dir.appending(path:base+".jpg"))
        return Artwork(url:URL(string:"mixer-art://local/"+base)!,width:960,height:960)
    }
}

struct MixerStudio:View {
    @Environment(Player.self) private var player
    @Environment(\.dismiss) private var dismiss
    @State private var state=StudioState.shared
    @State var showTracks:Bool
    @State private var importing=false
    @State private var query=""
    @State private var pending:Song?
    @State private var full=false
    @State private var liked=false
    @State private var showAudio=false
    @State private var showServer=false
    @AppStorage("mixer.endpoint") private var endpoint=""
    private var remote:URL? {
        guard let url=URL(string:endpoint),let scheme=url.scheme,["https","http"].contains(scheme),url.host != nil,url.user==nil,url.password==nil else{return nil}
        return url
    }
    var body:some View {
        NavigationStack {
            Form {
                Picker("Studio",selection:$showTracks){
                    Text("Create").tag(false)
                    Text("My creations").tag(true)
                }.pickerStyle(.segmented)
                if state.busy || !state.message.isEmpty {
                    Section {
                        if state.busy {ProgressView()}
                        Text(state.message).font(.subheadline)
                        if state.busy { Button("Cancel",role:.destructive){cancelMixer();state.operation?.cancel()} }
                    }
                }
                if showTracks { tracks } else {
                    Group {
                        modeSection
                        promptSection
                        if state.options.mode != "text2music" { sourceSection }
                        generateSection
                        Section {
                            DisclosureGroup("Audio settings",isExpanded:$showAudio) { audioSection }
                            if state.options.mode == "text2music" {
                                DisclosureGroup("Reference audio") { sourceSection }
                            }
                        }
                    }.disabled(state.busy)
                    Section { serverSection }
                }
            }
            .navigationTitle(state.rageMax ? "RAGE MAX":state.rage ? "RAGE Studio":"Studio")
            .tint(state.rage ? .red:.accentColor)
            .sheet(isPresented:$liked){LikedPicker(rage:state.rage){ url,song in state.useLiked(url,song,referenceOnly:state.importing=="reference") }}
            .toolbar {ToolbarItem(placement:.confirmationAction){ Button("Done"){dismiss()} }}
            .onAppear { if !state.busy {state.refresh()} }
            .task(id:state.busy) {
                while state.busy && !Task.isCancelled {
                    let index=Int(mixerStage())
                    if !state.phase.isEmpty && (1...4).contains(index) {
                        let stages=["","AI planning","Loading audio","Synthesizing","Decoding"]
                        let status=stages[index]+" · "+state.phase
                        if state.message != status { state.message=status }
                    }
                    try? await Task.sleep(for:.seconds(1))
                }
            }
            .fileImporter(isPresented:$importing,allowedContentTypes:state.importing=="adapter" ? [.data]:[.audio]) { result in
                do { state.load(try result.get()) } catch {state.message=error.localizedDescription}
            }
            .alert("Delete this audio file?",isPresented:Binding(get:{pending != nil},set:{ if !$0 {pending=nil} })) {
                Button("Delete",role:.destructive){ if let song=pending {state.remove(song)} }
                Button("Cancel",role:.cancel){}
            }
            .sheet(isPresented:$full){ if let url=remote {ACEWeb(url:url).ignoresSafeArea()} }
        }
    }
    private var tracks:some View {
        let shown=state.songs.filter{query.isEmpty || ($0.title+" "+$0.artistLine).localizedCaseInsensitiveContains(query)}
        return Section {
            TextField("Search creations",text:$query)
            if shown.isEmpty {ContentUnavailableView("No tracks",systemImage:"waveform")}
            ForEach(shown){song in
                SongRow(song:song){
                    player.play(shown,startAt:shown.firstIndex(of:song) ?? 0)
                    dismiss()
                }
                .swipeActions(edge:.trailing) {
                    Button("Delete",systemImage:"trash",role:.destructive){pending=song}.disabled(state.busy)
                    ShareLink(item:state.file(song)).tint(.blue)
                }
                .swipeActions(edge:.leading,allowsFullSwipe:false) {
                    Button("Remix"){state.source=state.file(song);state.options.mode="cover";state.style=song.artistLine;state.duration=min(300,max(1,Int(song.duration ?? 30)));showTracks=false}.tint(.purple).disabled(state.busy)
                    Button("Reuse"){state.restore(song);showTracks=false}.tint(.indigo).disabled(state.busy)
                }
            }
        } footer:{ Text("Swipe right for Remix or Reuse. Swipe left to share or delete.") }
    }
    private var modeSection:some View {
        @Bindable var s=state
        return Section {
            Picker("Task",selection:$s.options.mode) {
                ForEach(MixOptions.modes.indices,id:\.self){ i in Text(MixOptions.titles[i]).tag(MixOptions.modes[i]) }
            }.onChange(of:state.options.mode){_,new in
                if state.options.stems {state.options.model="base";state.options.steps=state.rage ? 100:50}
                if new=="cover-nofsq" {state.options.noise=0.05}
                if new=="cover" {state.options.noise=0.3}
            }
            if state.options.mode != "edit" {
                PowerStrip(studio:state)
            }
        }
    }
    @ViewBuilder private var promptSection:some View {
        @Bindable var s=state
        Section("Song") {
            TextField("Title",text:$s.title)
            if state.options.mode != "edit" {
                TextField("Style, instruments and mood",text:$s.style,axis:.vertical).lineLimit(2...6)
                Menu("Style presets"){
                    ForEach(["Brazilian phonk, distorted cowbell, heavy sub bass, aggressive drums","Funk carioca, fast percussion, female lead, rhythmic vocal chops","Cinematic orchestral, strings, brass and soft piano","Dream pop, airy vocals, warm analog synthesizers","Deep house, rolling bass, tight kick, melodic arpeggios"],id:\.self){p in Button(p){state.style=p}}
                }
                Toggle("Instrumental",isOn:$s.options.instrumental)
                if !state.options.instrumental {
                    TextField("Auto lyrics from style, or write your own",text:$s.lyrics,axis:.vertical).lineLimit(3...10)
                    Menu("Insert section"){ForEach(["Intro","Verse","Pre-Chorus","Chorus","Drop","Bridge","Outro"],id:\.self){part in Button(part){state.lyrics+="\n["+part+"]\n"}}}
                }
                if state.missing.isEmpty {
                    Button("AI Enhance"){state.run("inspire")}
                    Button("Format lyrics and prompt"){state.run("format")}
                }
            }
        }
    }
    private func picker(_ name:String,_ kind:String,_ file:URL?)->some View {
        HStack {
            Button(file?.lastPathComponent ?? name){state.importing=kind;importing=true}.lineLimit(1).buttonStyle(.borderless)
            if kind != "adapter" {
                Button("Liked Songs",systemImage:"heart.fill"){player.pause();state.importing=kind;liked=true}.buttonStyle(.borderless)
            }
            if file != nil {
                Spacer()
                Button("Clear"){if kind=="source" {state.source=nil} else if kind=="adapter" {state.adapter=nil} else {state.reference=nil}}.buttonStyle(.borderless)
            }
        }
    }
    @ViewBuilder private var sourceSection:some View {
        @Bindable var s=state
        Section("Input") {
            if state.options.mode != "text2music" {
                picker("Choose source audio","source",state.source)
                Stepper("Start at \(state.options.trim)s",value:$s.options.trim,in:0...7200)
            }
            if state.options.mode != "edit" {picker("Reference audio","reference",state.reference)}
            if state.options.mode.hasPrefix("cover") {
                slider("Source strength",value:$s.options.strength,range:0...1)
            }
            if state.options.mode=="repaint" {
                Stepper("From \(state.options.start)s",value:$s.options.start,in:0...299)
                Stepper("To \(state.options.end)s",value:$s.options.end,in:1...300)
            }
            if state.options.stems {
                Picker("Stem",selection:$s.options.track){
                    ForEach(["vocals","backing_vocals","drums","bass","guitar","keyboard","percussion","strings","synth","fx","brass","woodwinds"],id:\.self){Text($0).tag($0)}
                }
            }
        }
    }
    private func slider(_ name:String,value:Binding<Double>,range:ClosedRange<Double>)->some View {
        VStack(alignment:.leading) {
            Text(name+" · "+String(format:"%.2f",value.wrappedValue)).font(.subheadline)
            Slider(value:value,in:range,step:0.01)
        }
    }
    private var audioSection:some View {
        @Bindable var s=state
        return Section("Audio"){
            Text("Duration · \(state.duration)s")
            Slider(value:Binding(get:{Double(state.duration)},set:{state.duration=Int($0)}),in:1...300,step:1)
            if state.options.mode != "edit" {
                TextField("Vocal language · en, tr, pt",text:$s.options.language).textInputAutocapitalization(.never)
                Picker("Format",selection:$s.format){
                    Text("MP3").tag("mp3");Text("WAV 16").tag("wav16");Text("WAV 24").tag("wav24");Text("WAV Float").tag("wav32")
                }.disabled(state.rage)
            }
        }
    }
    private var generateSection:some View {
        Section {Button(state.options.mode=="edit" ? "Save edited WAV" : state.actionTitle){state.run()}}
        footer:{Text("On device. Keep Mixer open. Try 30 seconds first. Long clips can exceed iPhone memory.")}
    }
    private var serverSection:some View {
        DisclosureGroup("ACE-Step UI server") {
            TextField("https://your-server",text:$endpoint).keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
            Button("Open full ACE-Step UI"){full=true}.disabled(remote==nil)
            Text("Optional. Requires your own running ACE-Step UI. Training, AudioMass, Demucs and Pexels video run there. Files are only shared when you upload them.").font(.footnote)
        }
    }
}
private struct ACEWeb:UIViewControllerRepresentable {
    let url:URL
    func makeUIViewController(context:Context)->SFSafariViewController {SFSafariViewController(url:url)}
    func updateUIViewController(_ controller:SFSafariViewController,context:Context){}
}
#endif

