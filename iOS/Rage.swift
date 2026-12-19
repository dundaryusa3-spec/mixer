#if os(iOS)
import Foundation
import SwiftUI
import KodaCore

nonisolated struct Direction: Codable, Sendable, Equatable {
    var creative = 0.5
    var drive = 0.5
    var emotion = 0.5
    var layers = 0.5
    var drop = 0.5
    var rise = 0.5

    func prompt(_ caption: String) -> String {
        func pick(_ v: Double, _ options: [String]) -> String {
            options[min(4,max(0,Int(v*5)))]
        }
        return [caption,
            pick(creative,["minimal motifs","familiar structure","fresh melodic variations","unusual syncopation","experimental harmonies and surprising transitions"]),
            pick(drive,["very soft attack","gentle dynamics","balanced punch","hard transients","ferocious attack and saturated drums"]),
            pick(emotion,["bleak and ominous","melancholic","bittersweet","uplifting","euphoric"]),
            pick(layers,["sparse solo","stripped back groove","clear layered arrangement","rich counterpoint","dense interlocking orchestration"]),
            pick(drop,["continuous groove without a drop","subtle release","clear hook","impactful bass drop","explosive drop with a pre-drop silence"]),
            "build over \(Int(2+rise*14)) bars"
        ].joined(separator:", ")
    }
}

nonisolated struct MorphScene: Codable, Identifiable, Sendable {
    var id=UUID()
    let name:String
    let a:String
    let b:String
    let point:MorphPoint
    let look:Bool
    let haptic:Bool
    let options:MixOptions
    let bpm:Int
    let gain:[Double]
    let pan:[Double]
    let send:[Double]
}

extension StudioState {
    var rage:Bool { options.rage == true }
    var rageMax:Bool { options.rageMax == true }
    func setRageMax(){
        setRage()
        options.rageMax=true
        options.batch=3
        options.solver="dpm3m"
        planning=true
        UserDefaults.standard.set(true,forKey:"mixer.rage.max")
    }
    func setRage(){
        setPro(true)
        options.rage=true
        options.rageMax=false
        UserDefaults.standard.set(false,forKey:"mixer.rage.max")
        options.steps=100
        options.scale=5.5
        options.shift=1
        options.topP=0.91
        options.topK=44
        options.temperature=0.77
        format="wav32"
        UserDefaults.standard.set(true,forKey:"mixer.rage")
    }
    func useLiked(_ file:URL,_ song:Song,referenceOnly:Bool=false){
        guard !busy else {return}
        if referenceOnly {reference=file}
        else {
            source=file
            options.trim=0
            duration=min(90,max(1,Int(ceil(song.duration ?? 30))))
            options.end=min(10,duration)
            if options.mode=="text2music" {options.mode="cover-nofsq"}
        }
        message="\(song.title) · \(song.artistLine)"
    }
}

struct PowerStrip:View {
    let studio:StudioState
    var body:some View {
        HStack(spacing:4) {
            ForEach(0..<4,id:\.self){ i in
                let selected=(studio.rageMax ? 3:studio.rage ? 2:studio.options.pro ? 1:0)==i
                Button {
                    withAnimation(.easeInOut(duration:0.95)) { if i==3 {studio.setRageMax()} else if i==2 {studio.setRage()} else {studio.setPro(i==1)} }
                } label: {
                    Label(["Standard","Pro","RAGE","MAX"][i],systemImage:["waveform","sparkles","flame.fill","bolt.fill"][i])
                        .font(.system(size:12,weight:.bold,design:.rounded))
                        .frame(maxWidth:.infinity,minHeight:42)
                        .foregroundStyle(selected ? Color.white:Color.secondary)
                        .background { Capsule().fill(LinearGradient(colors: selected ? (i==3 ? [.red,.blue] : i==2 ? [.red,.red] : [.teal,.teal]) : [.clear,.clear],startPoint:.leading,endPoint:.trailing)) }
                        .shadow(color:selected && i>=2 ? .red.opacity(0.5):.clear,radius:8)
                }.buttonStyle(.plain)
            }
        }
        .padding(4).background(.ultraThinMaterial,in:Capsule())
        .animation(.easeInOut(duration:0.95),value:studio.rageMax)
        .animation(.easeInOut(duration:0.95),value:studio.rage)
        .animation(.easeInOut(duration:0.95),value:studio.options.pro)
        .sensoryFeedback(.impact(weight:.heavy),trigger:studio.rage)
        .disabled(studio.busy)
    }
}
actor SceneDisk {
    static let shared=SceneDisk()
    private let file=URL.applicationSupportDirectory.appending(path:"MixerScenes.json")
    func read()->[MorphScene]{
        (try? JSONDecoder().decode([MorphScene].self,from:Data(contentsOf:file))) ?? []
    }
    func save(_ scenes:[MorphScene]) throws {
        try FileManager.default.createDirectory(at:file.deletingLastPathComponent(),withIntermediateDirectories:true)
        try JSONEncoder().encode(scenes).write(to:file,options:.atomic)
    }
}
#endif

