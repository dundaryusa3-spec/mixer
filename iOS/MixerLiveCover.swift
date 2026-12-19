#if os(iOS) && canImport(KodaCore)
import SwiftUI
import KodaCore
struct MixerLiveCover: View {
    @Environment(Player.self) private var player
    @AppStorage("mixer.rage") private var rage = false
    @AppStorage("mixer.x") private var x = 0.5
    @AppStorage("mixer.y") private var y = 0.5
    @AppStorage("mixer.z") private var z = 0.0
    @AppStorage("mixer.width") private var width = 0.5
    @State private var device = StudioDevice()
    var body: some View {
        FluidPad(device:device,x:$x,y:$y,z:$z,width:$width,rage:rage,appearance:true,playback:true,playerSource:{ player.mixerVisualPCM })
            .aspectRatio(1,contentMode:.fit)
    }
}
#endif
