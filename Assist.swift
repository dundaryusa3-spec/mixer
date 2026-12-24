import Foundation
import FoundationModels
import AVFoundation
import Speech

struct Advice:Decodable{
 var style:Int?
 var speed:Double?
 var fx:[Int]?
 var strength:Double?
}
enum Director{
 static func plan(_ text:String) async -> Advice? {
  if case .available=SystemLanguageModel.default.availability{
   let session=LanguageModelSession(instructions:"Respond with only one JSON object for editing video. Optional keys: style integer index from 0 of \(looks); speed number 0.4 to 2; strength number 0 to 1; fx array of effect indices from 0 of \(effects). Omit unchanged keys.")
   if let answer=try? await session.respond(to:text){
    let s=answer.content
    if let i=s.firstIndex(of:"{"),let j=s.lastIndex(of:"}"),i<j,let result=try? JSONDecoder().decode(Advice.self,from:Data(s[i...j].utf8)){return result}
   }
  }
  let q=text.lowercased()
  var style=looks.firstIndex{q.contains($0.lowercased())}
  if q.contains("duygusal"){style=3}
  if q.contains("sinema"){style=5}
  if q.contains("karanlık"){style=6}
  if q.contains("dövüş"){style=0}
  let speed:Double?=q.contains("hız") ? 1.35:q.contains("yavaş") ? 0.72:nil
  var fx=effects.indices.filter{q.contains(effects[$0].lowercased())}
  if q.contains("parla"){fx.append(5)}
  if q.contains("sars"){fx.append(2)}
  guard style != nil || speed != nil || !fx.isEmpty else{return nil}
  return Advice(style:style,speed:speed,fx:fx.isEmpty ? nil:fx,strength:nil)
 }
}
@MainActor final class Voice{
 var task:SFSpeechRecognitionTask?
 func recognize(_ score:Score,_ locale:String)async throws->[String]{
  let status:SFSpeechRecognizerAuthorizationStatus=await withCheckedContinuation{c in SFSpeechRecognizer.requestAuthorization{c.resume(returning:$0)}}
  guard status == .authorized,let recognizer=SFSpeechRecognizer(locale:Locale(identifier:locale)),recognizer.isAvailable,recognizer.supportsOnDeviceRecognition else{throw Issue("Bu dil için cihazda konuşma tanıma hazır değil. Dil paketini ve konuşma iznini kontrol et.")}
  var clean=score;clean.music=nil;clean.original=1
  let composition=try Engine.make(clean,width:360)
  let url=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString+".m4a")
  defer{try? FileManager.default.removeItem(at:url)}
  guard let session=AVAssetExportSession(asset:composition.comp,presetName:AVAssetExportPresetAppleM4A) else{throw Issue("Ses kanalı bulunamadı.")}
  try await session.export(to:url,as:.m4a)
  let request=SFSpeechURLRecognitionRequest(url:url)
  request.requiresOnDeviceRecognition=true;request.shouldReportPartialResults=false
  let segments:[SFTranscriptionSegment]=try await withCheckedThrowingContinuation{c in
   var finished=false
   recognizer.queue=OperationQueue.main
   self.task=recognizer.recognitionTask(with:request){result,error in
    guard !finished else{return}
    if let result,result.isFinal{finished=true;c.resume(returning:result.bestTranscription.segments)}
    else if let error{finished=true;c.resume(throwing:error)}
   }
  }
  var start=0.0
  return score.shots.map{shot in
   let end=start+shot.duration
   defer{start=end}
   return segments.filter{$0.timestamp>=start && $0.timestamp<end}.map{$0.substring}.joined(separator:locale=="ja-JP" ? "":" ")
  }
 }
}
