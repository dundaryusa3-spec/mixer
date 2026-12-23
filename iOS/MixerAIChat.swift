#if os(iOS) && canImport(KodaCore)
import SwiftUI
import KodaCore
import NaturalLanguage
import FoundationModels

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
    @Environment(\.openURL) private var openURL
    @AppStorage("mixer.rage") private var rage = false
    @AppStorage("mixer.rage.max") private var maxMode = false
    @AppStorage("mixer.pro") private var pro = false
    @AppStorage("mixer.max.autoMorph") private var autoMorph = false
    @AppStorage("mixer.max.bass") private var adaptiveBass = false
    @AppStorage("mixer.max.master") private var mastering = true
    @AppStorage("mixer.reasoning") private var depth = 1
    @AppStorage("mixer.chat.server") private var server = ""
    @AppStorage("mixer.chat.model") private var model = ""
    @State private var lines: [MixerChatLine] = []
    @State private var turkish = Locale.preferredLanguages.first?.hasPrefix("tr") == true
    @State private var input = ""
    @State private var partial = ""
    @State private var task: Task<Void,Never>?
    @State private var token = UUID()
    @State private var restored = false
    @State private var sheet: ChatSheet?
    @FocusState private var focused: Bool
    let section: String
    let navigate: (MixerDestination) -> Void

    private enum ChatSheet: String, Identifiable {
        case connection, settings, equalizer
        var id: String { rawValue }
    }

    private var modeName: String { maxMode ? "Rage MAX" : rage ? "Rage" : pro ? "Pro" : "Standard" }
    private var working: Bool { task != nil }
    private var tint: Color { maxMode ? .blue : rage ? .red : .teal }
    private var historyURL: URL? { library.directory?.appending(path:"MixerChat.json") }
    private var modelName: String { server.isEmpty ? "On iPhone" : model }
    private var suggestions: [String] {
        turkish ? ["Kara delikler nasıl oluşur?", "Beğenilenleri aç", "Ne çalıyor?", "Bası artır"]
                : ["How do black holes form?", "Open liked songs", "What is playing?", "Increase bass"]
    }
    private func reply(_ en: String, _ tr: String) -> String { turkish ? tr : en }

    var body: some View {
        VStack(spacing: 0) {
            header
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 20) {
                        if lines.isEmpty { welcome }
                        ForEach(lines) { item in bubble(item) }
                        if working {
                            if partial.isEmpty {
                                HStack { ProgressView(); Text(reply("Working…", "Düşünüyorum…")).foregroundStyle(.secondary) }
                            } else { Text(verbatim: partial).textSelection(.enabled) }
                        }
                        Color.clear.frame(height: 1).id("end")
                    }
                    .padding(.horizontal,20).padding(.vertical,14)
                }
                .scrollDismissesKeyboard(.interactively)
                .onChange(of: lines.last?.id, initial:true) { _,_ in proxy.scrollTo("end",anchor:.bottom) }
                .onChange(of: partial.count / 120) { _,_ in proxy.scrollTo("end",anchor:.bottom) }
                .onChange(of: focused) { _,active in if active { proxy.scrollTo("end", anchor:.bottom) } }
            }
            composer
        }
        .background { MixerSurface() }
        .animation(.easeInOut(duration:0.95),value:modeName)
        .sheet(item:$sheet) { target in
            switch target {
            case .connection: MixerServerSettings()
            case .settings: SettingsView().appEnvironment(app)
            case .equalizer: MixerEQPanel().appEnvironment(app)
            }
        }
        .onAppear {
            guard !restored else { return }
            restored = true
            if let url = historyURL, let data = try? Data(contentsOf: url),
               let history = try? JSONDecoder().decode([MixerChatLine].self, from: data) {
                lines = Array(history.suffix(150))
            }
        }
        .onDisappear { stop() }
    }

    private var header: some View {
        HStack(spacing: 12) {
            Button { dismiss() } label: {
                Image(systemName: "chevron.down").font(.headline).frame(width:42,height:42).glassEffect(.regular,in:.circle)
            }.buttonStyle(.plain).accessibilityLabel("Close assistant")
            VStack(alignment:.leading,spacing:2) {
                Text("Mixer AI").font(.headline)
                Text(modelName).lineLimit(1).font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            Menu {
                Button("New conversation",systemImage:"square.and.pencil") {
                    stop()
                    input = ""
                    lines.removeAll()
                    persist()
                }
                Button("Chat model",systemImage:"cpu") { sheet = .connection }.disabled(working)
                Button("Equalizer",systemImage:"slider.vertical.3") { sheet = .equalizer }
                Button("Settings",systemImage:"gearshape") { sheet = .settings }
            } label: {
                Image(systemName:"ellipsis").frame(width:42,height:42).glassEffect(.regular,in:.circle)
            }.accessibilityLabel("Conversation options")
        }.padding(.horizontal,17).padding(.vertical,9)
    }

    private var welcome: some View {
        VStack(alignment:.leading,spacing:16) {
            Image(systemName:"sparkles").font(.system(size:35,weight:.light)).foregroundStyle(tint)
            Text("How can I help?").font(.system(.largeTitle,design:.rounded,weight:.semibold))
            Text("Ask a question, open a screen or play something.").foregroundStyle(.secondary)
            ForEach(suggestions,id:\.self) { prompt in
                Button { send(prompt) } label: {
                    HStack { Text(prompt); Spacer(); Image(systemName:"arrow.up.right").font(.footnote) }
                        .padding(13).frame(maxWidth:.infinity,alignment:.leading)
                        .glassEffect(.regular,in:.rect(cornerRadius:16))
                }.buttonStyle(.plain)
            }
            if server.isEmpty && !SystemLanguageModel.default.isAvailable {
                Button("Set up a chat model", systemImage: "cpu") { sheet = .connection }.buttonStyle(.glass)
            }
        }.padding(.top,35)
    }

    @ViewBuilder private func bubble(_ item: MixerChatLine) -> some View {
        HStack(alignment:.top) {
            if item.user { Spacer(minLength:36) }
            VStack(alignment:.leading,spacing:9) {
                if !item.user { Label("Mixer",systemImage:"sparkles").font(.caption.weight(.semibold)).foregroundStyle(tint) }
                Text(verbatim:item.text).font(.body).textSelection(.enabled)
                if item.id == lines.last?.id, let action = item.action,
                   MixerIntent.suggestion("MIXER|" + action) != nil {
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
        }
        if item.id == lines.last?.id, !item.user, let found = item.tracks, !found.isEmpty {
            VStack(alignment:.leading,spacing:10) {
                HStack {
                    Button("Play all",systemImage:"play.fill") { player.play(found) }
                    Spacer()
                    Button("Save playlist",systemImage:"plus") { saveMix(found) }
                }.buttonStyle(.glass)
                ForEach(found.prefix(12)) { song in
                    SongRow(song:song) { player.play(found,startAt:found.firstIndex(where:{$0.id==song.id}) ?? 0) }
                }
            }.padding(13).glassEffect(.regular,in:.rect(cornerRadius:24))
        }
    }

    private var composer: some View {
        VStack(alignment:.leading,spacing:10) {
            TextField("Ask Mixer anything…",text:$input,axis:.vertical)
                .lineLimit(1...5).focused($focused).font(.body).padding(.horizontal,6)
            HStack {
                Menu {
                    Button("Chat model",systemImage:"cpu") { sheet = .connection }
                    Section("Listening mode") {
                        ForEach(["Standard","Pro","Rage","Rage MAX"],id:\.self) { name in
                            Button { selectMode(name) } label: {
                                if name == modeName { Label(name,systemImage:"checkmark") } else { Text(name) }
                            }
                        }
                    }
                    Picker("Answer detail",selection:$depth) {
                        Text("Quick").tag(0)
                        Text("Balanced").tag(1)
                        Text("Deep").tag(2)
                    }.pickerStyle(.inline)
                } label: {
                    HStack(spacing:6) {
                        Image(systemName:"waveform").foregroundStyle(tint)
                        Text(modeName).fontWeight(.semibold).contentTransition(.opacity)
                        Text(depth == 0 ? "Quick" : depth == 2 ? "Deep" : "Balanced").foregroundStyle(.secondary)
                    }
                }.buttonStyle(.plain).disabled(working)
                Spacer()
                if working {
                    Button { stop(); append(reply("Stopped.","Durduruldu.")) } label: {
                        Image(systemName:"stop.fill").frame(width:38,height:38).background(tint,in:Circle()).foregroundStyle(.white)
                    }.buttonStyle(.plain).accessibilityLabel("Stop")
                } else {
                    Button { send(input) } label: {
                        Image(systemName:"arrow.up").font(.headline).frame(width:38,height:38).background(tint,in:Circle()).foregroundStyle(.white)
                    }.buttonStyle(.plain).accessibilityLabel("Send").disabled(input.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty)
                }
            }
        }.padding(14).glassEffect(.regular,in:.rect(cornerRadius:28))
            .padding(.horizontal,14).padding(.bottom,9).padding(.top,5)
    }

    private func selectMode(_ name:String) {
        withAnimation(.easeInOut(duration:0.95)) {
            pro = name != "Standard"
            rage = name == "Rage" || name == "Rage MAX"
            maxMode = name == "Rage MAX"
        }
        player.setMixerMastering(mastering)
    }

    private func append(_ text:String, tracks:[Song]? = nil, action:String? = nil) {
        guard !Task.isCancelled else { return }
        lines.append(MixerChatLine(user:false,text:text,tracks:tracks,action:action))
        persist()
    }
    private func persist() {
        if lines.count > 150 { lines.removeFirst(lines.count - 150) }
        guard let url=historyURL else { return }
        if lines.isEmpty { try? FileManager.default.removeItem(at:url); return }
        guard let data=try? JSONEncoder().encode(lines) else { return }
        try? data.write(to:url,options:.atomic)
    }
    private func stop() {
        token = UUID()
        task?.cancel()
        task = nil
        partial = ""
    }
    private func send(_ raw:String) {
        let text = raw.trimmingCharacters(in:.whitespacesAndNewlines)
        guard !working, !text.isEmpty else { return }
        input = ""
        focused = false
        let detected = NLLanguageRecognizer.dominantLanguage(for:text)
        if detected == .turkish || text.rangeOfCharacter(from:CharacterSet(charactersIn:"ğĞşŞıİçÇöÖüÜ")) != nil {
            turkish = true
        } else if detected == .english { turkish = false }
        let id = UUID()
        token = id
        lines.append(MixerChatLine(user:true,text:text))
        persist()
        task = Task { @MainActor in
            defer { if token == id { task = nil; partial = "" } }
            guard !Task.isCancelled else { return }
            if let intent = MixerIntent.parse(text) { await perform(intent) }
            else { await answer(text) }
        }
    }

    private func perform(_ intent: MixerIntent) async {
        let tracks = lines.reversed().compactMap { $0.tracks }.first ?? []
        switch intent {
        case .open(let target):
            if [.player,.queue,.lyrics].contains(target) && player.current == nil {
                append(reply("Choose a song first.","Önce bir şarkı seç."))
                return
            }
            append(reply("Opening ","Açıyorum · ") + target.rawValue.capitalized)
            if target == .settings { sheet = .settings }
            else if target == .equalizer { sheet = .equalizer }
            else { navigate(target) }
        case .website(let url):
            guard url.scheme == "https", let host = url.host, !host.isEmpty else { return }
            let original = token
            openURL(url) { opened in
                Task { @MainActor in
                    guard original == token else { return }
                    append((opened ? reply("Opened ","Açıldı · ") : reply("Could not open ","Açılamadı · ")) + host)
                }
            }
        case .play(let query): await search(query,play:true)
        case .find(let query): await search(query,play:false)
        case .liked:
            let songs = library.offerable(library.liked)
            guard !songs.isEmpty else { append(reply("No liked songs yet.","Henüz beğendiğin şarkı yok.")); return }
            player.play(songs)
            append(reply("Playing your liked songs.","Beğendiğin şarkılar çalınıyor."),tracks:Array(songs.prefix(60)))
        case .radio:
            guard let seed = player.current ?? library.liked.first, !seed.id.hasPrefix("mixer-") else {
                append(reply("Choose a catalog track first.","Önce katalogdan bir şarkı seç.")); return
            }
            player.startRadio(from:seed)
            append(reply("Starting radio · ","Radyo başlatılıyor · ") + seed.title)
        case .stats:
            let minutes = Int(library.dailyListening.values.reduce(0,+)/60)
            append(reply("\(minutes) minutes listened · \(library.liked.count) likes","\(minutes) dakika dinleme · \(library.liked.count) beğeni"))
        case .playIndex(let n):
            guard tracks.indices.contains(n-1) else { append(reply("No result at that position.","O sırada sonuç yok.")); return }
            player.play(tracks,startAt:n-1)
            append(tracks[n-1].title)
        case .queue, .nextMix:
            guard !tracks.isEmpty else { append(reply("Find some tracks first.","Önce şarkı ara.")); return }
            if intent == .queue { player.addToQueue(tracks) } else { player.playNext(tracks) }
            append(reply("Queue updated.","Çalma sırası güncellendi."))
        case .save: saveMix(tracks)
        case .shuffle(let on):
            player.setShuffle(on)
            append(on ? reply("Shuffle on.","Karışık çalma açık.") : reply("Shuffle off.","Karışık çalma kapalı."))
        case .bass(let step):
            var values = MixerEQPanel.readLevels()
            for i in 0..<9 { values[i] = max(-12,min(12,values[i] + Double(step))) }
            player.setMixerGraphicEQ(values)
            append(reply("Bass adjusted · 20–125 Hz","Bas ayarlandı · 20–125 Hz"))
        case .resetEQ:
            player.setMixerGraphicEQ(Array(repeating:0,count:31))
            append(reply("EQ reset.","Ekolayzer sıfırlandı."))
        case .mode(let name):
            selectMode(name)
            append(reply("Mode · ","Mod · ") + name)
        case .theme(let name):
            if let selected = AppSettings.Theme(rawValue:name) {
                app.settings.theme = selected
                append(reply("Theme · ","Tema · ") + selected.title)
            }
        case .autoMorph(let value), .adaptiveBass(let value), .mastering(let value):
            let feature: String
            switch intent {
            case .autoMorph: autoMorph = value; feature = "Auto Morph"
            case .adaptiveBass: adaptiveBass = value; feature = "Adaptive Bass"
            default: mastering = value; feature = "Mastering"; player.setMixerMastering(value)
            }
            let graphic = UserDefaults.standard.bool(forKey:"mixer.max.graphic")
            var status = feature + (value ? reply(" on."," açık.") : reply(" off."," kapalı."))
            if value && !maxMode { status += reply(" Activates in Rage MAX."," Rage MAX modunda etkinleşir.") }
            if value && graphic && feature != "Mastering" {
                status += reply(" The manual EQ overrides adaptation. Switch to Auto EQ in the equalizer."," Manuel EQ öncelikli. Ekolayzerden Auto EQ’yu seç.")
            }
            append(status)
        case .bestPartLoop(false):
            player.stopBestPartLoop()
            append(reply("Best Part Loop is off.", "Best Part Loop kapalı."))
        case .bestPartLoop(true), .loopFromHere:
            guard player.current != nil else {
                append(reply("Choose a song first.", "Önce bir şarkı seç."))
                return
            }
            let automatic = intent == .bestPartLoop(true)
            if automatic && player.findingBestPart {
                append(reply("I'm still finding the best part.", "En iyi kısmı hâlâ arıyorum."))
                return
            }
            let accepted = automatic ? player.startBestPartLoop() : player.loopFromHere()
            guard accepted else {
                append(reply("Loop unavailable. Check that the track has loaded and the end-of-song sleep timer is off.",
                             "Döngü kullanılamıyor. Şarkının yüklendiğini ve şarkı sonunda durma ayarının kapalı olduğunu kontrol et."))
                return
            }
            if automatic {
                append(reply("Looking for the best part. Check Now Playing for the result.",
                             "En iyi kısmı arıyorum. Sonucu oynatıcıda görebilirsin."))
            } else {
                append(reply("Loop set at the current position.", "Bulunduğun kısma döngü ayarlandı."))
            }
        case .help:
            append(reply("Ask a general question or try “open lyrics”, “play my liked songs”, “find jazz”, “open YouTube” or “dark mode”. For loops, try “loop the best part”, “loop from here” or “stop loop”.",
                         "Her konuda soru sorabilirsin. “Sözleri aç”, “Beğendiklerimi çal”, “Caz bul”, “YouTube aç” veya “Koyu tema” diyebilirsin. Döngü için “En iyi kısmı tekrarla”, “Buradan tekrarla” veya “Döngüyü kapat” yaz."))
        case .current, .like, .pause, .resume, .previous, .next, .skip, .transition:
            guard let song = player.current else { append(reply("No song is loaded.","Şu anda seçili bir şarkı yok.")); return }
            switch intent {
            case .current: append(song.title + " · " + song.artistLine)
            case .like: library.setLiked(song,true); append(reply("Liked · ","Beğenildi · ") + song.title)
            case .pause: player.pause(from:"Mixer AI"); append(reply("Paused.","Duraklatıldı."))
            case .resume: player.resume(); append(reply("Resuming.","Devam ediyor."))
            case .next: player.next(); append(reply("Next track.","Sonraki parça."))
            case .previous: player.previous(); append(reply("Previous track.","Önceki parça."))
            case .skip(let seconds): player.skip(by: Double(seconds)); append(String(format:"%+d s",seconds))
            case .transition: player.jumpToTransition(); append(reply("Transition requested.","Geçiş istendi."))
            default: break
            }
        }
    }

    private func saveMix(_ songs:[Song]) {
        guard !songs.isEmpty else { append(reply("Find tracks first.","Önce şarkı ara.")); return }
        _ = library.createPlaylist(named:"Mixer · " + String(songs[0].title.prefix(40)),songs:songs)
        append(reply("Saved \(songs.count) songs to a new playlist.","\(songs.count) şarkı yeni listeye kaydedildi."))
    }

    private func answer(_ text:String) async {
        let detail = depth == 0 ? "Answer briefly." : depth == 2 ? "Explain carefully and include examples when useful." : "Answer directly with relevant context."
        let language = turkish ? "Turkish" : "English"
        let instructions = """
        You are Mixer, a general-purpose conversational assistant on iPhone. Answer ordinary questions on any topic, including learning, writing, translation, code, and music. Follow the user's language and explicit language requests. Default to \(language). \(detail)
        You have no live web access. Do not invent current facts, device state, or completed actions. You can suggest an in-app action only when asked to perform it. You cannot create or alter audio files.
        For an action request only, return one line MIXER|command. The user must tap to confirm. Supported commands are open home, open library, open liked songs, open radio, open player, open lyrics, open queue, open downloads, open search, open equalizer, open settings, open profile, find QUERY, play QUERY, play 2, play my liked songs, start my radio, pause, resume, next, previous, loop the best part, loop from here, stop loop, like this song, increase bass, decrease bass, reset eq, shuffle on, shuffle off, add to queue, stats, light mode, dark mode, pro, rage, rage max. Never put a URL in a command. For questions and explanations use plain text.
        """
        let limit = depth == 0 ? 4 : depth == 2 ? 16 : 10
        let past = lines.dropLast().suffix(limit).map { ($0.user ? "User: " : "Mixer: ") + $0.text }.joined(separator:"\n")
        let history = String(past.suffix(server.isEmpty ? 2800 : 12000))
        let prompt = history.isEmpty ? text : "Conversation so far:\n" + history + "\nLatest user message:\n" + text
        do {
            let output: String
            if !server.isEmpty {
                output = try await MixerServer.reply(server:server,model:model,instructions:instructions,prompt:prompt)
            } else {
                guard SystemLanguageModel.default.isAvailable else {
                    append(reply("The iPhone model is unavailable. Enable Apple Intelligence or select an Ollama server in Chat model. Playback commands still work.",
                                 "iPhone modeli hazır değil. Apple Intelligence’ı etkinleştir veya Chat model menüsünden Ollama seç. Oynatma komutları çalışmaya devam eder."))
                    return
                }
                let session = LanguageModelSession(instructions: instructions)
                var response = ""
                for try await snapshot in session.streamResponse(to: prompt) {
                    try Task.checkCancellation()
                    response = snapshot.content
                    if !response.hasPrefix("MIXER|") && !"MIXER|".hasPrefix(response) { partial = response }
                }
                output = response
            }
            try Task.checkCancellation()
            let clean = output.trimmingCharacters(in:.whitespacesAndNewlines)
            if let action = MixerIntent.suggestion(clean) {
                append(reply("Run this action?","Bu işlemi uygulayayım mı?"),action:action)
            } else if clean.hasPrefix("MIXER|") || clean.isEmpty {
                append(reply("I couldn't complete that request. Try rephrasing it.","Bu isteği tamamlayamadım. Başka şekilde yazar mısın?"))
            } else { append(clean) }
        } catch {
            guard !Task.isCancelled else { return }
            let message = reply("Could not get an answer. ","Yanıt alınamadı. ") + error.localizedDescription
            append(message + reply(" Check Chat model in the menu."," Menüden Chat model ayarlarını kontrol et."))
        }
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

