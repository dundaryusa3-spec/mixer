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
 var repo="@sosy11s-team/sosy"
 var branch="ios-animeflow-expo"
 var workflow="animeflow.yml"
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
enum Expo{
 static func call(_ path:String,_ body:Map?=nil)async throws->Reply{
  let start=Date()
  let token=Vault.get("expo")
  guard !token.isEmpty else{throw Problem("Ayarlar’dan Expo anahtarını kaydet.")}
  guard let u=URL(string:"https://api.expo.dev/"+path),u.host=="api.expo.dev" else{throw Problem("Geçersiz adres.")}
  var request=URLRequest(url:u,cachePolicy:.reloadIgnoringLocalCacheData)
  request.setValue("Bearer "+token,forHTTPHeaderField:"Authorization")
  if let body{
   request.httpMethod="POST";request.httpBody=try JSONSerialization.data(withJSONObject:body)
   request.setValue("application/json",forHTTPHeaderField:"Content-Type")
  }
  let (data,response)=try await URLSession.shared.data(for:request)
  try Task.checkCancellation()
  guard let http=response as? HTTPURLResponse else{throw Problem("Yanıt alınamadı.")}
  let obj=(try? JSONSerialization.jsonObject(with:data)) as? Map ?? [:]
  if let e=(obj["errors"] as? [Map])?.first{throw Problem(str(e,"message"))}
  guard (200..<300).contains(http.statusCode) else{throw Problem("Expo HTTP \(http.statusCode) · "+str(obj,"message"))}
  let headers=http.allHeaderFields.compactMap{k,v in String(describing:k).lowercased()=="set-cookie" ? nil : "\(k): \(v)"}.sorted().joined(separator:"\n")
  return Reply(code:http.statusCode,object:obj["data"] as? Map ?? obj,headers:headers,bytes:data.count,elapsed:Int(-start.timeIntervalSinceNow*1000))
 }
 static func graph(_ query:String,_ id:String)async throws->Reply{
  try await call("graphql",["query":query,"variables":["id":id]])
 }
 static func project(_ input:String)async throws->String{
  if UUID(uuidString:input) != nil{return input}
  let r=try await graph("query Project($id:String!){app{byFullName(fullName:$id){id}}}",input.hasPrefix("@") ? input:"@"+input)
  guard let row=(r.object["app"] as? Map)?["byFullName"] as? Map,let id=row["id"] as? String else{throw Problem("Expo projesi bulunamadı. Project ID kullan.")}
  return id
 }
 static func history(_ input:String)async throws->Reply{
  let id=try await project(input)
  let r=try await graph("query Recent($id:String!){app{byId(appId:$id){runs:workflowRunsPaginated(first:40){edges{node{id status requestedGitRef createdAt workflow{fileName}}}}}}}",id)
  let app=(r.object["app"] as? Map)?["byId"] as? Map
  let edges=(app?["runs"] as? Map)?["edges"] as? [Map] ?? []
  var rows=[Map]()
  for edge in edges{
   guard var row=edge["node"] as? Map else{continue}
   row["name"]=(row["workflow"] as? Map)?["fileName"] ?? "Expo"
   row["run_number"]=String(str(row,"id").suffix(6));row["head_branch"]=str(row,"requestedGitRef")
   row["status"]=str(row,"status").lowercased()
   rows.append(row)
  }
  var result=r;result.object=["workflow_runs":rows];return result
 }
 static func artifacts(_ id:String)async throws->[Map]{
  let r=try await graph("query Files($id:ID!){workflowRuns{byId(workflowRunId:$id){jobs{id name turtleJobRun{artifacts{id name filename fileSizeBytes downloadUrl}} turtleBuild{artifacts{buildUrl}}}}}}",id)
  let run=(r.object["workflowRuns"] as? Map)?["byId"] as? Map
  var rows=[Map]()
  for job in run?["jobs"] as? [Map] ?? []{
   for var a in (job["turtleJobRun"] as? Map)?["artifacts"] as? [Map] ?? []{
    if let file=a["filename"] as? String,!file.isEmpty{a["name"]=file}
    a["size_in_bytes"]=a["fileSizeBytes"];rows.append(a)
   }
   if let build=job["turtleBuild"] as? Map,let links=build["artifacts"] as? Map,let url=links["buildUrl"] as? String{
    rows.append(["name":str(job,"name")+".ipa","downloadUrl":url])
   }
  }
  return rows
 }
 static func download(_ path:String,_ name:String)async throws{
  guard let url=URL(string:path),url.scheme=="https" else{throw Problem("İndirme bağlantısı yok. Dosyaları yenile.")}
  let (tmp,r)=try await URLSession.shared.download(from:url)
  defer{try? FileManager.default.removeItem(at:tmp)}
  try Task.checkCancellation()
  guard (r as? HTTPURLResponse)?.statusCode==200 else{throw Problem("Bağlantı süresi dolmuş olabilir. Dosyaları yenile.")}
  let data=try Data(contentsOf:tmp,options:.mappedIfSafe)
  guard data.starts(with:[80,75,3,4]) else{throw Problem("Dosya IPA veya ZIP değil.")}
  if try Archive.extract(tmp).isEmpty{
   let ipa=data.range(of:Data("Payload/".utf8)) != nil && data.range(of:Data(".app/Info.plist".utf8)) != nil
   let clean=(name as NSString).deletingPathExtension
   try FileManager.default.moveItem(at:tmp,to:destination((clean.isEmpty ? "Expo":clean)+(ipa ? ".ipa":".zip")))
  }
 }
}
@MainActor final class Model:ObservableObject {
 @Published var target=(try? JSONDecoder().decode(Target.self,from:UserDefaults.standard.data(forKey:"expoTarget") ?? Data())) ?? Target()
 @Published var saved=(try? JSONDecoder().decode([Target].self,from:UserDefaults.standard.data(forKey:"expoPresets") ?? Data())) ?? []
 @Published var action=Action.start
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
 var root:String{"v2/workflows/"}
 var id:String{target.run.trimmingCharacters(in:.whitespacesAndNewlines)}
 var path:String{
  switch action{
   case .history:return "graphql"
   case .start:return root+"dispatch"
   case .status:return root+"runs/"+id
   case .files:return "graphql"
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
  UserDefaults.standard.set(try? JSONEncoder().encode(saved),forKey:"expoPresets")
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
   let id=try await Expo.project(repo)
   let r=try await Expo.graph("query Workflows($id:String!){app{byId(appId:$id){workflows{fileName}}}}",id)
   guard repo==target.repo else{return}
   let app=(r.object["app"] as? Map)?["byId"] as? Map
   workflows=(app?["workflows"] as? [Map] ?? []).map{str($0,"fileName")}
   if workflows.isEmpty{message="Workflow bulunamadı."}
  }catch{message=error.localizedDescription}
 }
 func send(){
  guard !working else{return}
  if action == .status || action == .files {
   if let url=URL(string:id),url.host=="expo.dev"{target.run=url.lastPathComponent}
   guard UUID(uuidString:id) != nil else{message="Expo çalışma ID’si veya bağlantısı gerekli.";return}
  }
  var body:Map?
  if action == .start {
   guard !target.workflow.isEmpty,!target.branch.isEmpty else{message="Dal ve workflow dosyası gerekli.";return}
   var value:Map=["gitRef":target.branch,"fileName":target.workflow]
   if !inputs.isEmpty {
    guard let map=(try? JSONSerialization.jsonObject(with:Data(inputs.utf8))) as? Map else{message="Inputs bir JSON nesnesi olmalı.";return}
    value["inputs"]=map
   }
   body=value
  }
  stop();let token=serial;let endpoint=path
  UserDefaults.standard.set(try? JSONEncoder().encode(target),forKey:"expoTarget")
  response=true;panel=0;working=true;since=Date();state="";reply=nil;jobs=[];artifacts=[];runs=[]
  task=Task{
   defer{if serial==token{working=false}}
   do{
    let r:Reply
    if action == .history {r=try await Expo.history(target.repo)}
    else if action == .files{
     let rows=try await Expo.artifacts(id)
     guard serial==token else{return}
     artifacts=rows
     r=Reply(code:200,object:["files":rows.map{str($0,"name")}],headers:"Expo Workflows",bytes:0,elapsed:Int(-since.timeIntervalSinceNow*1000))
    }else{
     if action == .start{let projectID=try await Expo.project(target.repo);try Task.checkCancellation();body?["appId"]=projectID}
     r=try await Expo.call(endpoint,body)
    }
    guard serial==token else{return}
    reply=r
    guard (200..<300).contains(r.code) else{state=str(r.object,"message");return}
    switch action {
    case .history:runs=r.object["workflow_runs"] as? [Map] ?? []
    case .files:break
    case .start:
     let number=str(r.object,"id")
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
  UserDefaults.standard.set(try? JSONEncoder().encode(target),forKey:"expoTarget")
  watch=Task{
   defer{if serial==token{tracking=false}}
   var notify=action == .start
   do{
    while !Task.isCancelled {
     let r=try await Expo.call(route)
     guard token==serial else{return}
     guard r.code==200 else{throw Problem("HTTP \(r.code) · "+str(r.object,"message"))}
     reply=r
     let done=["success","failure","canceled","cancelled","skipped"].contains(str(r.object,"status"))
     state=str(r.object,"status")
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
     jobs=r.object["jobs"] as? [Map] ?? []
     if done {
      let rows=try await Expo.artifacts(id)
      guard token==serial else{return}
      artifacts=rows;break
     }
     try await Task.sleep(for:.seconds(12))
    }
   }catch{if token==serial{message=error.localizedDescription}}
  }
 }
 func get(_ row:Map){
  guard !working else{return}
  let route=str(row,"downloadUrl")
  let token=serial;since=Date();working=true;transfer=true
  task=Task{
   defer{if serial==token{working=false;transfer=false}}
   do{
    try await Expo.download(route,str(row,"name"))
    guard token==serial else{return}
    scan();tab=1;completed+=1
   }catch{if serial==token{message=error.localizedDescription}}
  }
 }
}
