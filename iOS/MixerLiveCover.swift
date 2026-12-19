#if os(iOS)
import SwiftUI
import KodaCore

struct MixerLiveCover: View {
    @Environment(Player.self) private var player
    @Environment(\.accessibilityReduceMotion) private var reduced
    @AppStorage("mixer.rage") private var rage = false
    @State private var history = [SIMD3<Float>](repeating:.zero,count:48)
    var body: some View {
        TimelineView(.animation(minimumInterval:1.0/60,paused:reduced || !player.wantsToPlay)) { tick in
            let bands = player.mixerSpectrum
            ZStack {
                MorphAtmosphere(rage:rage,active:true,x:0.52,y:0.75,z:0.6,width:0.8,bpm:120,playing:player.wantsToPlay,haptics:false,overlay:false,audioEnergy:bands.x)
                Canvas { ctx,size in
                    let color:Color = rage ? .red : .cyan
                    let w=size.width,h=size.height
                    for row in 0..<history.count {
                        let v=history[row]
                        let depth=CGFloat(row)/CGFloat(history.count)
                        var path=Path()
                        for j in 0...80 {
                            let u=CGFloat(j)/80
                            let e=CGFloat(j<27 ? v.x : j<54 ? v.y : v.z)
                            let wave=sin(u*36+depth*8)*min(1,e*9)
                            let x=w*(0.08+u*0.84)
                            let y=h*(0.60+depth*0.32-wave*0.12)
                            if j==0 {path.move(to:CGPoint(x:x,y:y))} else {path.addLine(to:CGPoint(x:x,y:y))}
                        }
                        ctx.stroke(path,with:.color(color.opacity(0.15+0.65*Double(depth))),lineWidth:0.8)
                    }
                    for j in 0..<36 {
                        let u=CGFloat(j)/35
                        let e=CGFloat(j<12 ? bands.x : j<24 ? bands.y : bands.z)
                        let height=max(2,min(h*0.42,e*h*2.8))
                        let rect=CGRect(x:w*(0.08+0.84*u),y:h*0.48-height/2,width:max(2,w/65),height:height)
                        ctx.fill(Path(roundedRect:rect,cornerRadius:2),with:.color(color.opacity(0.75)))
                    }
                }
                VStack { HStack {Text(rage ? "RAGE" : "MORPH").tracking(3);Spacer();Image(systemName:"waveform")}.font(.caption.monospaced()).padding(16);Spacer() }.foregroundStyle(.white)
            }
            .onChange(of:tick.date) { _,_ in
                history.removeFirst()
                history.append(bands)
            }
        }
        .accessibilityLabel("Live audio visualizer")
    }
}
#endif
