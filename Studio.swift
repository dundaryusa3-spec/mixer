import SwiftUI
import Combine
import CoreTransferable
import AVFoundation
import AVFAudio
import ActivityKit
import PhotosUI
import UniformTypeIdentifiers
import Translation

struct Movie:Transferable{
 let url:URL
 static var transferRepresentation:some TransferRepresentation{
  FileRepresentation(importedContentType:.movie){file in Movie(url:try copyIn(file.file))}
 }
}
func copyIn(_ url:URL)throws->URL{
 let didAccess=url.startAccessingSecurityScopedResource()
 defer{if didAccess{url.stopAccessingSecurityScopedResource()}}
 let dest=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).appendingPathExtension(url.pathExtension)
 try FileManager.default.copyItem(at:url,to:dest)
 return dest
}
@MainActor final class Studio:ObservableObject{
 @Published var score:Score?
 @Published var frames=[Frame]()
 @Published var length=0.0
 @Published var selected=0
 @Published var tool=0
 @Published var seconds=30.0
 @Published var variant=0
 @Published var reference:Double?
 @Published var position=0.0
 @Published var playing=false
 @Published var message=""
 @Published var job=""
 @Published var progress=0.0
 @Published var output:URL?
 @Published var history=[Score]()
 @Published var locale="ja-JP"
 @Published var chat=["Sana nasıl bir edit hazırlayayım?"]
 @Published var translation:TranslationSession.Configuration?
 let player=AVPlayer()
 let voice=Voice()
 var exporter:AVAssetExportSession?
 var work:Task<Void,Never>?
 var seekToken:Any?
 var total:Double{score?.total ?? 0}
 var current:Shot?{guard let s=score,s.shots.indices.contains(selected) else{return nil};return s.shots[selected]}
 init(){
  seekToken=player.addPeriodicTimeObserver(forInterval:mediaTime(0.1),queue:.main){[weak self] time in
   Task{@MainActor in
    guard let self,self.playing else{return}
    self.position=time.seconds
    if self.position>=self.total-0.08 {self.pause()}
   }
  }
  try? AVAudioSession.sharedInstance().setCategory(.playback,mode:.moviePlayback)
 }
 func pause(){player.pause();playing=false}
 func play(){
  if playing{pause();return}
  if position>=total-0.12{seek(0)}
  playing=true;player.play()
 }
 func seek(_ t:Double){position=max(0,min(t,total));player.seek(to:mediaTime(position),toleranceBefore:.zero,toleranceAfter:.zero)}
 func select(_ index:Int){
  guard let s=score,s.shots.indices.contains(index) else{return}
  selected=index;pause();seek(s.shots.prefix(index).reduce(0){$0+$1.duration}+0.02)
 }
 func refresh(){
  guard let score else{return}
  pause();output=nil
  do{
   let render=try Engine.make(score,width:540)
   let item=AVPlayerItem(asset:render.comp);item.videoComposition=render.video;item.audioMix=render.audio
   player.replaceCurrentItem(with:item)
   select(max(0,min(selected,score.shots.count-1)))
  }catch{message=error.localizedDescription}
 }
 func edit(_ change:(inout Score)->Void){
  guard var s=score else{return}
  history=Array((history+[s]).suffix(16))
  change(&s);score=s;refresh()
 }
 func auto(_ look:Int){
  let shots=Scout.arrange(frames,length,look,seconds,variant,score?.beats ?? [],reference)
  guard !shots.isEmpty else{return}
  selected=0
  edit{$0.look=look;$0.fx=Set(defaultsFX[look]);$0.shots=shots}
 }
 func start(_ name:String,_ action:@escaping @MainActor () async throws->Void){
  guard job.isEmpty else{return}
  pause();progress=0;job=name
  work=Task{
   defer{job="";exporter=nil}
   do{try await action()}catch{if !Task.isCancelled{message=error.localizedDescription}}
  }
 }
 func load(_ url:URL)async throws{
  job="Sahneler taranıyor"
  let scan=Task.detached(priority:.userInitiated){
   try Scout.scan(url){p in Task{@MainActor in self.progress=p}}
  }
  let (frames,length)=try await withTaskCancellationHandler(operation:{try await scan.value},onCancel:{scan.cancel()})
  try Task.checkCancellation()
  self.frames=frames;self.length=length;variant=0;reference=nil;selected=0;tool=0;history=[]
  score=Score(video:url,shots:Scout.arrange(frames,length,1,seconds,0,[],nil))
  refresh()
 }
 func music(_ url:URL)async throws{
  let beats=try await Task.detached{try Scout.rhythm(url)}.value
  try Task.checkCancellation()
  edit{$0.music=url;$0.original=0.32;$0.beats=beats}
  message="Müzik eklendi. \(beats.count) vuruş bulundu. Kesimleri hizalamak için Otomatik Kurgu’yu seç."
 }
 func subtitles(){
  guard let score else{return}
  start("Konuşmalar çözülüyor"){
   let captions=try await self.voice.recognize(score,self.locale)
   try Task.checkCancellation()
   guard captions.contains(where:{!$0.isEmpty}) else{throw Issue("Konuşma algılanmadı.")}
   self.edit{s in for i in s.shots.indices{s.shots[i].title=captions[i]}}
  }
 }
 func translate(_ session:TranslationSession)async{
  guard let s=score,!s.shots.allSatisfy({$0.title.isEmpty}) else{message="Önce altyazı oluştur.";translation=nil;return}
  job="Türkçeye çevriliyor";pause()
  defer{job="";translation=nil}
  do{
   var result=s.shots
   for i in result.indices where !result[i].title.isEmpty{
    let response=try await session.translate(result[i].title)
    result[i].title=response.targetText
   }
   edit{$0.shots=result}
  }catch{message=error.localizedDescription}
 }
 func ask(_ prompt:String){
  chat.append(prompt)
  start("Kurgu hazırlanıyor"){
   guard let advice=await Director.plan(prompt) else{self.chat.append("Örneğin “Manga yap ve yavaşlat” yazabilirsin.");return}
   try Task.checkCancellation()
   self.edit{s in
    if let i=advice.style,looks.indices.contains(i){s.look=i;s.fx=Set(defaultsFX[i])}
    if let speed=advice.speed{for j in s.shots.indices{s.shots[j].rate=min(2,max(0.4,speed))}}
    if let strength=advice.strength{s.strength=min(1,max(0,strength))}
    if let fx=advice.fx{s.fx.formUnion(fx.filter{effects.indices.contains($0)})}
   }
   self.chat.append("Önizlemeyi güncelledim. Geri al düğmesiyle önceki kurguya dönebilirsin.")
  }
 }
 func export(_ width:Int){
  guard let score else{return}
  start("Video işleniyor"){
   let render=try Engine.make(score,width:width)
   let url=URL.documentsDirectory.appendingPathComponent("AnimeFlow-"+String(UUID().uuidString.prefix(8))+".mp4")
   guard let session=AVAssetExportSession(asset:render.comp,presetName:AVAssetExportPresetHighestQuality) else{throw Issue("Dışa aktarma başlatılamadı.")}
   self.exporter=session
   session.videoComposition=render.video;session.audioMix=render.audio;session.shouldOptimizeForNetworkUse=true
   let content=ActivityContent(state:BuildPulse.ContentState(status:"0%"),staleDate:nil)
   let activity=try? Activity<BuildPulse>.request(attributes:BuildPulse(name:looks[score.look]),content:content,pushType:nil)
   let ticker=Task{
    while !Task.isCancelled{
     self.progress=Double(session.progress)
     let status="\(Int(session.progress*100))%"
     await activity?.update(ActivityContent(state:BuildPulse.ContentState(status:status),staleDate:nil))
     try? await Task.sleep(for:.milliseconds(550))
    }
   }
   defer{ticker.cancel();Task{await activity?.end(nil,dismissalPolicy:.immediate)}}
   do {
    try await session.export(to:url,as:.mp4)
   } catch {
    try? FileManager.default.removeItem(at:url)
    throw error
   }
   let asset=AVURLAsset(url:url)
   let tracks=try await asset.loadTracks(withMediaType:.video)
   guard let track=tracks.first else{throw Issue("Video kanalı yok.")}
   let size=try await track.load(.naturalSize)
   guard Int(size.width)==width else{throw Issue("Çıktı çözünürlüğü doğrulanamadı. Dosyalar uygulamasını kontrol et.")}
   self.output=url
  }
 }
}
