import Foundation
@main
struct ModeTweenTests {
    static func main() {
        var mode = MixerModeTween()
        precondition(mode.value(toward:0,at:0)==0)
        precondition(mode.value(toward:2,at:1)==0)
        let half = mode.value(toward:2,at:1+MixerModeTween.duration/2)
        precondition(abs(half-1)<0.001)
        let retarget = mode.value(toward:0,at:1+MixerModeTween.duration/2)
        precondition(abs(retarget-half)<0.001)
        precondition(mode.value(toward:0,at:3)==0)
        precondition(mode.value(toward:2,at:4,instant:true)==2)
        print("Mode transition continuity passed.")
    }
}
