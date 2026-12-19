import Foundation
@main struct IntentTests {
    static func main() {
        precondition(MixerIntent.parse("Şarkı üret: Dark Phonk") == .generate("dark phonk"))
        precondition(MixerIntent.parse("Generate a song: jazz") == .generate("jazz"))
        precondition(MixerIntent.parse("Rock şarkı sözü yaz") == .lyrics("rock"))
        precondition(MixerIntent.parse("Üretimi iptal et") == .cancel)
        precondition(MixerIntent.parse("30 saniye ileri") == .skip(30))
        precondition(MixerIntent.parse("play 2") == .playIndex(2))
        precondition(MixerIntent.parse("duration 999") == nil)
        precondition(MixerIntent.parse("how do I generate a song?") == nil)
        precondition(MixerIntent.suggestion("MIXER|generate song: Jazz") == "generate song: Jazz")
        precondition(MixerIntent.suggestion("MIXER|delete all") == nil)
        precondition(MixerIntent.suggestion("MIXER|pause\nplay jazz") == nil)
        print("Intent tests passed")
    }
}
