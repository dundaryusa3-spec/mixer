import Foundation

@main
struct MixerIntentTests {
    static func main() {
        let cases: [(String, MixerIntent)] = [
            ("Open discover", .open(.discover)), ("Keşfeti aç", .open(.discover)),
            ("open player", .open(.player)), ("play my liked songs", .liked),
            ("Beğendiklerimi çal", .liked), ("Beğendiklerimi aç", .open(.liked)),
            ("open library", .open(.library)), ("increase bass", .bass(3)),
            ("what is playing", .current), ("open settings", .open(.settings)),
            ("Lütfen, ana sayfayı aç.", .open(.home)), ("Kütüphaneme geç", .open(.library)),
            ("Aramayı aç", .open(.search)), ("Radyoyu aç", .open(.radio)),
            ("Beğenilenleri aç", .open(.liked)), ("Beğendiğim şarkıları çal", .liked),
            ("İndirilenleri göster", .open(.downloads)), ("Show recently played", .open(.recent)),
            ("Geçmişi aç", .open(.history)), ("Open stats", .open(.stats)),
            ("Could you please open the settings?", .open(.settings)),
            ("Profilimi açar mısın?", .open(.profile)), ("Oynatıcıyı aç", .open(.player)),
            ("Show lyrics", .open(.lyrics)), ("Sırayı aç", .open(.queue)),
            ("EQ’yu aç", .open(.equalizer)), ("Bana Işık’ı çal", .play("Işık")),
            ("Find Güneş", .find("Güneş")), ("Bana caz şarkı öner", .find("caz")),
            ("Please play Don't Stop Me Now", .play("Don't Stop Me Now")),
            ("2'yi çal", .playIndex(2)), ("play the first one", .playIndex(1)),
            ("Müziği durdur", .pause), ("Resume", .resume), ("Sonrakine geç", .next),
            ("Previous track", .previous), ("Start my radio", .radio),
            ("Bu şarkıyı beğen", .like), ("Sıraya ekle", .queue), ("Play next", .nextMix),
            ("Save mix", .save), ("Shuffle on", .shuffle(true)), ("Karıştırmayı kapat", .shuffle(false)),
            ("20 saniye geri", .skip(-20)), ("forward 3 seconds", .skip(3)),
            ("İstatistikler", .stats), ("Geçişe atla", .transition),
            ("Best Part Loop", .bestPartLoop(true)), ("Enable Best Part Loop", .bestPartLoop(true)),
            ("Could you loop the best part?", .bestPartLoop(true)), ("En iyi kısmı tekrarla", .bestPartLoop(true)),
            ("Best Part Loop’u açar mısın?", .bestPartLoop(true)), ("En iyi kısmı döngüye al", .bestPartLoop(true)),
            ("Stop loop", .bestPartLoop(false)), ("Best Part Loop off", .bestPartLoop(false)),
            ("Döngüyü kapat", .bestPartLoop(false)), ("Best Part Loop'u durdur", .bestPartLoop(false)),
            ("Loop from here", .loopFromHere), ("Buradan tekrarlar mısın?", .loopFromHere),
            ("Bu kısmı döngüye al", .loopFromHere), ("Play Best Part", .play("Best Part")),
            ("BASI ARTIR", .bass(3)), ("Bass'ı azalt", .bass(-3)), ("Reset EQ", .resetEQ),
            ("Auto Morph off", .autoMorph(false)), ("Adaptif bası aç", .adaptiveBass(true)),
            ("Enable mastering", .mastering(true)), ("Pro moduna geç", .mode("Pro")),
            ("Standard", .mode("Standard")), ("Enable Rage", .mode("Rage")),
            ("Rage MAX moduna geç", .mode("Rage MAX")), ("Açık tema", .theme("light")),
            ("Koyu temaya geç", .theme("dark")), ("System theme", .theme("system")),
            ("Şu an ne çalıyor?", .current), ("Help", .help)
        ]
        for (text, expected) in cases {
            precondition(MixerIntent.parse(text) == expected, "Wrong intent for \(text)")
        }
        let websites = [
            ("open https://example.org/a?b=23", "https://example.org/a?b=23"),
            ("website.com aç", "https://website.com"),
            ("Safari'de example.org aç", "https://example.org"),
            ("open example.com in Safari", "https://example.com"),
            ("YouTube’u aç", "https://www.youtube.com"), ("Spotify'ı aç", "https://open.spotify.com"),
            ("WhatsApp'ı aç", "https://www.whatsapp.com"), ("Instagram’ı aç", "https://www.instagram.com"),
            ("Open Apple Music", "https://music.apple.com"), ("Haritaları aç", "https://maps.apple.com"),
            ("Open Google", "https://www.google.com"), ("ChatGPT'yi aç", "https://chatgpt.com")
        ]
        for (text, target) in websites {
            guard case .website(let url)? = MixerIntent.parse(text) else { fatalError("No website for \(text)") }
            precondition(url.absoluteString == target, "Unexpected target for \(text)")
            precondition(MixerIntent.suggestion("MIXER|" + text) == nil)
        }
        let invalid = [
            "", "Pause?", "How do I open settings?", "Bası nasıl artırabilirim?", "Explain shuffle on",
            "How does Best Part Loop work?", "Döngüyü kapatma", "Do not loop from here", "Loop the best part?",
            "I want to know how to play jazz", "Do not pause", "Neden durdun", "What is bass?",
            "Şarkı üret", "generate song: pop", "remix radar", "open studio", "write lyrics: mood",
            "forward 0", "forward 3601", "back -5", "play 0", "play 61", "play -1",
            "open file:///etc/passwd", "open javascript:alert(1)", "open data:text/html,a",
            "open http://example.org", "open https://localhost", "open 127.0.0.1",
            "open https://sub.local", "open https://example.com:8443", "open https://[::1]",
            "open https://user@example.org", "open https://good.com\\@evil.net",
            "open https://example.com%40evil.net", "open example..com", "open -bad.com",
            "open https://example.org\nnext", "open example.com; pause", "pause && next", "open mailto:x@y.com"
        ]
        for text in invalid { precondition(MixerIntent.parse(text) == nil, "Unexpected intent for \(text)") }
        precondition(MixerIntent.suggestion("MIXER|play Jazz") == "play Jazz")
        precondition(MixerIntent.suggestion(" MIXER|open library ") == "open library")
        for loop in ["loop the best part", "loop from here", "stop loop"] {
            precondition(MixerIntent.suggestion("MIXER|" + loop) == loop)
        }
        for bad in ["MIXER|", "play Jazz", "MIXER|play A\nMIXER|pause", "MIXER|play A\rnext",
                    "MIXER|play Best Part and loop from here", "MIXER|stop loop\nMIXER|pause",
                    "MIXER|find https://example.com", "MIXER|play example.com", "MIXER|open YouTube",
                    "MIXER|next|pause", "MIXER|play Jazz and pause", "MIXER|unknown", "MIXER|find X\u{2028}pause", "MIXER|play " + String(repeating: "x", count: 500)] {
            precondition(MixerIntent.suggestion(bad) == nil, "Unsafe suggestion accepted")
        }
        print("Mixer intent, navigation and suggestion checks passed.")
    }
}
