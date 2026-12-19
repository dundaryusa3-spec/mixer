#if os(iOS)
import SwiftUI
import UIKit
import CoreHaptics
import NaturalLanguage
import Foundation

// All positions are integer sixteenths. A tempo change never rounds the musical grid.
private nonisolated struct BeatPart: Sendable, Identifiable {
    let id: Int
    let text: String
    let phones: String
    var stress: Double
    let air: Bool
    var step: Int
}

private nonisolated enum BeatWords {
    private static let vowelsTR = Set("aeıioöuüâîû")
    private static let vowelsEN = Set("aeiouy")
    private static let dictionary: [String: ([String], [String], Int)] = [
        "love": (["love"], ["lʌv"],0), "time": (["time"], ["taɪm"],0),
        "fire": (["fi","re"], ["faɪ","ɚ"],0), "night": (["night"], ["naɪt"],0),
        "rhythm": (["rhy","thm"], ["ɹɪ","ðəm"],0), "music": (["mu","sic"], ["mjuː","zɪk"],0),
        "hello": (["hel","lo"], ["hə","loʊ"],1), "tonight": (["to","night"], ["tə","naɪt"],1),
        "every": (["ev","ery"], ["ɛv","ɹi"],0), "beautiful": (["beau","ti","ful"], ["bjuː","tɪ","fəl"],0),
        "heart": (["heart"],["hɑɹt"],0), "dance": (["dance"],["dæns"],0),
        "through": (["through"],["θɹuː"],0), "world": (["world"],["wɝld"],0),
        "you": (["you"],["juː"],0), "the": (["the"],["ðə"],0), "i": (["I"],["aɪ"],0)
    ]
    private static let trPhones: [Character: String] = [
        "a":"a","â":"aː","ı":"ɯ","î":"iː","ü":"y","û":"uː","ö":"ø",
        "c":"dʒ","ç":"tʃ","ğ":"ː","j":"ʒ","ş":"ʃ","y":"j","r":"ɾ"
    ]
    private static let enPhones = [("tion","ʃən"),("ch","tʃ"),("sh","ʃ"),("th","θ"),
                                   ("ph","f"),("ng","ŋ"),("qu","kw"),("ee","iː"),
                                   ("oo","uː"),("ea","iː"),("ow","oʊ"),("ai","eɪ")]
    private static func split(_ word: String, tr: Bool) -> ([String],[String],Int) {
        let lower = word.lowercased(with: Locale(identifier:tr ? "tr_TR" : "en_US"))
        if !tr, let entry = dictionary[lower] { return entry }
        let chars = Array(lower)
        let vowels = tr ? vowelsTR : vowelsEN
        var nuclei: [Int] = []
        for i in chars.indices where vowels.contains(chars[i]) {
            if !tr {
                if chars[i] == "y" && i == 0 && chars.count > 1 { continue }
                if i > 0 && vowels.contains(chars[i-1]) && !nuclei.isEmpty { continue }
                if i == chars.count-1 && chars[i] == "e" && !nuclei.isEmpty &&
                    !(i >= 2 && chars[i-1] == "l" && !vowels.contains(chars[i-2])) { continue }
            }
            nuclei.append(i)
        }
        var cuts = [0]
        for (a,b) in zip(nuclei,nuclei.dropFirst()) {
            var k = max(a+1,b-1)
            if !tr && b-a >= 3 {
                let cluster = String(chars[(b-2)..<b])
                if ["th","sh","ch","ph","bl","br","cl","cr","pl","pr","tr","dr","gr","fl","st","sl","sp"].contains(cluster) { k=b-2 }
            }
            cuts.append(k)
        }
        cuts.append(chars.count)
        let syllables = zip(cuts,cuts.dropFirst()).map { pair in String(chars[pair.0..<pair.1]) }
        let phones = syllables.map { syllable in
            if tr { return syllable.map { trPhones[$0] ?? String($0) }.joined() }
            return enPhones.reduce(syllable) { $0.replacingOccurrences(of:$1.0,with:$1.1) }
        }
        let accent = tr ? max(0,syllables.count-1) : (lower.hasSuffix("tion") ? max(0,syllables.count-2) : 0)
        return (syllables,phones,accent)
    }
    static func compile(_ original: String, tr: Bool, division: Int) -> [BeatPart] {
        let source = String(original.prefix(16000)).replacingOccurrences(of: #"\[[^\]\n]*\]"#, with:" ", options:.regularExpression)
        let tokenizer = NLTokenizer(unit:.word)
        tokenizer.string = source
        tokenizer.setLanguage(tr ? .turkish : .english)
        var cursor = 0
        var output: [BeatPart] = []
        var previous = source.startIndex
        tokenizer.enumerateTokens(in:source.startIndex..<source.endIndex) { range,_ in
            if Task.isCancelled || output.count >= 4096 { return false }
            let gap = source[previous..<range.lowerBound]
            previous = range.upperBound
            let token = String(source[range])
            guard token.contains(where: { $0.isLetter || $0.isNumber }) else { return true }
            if !output.isEmpty && gap.contains(where: { ".,!?;:\n…".contains($0) }) {
                output.append(BeatPart(id:output.count,text:"breath",phones:"sil",stress:0,air:true,step:cursor))
                cursor += gap.contains(where: { ".!?\n…".contains($0) }) ? 4 : 2
            }
            let (parts,phones,accent) = split(token,tr:tr)
            for i in parts.indices {
                if output.count >= 4096 { return false }
                let strong = i == accent
                if strong && cursor % 4 != 0 && 4 - cursor % 4 <= division { cursor += 4-cursor%4 }
                let level = strong ? (cursor%4 == 0 ? 1.0 : 0.82) : 0.38
                output.append(BeatPart(id:output.count,text:parts[i],phones:phones[i],stress:level,air:false,step:cursor))
                cursor += strong ? max(2,division) : division
            }
            return true
        }
        return output
    }
    // Restore hand edits after returning to the panel. A text mismatch discards the entire
    // old map, so changing words cannot silently move a previous accent onto another word.
    static func restore(_ fresh:[BeatPart], from saved:String, unit:Int) -> [BeatPart] {
        guard !fresh.isEmpty, !saved.isEmpty else {return fresh}
        let lines=saved.split(separator:"\n")
        guard lines.count==fresh.count else {return fresh}
        var edited=fresh
        var previous = -unit
        for i in fresh.indices {
            let row=lines[i].split(separator:" ",maxSplits:4)
            guard row.count==5, row[1].hasPrefix("stress="), row[2].hasPrefix("tick="),
                  let level=Double(row[1].dropFirst(7)), (0.0...1.0).contains(level),
                  let tick=Int(row[2].dropFirst(5)), (0...10_000_000).contains(tick),
                  tick%(240*unit)==0, tick/240>=previous+unit,
                  String(row[4]) == (fresh[i].air ? "<breath>" : fresh[i].text)
            else {return fresh}
            edited[i].step=tick/240;edited[i].stress=level
            previous=tick/240
        }
        return edited
    }
    static func tags(_ notes:[BeatPart], tempo:Int, stride:Int) -> String {
        let seconds = 15.0 / Double(max(30,tempo))
        let locale = Locale(identifier:"en_US_POSIX")
        return notes.indices.map { i in
            let note=notes[i]
            let next = i+1<notes.count ? notes[i+1].step : note.step+max(2,stride)
            let length = note.air ? next-note.step : min(next-note.step,max(stride,note.stress>0.5 ? 2:1))
            let tag = String(format:"[%.4f..%.4f stress=%.2f",locale:locale,Double(note.step)*seconds,Double(note.step+length)*seconds,note.stress)
            return tag+" tick=\(note.step*240) phones=\(note.phones)] "+(note.air ? "<breath>" : note.text)
        }.joined(separator:"\n")
    }
}

@MainActor private final class BeatClicks {
    private var engine:CHHapticEngine?
    private var firm:(any CHHapticPatternPlayer)?
    private var soft:(any CHHapticPatternPlayer)?
    private let fallback = UISelectionFeedbackGenerator()
    func start() {
        fallback.prepare()
        guard CHHapticEngine.capabilitiesForHardware().supportsHaptics else { return }
        do {
            let h = try CHHapticEngine()
            h.playsHapticsOnly = true
            h.isAutoShutdownEnabled = true
            try h.start()
            func player(_ value:Float) throws -> any CHHapticPatternPlayer {
                let event = CHHapticEvent(eventType:.hapticTransient,parameters:[
                    CHHapticEventParameter(parameterID:.hapticIntensity,value:value),
                    CHHapticEventParameter(parameterID:.hapticSharpness,value:0.88)
                ],relativeTime:0)
                return try h.makePlayer(with:CHHapticPattern(events:[event],parameters:[]))
            }
            engine=h
            firm=try player(0.86)
            soft=try player(0.42)
        } catch { stop() }
    }
    func click(_ downbeat:Bool) {
        if let engine, let p = downbeat ? firm : soft {
            do {
                try engine.start()
                try p.start(atTime:CHHapticTimeImmediate)
                return
            } catch { stop() }
        }
        fallback.selectionChanged()
        fallback.prepare()
    }
    func stop() {
        engine?.stop(completionHandler:nil)
        engine=nil; soft=nil;firm=nil
    }
}

struct BeatGrid: View {
    @Binding private var lyrics:String
    @Binding private var bpm:Int
    @Binding private var timing:String
    @State private var notes:[BeatPart] = []
    @State private var subdivision=1
    @State private var tr=false
    @State private var languageChosen=false
    @State private var page=0
    @State private var selected:Int?
    @State private var anchor:[BeatPart] = []
    @State private var tempoAnchor:Int?
    @State private var clicks=BeatClicks()
    @State private var revision=0
    @State private var lastRevision = -1
    @Environment(\.colorScheme) private var scheme
    private var mint:Color { scheme == .light ? Color(red:0.01,green:0.39,blue:0.36) : Color(red:0.32,green:0.98,blue:0.85) }
    private var rose:Color { scheme == .light ? Color(red:0.68,green:0.12,blue:0.19) : Color(red:1,green:0.52,blue:0.51) }
    private var tempo:Int { (30...300).contains(bpm) ? bpm:135 }
    private var lastPage:Int { (notes.last?.step ?? 0)/8 }
    private var isTurkish:Bool {
        languageChosen ? tr : lyrics.contains(where: { "ğĞüÜşŞıİöÖçÇ".contains($0) })
    }
    private var compilationID:String { "\(subdivision):\(isTurkish):"+lyrics }
    init(lyrics:Binding<String>,bpm:Binding<Int>,timing:Binding<String>) {
        _lyrics=lyrics;_bpm=bpm;_timing=timing
    }
    var body:some View {
        VStack(alignment:.leading,spacing:14) {
            HStack(spacing:8) {
                Image(systemName:"waveform.badge.mic").foregroundStyle(mint)
                Text("Lyric grid").font(.headline)
                Spacer()
                capsule(isTurkish ? "TR":"EN") {
                    tr = !isTurkish;languageChosen=true
                }
                capsule(subdivision == 1 ? "1/16":"1/8") {
                    subdivision = subdivision == 1 ? 2:1
                }
            }
            TextField("Write a line to map its rhythm",text:$lyrics,axis:.vertical)
                .lineLimit(2...4).font(.body).tint(mint)
                .padding(12).background(Color.primary.opacity(0.06),in:RoundedRectangle(cornerRadius:15))
            HStack(spacing:11) {
                Text("\(tempo) BPM").font(.system(size:13,weight:.semibold,design:.monospaced))
                    .foregroundStyle(mint).padding(.vertical,8).contentShape(Rectangle())
                    .gesture(DragGesture(minimumDistance:2).onChanged { value in
                        if tempoAnchor == nil {tempoAnchor=tempo}
                        let n=min(300,max(30,(tempoAnchor ?? tempo)+Int(value.translation.width/2)))
                        if n != tempo {bpm=n;if n%5 == 0 {clicks.click(false)}}
                    }.onEnded { _ in tempoAnchor=nil })
                    .accessibilityAdjustableAction { direction in
                        bpm=min(300,max(30,tempo+(direction == .increment ? 1:-1)))
                    }
                Spacer()
                capsule("‹"){page=max(0,page-1)}
                Text("BAR \(1+page/2) · \(page%2==0 ? "A":"B")")
                    .font(.system(size:11,weight:.bold,design:.monospaced))
                capsule("›"){page=min(lastPage,page+1)}
            }
            GeometryReader { proxy in
                sequence(width:proxy.size.width)
            }.frame(height:122)
            HStack {
                Text("4/4  ·  \(notes.filter{!$0.air}.count) syllables")
                Spacer()
                if let selected,notes.indices.contains(selected) {
                    let n=notes[selected]
                    Text("\(n.phones)  ·  \(n.step*15000/tempo) ms")
                        .foregroundStyle(mint)
                } else { Text("Drag to snap") }
            }.font(.caption.monospacedDigit()).foregroundStyle(Color.primary.opacity(0.68)).lineLimit(1)
            if lyrics.count>16000 || notes.count>=4096 {
                Text("Shorten the lyrics to 16,000 characters or 4,096 events.")
                    .font(.caption).foregroundStyle(rose)
            }
        }
        .foregroundStyle(Color.primary)
        .padding(16)
        .background(Color(uiColor:.secondarySystemBackground),in:RoundedRectangle(cornerRadius:26))
        .overlay(RoundedRectangle(cornerRadius:26).stroke(Color.primary.opacity(0.12)))
        .task(id:compilationID) { await compile() }
        .onChange(of:tempo) { _,_ in revision+=1 }
        .task(id:revision) { await publish() }
        .onAppear { clicks.start() }
        .onDisappear { clicks.stop() }
    }
    private func capsule(_ title:String,perform:@escaping ()->Void)->some View {
        Text(title).font(.system(size:13,weight:.bold,design:.rounded))
            .frame(minWidth:34,minHeight:32).padding(.horizontal,3)
            .background(Color.primary.opacity(0.09),in:Capsule()).contentShape(Capsule())
            .onTapGesture {clicks.click(false);perform()}
            .accessibilityAddTraits(.isButton).accessibilityAction { perform() }
    }
    private func sequence(width:CGFloat)->some View {
        let cell=max(1,width/8)
        let base=page*8
        return ZStack(alignment:.topLeading) {
            Canvas { context,size in
                for i in 0...8 {
                    let x=CGFloat(i)*cell
                    let strong=(base+i)%4==0
                    var line=Path()
                    line.move(to:CGPoint(x:x,y:20));line.addLine(to:CGPoint(x:x,y:size.height))
                    context.stroke(line,with:.color(Color.primary.opacity(strong ? 0.38:0.1)),lineWidth:strong ? 1.4:0.7)
                    if i<8 {
                        let label=strong ? "\(((base+i)%16)/4+1)" : ["","e","+","a"][i%4]
                        context.draw(Text(label).font(.caption2.monospacedDigit()).foregroundColor(strong ? mint:.gray),at:CGPoint(x:x+4,y:8),anchor:.leading)
                    }
                }
            }
            ForEach(notes.filter { $0.step>=base && $0.step<base+8 }) { part in
                let column=part.step-base
                let tint=part.air ? Color.gray : (part.stress>0.5 ? rose:mint)
                let pillWidth=min(cell*1.85,CGFloat(8-column)*cell)-2
                Text(part.air ? "∿":part.text)
                    .font(.system(size:14,weight:.bold,design:.rounded)).lineLimit(1).minimumScaleFactor(0.55)
                    .padding(.horizontal,2)
                    .foregroundStyle(part.air || scheme == .light ? Color.white:Color.black)
                    .frame(width:max(1,pillWidth),height:39)
                    .background(tint.gradient,in:RoundedRectangle(cornerRadius:11))
                    .overlay(RoundedRectangle(cornerRadius:11).stroke(Color.primary.opacity(selected==part.id ? 1:0.08),lineWidth:1.4))
                    .offset(x:CGFloat(column)*cell+1,y:column%2==0 ? 26:73)
            }
        }
        .contentShape(Rectangle())
        .gesture(DragGesture(minimumDistance:0,coordinateSpace:.local)
            .onChanged { v in
                if anchor.isEmpty {
                    let col=Int(v.startLocation.x/cell)
                    let lane=v.startLocation.y<70 ? 0:1
                    guard let part=notes.first(where:{ n in
                        let c=n.step-base
                        return c>=0 && c<8 && (c==col || c+1==col) && c%2==lane
                    }) else {return}
                    anchor=notes;selected=part.id;clicks.click(part.step%4==0)
                }
                guard let i=selected,anchor.indices.contains(i),notes.indices.contains(i) else{return}
                let move=Int((v.translation.width/(cell*CGFloat(subdivision))).rounded())*subdivision
                let left=i>0 ? anchor[i-1].step+subdivision : 0
                let next=max(left,min(base+8,anchor[i].step+move))
                if next==notes[i].step {return}
                var changed=anchor
                changed[i].step=next
                for j in (i+1)..<changed.count {
                    let minStep=changed[j-1].step+subdivision
                    if changed[j].step>=minStep {break}
                    changed[j].step=minStep
                }
                notes=changed;clicks.click(next%4==0)
            }.onEnded { v in
                if let i=selected,notes.indices.contains(i),!anchor.isEmpty {
                    if abs(v.translation.width)<3 && abs(v.translation.height)<3 && !notes[i].air {
                        notes[i].stress=notes[i].stress>0.5 ? 0.38:1
                    }
                    page=notes[i].step/8;revision+=1
                }
                anchor=[]
            })
    }
    private func compile() async {
        let source=lyrics,language=isTurkish,unit=subdivision
        do {try await Task.sleep(for:.milliseconds(120))} catch {return}
        let saved=revision==0 ? timing:""
        let work=Task.detached(priority:.userInitiated) {
            let parts=BeatWords.compile(source,tr:language,division:unit)
            return BeatWords.restore(parts,from:saved,unit:unit)
        }
        let fresh=await withTaskCancellationHandler(operation:{await work.value},onCancel:{work.cancel()})
        guard !Task.isCancelled else{return}
        notes=fresh;selected=nil;page=0;anchor=[]
        if !fresh.isEmpty && !(30...300).contains(bpm){bpm=135}
        revision+=1
    }
    private func publish() async {
        guard revision>0, revision != lastRevision else{return}
        let data=notes,speed=tempo,unit=subdivision,rev=revision
        let tags=await Task.detached(priority:.userInitiated) { BeatWords.tags(data,tempo:speed,stride:unit) }.value
        guard !Task.isCancelled,rev==revision else{return}
        timing=tags;lastRevision=rev
    }
}
#endif

