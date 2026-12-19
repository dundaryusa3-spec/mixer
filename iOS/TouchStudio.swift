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
    @State private var z = 0.0
    @State private var width = 0.5
    @State private var lane = MorphLane()
    @State private var recording=false
    @State private var replaying=false
    @State private var liked=false
    @State private var baked:URL?
    @State private var scenes=[MorphScene]()
    @State private var sceneName=""
    @State private var nameSheet=false
    @AppStorage("mixer.look") private var look=false
    @AppStorage("mixer.haptic") private var haptic=false
    @State private var direction=Direction()
    @State private var direct=false
    @State private var loaded=false
    @State private var lastPulse=0.0
    private var accent:Color {studio.rage ? Color(red:1,green:0.19,blue:0.22) : (look ? Color(hue:x,saturation:0.65,brightness:1):.mint)}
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
                Text(studio.rage ? "RAGE":"MIXER").tracking(4).font(.headline).foregroundStyle(accent).shadow(color:accent,radius:studio.rage ? 9:0)
                Spacer()
                key("Pro tools","dial.high"){ sync();stop(); if panel==3 {panel=0};details=true }.disabled(processing)
                key("","xmark"){ stop(); dismiss() }
            }
            HStack(spacing:0) {
                ForEach(labels.indices,id:\.self) { i in
                    Text(labels[i]).frame(maxWidth:.infinity).padding(.vertical,12)
                        .background(panel==i ? accent.opacity(0.23) : Color.clear,in:Capsule())
                        .contentShape(Rectangle()).onTapGesture { if i==3 {stop();player.pause()};panel=i }
                        .accessibilityAddTraits(.isButton)
                }
            }.font(.caption.bold()).background(.thinMaterial,in:Capsule())
            ScrollView {
                VStack(spacing:16) {
                    if panel != 3 {
                        ScrollView(.horizontal,showsIndicators:false) {
                          HStack {
                            key("Liked Songs","heart.fill"){stop();player.pause();liked=true}
                            key("Files","arrow.down.doc"){importing=true}
                            if studio.source != nil {key("Drop","bolt.fill"){drop()}}
                            if studio.source != nil {
                                key(running ? "Stop":"Loop",running ? "stop.fill":"play.fill"){ if running {stop()} else {play()} }
                            }
                            if let song=studio.songs.first {
                                key("Latest","waveform"){studio.source=studio.file(song);studio.duration=max(1,Int(song.duration ?? 30))}
                            }
                          }
                        }.disabled(processing || studio.busy || recording || replaying)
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
        .background(MorphAtmosphere(rage:studio.rage,active:look,x:x,y:y,z:z,width:width,bpm:Double(studio.bpm>0 ? studio.bpm:135),playing:running,haptics:haptic,overlay:false).ignoresSafeArea())
        .preferredColorScheme(.dark).tint(accent)
        .sheet(isPresented:$details,onDismiss:{readSettings()}){MixerStudio(showTracks:false)}
        .sheet(isPresented:$liked){ LikedPicker(rage:studio.rage){url,song in studio.useLiked(url,song)} }
        .alert("Save scene",isPresented:$nameSheet){
            TextField("Name",text:$sceneName)
            Button("Save"){saveScene()}
            Button("Cancel",role:.cancel){}
        }
        .fileImporter(isPresented:$importing,allowedContentTypes:[.audio]) { result in
            do {studio.importing="source";studio.load(try result.get())} catch {studio.message=error.localizedDescription}
        }
        .onAppear {if !studio.busy {studio.refresh()}; readSettings()}
        .task { if !loaded {scenes=await SceneDisk.shared.read();loaded=true} }
        .onChange(of:studio.source) {stop();stems=[];originalVoice=nil;baked=nil}
        .onChange(of:studio.songs.first?.id) {if let song=studio.songs.first {studio.source=studio.file(song)}}
        .onChange(of:point){apply()}
        .onChange(of:look){publish()}
        .onChange(of:studio.bpm){publish()}
        .onChange(of:recording){if !recording {sync()}}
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
        .onDisappear {stop();publish();if !studio.busy {sync()}}
    }

    @ViewBuilder private var workspace: some View {
        @Bindable var s=studio
        switch panel {
        case 0:
            shape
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
        Button(action:action){HStack(spacing:6){Image(systemName:icon);if !label.isEmpty {Text(label)}}.font(.caption.bold()).padding(.horizontal,14).frame(minHeight:44).background(.thinMaterial,in:Capsule()).overlay(Capsule().stroke(accent.opacity(0.26)))}.buttonStyle(.plain)
    }
    private func field(_ title:String,_ text:Binding<String>)->some View {
        TextField(title,text:text,axis:.vertical).padding(16).background(.thinMaterial,in:RoundedRectangle(cornerRadius:18))
    }
    private func dial(_ name:String,_ value:Binding<Double>,_ limits:ClosedRange<Double>)->some View {
        let f=(value.wrappedValue-limits.lowerBound)/(limits.upperBound-limits.lowerBound)
        return VStack {
            ZStack {
                Circle().stroke(.white.opacity(0.1),lineWidth:4)
                Circle().trim(from:0,to:CGFloat(f*0.8)).stroke(accent,style:StrokeStyle(lineWidth:4,lineCap:.round)).rotationEffect(.degrees(126))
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
    private var point:MorphPoint {MorphPoint(t:0,x:x,y:y,z:z,width:width)}
    private var shape: some View {
        VStack(spacing:14){
            PowerStrip(studio:studio)
            if studio.rage {
                Text("1.7B   /   100 STEPS   /   32F WAV").tracking(1.6).font(.caption2.monospaced().bold()).foregroundStyle(accent)
            }
            FluidPad(device:device,x:$x,y:$y,z:$z,width:$width,rage:studio.rage,appearance:look,playback:replaying)
                .frame(height:300)
            MorphConsole(lane:$lane,x:$x,y:$y,z:$z,width:$width,recording:$recording,replaying:$replaying,
                         rage:studio.rage,canExport:studio.source != nil && !processing && !studio.busy,
                         onExport:{bounce()},onStart:{if studio.source != nil {play()}})
                .disabled(studio.busy || processing)
            if let file=baked { ShareLink(item:file){Label("Export motion WAV",systemImage:"square.and.arrow.up")} }
            generator.disabled(processing || studio.busy || recording || replaying)
        }
    }

    private var generator: some View {
        @Bindable var s=studio
        return VStack(spacing:12) {
            field("A   Describe the sound",$s.style)
            field("B   Second style or saved DNA",$second)
            Text("Drag to blend. Speed sets energy. Spread two fingers for width. A recorded take drives generation until cleared.")
                .font(.caption).foregroundStyle(.secondary)
            HStack {
                key("Song","music.note"){studio.options.mode="text2music"}
                if studio.source != nil {key("Remix","repeat"){studio.options.mode="cover-nofsq"}}
                key("Reset","arrow.counterclockwise"){x=0.5;y=0.5;z=0;width=0.5;apply()}
            }
            key(studio.actionTitle,"waveform.badge.plus"){stop();player.pause();sync();studio.run()}
                .frame(maxWidth:.infinity).background(accent.opacity(0.23),in:Capsule())
            HStack(spacing:6) {
                key("AI",direct ? "checkmark.circle.fill":"sparkles"){direct.toggle()}
                key("Look",look ? "checkmark.circle.fill":"paintpalette"){look.toggle()}
                key("Beat",haptic ? "checkmark.circle.fill":"hand.tap"){haptic.toggle()}
            }
            if direct {
                VStack(spacing:12) {
                    HStack {dial("Creativity",$direction.creative,0...1);dial("Drive",$direction.drive,0...1);dial("Emotion",$direction.emotion,0...1)}
                    HStack {dial("Layers",$direction.layers,0...1);dial("Drop",$direction.drop,0...1);dial("Build",$direction.rise,0...1)}
                }.padding(14).background(.thinMaterial,in:RoundedRectangle(cornerRadius:25))
            }
            sceneStrip
        }
    }
    private var sceneStrip: some View {
        VStack(alignment:.leading,spacing:10){
            HStack {
                Text("SCENES").tracking(2).font(.caption.bold())
                Spacer()
                key("Save scene","plus"){sceneName="";nameSheet=true}.disabled(!loaded)
            }
            ScrollView(.horizontal,showsIndicators:false){
                HStack {
                    ForEach(scenes){ scene in
                        VStack(alignment:.leading,spacing:4){
                            key(scene.name,"waveform"){restore(scene)}
                            if !scene.a.isEmpty {
                                HStack {
                                    key("DNA A","a.circle"){studio.style=scene.a;studio.options.seed=scene.options.seed}
                                    key("DNA B","b.circle"){second=scene.a}
                                }
                            }
                        }.padding(6).background(.thinMaterial,in:RoundedRectangle(cornerRadius:22))
                        .contextMenu {Button("Delete scene",role:.destructive){scenes.removeAll{$0.id==scene.id};persist()}}
                    }
                }
            }
        }
    }
    private func publish(){
        let d=UserDefaults.standard
        d.set(x,forKey:"mixer.x");d.set(y,forKey:"mixer.y");d.set(z,forKey:"mixer.z")
        d.set(width,forKey:"mixer.width");d.set(Double(studio.bpm>0 ? studio.bpm:135),forKey:"mixer.bpm")
    }
    private func readSettings(){
        let o=studio.options
        x=o.morphX ?? 0.5;y=o.morphY ?? 0.5;z=o.morphZ ?? 0;width=o.stereo ?? 0.5
        second=o.morphCaption ?? "";lane=o.motion ?? MorphLane();direct=o.direction != nil
        direction=o.direction ?? Direction();apply()
    }
    private func sync(){
        studio.options.morphCaption=second
        studio.options.morphX=x;studio.options.morphY=y;studio.options.morphZ=z;studio.options.stereo=width
        studio.options.direction=direct ? direction:nil
        studio.options.motion=lane.duration>0 ? lane:nil
        studio.options.output=studio.format;studio.options.plan=studio.planning
        publish()
    }
    private func saveScene(){
        sync()
        var config=studio.options
        if config.seed.isEmpty {config.seed=String(Int.random(in:1...2_000_000_000));studio.options.seed=config.seed}
        let name=sceneName.trimmingCharacters(in:.whitespacesAndNewlines)
        let scene=MorphScene(name:name.isEmpty ? "Scene \(scenes.count+1)":String(name.prefix(42)),
                             a:studio.style,b:second,point:point,look:look,haptic:haptic,options:config,
                             bpm:studio.bpm,gain:gain,pan:pan,send:send)
        scenes.insert(scene,at:0);persist()
    }
    private func persist(){
        let snapshot=scenes
        Task {do {try await SceneDisk.shared.save(snapshot)} catch {studio.message=error.localizedDescription}}
    }
    private func restore(_ s:MorphScene){
        guard s.gain.count==4,s.pan.count==4,s.send.count==4 else {return}
        studio.options=s.options;studio.bpm=s.bpm;studio.style=s.a
        studio.format=s.options.output;studio.planning=s.options.plan
        gain=s.gain;pan=s.pan;send=s.send;look=s.look;haptic=s.haptic
        UserDefaults.standard.set(studio.rage,forKey:"mixer.rage")
        readSettings();publish()
    }
    private func bounce(){
        guard let url=studio.source,!processing else {return}
        let files=stems.isEmpty ? [url]:stems
        let take=lane,g=gain,p=pan,s=send
        processing=true;stop();studio.message="Rendering motion…"
        Task {
            defer {processing=false}
            do {
                let file=try await Task.detached {try MorphExport.render(files:files,lane:take,gain:g,pan:p,send:s)}.value
                baked=file;studio.message="Motion WAV ready to share."
            } catch {studio.message=error.localizedDescription}
        }
    }
    private func drop(){
        guard let url=studio.source,!processing else {return}
        processing=true;stop();player.pause();studio.message="Finding the drop…"
        let ticket=epoch
        Task {
            defer {processing=false}
            do {
                let (file,impact)=try await Task.detached {
                    let hit=try DropFinder.scan(url)
                    let clip=try DropFinder.preview(url,region:hit)
                    return (clip,hit.impact)
                }.value
                guard studio.source==url,ticket==epoch else {try? FileManager.default.removeItem(at:file);return}
                studio.message=String(format:"Drop at %d:%02d · looping preview",Int(impact)/60,Int(impact)%60)
                play(file)
            } catch {studio.message=error.localizedDescription}
        }
    }

    private func apply(){
        sc_morph(device.ptr,Float(x),Float(y),Float(z),Float(width))
        let now=ProcessInfo.processInfo.systemUptime
        if now-lastPulse>0.1 && (look || studio.rage) {publish();lastPulse=now}
        for i in 0..<4 {sc_channel(device.ptr,UInt32(i),Float(gain[i]),Float(pan[i]),Float(send[i]))}
    }
    private func stop(){
        epoch+=1;running=false
        Task {await transport.stop()}
    }
    private func play(_ override:URL?=nil){
        guard let url=override ?? studio.source else {return}
        player.pause()
        epoch+=1
        let id=epoch
        let fresh=StudioDevice()
        device=fresh;apply();running=true
        let files=override != nil || stems.isEmpty ? [url]:stems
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
