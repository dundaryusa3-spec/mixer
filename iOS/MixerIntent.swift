import Foundation

nonisolated enum MixerDestination: String, Equatable, Sendable {
    case home, discover, library, search, radio, liked, downloads, recent, history
    case stats, settings, profile, player, lyrics, queue, equalizer
}

nonisolated enum MixerIntent: Equatable, Sendable {
    case open(MixerDestination), website(URL), play(String), find(String), playIndex(Int)
    case pause, resume, next, previous, liked, radio, like, queue, nextMix, save
    case shuffle(Bool), skip(Int), stats, transition, bass(Int), resetEQ
    case autoMorph(Bool), adaptiveBass(Bool), mastering(Bool), mode(String), theme(String)
    case bestPartLoop(Bool), loopFromHere
    case current, help

    private static func fold(_ value: String) -> String {
        value.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: Locale(identifier: "en_US_POSIX"))
            .lowercased().replacingOccurrences(of: "ı", with: "i")
            .replacingOccurrences(of: "’", with: "'")
    }

    private static func withoutSuffix(_ word: String) -> String {
        guard let i = word.lastIndex(where: { $0 == "'" || $0 == "’" }), i != word.startIndex else { return word }
        let suffix = fold(String(word[word.index(after: i)...]))
        return ["i", "u", "yi", "yu", "a", "e", "ya", "ye", "ni", "nu"].contains(suffix)
            ? String(word[..<i]) : word
    }

    private static func destination(_ key: String) -> MixerDestination? {
        switch key {
        case "home", "home page", "ana ekran", "ana ekrani", "ana ekrana", "ana sayfa", "ana sayfayi", "ana sayfaya", "anasayfa": return .home
        case "discover", "new music", "kesfet", "kesfeti", "yeni muzik": return .discover
        case "library", "my library", "kutuphane", "kutuphaneyi", "kutuphaneme", "kutuphanemi", "kutuphaneye", "kitaplik", "kitapligi", "kitapliga", "kitapligimi": return .library
        case "search", "search page", "arama", "aramayi", "aramaya", "arama ekranini": return .search
        case "radio", "radyo", "radyoyu", "radyoya": return .radio
        case "liked", "liked songs", "my liked songs", "favorites", "favourites", "begenilenler", "begenilenleri", "begenilenlere", "begenilen sarkilar", "begenilen sarkilari", "begendigim sarkilari", "begendiklerimi", "begendiklerim", "favorilerimi", "favorileri": return .liked
        case "downloads", "my downloads", "indirilenler", "indirilenleri", "indirmeleri", "indirilenlere": return .downloads
        case "recent", "recently played", "son calinanlar", "son calinanlari", "son dinlediklerimi": return .recent
        case "history", "listening history", "gecmis", "gecmisi", "gecmise", "dinleme gecmisini": return .history
        case "stats", "statistics", "listening stats", "istatistikler", "istatistikleri", "istatistiklerimi": return .stats
        case "settings", "preferences", "ayarlar", "ayarlari", "ayarlara": return .settings
        case "profile", "my profile", "profil", "profili", "profilimi", "profilime": return .profile
        case "player", "music player", "now playing", "oynatici", "oynaticiyi", "oynaticiya", "muzik calari", "muzikcalari", "calari": return .player
        case "lyrics", "song lyrics", "sozler", "sozleri", "sarki sozleri", "sarki sozlerini": return .lyrics
        case "queue", "play queue", "up next", "sira", "sirayi", "calma sirasi", "calma sirasini": return .queue
        case "equalizer", "eq", "ekolayzer", "ekolayzeri", "equalizeri": return .equalizer
        default: return nil
        }
    }

    private static func external(_ raw: String) -> MixerIntent? {
        var token = raw
        switch fold(raw) {
        case "youtube", "youtubeu", "youtubeyi", "you tube": token = "www.youtube.com"
        case "youtube music": token = "music.youtube.com"
        case "spotify", "spotifyi", "spotifyyi": token = "open.spotify.com"
        case "whatsapp", "whatsappi": token = "www.whatsapp.com"
        case "instagram", "instagrami": token = "www.instagram.com"
        case "apple music", "apple musici": token = "music.apple.com"
        case "maps", "apple maps", "haritalar", "haritalari": token = "maps.apple.com"
        case "google maps", "google haritalar": token = "maps.google.com"
        case "google", "googlei": token = "www.google.com"
        case "chatgpt", "chat gpt", "chatgptyi": token = "chatgpt.com"
        case "tiktok": token = "www.tiktok.com"
        case "soundcloud": token = "soundcloud.com"
        case "x", "twitter": token = "x.com"
        case "facebook": token = "www.facebook.com"
        default: break
        }
        if token.lowercased().hasPrefix("https://") { token.removeFirst(8) }
        guard !token.isEmpty, !token.contains("\\"), !token.contains(where: { $0.isWhitespace }),
              let host = token.split(omittingEmptySubsequences: false, whereSeparator: { "/?#".contains($0) }).first,
              host.count <= 253, host.utf8.allSatisfy({ $0 < 128 }) else { return nil }
        let labels = host.lowercased().split(separator: ".", omittingEmptySubsequences: false)
        guard labels.count >= 2, let tld = labels.last, tld.count >= 2, tld.allSatisfy({ $0.isLetter }),
              !["localhost", "local", "internal", "lan", "home", "onion", "invalid"].contains(String(tld)) else { return nil }
        for label in labels {
            guard (1...63).contains(label.count), label.first != "-", label.last != "-",
                  label.allSatisfy({ $0.isLetter || $0.isNumber || $0 == "-" }) else { return nil }
        }
        guard let parts = URLComponents(string: "https://" + token),
              parts.scheme == "https", parts.host?.lowercased() == host.lowercased(),
              parts.user == nil, parts.password == nil, parts.port == nil, let url = parts.url else { return nil }
        return .website(url)
    }

    private static func singleLine(_ input: String) -> Bool {
        !input.isEmpty && input.utf8.count <= 2048 &&
            input.rangeOfCharacter(from: CharacterSet.controlCharacters.union(.newlines)) == nil &&
            input.rangeOfCharacter(from: CharacterSet(charactersIn: "|;")) == nil && !input.contains("&&")
    }

    static func suggestion(_ response: String) -> String? {
        let line = response.trimmingCharacters(in: .whitespaces)
        guard line.hasPrefix("MIXER|"), line.count <= 500 else { return nil }
        let command = String(line.dropFirst(6)).trimmingCharacters(in: .whitespaces)
        guard !command.contains(":"), !command.contains("/"), !command.contains("\\"),
              command.range(of: #"[A-Za-z0-9-]\.[A-Za-z0-9]"#, options: .regularExpression) == nil,
              command.range(of: #"(?i)\b(?:and|ve|then|sonra)\s+(?:play|pause|resume|next|previous|find|open|show|stop|like|save|shuffle|durdur|ara|ac|aç|çal|cal|bul|kaydet|dur|loop|best part loop|buradan tekrarla|döngüyü|donguyu)\b"#, options: .regularExpression) == nil,
              let action = parse(command) else { return nil }
        if case .website = action { return nil }
        return command
    }

    static func parse(_ raw: String) -> MixerIntent? {
        guard singleLine(raw) else { return nil }
        let text = raw.trimmingCharacters(in: .whitespaces)
        let question = text.hasSuffix("?")
        var words = text.trimmingCharacters(in: CharacterSet(charactersIn: "!?.,"))
            .split(whereSeparator: { $0.isWhitespace }).map(String.init)
        guard !words.isEmpty else { return nil }
        var polite = false
        if words.count > 2, ["can", "could", "would", "will"].contains(fold(words[0])), fold(words[1]) == "you" {
            words.removeFirst(2)
            polite = true
        }
        let soft = ["please", "kindly", "lutfen"]
        if let first = words.first, soft.contains(fold(first).trimmingCharacters(in: .punctuationCharacters)) { words.removeFirst() }
        if let last = words.last, soft.contains(fold(last).trimmingCharacters(in: .punctuationCharacters)) {
            words.removeLast()
            if let last = words.last, last.hasSuffix(",") { words[words.count - 1].removeLast() }
        }
        if let first = words.first, fold(first) == "bana" { words.removeFirst() }
        guard let last = words.last else { return nil }
        if ["misin", "musun", "misiniz", "musunuz"].contains(fold(last)), words.count > 1 {
            words.removeLast()
            polite = true
        }
        let verbs = ["acar":"ac", "acabilir":"ac", "acsana":"ac", "acin":"ac", "aciver":"ac",
                     "calar":"cal", "calabilir":"cal", "calsana":"cal", "calin":"cal", "oynatir":"oynat",
                     "bulur":"bul", "bulabilir":"bul", "bulsana":"bul", "arar":"ara", "onerir":"oner",
                     "onersene":"oner", "gosterir":"goster", "gecer":"gec", "artirir":"artir",
                     "arttirir":"arttir", "azaltir":"azalt", "durdurur":"durdur", "kapatir":"kapat",
                     "tekrarlar":"tekrarla", "baslatir":"baslat", "alir":"al"]
        if let tail = words.last, let command = verbs[fold(tail)],
           polite || ["acsana","acin","aciver","calsana","calin","bulsana","onersene"].contains(fold(tail)) {
            words[words.count - 1] = command
        }
        let keys = words.map { fold(withoutSuffix($0)) }
        let line = keys.joined(separator: " ")
        switch line {
        case "what is playing", "what's playing", "what song is playing", "what is playing now", "now playing", "current song", "ne caliyor", "su an ne caliyor", "hangi sarki caliyor", "calan sarki": return .current
        case "help", "yardim", "what can you do", "neler yapabilirsin": return .help
        default: break
        }
        guard !question || polite else { return nil }
        guard let first = keys.first, let end = keys.last else { return nil }
        if ["open","show","launch"].contains(first) || ["ac","goster"].contains(end) ||
            line.hasPrefix("go to ") || line.hasSuffix(" gec") || line.hasSuffix(" git") {
            var target = words
            if line.hasPrefix("go to ") { target.removeFirst(2) }
            else if ["open","show","launch"].contains(first) { target.removeFirst() }
            else { target.removeLast() }
            if let head = target.first, fold(head) == "the" { target.removeFirst() }
            if let tail = target.last { target[target.count - 1] = withoutSuffix(tail) }
            let name = fold(target.joined(separator: " "))
            if let page = destination(name) { return .open(page) }
            if first == "open" || first == "launch" || end == "ac" {
                if name.hasPrefix("safari ") || name.hasPrefix("safari'de ") || name.hasPrefix("safaride ") { target.removeFirst() }
                if name.hasSuffix(" in safari") { target.removeLast(2) }
                if name.hasSuffix(" safari'de") || name.hasSuffix(" safaride") { target.removeLast() }
                if !target.isEmpty, let site = external(target.joined(separator: " ")) { return site }
            }
        }
        guard !line.contains("?"), !line.contains("://"), !line.contains("\\"),
              !line.contains(" then "), !line.contains(" sonra "),
              !["how", "why", "explain", "please explain", "what", "when", "where", "do", "dont", "don't", "neden", "nicin", "nasil"].contains(first),
              !keys.contains("nasil"), !keys.contains("neden") else { return nil }
        switch line {
        case "pause", "pause music", "pause playback", "stop", "stop music", "dur", "durdur", "duraklat", "muzigi durdur", "sarkiyi durdur", "muzigi duraklat": return .pause
        case "resume", "play", "continue", "resume playback", "continue playing", "devam et", "muzige devam et", "calmaya devam et", "oynat": return .resume
        case "next", "skip", "next song", "next track", "skip track", "sonraki", "siradaki", "sonraki sarki", "sarkiyi gec", "sonrakine gec", "siradakine gec": return .next
        case "previous", "previous track", "previous song", "onceki", "onceki sarki", "oncekine gec": return .previous
        case "start radio", "start my radio", "play radio", "radyo baslat", "radyoyu baslat", "radyo cal", "radyomu baslat": return .radio
        case "like this song", "like this track", "like it", "bu sarkiyi begen", "sarkiyi begen", "bunu begen", "begen", "begenilenlere ekle": return .like
        case "add to queue", "queue results", "add results to queue", "siraya ekle", "listeyi siraya ekle", "sonuclari siraya ekle": return .queue
        case "play next", "play results next", "siradaki yap", "sirada cal": return .nextMix
        case "save mix", "save playlist", "save this mix", "listeyi kaydet", "playlist kaydet", "calma listesini kaydet", "miksi kaydet": return .save
        case "stats", "listening stats", "istatistikler", "dinleme surem": return .stats
        case "next transition", "jump to transition", "gecise atla", "sonraki gecise atla": return .transition
        case "best part loop", "start best part loop", "loop the best part", "loop best part",
             "best part loop baslat", "en iyi kismi tekrarla", "en guzel kismi tekrarla",
             "sarkinin en iyi kismini tekrarla", "en iyi kismi donguye al", "best part loopu baslat":
            return .bestPartLoop(true)
        case "stop best part loop", "cancel best part loop", "stop loop", "stop looping", "stop the loop",
             "best part loop durdur", "best part loopu durdur", "donguyu kapat", "donguyu durdur", "donguyu iptal et", "loopu kapat":
            return .bestPartLoop(false)
        case "loop from here", "start loop here", "loop this part", "buradan tekrarla",
             "buradan donguye al", "bu kismi tekrarla", "bu kismi donguye al":
            return .loopFromHere
        case "shuffle", "karistir", "karisik cal": return .shuffle(true)
        case "karistirmayi kapat", "karisik calmaya son ver": return .shuffle(false)
        case "reset eq", "reset equalizer", "eq sifirla", "ekolayzeri sifirla", "ekolayzer sifirla", "equalizer sifirla": return .resetEQ
        case "increase bass", "increase the bass", "raise bass", "boost bass", "turn up the bass", "turn up bass": return .bass(3)
        case "decrease bass", "decrease the bass", "reduce bass", "lower bass", "turn down the bass", "turn down bass": return .bass(-3)
        default: break
        }
        if keys.count == 2 && ["bas","basi","bass","bassi"].contains(first) {
            if ["artir","arttir","yukselt","ac"].contains(end) { return .bass(3) }
            if ["azalt","dusur","kis"].contains(end) { return .bass(-3) }
        }
        for flag in [true, false] {
            let prefixes = flag ? ["enable ", "turn on "] : ["disable ", "turn off "]
            let suffixes = flag ? [" on", " ac", " etkinlestir"] : [" off", " kapat", " devre disi birak"]
            var key = ""
            if let p = prefixes.first(where: { line.hasPrefix($0) }) { key = String(line.dropFirst(p.count)) }
            else if let s = suffixes.first(where: { line.hasSuffix($0) }) { key = String(line.dropLast(s.count)) }
            switch key {
            case "shuffle", "karisik calma", "karisik calmayi": return .shuffle(flag)
            case "auto morph", "otomatik morph", "otomatik morphu": return .autoMorph(flag)
            case "adaptive bass", "adaptif bas", "adaptif bass", "adaptif basi": return .adaptiveBass(flag)
            case "mastering", "masteringi": return .mastering(flag)
            case "best part loop", "best part loopu", "en iyi kisim dongusunu": return .bestPartLoop(flag)
            default: break
            }
        }
        var setting = line
        if let p = ["switch to ", "enable ", "set mode to ", "set theme to ", "use "].first(where: { setting.hasPrefix($0) }) {
            setting = String(setting.dropFirst(p.count))
        }
        if let s = [" moduna gec", " modunu ac", " temasina gec", " temaya gec", " ac", " yap"].first(where: { setting.hasSuffix($0) }) {
            setting = String(setting.dropLast(s.count))
        }
        switch setting {
        case "standard","standart","standard mode","standart mod","standart modu": return .mode("Standard")
        case "pro","pro mode","pro modu","pro mod": return .mode("Pro")
        case "rage","rage mode","rage modu","rage mod": return .mode("Rage")
        case "rage max","rage max mode","rage max modu","rage max mod": return .mode("Rage MAX")
        case "light","light mode","light theme","acik","acik tema","acik temayi","aydinlik mod": return .theme("light")
        case "dark","dark mode","dark theme","koyu","koyu tema","koyu temayi","karanlik mod": return .theme("dark")
        case "system","system mode","system theme","sistem","sistem temasi","sistem temasini": return .theme("system")
        default: break
        }
        var time = keys
        if time.first == "skip" { time.removeFirst() }
        let direction = ["forward","back","backward","rewind","ileri","geri"]
        if let head = time.first, let tail = time.last, direction.contains(head) || direction.contains(tail) {
            let dir = direction.contains(head) ? time.removeFirst() : time.removeLast()
            if let unit = time.last, ["seconds","second","saniye","sn","s"].contains(unit) { time.removeLast() }
            if time.count == 1, let n = Int(time[0]), (1...3600).contains(n) {
                return .skip(["forward","ileri"].contains(dir) ? n : -n)
            }
        }
        let playing = ["play","cal","oynat"]
        let searching = ["find","search","recommend","suggest","bul","ara","oner"]
        let verb: String
        if playing.contains(first) || searching.contains(first) {
            verb = first
            words.removeFirst()
            if verb == "search", keys.dropFirst().first == "for" { words.removeFirst() }
        } else if ["cal","oynat","ara","bul","oner"].contains(end) {
            verb = end
            words.removeLast()
        } else { return nil }
        if verb == "oner", words.count > 1, let tail = words.last, ["sarki","muzik","parca"].contains(fold(tail)) { words.removeLast() }
        guard let tail = words.last else { return nil }
        words[words.count - 1] = withoutSuffix(tail)
        let query = words.joined(separator: " ").trimmingCharacters(in: CharacterSet(charactersIn: " \"“”"))
        let key = fold(query)
        guard !query.isEmpty, query.count <= 240, !key.contains(":"),
              !key.hasPrefix("how to "), !key.hasPrefix("out "), !key.hasPrefix("and "),
              !key.contains(" and play "), !key.contains(" and open "), !key.contains(" ve ac ") else { return nil }
        if searching.contains(verb) { return .find(query) }
        if destination(key) == .liked || key == "liked mix" { return .liked }
        switch key {
        case "the first one","first","first one","ilkini","birincisini": return .playIndex(1)
        case "the second one","second","second one","ikincisini": return .playIndex(2)
        case "the third one","third","third one","ucuncusunu": return .playIndex(3)
        default: break
        }
        if let n = Int(query) { return (1...60).contains(n) ? .playIndex(n) : nil }
        guard !query.allSatisfy({ $0.isNumber }) else { return nil }
        return .play(query)
    }
}
