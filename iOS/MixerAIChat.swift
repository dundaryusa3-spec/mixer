#if os(iOS) && canImport(KodaCore)
import SwiftUI
import KodaCore
import NaturalLanguage
#if canImport(FoundationModels)
import FoundationModels
#endif

private struct MixerChatLine: Identifiable, Codable {
    var id = UUID()
    let user: Bool
    let text: String
}

struct MixerAIChat: View {
    @Environment(AppModel.self) private var app
    @Environment(Library.self) private var library
    @Environment(Player.self) private var player
    @Environment(\.dismiss) private var dismiss
    @AppStorage("mixer.rage") private var rage = false
    @AppStorage("mixer.rage.max") private var maxMode = false
    @AppStorage("mixer.max.autoMorph") private var autoMorph = false
    @AppStorage("mixer.max.bass") private var adaptiveBass = false
    @AppStorage("mixer.max.master") private var mastering = true
    @State private var lines: [MixerChatLine] = []
    @State private var found: [Song] = []
    @State private var input = ""
    @State private var working = false
    @State private var tools = false
    @State private var task: Task<Void,Never>?
    @FocusState private var focused: Bool
    let section: String

    private var tint: Color { maxMode ? .blue : rage ? .red : .teal }
    private var historyURL: URL? { library.directory?.appending(path:"MixerChat.json") }
    private var suggestions: [String] { ["Find dark phonk", "Play my liked songs", "Increase bass", "Start my radio"] }

