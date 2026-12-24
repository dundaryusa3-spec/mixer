import SwiftUI
import UIKit
import CoreTransferable
import AVFoundation
import PhotosUI
import Translation
import UniformTypeIdentifiers

let rose=Color(red:1,green:0.26,blue:0.44)
let ice=Color(red:0.57,green:0.91,blue:1)
let tones:[Color]=[.red,rose,.purple,.orange,.gray,ice,.indigo]
let toolNames=["Kurgu","Stil","Efekt","Klip","Ses","Altyazı","Asistan"]
let glyphs=["wand.and.stars","swatchpalette","sparkles","scissors","waveform","captions.bubble","bubble.left.and.text.bubble.right"]
func stamp(_ t:Double)->String{String(format:"%02d:%02d",Int(max(0,t))/60,Int(max(0,t))%60)}
@main struct AnimeFlow:App{
 var body:some Scene{WindowGroup{Desk().preferredColorScheme(.dark)}}
}
final class Screen:UIView{
 override class var layerClass:AnyClass{AVPlayerLayer.self}
}
struct PlayerSurface:UIViewRepresentable{
 let player:AVPlayer
 func makeUIView(context:Context)->Screen{
  let view=Screen()
  let l=view.layer as! AVPlayerLayer;l.player=player;l.videoGravity = .resizeAspect
  return view
 }
 func updateUIView(_ view:Screen,context:Context){}
}
struct Prism:View{
 @Environment(\.accessibilityReduceMotion) var still
 var body:some View{
  TimelineView(.animation(minimumInterval:1.0/30,paused:still)){ctx in
   Canvas{(gc:inout GraphicsContext,size:CGSize) in
    let phase:Double=ctx.date.timeIntervalSinceReferenceDate*0.55
    for j in 0..<62{
     let u=CGFloat(j)/62
     let y:CGFloat=size.height*(0.26+u*0.39)
     let swing=CGFloat(sin(phase+Double(u)*4))*size.height*0.19
     var path=Path()
     path.move(to:CGPoint(x:-5,y:y+swing))
     path.addCurve(to:CGPoint(x:size.width+5,y:size.height-y),control1:CGPoint(x:size.width*0.49,y:-swing),control2:CGPoint(x:size.width*0.53,y:size.height+swing))
     let gradient=Gradient(colors:[.indigo,.purple,rose,.orange])
     gc.stroke(path,with:.linearGradient(gradient,startPoint:.zero,endPoint:CGPoint(x:size.width,y:0)),lineWidth:j%14==0 ? 2.2:0.58)
    }
   }
  }.allowsHitTesting(false)
 }
}
@MainActor struct Desk:View{
 @StateObject var s=Studio()
 @State var picker:PhotosPickerItem?
 @State var importer=false
 @State var audio=false
 @State var exporting=false
 @State var library=false
 @State var prompt=""
 @State var title=""
 @State var intensity=0.65
 @State var drag:Double?
 @State var libraryURLs=[URL]()
 @Namespace var glass
 @Environment(\.accessibilityReduceMotion) var reduced
 var body:some View{
  ZStack{
   Color(red:0.042,green:0.035,blue:0.075).ignoresSafeArea()
   RadialGradient(colors:[(s.score.map{tones[$0.look]} ?? rose).opacity(0.24),.clear],center:.topTrailing,startRadius:5,endRadius:430).ignoresSafeArea()
   VStack(spacing:10){
    top
    if let score=s.score {workspace(score)}else{welcome}
   }.padding(.horizontal,14).padding(.bottom,6).disabled(!s.job.isEmpty)
   if !s.job.isEmpty {busy.transition(.scale.combined(with:.opacity))}
  }.tint(rose)
  .animation(reduced ? nil:.snappy,value:s.tool)
  .animation(reduced ? nil:.smooth,value:s.job)
  .sensoryFeedback(.selection,trigger:s.tool)
  .onChange(of:picker){_,item in
   guard let item else{return}
   s.start("İçe aktarılıyor"){
    guard let movie=try await item.loadTransferable(type:Movie.self) else{throw Issue("Video alınamadı.")}
    try await s.load(movie.url)
   };picker=nil
  }
  .fileImporter(isPresented:$importer,allowedContentTypes:audio ? [.audio]:[.movie]){result in
   let music=audio
   s.start("İçe aktarılıyor"){
    let url=try result.get()
    let local=try await Task.detached{try copyIn(url)}.value
    if music{try await s.music(local)}else{try await s.load(local)}
   }
  }
  .translationTask(s.translation){session in await s.translate(session)}
  .alert("AnimeFlow",isPresented:Binding(get:{!s.message.isEmpty},set:{if !$0{s.message=""}})){Button("Tamam"){s.message=""}}message:{Text(s.message)}
  .sheet(isPresented:$exporting){exportPanel.presentationDetents([.height(320)]).presentationDragIndicator(.visible)}
  .sheet(isPresented:$library){exports}
  .sheet(isPresented:Binding(get:{s.output != nil},set:{if !$0{s.output=nil}})){if let url=s.output{finished(url)}}
 }
 var top:some View{
  HStack{
   Menu{
    PhotosPicker(selection:$picker,matching:.videos){Label("Fotoğraflar",systemImage:"photo.stack")}
    Button("Dosyalardan video"){audio=false;importer=true}
    Button("Dışa aktarılanlar"){openLibrary()}
   }label:{Image(systemName:"square.stack.3d.up").frame(width:42,height:42)}.glassEffect()
   Spacer()
   HStack(spacing:0){Text("Anime");Text("Flow").foregroundStyle(rose)}.font(.system(size:20,weight:.black,design:.rounded)).tracking(-1)
   Spacer()
   if s.score != nil{
    Button{if let old=s.history.popLast(){s.score=old;s.refresh()}}label:{Image(systemName:"arrow.uturn.backward").frame(width:38,height:38)}.disabled(s.history.isEmpty).glassEffect()
    Button{s.pause();exporting=true}label:{Image(systemName:"square.and.arrow.up").frame(width:42,height:42)}.glassEffect(.regular.tint(rose).interactive())
   }else{Button{openLibrary()}label:{Image(systemName:"film.stack").frame(width:42,height:42)}.glassEffect()}
  }
 }
 var welcome:some View{
  VStack(spacing:16){
   Spacer()
   ZStack{
    Prism().frame(maxHeight:270)
    VStack(spacing:8){
     Image(systemName:"play.fill").font(.system(size:34)).frame(width:94,height:94).glassEffect(.regular.tint(rose.opacity(0.3)),in:.circle)
     Text("ANIMEFLOW   /   STUDIO").font(.caption2.monospaced().bold()).tracking(2)
    }
   }
   VStack(alignment:.leading,spacing:12){
    Text("Sen seç.\nSahne aksın.").font(.system(size:48,weight:.black,design:.rounded)).tracking(-2).lineSpacing(-6)
    Text("Videonu içe aktar. Sahneleri bul, ritme uydur ve dikey bir kısa film oluştur.").foregroundStyle(.secondary).font(.subheadline)
   }.frame(maxWidth:.infinity,alignment:.leading).padding(.horizontal,10)
   Spacer()
   GlassEffectContainer(spacing:12){
    HStack(spacing:12){
     PhotosPicker(selection:$picker,matching:.videos){Label("Video seç",systemImage:"plus").font(.headline).frame(maxWidth:.infinity).frame(height:60)}.glassEffect(.regular.tint(rose).interactive())
     Button{audio=false;importer=true}label:{Image(systemName:"folder").font(.title3).frame(width:60,height:60)}.glassEffect(.regular.interactive())
    }
   }
   Text("9:16     •     1080P / 4K     •     30 FPS").tracking(1.8).font(.caption2.monospaced()).foregroundStyle(.secondary)
  }.padding(.bottom,14)
 }
 func workspace(_ score:Score)->some View{
  VStack(spacing:9){
   ZStack(alignment:.bottom){
    PlayerSurface(player:s.player).aspectRatio(CGFloat(9)/16,contentMode:.fit).background(.black).clipShape(RoundedRectangle(cornerRadius:21)).overlay(RoundedRectangle(cornerRadius:21).stroke(.white.opacity(0.15)))
     .onTapGesture{s.play()}
    HStack(spacing:16){
     Button{s.select(max(0,s.selected-1))}label:{Image(systemName:"backward.end.fill")}
     Button{s.play()}label:{Image(systemName:s.playing ? "pause.fill":"play.fill").contentTransition(.symbolEffect(.replace))}
     Button{s.select(min(score.shots.count-1,s.selected+1))}label:{Image(systemName:"forward.end.fill")}
    }.font(.subheadline).padding(.horizontal,16).frame(height:38).glassEffect().padding(.bottom,9)
   }.frame(maxWidth:.infinity,maxHeight:.infinity)
   HStack{
    Text(verbatim:stamp(drag ?? s.position))
    Slider(value:Binding<Double>(get:{drag ?? min(s.position,max(0.01,score.total))},set:{drag=$0}),in:0...max(0.01,score.total),onEditingChanged:{moving in
     if moving{s.pause()}else if let value=drag{s.seek(value);drag=nil}
    })
    Text(stamp(score.total)).foregroundStyle(.secondary)
   }.font(.system(.caption,design:.monospaced))
   timeline(score)
   ScrollView{
    panel(score).padding(12).frame(maxWidth:.infinity,alignment:.leading).id(s.tool).transition(.opacity.combined(with:.offset(x:8,y:0)))
   }.frame(height:126).glassEffect(.regular,in:.rect(cornerRadius:24))
   ScrollViewReader{reader in
    ScrollView(.horizontal,showsIndicators:false){
     HStack(spacing:2){
      ForEach(toolNames.indices,id:\.self){i in
       Button{s.tool=i;withAnimation{reader.scrollTo(i,anchor:.center)}}label:{
        VStack(spacing:4){Image(systemName:glyphs[i]).font(.system(size:17));Text(toolNames[i]).font(.caption2.bold())}.foregroundStyle(s.tool==i ? Color.white:Color.secondary).frame(width:58,height:50)
        .background{if i==s.tool{Capsule().fill(rose.opacity(0.56)).matchedGeometryEffect(id:"tool",in:glass)}}
       }.id(i)
      }
     }.padding(4)
    }.glassEffect()
   }
  }
 }
 func timeline(_ score:Score)->some View{
  ScrollViewReader{reader in
   ScrollView(.horizontal,showsIndicators:false){
    HStack(spacing:3){
     ForEach(score.shots.indices,id:\.self){i in
      let shot=score.shots[i]
      Button{s.select(i)}label:{
       VStack(spacing:3){
        ZStack(alignment:.bottomLeading){
         if let image=shot.image{Image(uiImage:image).resizable().scaledToFill().frame(width:CGFloat(max(54.0,shot.duration*30.0)),height:39).clipped()}
         Text(String(format:" %.1fs ",shot.duration)).font(.caption2.monospacedDigit()).background(.black.opacity(0.55),in:Capsule()).padding(3)
        }.clipShape(RoundedRectangle(cornerRadius:8)).overlay(RoundedRectangle(cornerRadius:8).stroke(i==s.selected ? rose:.clear,lineWidth:2))
        Capsule().fill(shot.title.isEmpty ? .white.opacity(0.1):.yellow).frame(height:5)
        Capsule().fill(score.music == nil ? .white.opacity(0.1):ice).frame(height:5)
       }.frame(width:CGFloat(max(54.0,shot.duration*30.0))).padding(1)
      }.id(i)
     }
    }
   }.frame(height:62).onChange(of:s.selected){_,i in withAnimation{reader.scrollTo(i,anchor:.center)}}
  }
 }

