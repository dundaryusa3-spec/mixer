#if os(iOS)
import SwiftUI
import AVFoundation
import UniformTypeIdentifiers
import KodaCore

struct TouchStudio: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(Player.self) private var player
    @State private var studio = StudioState.shared
    @State private var device = StudioDevice()
    @State private var transport = StudioTransport()
    @State private var x = 0.5
    @State private var y = 0.5
    @State private var second = ""
    @State private var panel = 0
    @State private var importing = false
    @State private var details = false
    @State private var running = false
    @State private var processing = false
    @State private var stems = [URL]()
    @State private var originalVoice: URL?
    @State private var pitch = 0.0
    @State private var formant = 0.0
    @State private var gain = Array(repeating:1.0,count:4)
    @State private var pan = Array(repeating:0.0,count:4)
    @State private var send = Array(repeating:0.0,count:4)
    @State private var epoch = 0
    private let labels = ["Shape","Edit","Lyrics","Voice","Mix"]
    private let tracks = ["Vocal","Bass","Drums","Other"]

    var body: some View {
        VStack(spacing:12) {
            HStack {
                Text("MIXER").tracking(4).font(.headline)
                Spacer()
                key("Pro tools","dial.high"){ stop(); if panel==3 {panel=0};details=true }.disabled(processing)
                key("","xmark"){ stop(); dismiss() }
            }
            HStack(spacing:0) {
                ForEach(labels.indices,id:\.self) { i in
                    Text(labels[i]).frame(maxWidth:.infinity).padding(.vertical,12)
                        .background(panel==i ? Color.mint.opacity(0.23) : Color.clear,in:Capsule())
                        .contentShape(Rectangle()).onTapGesture { if i==3 {stop();player.pause()};panel=i }
                        .accessibilityAddTraits(.isButton)
                }
            }.font(.caption.bold()).background(.thinMaterial,in:Capsule())
            ScrollView {
                VStack(spacing:16) {
                    if panel != 3 {
                        HStack {
                            key("Import","arrow.down.doc"){importing=true}
                            if studio.source != nil {
                                key(running ? "Stop":"Loop",running ? "stop.fill":"play.fill"){ if running {stop()} else {play()} }
                            }
                            if let song=studio.songs.first {
                                key("Latest","waveform"){studio.source=studio.file(song);studio.duration=max(1,Int(song.duration ?? 30))}
                            }
                        }.disabled(processing || studio.busy)
                        if let source=studio.source {
                            Text(source.lastPathComponent).lineLimit(1).truncationMode(.middle).font(.caption.monospaced()).foregroundStyle(.secondary)
                        }
                    }
                    workspace
                    if processing || studio.busy {ProgressView()}
                    if !studio.message.isEmpty {Text(studio.message).font(.footnote).textSelection(.enabled)}
                    if studio.busy {key("Cancel","xmark.circle"){cancelMixer();studio.operation?.cancel()}}
                }.padding(.bottom,36)
            }.scrollDismissesKeyboard(.interactively)
        }
        .padding(.horizontal,16).padding(.top,12)
        .background(LinearGradient(colors:[Color(red:0.04,green:0.13,blue:0.17),.black],startPoint:.topLeading,endPoint:.bottomTrailing).ignoresSafeArea())
        .preferredColorScheme(.dark).tint(.mint)
        .sheet(isPresented:$details){MixerStudio(showTracks:false)}
        .fileImporter(isPresented:$importing,allowedContentTypes:[.audio]) { result in
            do {studio.importing="source";studio.load(try result.get())} catch {studio.message=error.localizedDescription}
        }
        .onAppear { if !studio.busy {studio.refresh()}; second=studio.options.morphCaption ?? "";x=studio.options.morphX ?? 0.5;y=studio.options.morphY ?? 0.5 }
        .onChange(of:studio.source) {stop();stems=[];originalVoice=nil}
        .onChange(of:studio.songs.first?.id) {if let song=studio.songs.first {studio.source=studio.file(song)}}
        .onChange(of:x){apply()}.onChange(of:y){apply()}
        .onReceive(NotificationCenter.default.publisher(for:AVAudioSession.interruptionNotification)){_ in stop()}
        .task(id:studio.busy) {
            while studio.busy && !Task.isCancelled {
                let index=Int(mixerStage())
                if !studio.phase.isEmpty && (1...4).contains(index) {
                    let stages=["","AI planning","Loading audio","Synthesizing","Decoding"]
                    studio.message=stages[index]+" · "+studio.phase
                }
                try? await Task.sleep(for:.seconds(1))
            }
        }
        .onDisappear {stop()}
    }

    @ViewBuilder private var workspace: some View {
        @Bindable var s=studio
        switch panel {
        case 0:
            FluidPad(device:device,x:$x,y:$y).frame(height:320)
            field("A   Describe the sound",$s.style)
            field("B   Second style for latent blend",$second)
            Text("X blends A and B. Y changes the blend over time. During playback the pad controls tone and width.")
                .font(.caption).foregroundStyle(.secondary)
            HStack {
                key(studio.options.pro ? "Pro":"Standard","sparkles"){studio.setPro(!studio.options.pro)}
                key("Song","music.note"){studio.options.mode="text2music"}
                if studio.source != nil {key("Remix","repeat"){studio.options.mode="cover-nofsq"}}
            }.disabled(studio.busy)
            key(studio.actionTitle,"waveform.badge.plus"){
                stop();player.pause();studio.options.morphCaption=second;studio.options.morphX=x;studio.options.morphY=y;studio.run()
            }.disabled(studio.busy || processing)
        case 1:
            if let url=studio.source {
                field("Describe replacement",$s.style)
                WaveEditor(url:url){a,b,lo,hi in
                    stop(); studio.surgical(EditRegion(start:a,end:b,low:lo,high:hi))
                }.id(url).disabled(studio.busy || processing)
            } else {Text("Import audio or choose a creation to select a region.")}
        case 2:
            BeatGrid(lyrics:$s.lyrics,bpm:$s.bpm,timing:$s.timing)
            key("Use beat guide","metronome"){guide(false)}.disabled(studio.busy || processing)
            if studio.source != nil {key("Mix grid with source","waveform"){guide(true)}.disabled(studio.busy || processing)}
        case 3:
            HumCapture { url,bpm,tag in
                studio.loadGuide(url)
                if bpm>0 {studio.bpm=bpm}
                studio.style += " "+tag
            }.disabled(studio.busy || processing)
            if studio.options.mode=="cover-nofsq",studio.source != nil {
                key("Produce from guide","sparkles"){panel=0}
            }
        default:
            console
        }
    }

    @ViewBuilder private var console: some View {
        if let url=studio.source {
            if stems.count==4 {
                ForEach(0..<4,id:\.self){ i in
                    HStack {
                        ShareLink(item:stems[i]) {VStack {Image(systemName:"square.and.arrow.up");Text(tracks[i])}.font(.caption).frame(width:56)}
                        dial("Level",$gain[i],0...2)
                        dial("Pan",$pan[i],-1...1)
                        dial("Echo",$send[i],0...1)
                    }.padding(8).background(.ultraThinMaterial,in:RoundedRectangle(cornerRadius:24))
                }
                HStack {dial("Pitch",$pitch,-12...12);dial("Formant",$formant,-12...12);key("Apply","mic"){voice()}}
                    .disabled(processing)
            } else {
                Text("HTDemucs  •  Core ML\nFirst use downloads 233 MB. Up to 90 seconds.").multilineTextAlignment(.center)
                key("Separate four stems","waveform.path"){split(url)}.disabled(processing || studio.busy)
            }
        } else {Text("Import a track to separate vocals, bass, drums and other instruments.")}
    }

    private func key(_ label:String,_ icon:String,_ action:@escaping ()->Void)->some View {
        Button(action:action){HStack(spacing:6){Image(systemName:icon);if !label.isEmpty {Text(label)}}.font(.caption.bold()).padding(.horizontal,14).frame(minHeight:44).background(.thinMaterial,in:Capsule()).overlay(Capsule().stroke(.mint.opacity(0.26)))}.buttonStyle(.plain)
    }
    private func field(_ title:String,_ text:Binding<String>)->some View {
        TextField(title,text:text,axis:.vertical).padding(16).background(.thinMaterial,in:RoundedRectangle(cornerRadius:18))
    }
    private func dial(_ name:String,_ value:Binding<Double>,_ limits:ClosedRange<Double>)->some View {
        let f=(value.wrappedValue-limits.lowerBound)/(limits.upperBound-limits.lowerBound)
        return VStack {
            ZStack {
                Circle().stroke(.white.opacity(0.1),lineWidth:4)
                Circle().trim(from:0,to:CGFloat(f*0.8)).stroke(.mint,style:StrokeStyle(lineWidth:4,lineCap:.round)).rotationEffect(.degrees(126))
                Text(String(format:"%.1f",value.wrappedValue)).font(.caption.monospacedDigit())
            }.frame(width:55,height:55).contentShape(Circle())
            .gesture(DragGesture(minimumDistance:0).onChanged{ g in
                let angle=atan2(Double(g.location.y)-27.5,Double(g.location.x)-27.5)
                let norm=(angle+Double.pi*2-Double.pi*0.7).truncatingRemainder(dividingBy:Double.pi*2)/(1.6*Double.pi)
                value.wrappedValue=limits.lowerBound+(limits.upperBound-limits.lowerBound)*(norm>1.125 ? 0:min(1,norm))
                apply()
            })
            Text(name).font(.caption2)
        }.frame(maxWidth:.infinity)
    }
    private func apply(){
        sc_color(device.ptr,Float(x),Float(y))
        for i in 0..<4 {sc_channel(device.ptr,UInt32(i),Float(gain[i]),Float(pan[i]),Float(send[i]))}
    }
    private func stop(){
        epoch+=1;running=false
        Task {await transport.stop()}
    }
    private func play(){
        guard let url=studio.source else {return}
        player.pause()
        epoch+=1
        let id=epoch
        let fresh=StudioDevice()
        device=fresh;apply();running=true
        let files=stems.isEmpty ? [url]:stems
        Task {
            guard id==epoch else {return}
            do {try await transport.start(device:fresh,files:files)}
            catch {if id==epoch {running=false;studio.message=error.localizedDescription}}
        }
    }
    private func split(_ url:URL){
        stop();processing=true;studio.message="Separating on device…"
        Task {
            defer {processing=false}
            do {
                let files=try await StemSeparator().separate(input:url,directory:URL.temporaryDirectory)
                guard studio.source==url,files.count==4 else {return}
                originalVoice=files[0];stems=files;studio.message="Four stems ready. Tap Loop to monitor."
            } catch {studio.message=error.localizedDescription}
        }
    }
    private func voice(){
        guard let input=originalVoice else {return}
        let p=pitch,f=formant
        stop();processing=true
        Task {
            defer {processing=false}
            do {
                let file=try await Task.detached { try StudioPCM.voiced(input,pitch:p,formant:f) }.value
                if originalVoice==input,stems.count==4 {stems[0]=file;studio.message="Vocal processed."}
            } catch {studio.message=error.localizedDescription}
        }
    }
    private func guide(_ mix:Bool){
        let timing=studio.timing,seconds=studio.duration,url=mix ? studio.source:nil
        processing=true;stop()
        Task {
            defer {processing=false}
            do {
                let file=try await Task.detached { try BeatGuide.make(timing:timing,duration:seconds,source:url) }.value
                studio.loadGuide(file);if studio.bpm==0 {studio.bpm=135};panel=0
            } catch {studio.message=error.localizedDescription}
        }
    }
}
extension StudioState {
    func loadGuide(_ file:URL){
        source=file;options.trim=0;options.mode="cover-nofsq";options.strength=0.95;options.noise=0.08
        if let f=try? AVAudioFile(forReading:file) {duration=max(1,min(300,Int(ceil(Double(f.length)/f.processingFormat.sampleRate))))}
        message="Audio guide ready. Describe your production and generate."
    }
}
#endif
