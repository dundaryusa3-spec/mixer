import Foundation

nonisolated enum MixerIntent: Equatable {
    case generate(String), lyrics(String), cancel, status, creations, queue, nextMix, shuffle(Bool), skip(Int), duration(Int), playIndex(Int), stats, transition, remix

    static func suggestion(_ response:String) -> String? {
        let line=response.trimmingCharacters(in:.whitespacesAndNewlines)
        guard line.hasPrefix("MIXER|"),line.count<=500,!line.contains("\n") else {return nil}
        let command=String(line.dropFirst(6)).trimmingCharacters(in:.whitespaces)
        let lower=command.lowercased()
        let fixed=["pause","resume","next","previous","play my liked songs","start my radio","save mix","increase bass","decrease bass","reset eq","adaptive bass on","adaptive bass off","auto morph on","auto morph off","mastering on","mastering off","standard","pro","rage","rage max","like this song"]
        if fixed.contains(lower) {return command}
        if lower.hasPrefix("find ") || lower.hasPrefix("play ") {return command}
        guard let intent=parse(command),intent != .cancel else {return nil}
        return command
    }

    static func parse(_ raw:String) -> MixerIntent? {
        let q=raw.folding(options:[.diacriticInsensitive,.caseInsensitive],locale:Locale(identifier:"en_US_POSIX")).lowercased().replacingOccurrences(of:"ı",with:"i").trimmingCharacters(in:.whitespacesAndNewlines.union(.punctuationCharacters))
        let words=q.split(whereSeparator: { $0.isWhitespace }).map(String.init)
        guard !words.isEmpty else {return nil}
        if raw.trimmingCharacters(in:.whitespacesAndNewlines).hasSuffix("?") { return nil }
        let line=words.joined(separator:" ")
        switch line {
        case "cancel generation","stop generation","uretimi durdur","uretimi iptal et","sarki uretimini durdur":return .cancel
        case "status","generation status","uretim durumu","ne durumda":return .status
        case "my creations","show my songs","urettigim sarkilar","eserlerim","sarkilarim":return .creations
        case "siraya ekle","listeyi siraya ekle","add to queue","queue results":return .queue
        case "siradaki yap","play next","play results next":return .nextMix
        case "shuffle on","karistir","karisik cal":return .shuffle(true)
        case "shuffle off","karistirmayi kapat","karisik calmaya son ver":return .shuffle(false)
        case "stats","listening stats","istatistikler","dinleme surem":return .stats
        case "next transition","gecise atla":return .transition
        case "remix radar","remiks bul","remix bul","find remixes":return .remix
        case "ilkini cal","play the first one":return .playIndex(1)
        case "ikincisini cal","play the second one":return .playIndex(2)
        default:break
        }
        if let n=words.compactMap({Int($0)}).first {
            if (1...300).contains(n), words.contains("duration") || words.contains("sure") || words.contains("sureyi") {return .duration(n)}
            if (1...3600).contains(n) {
                if words.contains("forward") || words.contains("ileri") {return .skip(n)}
                if words.contains("back") || words.contains("geri") {return .skip(-n)}
            }
            if (1...60).contains(n), line=="play \(n)" || line=="\(n) cal" {return .playIndex(n)}
        }
        for key in ["generate a song","generate song","create a song","make a song","sarki uret","sarki yap","muzik uret","parca uret","write lyrics","generate lyrics","sarki sozu yaz","soz yaz"] {
            let lyric=key.contains("lyrics") || key.contains("soz")
            let prompt:String
            if line==key { prompt="" }
            else if line.hasPrefix(key+" ") || line.hasPrefix(key+":") { prompt=String(line.dropFirst(key.count)) }
            else if line.hasSuffix(" "+key) { prompt=String(line.dropLast(key.count)) }
            else { continue }
            let clean=prompt.trimmingCharacters(in:.whitespacesAndNewlines.union(.punctuationCharacters))
            return lyric ? .lyrics(clean) : .generate(clean)
        }
        return nil
    }
}