    var body: some View {
        VStack(spacing:0) {
            header
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment:.leading,spacing:20) {
                        if lines.isEmpty {
                            VStack(alignment:.leading,spacing:16) {
                                Image(systemName:"waveform.badge.magnifyingglass").font(.system(size:36,weight:.light)).foregroundStyle(tint)
                                Text("What should we listen to?").font(.system(.largeTitle,design:.rounded,weight:.semibold))
                                Text("Ask for music, tune your sound, or control playback.").foregroundStyle(.secondary)
                                ForEach(suggestions,id:\.self) { prompt in
                                    Button { send(prompt) } label: {
                                        HStack { Text(prompt); Spacer(); Image(systemName:"arrow.up.right").font(.footnote) }
                                            .padding(13).frame(maxWidth:.infinity,alignment:.leading)
                                            .glassEffect(.regular,in:.rect(cornerRadius:16))
                                    }.buttonStyle(.plain)
                                }
                            }.padding(.top,35)
                        }
                        ForEach(lines) { item in
                            HStack {
                                if item.user { Spacer(minLength:40) }
                                VStack(alignment:.leading,spacing:7) {
                                    if !item.user { Label("Mixer",systemImage:"waveform").font(.caption.weight(.semibold)).foregroundStyle(tint) }
                                    Text(item.text).font(.body).textSelection(.enabled)
                                }
                                .padding(item.user ? 13 : 2)
                                .background {
                                    if item.user { RoundedRectangle(cornerRadius:20).fill(tint.opacity(0.10)) }
                                }
                                if !item.user { Spacer(minLength:12) }
                            }.id(item.id)
                        }
                        if !found.isEmpty {
                            VStack(alignment:.leading,spacing:10) {
                                HStack {
                                    Button("Play all",systemImage:"play.fill") { player.play(found) }
                                    Spacer()
                                    Button("Save mix",systemImage:"plus") { saveMix() }
                                }.buttonStyle(.glass)
                                ForEach(found.prefix(12)) { song in
                                    SongRow(song:song) { player.play(found,startAt:found.firstIndex(where:{$0.id==song.id}) ?? 0) }
                                }
                            }.padding(13).glassEffect(.regular,in:.rect(cornerRadius:24))
                        }
                        if working {
                            HStack(spacing:10) { ProgressView(); Text("Working…").foregroundStyle(.secondary) }
                        }
                        Color.clear.frame(height:1).id("end")
                    }.padding(.horizontal,20).padding(.vertical,14)
                }
                .scrollDismissesKeyboard(.interactively)
                .onChange(of:lines.count) { _,_ in withAnimation(.smooth(duration:0.35)) { proxy.scrollTo("end",anchor:.bottom) } }
                .onChange(of:found.count) { _,_ in withAnimation(.smooth(duration:0.35)) { proxy.scrollTo("end",anchor:.bottom) } }
                .onChange(of:working) { _,_ in withAnimation(.smooth(duration:0.35)) { proxy.scrollTo("end",anchor:.bottom) } }
            }
            composer
        }
        .background(Color(uiColor:.systemBackground))
        .animation(.easeInOut(duration:0.9),value:maxMode)
        .animation(.easeInOut(duration:0.9),value:rage)
        .sheet(isPresented:$tools) { RageMaxHub(section:section) }
        .onAppear {
            if let url = historyURL, let bytes = try? Data(contentsOf:url), let history = try? JSONDecoder().decode([MixerChatLine].self,from:bytes) { lines = history }
        }
        .onDisappear { task?.cancel() }
    }

    private var header: some View {
        HStack(spacing:12) {
            Button { dismiss() } label: { Image(systemName:"chevron.down").font(.headline).frame(width:42,height:42).glassEffect(.regular,in:.circle) }
                .buttonStyle(.plain).accessibilityLabel("Close assistant")
            VStack(alignment:.leading,spacing:3) {
                Text("Mixer AI").font(.headline)
                Text(maxMode ? "RAGE MAX" : rage ? "RAGE" : "Music Assistant").font(.caption.weight(.medium)).foregroundStyle(tint).contentTransition(.opacity)
            }
            Spacer()
            Button { tools=true; focused=false } label: { Image(systemName:"slider.horizontal.3").frame(width:42,height:42).glassEffect(.regular,in:.circle) }
                .buttonStyle(.plain).accessibilityLabel("Advanced tools")
            Menu {
                Button("New conversation",systemImage:"square.and.pencil") {
                    task?.cancel(); working=false; lines=[]; found=[]; persist()
                }
            } label: { Image(systemName:"ellipsis").frame(width:42,height:42).glassEffect(.regular,in:.circle) }.accessibilityLabel("Conversation options")
        }.padding(.horizontal,17).padding(.vertical,9)
    }

    private var composer: some View {
        VStack(alignment:.leading,spacing:10) {
            TextField("Ask Mixer anything…",text:$input,axis:.vertical)
                .lineLimit(1...5).focused($focused).font(.body)
                .padding(.horizontal,6)
            HStack {
                Button { tools=true; focused=false } label: { Label("Tools",systemImage:"plus.circle").font(.subheadline.weight(.medium)) }.buttonStyle(.plain)
                Spacer()
                if working {
                    Button { task?.cancel(); working=false; append("Stopped.") } label: { Image(systemName:"stop.fill").frame(width:38,height:38).background(tint,in:Circle()).foregroundStyle(.white) }.buttonStyle(.plain)
                } else {
                    Button { send(input) } label: { Image(systemName:"arrow.up").font(.headline).frame(width:38,height:38).background(tint,in:Circle()).foregroundStyle(.white) }
                        .buttonStyle(.plain).disabled(input.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty)
                }
            }
        }.padding(14).glassEffect(.regular,in:.rect(cornerRadius:28))
            .padding(.horizontal,14).padding(.bottom,9).padding(.top,5)
    }

    private func normalized(_ text:String)->String {
        text.folding(options:[.diacriticInsensitive,.caseInsensitive],locale:Locale(identifier:"en_US_POSIX")).lowercased().replacingOccurrences(of:"ı",with:"i")
    }
    private func append(_ text:String) {
        lines.append(MixerChatLine(user:false,text:text))
        persist()
    }
    private func persist() {
        guard let url=historyURL,let data=try? JSONEncoder().encode(Array(lines.suffix(150))) else {return}
        try? data.write(to:url,options:.atomic)
    }
    private func saveMix() {
        guard !found.isEmpty else { append("Find tracks first."); return }
        _=library.createPlaylist(named:"Mixer AI Mix",songs:found)
        append("Saved \(found.count) tracks to your Library.")
    }
    private func send(_ raw:String) {
        let text=raw.trimmingCharacters(in:.whitespacesAndNewlines)
        guard !working,!text.isEmpty else {return}
        input=""; lines.append(MixerChatLine(user:true,text:text)); persist()
        working=true
        task=Task {
            defer { if !Task.isCancelled {working=false} }
            await execute(text)
        }
    }
    private func execute(_ text:String) async {
        let q=normalized(text)
        func has(_ phrases:[String])->Bool { phrases.contains { q.contains($0) } }
        if ["rage max","enable rage max","rage max ac","rage max moduna gec","rage max mode","rage","enable rage","rage ac","rage moduna gec","pro","pro mode","pro modu","pro moduna gec","standard","standard mode","standart","standart moduna gec"].contains(q) {
            let studio=StudioState.shared
            guard !studio.busy else {append("A generation is running. Change mode when it finishes.");return}
            withAnimation(.easeInOut(duration:0.95)) {
                if q.contains("rage max") { studio.setRageMax() }
                else if q.contains("rage") { studio.setRage() }
                else { studio.setPro(q.contains("pro")) }
            }
            player.setMixerMastering(mastering)
            append("Mode changed to " + (studio.rageMax ? "RAGE MAX" : studio.rage ? "RAGE" : studio.options.pro ? "PRO" : "STANDARD") + ".")
            return
        }
        if ["pause","stop","pause music","dur","durdur","muzigi durdur"].contains(q) { player.pause(from:"Mixer AI"); append("Playback paused."); return }
        if ["resume","continue","devam et","muzige devam et"].contains(q) { player.resume(); append("Playback resumed."); return }
        if ["next","next song","sonraki sarki","sarkiyi gec","sonraki"].contains(q) { player.next(); append("Moving to the next track."); return }
        if ["previous","previous song","onceki sarki","onceki"].contains(q) { player.previous(); append("Moving to the previous track."); return }
        if has(["liked songs","liked mix","begendigim sarkilari","begenilen sarkilari"]) {
            let tracks=library.offerable(library.liked)
            guard !tracks.isEmpty else {append("Your liked songs are empty.");return}
            found=tracks; player.play(tracks,shuffled:true); append("Playing your liked songs."); return
        }
        if has(["save mix","save playlist","listeyi kaydet","playlist kaydet"]) {saveMix();return}
        if has(["start my radio","start radio","radyo baslat","radyoyu ac"]) {
            if let seed=player.current ?? library.liked.first, !seed.id.hasPrefix("mixer-") {player.startRadio(from:seed);append("Starting a station from \(seed.title).")}
            else {append("Choose a catalog track to seed a radio station.")}
            return
        }
        if has(["increase bass","boost bass","basi artir","bass artir","bas artir","basi yukselt","reduce bass","decrease bass","basi azalt","bass azalt","bas azalt"]) {
            let d=UserDefaults.standard
            var gains=(d.array(forKey:"mixer.eq.gains") as? [Double]) ?? []
            if gains.count != 31 { gains=Array(repeating:0,count:31); }
            let change:Double=has(["reduce","decrease","azalt"]) ? -3:3
            for i in 0..<9 { gains[i]=min(12,max(-12,gains[i]+change)) }
            player.setMixerGraphicEQ(gains);append("Adjusted the 20–125 Hz bass bands by \(Int(change)) dB, within the EQ range.");return
        }
        if has(["reset eq","equalizer sifirla","ekolayzer sifirla"]) {player.setMixerGraphicEQ(Array(repeating:0,count:31));append("EQ reset.");return}
        if has(["auto morph","otomatik morph"]) {
            autoMorph = !has(["off","disable","kapat"]); append(autoMorph ? "Auto Morph enabled." : "Auto Morph disabled."); return
        }
        if has(["adaptive bass","adaptif bas"]) {
            adaptiveBass = !has(["off","disable","kapat"]); append(adaptiveBass ? "Adaptive Bass enabled." : "Adaptive Bass disabled."); return
        }
        if has(["mastering on","mastering off","mastering ac","mastering kapat"]) {
            mastering = !has(["off","kapat"]);player.setMixerMastering(mastering);append(mastering ? "Mastering enabled for Rage MAX." : "Mastering disabled.");return
        }
        if has(["like this song","bu sarkiyi begen","sarkiyi begen"]) {
            if let song=player.current {library.setLiked(song,true);append("Added \(song.title) to Liked Songs.")} else {append("No track is playing.")};return
        }
        let searchPrefixes=["find ","search ","play ","bul ","ara ","cal "]
        let starts=searchPrefixes.first(where:{q.hasPrefix($0)})
        if let prefix=starts {
            let query=String(text.dropFirst(prefix.count)).trimmingCharacters(in:.whitespacesAndNewlines)
            await search(query,play:prefix=="play " || prefix=="cal ");return
        }
        if q.hasSuffix(" bul") || q.hasSuffix(" ara") || q.hasSuffix(" cal") {
            let query=String(text.dropLast(4)).trimmingCharacters(in:.whitespacesAndNewlines)
            await search(query,play:q.hasSuffix(" cal"));return
        }
        #if canImport(FoundationModels)
        if SystemLanguageModel.default.isAvailable {
            do {
                let history=lines.suffix(12).map { ($0.user ? "User: " : "Mixer: ") + $0.text }.joined(separator:"\n")
                let session=LanguageModelSession(instructions:"You are Mixer AI, a concise music assistant. Answer in the user's language. Explain production and discovery. Never claim to perform actions that are not reflected in the chat history. For playback commands suggest a supported explicit command.")
                let response=try await session.respond(to:history)
                try Task.checkCancellation()
                append(response.content)
                return
            } catch {
                guard !Task.isCancelled else {return}
                append("On-device model: "+error.localizedDescription)
                return
            }
        }
        #endif
        await search(text,play:false)
    }
    private func search(_ query:String,play:Bool) async {
        guard !query.isEmpty else {append("Enter a song, artist or genre.");return}
        found=[]
        var candidates=(library.liked+library.recent).filter { ($0.title+" "+$0.artistLine).localizedCaseInsensitiveContains(query) }
        do {
            let result=try await app.music.search(query,filter:.songs)
            try Task.checkCancellation()
            candidates+=result.songs+result.videos
        } catch {
            guard !Task.isCancelled else {return}
            if candidates.isEmpty {append("Search unavailable: "+error.localizedDescription);return}
        }
        guard !Task.isCancelled else {return}
        var seen=Set<String>()
        found=Array(library.offerable(candidates).filter {seen.insert($0.id).inserted}.prefix(60))
        if found.isEmpty {append("No matching tracks.");return}
        if play {player.play(found);append("Playing \(found[0].title).")}
        else {append("Found \(found.count) tracks for \(query). Choose a track or play the mix.")}
    }
}
#endif
