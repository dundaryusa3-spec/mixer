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
    var tracks: [Song]? = nil
    var action: String? = nil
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
    @State private var studio = StudioState.shared
    @AppStorage("mixer.reasoning") private var depth = 1
    @State private var turkish = false
    @State private var input = ""
    @State private var working = false
    private var modeName:String { maxMode ? "Rage MAX" : rage ? "Rage" : studio.options.pro ? "Pro" : "Standard" }
    @State private var task: Task<Void,Never>?
    @FocusState private var focused: Bool
    let section: String

    private var tint: Color { maxMode ? .blue : rage ? .red : .teal }
    private var historyURL: URL? { library.directory?.appending(path:"MixerChat.json") }
    private var suggestions: [String] { ["Generate song: dark phonk", "Write lyrics: dream pop", "Play my liked songs", "Start my radio"] }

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
                                    if let action=item.action {
                                        Button { send(action) } label: {
                                            Label(action,systemImage:"arrow.right.circle.fill")
                                        }.buttonStyle(.glass).disabled(working)
                                    }
                                }
                                .padding(item.user ? 13 : 2)
                                .background {
                                    if item.user { RoundedRectangle(cornerRadius:20).fill(tint.opacity(0.10)) }
                                }
                                if !item.user { Spacer(minLength:12) }
                            }.id(item.id)
                        if let found = item.tracks, !found.isEmpty {
                            VStack(alignment:.leading,spacing:10) {
                                HStack {
                                    Button("Play all",systemImage:"play.fill") { player.play(found) }
                                    Spacer()
                                    Button("Save mix",systemImage:"plus") { saveMix(found) }
                                }.buttonStyle(.glass)
                                ForEach(found.prefix(12)) { song in
                                    SongRow(song:song) { player.play(found,startAt:found.firstIndex(where:{$0.id==song.id}) ?? 0) }
                                }
                            }.padding(13).glassEffect(.regular,in:.rect(cornerRadius:24))
                        }
                        }
                        if working {
                            HStack(spacing:10) { ProgressView(); Text(studio.busy ? studio.message : "Working…").foregroundStyle(.secondary) }
                        }
                        Color.clear.frame(height:1).id("end")
                    }.padding(.horizontal,20).padding(.vertical,14)
                }
                .scrollDismissesKeyboard(.interactively)
                .onChange(of:lines.count) { _,_ in withAnimation(.smooth(duration:0.35)) { proxy.scrollTo("end",anchor:.bottom) } }
                .onChange(of:working) { _,_ in withAnimation(.smooth(duration:0.35)) { proxy.scrollTo("end",anchor:.bottom) } }
            }
            composer
        }
        .background(Color(uiColor:.systemBackground))
        .animation(.easeInOut(duration:0.9),value:maxMode)
        .animation(.easeInOut(duration:0.9),value:rage)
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
                Text(modeName).font(.caption.weight(.medium)).foregroundStyle(tint).contentTransition(.opacity)
            }
            Spacer()
            Menu {
                Button("New conversation",systemImage:"square.and.pencil") {
                    task?.cancel(); working=false; lines=[]; persist()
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
                Menu {
                    Section("Studio mode") {
                        ForEach(["Standard","Pro","Rage","Rage MAX"],id:\.self) { name in
                            Button { selectMode(name) } label: {
                                if name == modeName { Label(name,systemImage:"checkmark") } else { Text(name) }
                            }.disabled(studio.busy)
                        }
                    }
                    Picker("Reasoning",selection:$depth) {
                        Text("Quick").tag(0)
                        Text("Balanced").tag(1)
                        Text("Deep").tag(2)
                    }.pickerStyle(.inline)
                } label: {
                    HStack(spacing:6) {
                        Image(systemName:"waveform").foregroundStyle(tint)
                        Text(modeName).fontWeight(.semibold).contentTransition(.opacity)
                        Text(depth == 0 ? "Quick" : depth == 2 ? "Deep" : "Balanced").foregroundStyle(.secondary)
                        Image(systemName:"chevron.up.chevron.down").font(.caption2)
                    }.font(.subheadline).padding(.horizontal,10).frame(minHeight:40)
                }.buttonStyle(.plain).disabled(working)
                Spacer()
                if working {
                    Button { task?.cancel(); working=false; append(reply("Stopped.","Durduruldu.")) } label: { Image(systemName:"stop.fill").frame(width:38,height:38).background(tint,in:Circle()).foregroundStyle(.white) }.buttonStyle(.plain)
                } else {
                    Button { send(input) } label: { Image(systemName:"arrow.up").font(.headline).frame(width:38,height:38).background(tint,in:Circle()).foregroundStyle(.white) }
                        .buttonStyle(.plain).disabled(input.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty)
                }
            }
        }.padding(14).glassEffect(.regular,in:.rect(cornerRadius:28))
            .padding(.horizontal,14).padding(.bottom,9).padding(.top,5)
    }

    private func selectMode(_ name:String) {
        guard !studio.busy, name != modeName else { return }
        withAnimation(.easeInOut(duration:MixerModeTween.duration)) {
            switch name {
            case "Rage MAX": studio.setRageMax()
            case "Rage": studio.setRage()
            default: studio.setPro(name == "Pro")
            }
        }
        player.setMixerMastering(mastering)
    }
    private func reply(_ en:String,_ tr:String)->String { turkish ? tr : en }
    private func normalized(_ text:String)->String {
        text.folding(options:[.diacriticInsensitive,.caseInsensitive],locale:Locale(identifier:"en_US_POSIX")).lowercased().replacingOccurrences(of:"ı",with:"i")
    }
    private func append(_ text:String, tracks:[Song]? = nil) {
        lines.append(MixerChatLine(user:false,text:text,tracks:tracks))
        persist()
    }
    private func persist() {
        guard let url=historyURL,let data=try? JSONEncoder().encode(Array(lines.suffix(150))) else {return}
        try? data.write(to:url,options:.atomic)
    }
    private func saveMix(_ found:[Song]) {
        guard !found.isEmpty else { append(reply("Find tracks first.","Önce bir parça bul.")); return }
        _=library.createPlaylist(named:"Mixer AI Mix",songs:found)
        append(reply("Saved \(found.count) tracks to your Library.","Kitaplığına \(found.count) parça kaydedildi."))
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
    private func perform(_ intent:MixerIntent) async {
        let tracks = lines.reversed().compactMap { $0.tracks }.first ?? []
        switch intent {
        case .cancel:
            guard studio.busy else { append(reply("No active render.","Aktif üretim yok."));return }
            cancelMixer(); studio.operation?.cancel()
            append(reply("Cancellation requested.","İptal isteği gönderildi."))
        case .status:
            append(studio.message.isEmpty ? reply("Ready.","Hazır.") : studio.message)
        case .creations:
            let songs = Array(studio.songs.prefix(60))
            append(reply("Your creations","Ürettiklerin")+" · "+String(songs.count),tracks:songs)
        case .queue,.nextMix:
            guard !tracks.isEmpty else { append(reply("Find tracks first.","Önce parça bul."));return }
            if intent == .queue { player.addToQueue(tracks) } else { player.playNext(tracks) }
            append(reply("Queue updated.","Sıra güncellendi."))
        case .playIndex(let index):
            guard tracks.indices.contains(index-1) else { append(reply("Track unavailable.","Bu sırada parça yok."));return }
            player.play(tracks,startAt:index-1); append(tracks[index-1].title)
        case .shuffle(let enabled):
            player.setShuffle(enabled); append(enabled ? reply("Shuffle on.","Karışık çalma açık.") : reply("Shuffle off.","Karışık çalma kapalı."))
        case .skip(let seconds):
            player.skip(by:Double(seconds));append("\(seconds) s")
        case .duration(let seconds):
            guard !studio.busy else {append(studio.message);return}
            studio.duration=seconds;append(reply("Song duration","Şarkı süresi")+" · \(seconds) s")
        case .stats:
            let minutes=Int(library.dailyListening.values.reduce(0,+)/60)
            append(reply("\(minutes) minutes listened · \(library.liked.count) likes","\(minutes) dakika dinleme · \(library.liked.count) beğeni"))
        case .transition:
            player.jumpToTransition();append(reply("Requested next transition.","Geçiş istendi."))
        case .remix:
            guard let song=player.current else {append(reply("Play a track first.","Önce bir parça çal."));return}
            await search(song.title+" "+song.artistLine+" remix",play:false)
        case .generate(let style),.lyrics(let style):
            guard !studio.busy else {append(studio.message);return}
            let lyricsOnly:Bool
            if case .lyrics = intent {lyricsOnly=true} else {lyricsOnly=false}
            let prompt=style.isEmpty ? studio.style : style
            guard !prompt.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty else {
                append(reply("Include a style, for example Generate song: deep house.","Stil belirt. Örneğin Şarkı üret: deep house."));return
            }
            guard studio.missing.isEmpty else {
                append(reply("Install the required models in Studio first. ","Önce Studio üzerinden modelleri indir. ")+studio.actionTitle);return
            }
            guard studio.options.mode == "text2music" else {
                append(reply("Select Song in Studio to keep your current edit safe.","Mevcut düzenlemeyi korumak için Studio’da Song seç."));return
            }
            if lyricsOnly && !studio.lyrics.isEmpty && !studio.isAutomaticLyrics {
                append(reply("Your handwritten lyrics are protected. Clear them in Studio to start a new draft.","Elle yazdığın sözler korunuyor. Yeni taslak için Studio’da söz alanını temizle."));return
            }
            if lyricsOnly { studio.options.instrumental=false }
            studio.style=prompt
            if lyricsOnly && !studio.needsLyrics {append(studio.lyrics);return}
            let old=Set(studio.songs.map(\.id))
            if !lyricsOnly { player.pause(from:"Mixer AI generation") }
            studio.run(lyricsOnly ? "lyrics" : "generate")
            guard let render=studio.operation else {append(studio.message);return}
            await withTaskCancellationHandler(operation:{await render.value},onCancel:{cancelMixer();render.cancel()})
            guard !Task.isCancelled else {return}
            let created=studio.songs.filter { !old.contains($0.id) }
            if lyricsOnly && !studio.needsLyrics {append(studio.lyrics)}
            else { append(studio.message,tracks:created.isEmpty ? nil : created) }
        }
    }
    private func execute(_ text:String) async {
        let q=normalized(text).trimmingCharacters(in:.punctuationCharacters)
        if q.hasPrefix("find ") || (q.hasPrefix("play ") && q != "play my liked songs" && q != "play next" && q != "play the first one" && q != "play the second one" && MixerIntent.parse(text) == nil) {
            turkish=false
            await search(String(text.dropFirst(5)),play:q.hasPrefix("play "))
            return
        }
        let words=Set(q.split(separator:" ").map(String.init))
        turkish = NLLanguageRecognizer.dominantLanguage(for:text) == .turkish || !words.isDisjoint(with:["cal","ara","bul","ac","kapat","sarki","gec","artir","arttir","azalt","kaydet","durdur","dur","et","sonraki","onceki","begen","sifirla","oner","yukselt","baslat"])
        if let intent = MixerIntent.parse(text) { await perform(intent); return }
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
            append(reply("Mode changed to ","Seçilen mod ") + (studio.rageMax ? "RAGE MAX" : studio.rage ? "RAGE" : studio.options.pro ? "PRO" : "STANDARD") + ".")
            return
        }
        if ["pause","stop","pause music","dur","durdur","muzigi durdur"].contains(q) { player.pause(from:"Mixer AI"); append(reply("Playback paused.","Oynatma duraklatıldı.")); return }
        if ["resume","continue","devam et","muzige devam et"].contains(q) { player.resume(); append(reply("Playback resumed.","Çalmaya devam ediyorum.")); return }
        if ["next","next song","sonraki sarki","sarkiyi gec","sonraki"].contains(q) { player.next(); append(reply("Moving to the next track.","Sonraki parçaya geçiyorum.")); return }
        if ["previous","previous song","onceki sarki","onceki"].contains(q) { player.previous(); append(reply("Moving to the previous track.","Önceki parçaya geçiyorum.")); return }
        if has(["liked songs","liked mix","begendigim sarkilari","begenilen sarkilari"]) {
            let tracks=library.offerable(library.liked)
            guard !tracks.isEmpty else {append(reply("Your liked songs are empty.","Henüz beğendiğin parça yok."));return}
            player.play(tracks,shuffled:true); append(reply("Playing your liked songs.","Beğendiğin şarkılar çalınıyor."),tracks:Array(tracks.prefix(60))); return
        }
        if has(["save mix","save playlist","listeyi kaydet","playlist kaydet"]) {saveMix(lines.reversed().compactMap { $0.tracks }.first ?? []);return}
        if has(["start my radio","start radio","radyo ac","radyo baslat","radyoyu ac"]) {
            if let seed=player.current ?? library.liked.first, !seed.id.hasPrefix("mixer-") {player.startRadio(from:seed);append(reply("Starting a station from \(seed.title).","\(seed.title) ile radyo başlatılıyor."))}
            else {append(reply("Choose a catalog track to seed a radio station.","Radyoyu başlatmak için katalogdan bir parça seç."))}
            return
        }
        if has(["increase bass","boost bass","basi arttir","bassi arttir","basi artir","bass artir","bas artir","basi yukselt","reduce bass","decrease bass","basi azalt","bass azalt","bas azalt"]) {
            let d=UserDefaults.standard
            var gains=(d.array(forKey:"mixer.eq.gains") as? [Double]) ?? []
            if gains.count != 31 { gains=Array(repeating:0,count:31); }
            let change:Double=has(["reduce","decrease","azalt"]) ? -3:3
            for i in 0..<9 { gains[i]=min(12,max(-12,gains[i]+change)) }
            player.setMixerGraphicEQ(gains);append(reply("Adjusted the 20–125 Hz bass bands by \(Int(change)) dB, within the EQ range.","20–125 Hz bas bantlarını EQ sınırları içinde \(Int(change)) dB değiştirdim."));return
        }
        if has(["reset eq","equalizer sifirla","ekolayzer sifirla"]) {player.setMixerGraphicEQ(Array(repeating:0,count:31));append(reply("EQ reset.","Ekolayzer sıfırlandı."));return}
        if has(["auto morph","otomatik morph"]) && has([" on"," off"," ac"," kapat","enable","disable"]) {
            autoMorph = !has(["off","disable","kapat"]); append(autoMorph ? "Auto Morph enabled." : "Auto Morph disabled."); return
        }
        if has(["adaptive bass","adaptif bas"]) && has([" on"," off"," ac"," kapat","enable","disable"]) {
            adaptiveBass = !has(["off","disable","kapat"]); append(adaptiveBass ? "Adaptive Bass enabled." : "Adaptive Bass disabled."); return
        }
        if has(["mastering on","mastering off","mastering ac","mastering kapat"]) {
            mastering = !has(["off","kapat"]);player.setMixerMastering(mastering);append(mastering ? "Mastering enabled for Rage MAX." : "Mastering disabled.");return
        }
        if has(["like this song","bu sarkiyi begen","sarkiyi begen"]) {
            if let song=player.current {library.setLiked(song,true);append(reply("Added \(song.title) to Liked Songs.","\(song.title) beğenilenlere eklendi."))} else {append(reply("No track is playing.","Şu anda parça çalmıyor."))};return
        }
        if has(["recommend ","suggest "," oner"," onersene"]) {
            let term=q.replacingOccurrences(of:"recommend ",with:"").replacingOccurrences(of:"suggest ",with:"").replacingOccurrences(of:" onersene",with:"").replacingOccurrences(of:" oner",with:"").replacingOccurrences(of:"bana ",with:"").replacingOccurrences(of:" sarki",with:"")
            await search(term,play:false);return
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
                let limit = depth == 0 ? 4 : depth == 2 ? 16 : 10
                let history = String(lines.suffix(limit).map { ($0.user ? "User: " : "Mixer: ") + $0.text }.joined(separator:"\n").suffix(3400))
                let detail = depth == 0 ? "Give one short direct answer." : depth == 2 ? "Compare options and verify the musical settings before answering." : "Give a practical answer with a short explanation."
                let language = turkish ? "Turkish" : "English"
                let session=LanguageModelSession(instructions:"You are Mixer AI, a concise music assistant. Answer in the user's language. Explain production and discovery. Never claim to perform actions that are not reflected in the chat history. For an actionable music request reply with exactly one line MIXER|command using an English command. Preserve the original style and language in the argument. Valid commands: generate song: STYLE, write lyrics: STYLE, find QUERY, play QUERY, play 2, pause, resume, next, previous, increase bass, decrease bass, reset eq, shuffle on, shuffle off, adaptive bass on, adaptive bass off, auto morph on, auto morph off, mastering on, mastering off, start my radio, play my liked songs, like this song, my creations, stats, save mix, add to queue, duration N, forward N, back N, remix radar, standard, pro, rage, rage max. For informational questions answer normally.")
                let response=try await session.respond(to:detail+" Respond in "+language+".\n"+history)
                try Task.checkCancellation()
                if let action=MixerIntent.suggestion(response.content) {
                    lines.append(MixerChatLine(user:false,text:reply("Run this action?","Bu işlemi uygulayayım mı?"),action:action))
                    persist()
                    return
                }
                if depth == 2 {
                    let reviewer = LanguageModelSession(instructions:"Check the draft for technical errors and relevance. Return only the improved final answer in the requested language. Never claim to change settings.")
                    let prompt = "Language: "+language+"\nQuestion: "+String(text.prefix(900))+"\nDraft: "+String(response.content.prefix(2300))
                    if let revised = try? await reviewer.respond(to:prompt) {
                        try Task.checkCancellation()
                        append(revised.content); return
                    }
                }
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
        append(reply("On-device AI is unavailable. Try Find, Play or Increase bass.","Cihazdaki yapay zekâ kullanılamıyor. Bul, çal veya bası artır komutlarını kullanabilirsin."))
    }
    private func search(_ query:String,play:Bool) async {
        guard !query.isEmpty else {append(reply("Enter a song, artist or genre.","Şarkı, sanatçı veya tür gir."));return}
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
        let found=Array(library.offerable(candidates).filter {seen.insert($0.id).inserted}.prefix(60))
        if found.isEmpty {append(reply("No matching tracks.","Eşleşen parça bulunamadı."));return}
        if play {player.play(found);append(reply("Playing \(found[0].title).","\(found[0].title) çalınıyor."),tracks:found)}
        else {append(reply("Found \(found.count) tracks for \(query).","\(query) için \(found.count) parça buldum."),tracks:found)}
    }
}
#endif
