import SwiftUI
import ActivityKit
import UserNotifications

struct Problem:LocalizedError {
 var errorDescription:String?
 init(_ text:String){errorDescription=text}
}
typealias Map=[String:Any]
func str(_ row:Map,_ key:String)->String{row[key] as? String ?? (row[key] as? NSNumber)?.stringValue ?? ""}
struct Target:Codable,Hashable {
 var repo="sosy-mixer/mixer"
 var branch="main"
 var workflow=""
 var run=""
}
enum Action:String,CaseIterable {
 case start="Derleme başlat",status="Durumu kontrol et",files="Dosyaları al",history="Son derlemeler"
 var icon:String{switch self{case .start:return "play.circle";case .status:return "waveform.path.ecg";case .files:return "shippingbox";case .history:return "clock.arrow.circlepath"}}
 var post:Bool{self == .start}
}
struct Reply {
 var code:Int
 var object:Map
 var headers:String
 var bytes:Int
 var elapsed:Int
}
enum GH {
 static func request(_ path:String,body:Map?=nil)throws->URLRequest{
  guard let u=URL(string:"https://api.github.com/repos/"+path),u.host=="api.github.com" else{throw Problem("Depo adresi geçersiz.")}
  var r=URLRequest(url:u,cachePolicy:.reloadIgnoringLocalCacheData,timeoutInterval:100)
  let key=Vault.get("github")
  if !key.isEmpty {r.setValue("Bearer "+key,forHTTPHeaderField:"Authorization")}
  r.setValue("2026-03-10",forHTTPHeaderField:"X-GitHub-Api-Version")
  r.setValue("application/vnd.github+json",forHTTPHeaderField:"Accept")
  if let body{
   r.httpMethod="POST";r.setValue("application/json",forHTTPHeaderField:"Content-Type")
   r.httpBody=try JSONSerialization.data(withJSONObject:body)
  }
  return r
 }
 static func call(_ path:String,_ body:Map?=nil) async throws ->Reply{
  let date=Date()
  let (d,r)=try await URLSession.shared.data(for:try request(path,body:body))
  try Task.checkCancellation()
  guard let h=r as? HTTPURLResponse else{throw Problem("HTTP yanıtı alınamadı.")}
  let obj=(try? JSONSerialization.jsonObject(with:d)) as? Map ?? [:]
  let headers=h.allHeaderFields.compactMap{k,v in String(describing:k).lowercased()=="set-cookie" ? nil : "\(k): \(v)"}.sorted().joined(separator:"\n")
  return Reply(code:h.statusCode,object:obj,headers:headers,bytes:d.count,elapsed:Int(-date.timeIntervalSinceNow*1000))
 }
 static func download(_ path:String,_ name:String) async throws {
  let (temp,response)=try await URLSession.shared.download(for:try request(path))
  defer{try? FileManager.default.removeItem(at:temp)}
  try Task.checkCancellation()
  guard (response as? HTTPURLResponse)?.statusCode==200 else{throw Problem("İndirme başarısız. Actions okuma iznini ve dosya süresini kontrol et.")}
  if try Archive.extract(temp).isEmpty {try FileManager.default.moveItem(at:temp,to:destination(name+".zip"))}
 }
}
@MainActor final class Model:ObservableObject {
 @Published var target=(try? JSONDecoder().decode(Target.self,from:UserDefaults.standard.data(forKey:"lastTarget") ?? Data())) ?? Target()
 @Published var saved=(try? JSONDecoder().decode([Target].self,from:UserDefaults.standard.data(forKey:"presets") ?? Data())) ?? []
 @Published var action=Action.history
 @Published var tab=0
 @Published var response=false
 @Published var panel=0
 @Published var parameter=0
 @Published var inputs=""
 @Published var workflows=[String]()
 @Published var reply:Reply?
 @Published var runs=[Map]()
 @Published var artifacts=[Map]()
 @Published var jobs=[Map]()
 @Published var state=""
 @Published var message=""
 @Published var working=false
 @Published var since=Date()
 @Published var files=[URL]()
 @Published var tracking=false
 @Published var transfer=false
 @Published var completed=0
 private var task:Task<Void,Never>?
 private var watch:Task<Void,Never>?
 private var serial=UUID()
 private var activity:Activity<BuildPulse>?
 var root:String{target.repo+"/actions/"}
 var id:String{target.run.trimmingCharacters(in:.whitespacesAndNewlines)}
 var path:String{
  switch action{
   case .history:return root+"runs?per_page=30"
   case .start:return root+"workflows/"+target.workflow+"/dispatches"
   case .status:return root+"runs/"+id
   case .files:return root+"runs/"+id+"/artifacts?per_page=100"
  }
 }
 var raw:String{
  guard let r=reply,let d=try? JSONSerialization.data(withJSONObject:r.object,options:[.prettyPrinted,.sortedKeys,.withoutEscapingSlashes]) else{return ""}
  return String(decoding:d.prefix(160000),as:UTF8.self)
 }
 func scan(){
  files=((try? FileManager.default.contentsOfDirectory(at:folder,includingPropertiesForKeys:[.contentModificationDateKey],options:.skipsHiddenFiles)) ?? []).sorted{date($0)>date($1)}
 }
 func date(_ url:URL)->Date{(try? url.resourceValues(forKeys:[.contentModificationDateKey]).contentModificationDate) ?? .distantPast}
 func bookmark(){
  if saved.contains(target){saved.removeAll{$0==target}}else{saved.insert(target,at:0)}
  UserDefaults.standard.set(try? JSONEncoder().encode(saved),forKey:"presets")
 }
 func stop(){
  serial=UUID();task?.cancel();watch?.cancel();tracking=false;working=false;transfer=false
  if let a=activity{Task{await a.end(nil,dismissalPolicy:.immediate)};activity=nil}
 }
 func prepare(_ next:Action){
  stop();action=next;panel=0;parameter=0;response=false;reply=nil;state="";jobs=[];artifacts=[];runs=[];tab=0
 }
 func choose(_ run:String,_ next:Action){prepare(next);target.run=run;send()}
 func discover()async{
  let repo=target.repo
  do{
   let r=try await GH.call(repo+"/actions/workflows?per_page=100")
   guard repo==target.repo else{return}
   workflows=(r.object["workflows"] as? [Map] ?? []).filter{str($0,"state")=="active"}.map{String(str($0,"path").split(separator:"/").last ?? "")}
   if workflows.isEmpty{message="Etkin workflow bulunamadı. Depoyu ve GitHub yetkisini kontrol et."}
  }catch{message=error.localizedDescription}
 }
 func send(){
  guard !working else{return}
  guard target.repo.range(of:#"^[a-zA-Z0-9_.-]+/[a-zA-Z0-9_.-]+$"#,options:.regularExpression) != nil else{message="Depoyu sahip/depo olarak yaz.";return}
  if action == .status || action == .files {
   guard UInt64(id) != nil else{message="Geçmişten bir çalışma seç veya sayısal çalışma ID’si gir.";return}
  }
  var body:Map?
  if action == .start {
   guard !target.workflow.isEmpty,!target.branch.isEmpty else{message="Dal ve workflow dosyası gerekli.";return}
   var value:Map=["ref":target.branch]
   if !inputs.isEmpty {
    guard let map=(try? JSONSerialization.jsonObject(with:Data(inputs.utf8))) as? Map else{message="Inputs bir JSON nesnesi olmalı.";return}
    value["inputs"]=map
   }
   body=value
  }
  stop();let token=serial;let endpoint=path
  UserDefaults.standard.set(try? JSONEncoder().encode(target),forKey:"lastTarget")
  response=true;panel=0;working=true;since=Date();state="";reply=nil;jobs=[];artifacts=[];runs=[]
  task=Task{
   defer{if serial==token{working=false}}
   do{
    let r=try await GH.call(endpoint,body)
    guard serial==token else{return}
    reply=r
    guard (200..<300).contains(r.code) else{state=str(r.object,"message");return}
    switch action {
    case .history:runs=r.object["workflow_runs"] as? [Map] ?? []
    case .files:artifacts=r.object["artifacts"] as? [Map] ?? []
    case .start:
     let number=str(r.object,"workflow_run_id")
     guard !number.isEmpty else{state="İstek kabul edildi. Geçmişi yenile.";return}
     target.run=number;state="queued";begin(token)
    case .status:begin(token)
    }
   }catch{if serial==token{message=error.localizedDescription;response=false}}
  }
 }
 func begin(_ token:UUID){
  tracking=true
  let route=root+"runs/"+id
  let name=target.repo+" #"+id
  UserDefaults.standard.set(try? JSONEncoder().encode(target),forKey:"lastTarget")
  watch=Task{
   defer{if serial==token{tracking=false}}
   var notify=action == .start
   do{
    while !Task.isCancelled {
     let r=try await GH.call(route)
     guard token==serial else{return}
     guard r.code==200 else{throw Problem("HTTP \(r.code) · "+str(r.object,"message"))}
     reply=r
     let done=str(r.object,"status")=="completed"
     state=done ? str(r.object,"conclusion"):str(r.object,"status")
     let content=ActivityContent(state:BuildPulse.ContentState(status:state),staleDate:Date().addingTimeInterval(75))
     if done {
      if let a=activity{activity=nil;Task{await a.end(content,dismissalPolicy:.after(Date().addingTimeInterval(20)))}}
      if notify && UserDefaults.standard.bool(forKey:"notify"){
       let n=UNMutableNotificationContent();n.title=name;n.body=state;n.sound = .default
       UNUserNotificationCenter.current().add(UNNotificationRequest(identifier:id,content:n,trigger:nil),withCompletionHandler:nil)
      }
     }else{
      notify=true
      if let a=activity{Task{await a.update(content)}}else if (UserDefaults.standard.object(forKey:"pulse") as? Bool ?? true) && ActivityAuthorizationInfo().areActivitiesEnabled{
       activity=try? Activity<BuildPulse>.request(attributes:BuildPulse(name:name),content:content,pushType:nil)
      }
     }
     let j=try await GH.call(route+"/jobs?per_page=100")
     guard token==serial else{return}
     jobs=j.object["jobs"] as? [Map] ?? []
     if done {
      let a=try await GH.call(route+"/artifacts?per_page=100")
      guard token==serial else{return}
      artifacts=a.object["artifacts"] as? [Map] ?? [];break
     }
     try await Task.sleep(for:.seconds(12))
    }
   }catch{if token==serial{message=error.localizedDescription}}
  }
 }
 func get(_ row:Map){
  guard !working else{return}
  let route=root+"artifacts/"+str(row,"id")+"/zip"
  let token=serial;since=Date();working=true;transfer=true
  task=Task{
   defer{if serial==token{working=false;transfer=false}}
   do{
    try await GH.download(route,str(row,"name"))
    guard token==serial else{return}
    scan();tab=1;completed+=1
   }catch{if serial==token{message=error.localizedDescription}}
  }
 }
}