 @ViewBuilder func panel(_ score:Score)->some View{
  switch s.tool{
  case 0:cutPanel(score)
  case 1:stylePanel(score)
  case 2:effectPanel(score)
  case 3:clip(score)
  case 4:soundPanel(score)
  case 5:captionPanel(score)
  default:chatPanel(score)
  }
 }
 @ViewBuilder func cutPanel(_ score:Score)->some View{
   VStack(spacing:9){
    Picker("Süre",selection:$s.seconds){ForEach([15,30,45,60],id:\.self){n in Text("\(n) sn").tag(Double(n))}}.pickerStyle(.segmented)
    HStack{
     Button("Otomatik Kurgu"){s.variant=0;s.auto(score.look)}.buttonStyle(.glassProminent)
     Button("Alternatif \(s.variant+1)"){s.variant+=1;s.auto(score.look)}.buttonStyle(.glass)
    }.font(.subheadline)
   }
 }
 @ViewBuilder func stylePanel(_ score:Score)->some View{
   ScrollView(.horizontal,showsIndicators:false){
    HStack{
     ForEach(looks.indices,id:\.self){i in
      Button{s.edit{$0.look=i;$0.fx=Set(defaultsFX[i])}}label:{
       ZStack(alignment:.bottomLeading){
        if let img=s.current?.image{Image(uiImage:img).resizable().scaledToFill().frame(width:90,height:95).clipped().saturation(i==4 ? 0:1)}
        LinearGradient(colors:[tones[i].opacity(0.32),.black.opacity(0.82)],startPoint:.top,endPoint:.bottom)
        Text(looks[i]).font(.caption.bold()).padding(7)
       }.frame(width:90,height:95).clipShape(RoundedRectangle(cornerRadius:16)).overlay(RoundedRectangle(cornerRadius:16).stroke(score.look==i ? rose:.clear,lineWidth:2))
      }
     }
    }.padding(2)
   }
 }
 @ViewBuilder func effectPanel(_ score:Score)->some View{
   VStack{
    ScrollView(.horizontal,showsIndicators:false){HStack{
     ForEach(effects.indices,id:\.self){i in
      Button{ s.edit{if $0.fx.contains(i){$0.fx.remove(i)}else{$0.fx.insert(i)}} }label:{
       Text(effects[i]).font(.caption.bold()).padding(11).background(score.fx.contains(i) ? rose.opacity(0.75):Color.white.opacity(0.08),in:Capsule())
      }
     }
    }}
    HStack{Text("Yoğunluk").font(.caption);Slider(value:$intensity,in:0...1){moving in if !moving{s.edit{$0.strength=intensity}}}}.onAppear{intensity=score.strength}
   }
 }
 @ViewBuilder func soundPanel(_ score:Score)->some View{
   VStack(alignment:.leading){
    HStack{
     Button("Müzik ekle"){audio=true;importer=true}.buttonStyle(.glass)
     if score.music != nil{
      Button("Ritme kes"){s.auto(score.look)}.buttonStyle(.glassProminent)
      Button{ s.edit{$0.music=nil;$0.beats=[];$0.original=1} }label:{Image(systemName:"trash")}
     }
    }
    HStack{Text("Video");Button("−"){s.edit{$0.original=max(0,$0.original-0.1)}};Text("\(Int(score.original*100))%");Button("+"){s.edit{$0.original=min(1,$0.original+0.1)}};Spacer();Text("Müzik");Button("−"){s.edit{$0.backing=max(0,$0.backing-0.1)}};Text("\(Int(score.backing*100))%");Button("+"){s.edit{$0.backing=min(1,$0.backing+0.1)}}}.font(.caption.bold()).buttonStyle(.glass)
   }
 }
 @ViewBuilder func captionPanel(_ score:Score)->some View{
   VStack{
    HStack{
     Picker("Dil",selection:$s.locale){Text("JP").tag("ja-JP");Text("EN").tag("en-US");Text("TR").tag("tr-TR")}
     Button("Yazıya dök"){s.subtitles()}.buttonStyle(.glass)
     Button("Türkçe"){s.translation=TranslationSession.Configuration(source:Locale.Language(identifier:s.locale),target:Locale.Language(identifier:"tr"))}.disabled(s.locale=="tr-TR").buttonStyle(.glass)
    }.font(.caption)
    HStack{
     TextField("Klip altyazısı",text:$title).textFieldStyle(.roundedBorder)
     Button("Uygula"){s.edit{$0.shots[s.selected].title=title}}
    }.onChange(of:s.current?.title,initial:true){_,v in title=v ?? ""}
   }
 }
 @ViewBuilder func chatPanel(_ score:Score)->some View{
   VStack(alignment:.leading,spacing:8){
    Text(s.chat.last ?? "").font(.caption).foregroundStyle(.secondary)
    HStack{
     TextField("Sinema yap ve yavaşlat",text:$prompt).textFieldStyle(.roundedBorder)
     Button{s.ask(prompt);prompt=""}label:{Image(systemName:"arrow.up").frame(width:32,height:32)}.disabled(prompt.isEmpty).glassEffect(.regular.tint(rose))
    }
   }
 }
 @ViewBuilder func clip(_ score:Score)->some View{
  if let shot=s.current{
   let i=s.selected
   ScrollView(.horizontal,showsIndicators:false){
    HStack{
     Button("←"){s.edit{$0.shots.swapAt(i,i-1)};s.select(i-1)}.disabled(i==0)
     Button("→"){s.edit{$0.shots.swapAt(i,i+1)};s.select(i+1)}.disabled(i+1>=score.shots.count)
     Button("Sil"){s.edit{$0.shots.remove(at:i)}}.disabled(score.shots.count<2)
     Button("Kopyala"){var copy=shot;copy.id=UUID();s.edit{$0.shots.insert(copy,at:i+1)}}
     Button(s.reference==nil ? "Benzer sahneler":"Eşleşmeyi kaldır"){s.reference=s.reference==nil ? shot.start:nil;s.auto(score.look)}
    }.buttonStyle(.glass).font(.caption)
   }
   ScrollView(.horizontal,showsIndicators:false){HStack{
    Menu(String(format:"%.2f×",shot.rate)){ForEach([0.5,0.75,1,1.25,1.5,2],id:\.self){v in Button(String(format:"%.2f×",v)){s.edit{$0.shots[i].rate=v}}}}
    Button("Kısalt"){s.edit{$0.shots[i].length=max(0.18,shot.length-0.25)}}
    Button("Uzat"){s.edit{$0.shots[i].length=min(s.length-shot.start,shot.length+0.25)}}
    Button("Sol"){s.edit{$0.shots[i].focus=max(0,shot.focus-0.1);$0.shots[i].pan=max(0,shot.pan-0.1)}}
    Button("Sağ"){s.edit{$0.shots[i].focus=min(1,shot.focus+0.1);$0.shots[i].pan=min(1,shot.pan+0.1)}}
   }.font(.caption).buttonStyle(.glass)}
  }
 }
 var busy:some View{
  ZStack{
   Color.black.opacity(0.52).ignoresSafeArea()
   VStack(spacing:18){
    Image(systemName:"sparkles").font(.title).symbolEffect(.pulse,options:.repeating)
    Text(s.job).bold()
    if s.progress>0{ProgressView(value:min(1,s.progress));Text("\(Int(s.progress*100))%").monospacedDigit()}else{ProgressView()}
    if s.translation==nil{
     Button("Vazgeç"){s.work?.cancel();s.exporter?.cancelExport()}.buttonStyle(.glass)
    }
   }.padding(26).frame(width:266).glassEffect(.regular,in:.rect(cornerRadius:32))
  }
 }
 var exportPanel:some View{
  VStack(alignment:.leading,spacing:20){
   Text("Dışa aktar").font(.largeTitle.bold())
   Text("MP4   /   9:16   /   30 FPS   /   "+stamp(s.total)).font(.caption.monospaced())
   ForEach([1080,2160],id:\.self){w in
    Button{exporting=false;s.export(w)}label:{
     HStack{Text(w==1080 ? "Full HD":"4K UHD").bold();Spacer();Text("\(w) × \(w*16/9)");Image(systemName:"arrow.up.right")}.padding(14)
    }.glassEffect(.regular.tint(w==1080 ? rose:.indigo))
   }
  }.padding(24)
 }
 func openLibrary(){
  libraryURLs=((try? FileManager.default.contentsOfDirectory(at:URL.documentsDirectory,includingPropertiesForKeys:nil)) ?? []).filter{$0.pathExtension=="mp4"}
  library=true
 }
 var exports:some View{
  NavigationStack{
   List(libraryURLs,id:\.self){url in ShareLink(item:url){Label(url.lastPathComponent,systemImage:"square.and.arrow.up")}}
   .navigationTitle("Videolar").toolbar{Button("Kapat"){library=false}}
   .overlay{if libraryURLs.isEmpty{ContentUnavailableView("Henüz video yok",systemImage:"film")}}
  }
 }
 func finished(_ url:URL)->some View{
  VStack(spacing:24){
   Image(systemName:"checkmark.circle.fill").font(.largeTitle).foregroundStyle(.mint)
   Text("Edit hazır").font(.largeTitle.bold())
   ShareLink(item:url){Label("Kaydet veya paylaş",systemImage:"square.and.arrow.up").padding()}.buttonStyle(.glassProminent)
   Button("Stüdyoya dön"){s.output=nil}
  }.presentationDetents([.medium])
 }
}
