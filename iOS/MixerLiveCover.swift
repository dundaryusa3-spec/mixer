#if os(iOS) && canImport(KodaCore)
import SwiftUI
import KodaCore
struct MixerLiveCover: View {
    @Environment(Player.self) private var player
    @AppStorage("mixer.rage") private var rage = false
    @AppStorage("mixer.rage.max") private var rageMax = false
    @AppStorage("mixer.max.autoMorph") private var autoMorph = false
    @AppStorage("mixer.max.bass") private var adaptiveBass = false
    @AppStorage("mixer.max.master") private var mastering = true
    @AppStorage("mixer.max.graphic") private var graphic = false
    @AppStorage("mixer.x") private var x = 0.5
    @AppStorage("mixer.y") private var y = 0.5
    @AppStorage("mixer.z") private var z = 0.0
    @AppStorage("mixer.width") private var width = 0.5
    @State private var device = StudioDevice()
    @State private var smooth = SIMD3<Double>.zero
    var body: some View {
        FluidPad(device:device,x:$x,y:$y,z:$z,width:$width,rage:rage,appearance:true,playback:false,playerSource:{ player.mixerVisualPCM })
            .aspectRatio(1,contentMode:.fit)
            .onAppear { if !graphic { applyEQ() }; player.setMixerMastering(mastering) }
            .onChange(of:x) { _,_ in applyEQ() }
            .onChange(of:y) { _,_ in applyEQ() }
            .onChange(of:z) { _,_ in applyEQ() }
            .onChange(of:width) { _,_ in applyEQ() }
            .onChange(of:rageMax) { _,_ in player.setMixerMastering(mastering); if !graphic { applyEQ() } }
            .onChange(of:mastering) { _,_ in player.setMixerMastering(mastering) }
            .task(id: [rageMax,autoMorph,adaptiveBass,graphic]) {
                guard rageMax && (autoMorph || adaptiveBass) && !graphic else {
                    if !graphic { applyEQ() }
                    return
                }
                while !Task.isCancelled {
                    if player.wantsToPlay && !player.isBuffering {
                        let band = player.mixerSpectrum
                        let total = Double(band.x+band.y+band.z)
                        if total > 0.0001 {
                            let fresh = SIMD3(Double(band.x),Double(band.y),Double(band.z)) / total
                            smooth = smooth * 0.85 + fresh * 0.15
                            let bass = adaptiveBass ? min(0.2,max(-0.1,0.35-smooth.x)) : 0
                            let treble = autoMorph ? min(0.15,max(-0.15,0.25-smooth.z)) : 0
                            player.setMixerMorphEQ(x:min(1,max(0,x+treble)),y:min(1,max(0,y+bass)),z:z,width:width,persist:false)
                        }
                    }
                    do { try await Task.sleep(for:.milliseconds(500)) } catch { break }
                }
            }
    }
    private func applyEQ() { player.setMixerMorphEQ(x:x,y:y,z:z,width:width) }
}
#endif
