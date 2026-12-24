import SwiftUI
import ActivityKit
import UserNotifications

typealias JSONMap=[String:Any]
struct Run:Identifiable,Codable {
 var id:String
 var name:String
 var status:String
 var link:String
 var detail:String
 var done:Bool {["completed","success","failure","cancelled","canceled","skipped","timed_out","error","neutral","stale"].contains(status)}
 var color:Color {status=="success" ? .green : done ? .pink : .orange}
}
enum Network {
 static func call(_ provider:String,_ path:String,_ body:JSONMap?=nil) async throws -> JSONMap {
  let base=provider=="expo" ? "https://api.expo.dev/v2/workflows/" : "https://api.github.com/repos/"
  guard let url=URL(string:base+path) else{throw URLError(.badURL)}
  var r=URLRequest(url:url,cachePolicy:.reloadIgnoringLocalCacheData,timeoutInterval:25)
  let key=Vault.get(provider)
  if !key.isEmpty {r.setValue("Bearer "+key,forHTTPHeaderField:"Authorization")}
  if let body {
   r.httpMethod="POST";r.setValue("application/json",forHTTPHeaderField:"Content-Type")
   r.httpBody=try JSONSerialization.data(withJSONObject:body)
  }
  let (data,res)=try await URLSession.shared.data(for:r)
  let code=(res as? HTTPURLResponse)?.statusCode ?? 0
  guard (200..<300).contains(code) else{throw NSError(domain:provider,code:code,userInfo:[NSLocalizedDescriptionKey:"\(provider) · HTTP \(code) — Proje, dal ve anahtar izinlerini kontrol et."])}
  if data.isEmpty{return [:]}
  let root=try JSONSerialization.jsonObject(with:data) as? JSONMap ?? [:]
  return root["data"] as? JSONMap ?? root
 }
}
@MainActor final class Monitor:ObservableObject {
 @Published var runs:[Run]=(try? JSONDecoder().decode([Run].self,from:UserDefaults.standard.data(forKey:"history") ?? Data())) ?? []
 @Published var error=""
 @Published var busy=false
 @Published var sending=false
 func put(_ run:Run) async {
  let old=runs.first(where:{$0.id==run.id})
  if let i=runs.firstIndex(where:{$0.id==run.id}){runs[i]=run}else{runs.insert(run,at:0)}
  runs=Array(runs.prefix(60))
  if let data=try? JSONEncoder().encode(runs){UserDefaults.standard.set(data,forKey:"history")}
  if let old,!old.done,run.done,UserDefaults.standard.bool(forKey:"notify"){
   let n=UNMutableNotificationContent();n.title=run.name;n.body=run.status;n.sound = .default
   try? await UNUserNotificationCenter.current().add(UNNotificationRequest(identifier:run.id,content:n,trigger:nil))
  }
  let state=ActivityContent(state:BuildPulse.ContentState(status:run.status),staleDate:Date().addingTimeInterval(90))
  let activities=Activity<BuildPulse>.activities
  if let a=activities.first(where:{$0.attributes.name==run.name}) {
   if run.done {await a.end(state,dismissalPolicy:.after(Date().addingTimeInterval(30)))}else{await a.update(state)}
  } else if !run.done && activities.isEmpty && (UserDefaults.standard.object(forKey:"pulse") as? Bool ?? true) && ActivityAuthorizationInfo().areActivitiesEnabled {
   _ = try? Activity<BuildPulse>.request(attributes:BuildPulse(name:run.name),content:state,pushType:nil)
  }
 }
 func dispatch(expo:Bool,project:String,file:String,branch:String) async {
  guard !sending else{return};sending=true;defer{sending=false}
  do {
   guard !project.isEmpty,!branch.isEmpty,!file.isEmpty else{throw URLError(.badURL)}
   if expo {
    let obj=try await Network.call("expo","dispatch",["appId":project,"fileName":file,"gitRef":branch])
    guard let id=obj["id"] as? String,let url=obj["url"] as? String else{throw URLError(.cannotParseResponse)}
    await put(Run(id:id,name:file+" · "+String(id.suffix(5)),status:"new",link:url,detail:branch))
   }else{
    _=try await Network.call("github",project+"/actions/workflows/"+file+"/dispatches",["ref":branch])
   }
   error=""
  }catch{self.error=error.localizedDescription}
 }
 func refresh(expo:Bool,repo:String) async {
  guard !busy else{return};busy=true;defer{busy=false}
  do {
   if expo {
    for run in runs.filter({!$0.done && !$0.id.hasPrefix("gh-")}).prefix(6){
     let obj=try await Network.call("expo","runs/"+run.id)
     var updated=run
     updated.link=obj["url"] as? String ?? run.link
     updated.status=obj["status"] as? String ?? run.status
     let jobs=obj["jobs"] as? [JSONMap] ?? []
     updated.detail=jobs.map{ ($0["name"] as? String ?? "Job")+" · "+($0["status"] as? String ?? "") }.joined(separator:"\n")
     await put(updated)
    }
   }else{
    let obj=try await Network.call("github",repo+"/actions/runs?per_page=10")
    for row in (obj["workflow_runs"] as? [JSONMap] ?? []).reversed() {
     guard let id=row["id"] as? NSNumber,let url=row["html_url"] as? String else{continue}
     let title=row["name"] as? String ?? repo
     let number=row["run_number"] as? Int ?? 0
     let status=row["conclusion"] as? String ?? row["status"] as? String ?? "queued"
     var detail=row["head_branch"] as? String ?? ""
     if status=="in_progress" || status=="failure" && runs.first(where:{$0.id=="gh-"+id.stringValue})?.status != "failure" {
      if let jobData=try? await Network.call("github",repo+"/actions/runs/"+id.stringValue+"/jobs"),
         let jobs=jobData["jobs"] as? [JSONMap] {
       for job in jobs {
        for step in job["steps"] as? [JSONMap] ?? [] {
         if step["status"] as? String=="in_progress" || step["conclusion"] as? String=="failure" {detail += "\n› "+(step["name"] as? String ?? "")}
        }
       }
      }
     } else if status=="failure",let old=runs.first(where:{$0.id=="gh-"+id.stringValue}) {detail=old.detail}
     await put(Run(id:"gh-"+id.stringValue,name:title+" #\(number)",status:status,link:url,detail:detail))
    }
   }
   if !sending && (!expo || !runs.isEmpty) {self.error=""}
  }catch{if !Task.isCancelled {self.error=error.localizedDescription}}
 }
}
struct Flow:View {
 @StateObject private var monitor=Monitor()
 @EnvironmentObject var desk:Desk
 @AppStorage("repo") var repo="sosy-mixer/mixer"
 @AppStorage("appId") var appID=""
 @AppStorage("ref") var branch="ios-glassflow-expo"
 @AppStorage("efile") var file="glassflow.yml"
 @AppStorage("gfile") var ghFile=""
 @AppStorage("source") var expo=true
 @State var manual=""
 @State var config=false
 @State var api=false
 @Environment(\.scenePhase) var phase
 var body:some View {
  NavigationStack {
   List {
    Section{
     Picker("Servis",selection:$expo){Text("Expo").tag(true);Text("GitHub Actions").tag(false)}.pickerStyle(.segmented)
     VStack(alignment:.leading,spacing:12){
      Label(expo ? file : repo,systemImage:"shippingbox.fill").font(.title3.bold())
      Text(branch).font(.caption.monospaced()).foregroundStyle(.secondary)
      HStack{
       Button("Başlat",systemImage:"play.fill"){
        if (expo ? appID : ghFile).isEmpty {config=true;return}
        Task{await monitor.dispatch(expo:expo,project:expo ? appID:repo,file:expo ? file:ghFile,branch:branch)}
       }.buttonStyle(.glassProminent).disabled(monitor.sending)
       Button("Düzenle"){config.toggle()}.buttonStyle(.glass)
       Spacer()
       if monitor.busy || monitor.sending {ProgressView()}
      }
     }.padding(.vertical,10).listRowBackground(LinearGradient(colors:[.indigo.opacity(0.24),.cyan.opacity(0.09)],startPoint:.topLeading,endPoint:.bottomTrailing))
     if config {
      Group{
       if expo {TextField("Expo Project ID",text:$appID);TextField("Workflow.yml",text:$file)}
       else {TextField("Sahip/depo",text:$repo);TextField("Workflow.yml",text:$ghFile)}
       TextField("Dal",text:$branch)
      }.textInputAutocapitalization(.never).autocorrectionDisabled()
      Button("Bitti"){config=false}
     }
     if expo {
      Button("Expo paneli",systemImage:"arrow.up.right"){desk.open(URL(string:"https://expo.dev/accounts/sosy11s-team/projects/sosy/workflows")!)}
      HStack{
       TextField("Çalışma bağlantısı veya ID",text:$manual).textInputAutocapitalization(.never).autocorrectionDisabled()
       Button("İzle"){
        let id=URL(string:manual)?.lastPathComponent ?? manual
        guard UUID(uuidString:id) != nil else{monitor.error="Geçerli bir çalışma ID’si gir.";return}
        let url="https://expo.dev/accounts/sosy11s-team/projects/sosy/workflows/"+id
        Task{await monitor.put(Run(id:id,name:"Expo · "+String(id.suffix(5)),status:"new",link:url,detail:""));manual="";await monitor.refresh(expo:true,repo:repo)}
       }.buttonStyle(.borderless)
      }
     }
    }
    if !monitor.error.isEmpty {Text(monitor.error).foregroundStyle(.pink)}
    Section("Geçmiş"){
     let list=monitor.runs.filter{$0.id.hasPrefix("gh-") != expo}
     if list.isEmpty {Text("Bir derleme başlat veya mevcut bir çalışmayı izle.").foregroundStyle(.secondary)}
     ForEach(list){run in
      Button{if let u=URL(string:run.link){desk.open(u)}}label:{
       VStack(alignment:.leading,spacing:8){
        HStack{Circle().fill(run.color).frame(width:9,height:9);Text(run.name).bold().lineLimit(1);Spacer();Text(run.status).font(.caption).foregroundStyle(run.color)}
        Text(run.detail).font(.caption.monospaced()).foregroundStyle(.secondary)
        Label("Loglar ve dosyalar",systemImage:"arrow.up.right").font(.caption.bold()).foregroundStyle(.tint)
       }.padding(.vertical,5)
      }.buttonStyle(.plain).swipeActions{Button("Kaldır",role:.destructive){monitor.runs.removeAll{$0.id==run.id};UserDefaults.standard.set(try? JSONEncoder().encode(monitor.runs),forKey:"history")}}
     }
    }
   }.navigationTitle("Flow").toolbar{Button("API",systemImage:"terminal"){api=true}}
   .sheet(isPresented:$api){Requester()}
   .refreshable{await monitor.refresh(expo:expo,repo:repo)}
  }.task(id:"\(expo)-\(desk.tab)-\(phase == .active)-\(config)"){
   guard desk.tab==1,phase == .active,!config else{return}
   while !Task.isCancelled {
    await monitor.refresh(expo:expo,repo:repo)
    try? await Task.sleep(for:.seconds(15))
   }
  }
 }
}
struct Requester:View {
 @State var method="GET"
 @State var endpoint=""
 @State var auth=""
 @State var payload=""
 @State var result=""
 @State var busy=false
 @Environment(\.dismiss) var dismiss
 var body:some View {
  NavigationStack{
   Form {
    Picker("Metot",selection:$method){ForEach(["GET","POST","PUT","DELETE"],id:\.self){Text($0)}}.pickerStyle(.segmented)
    TextField("https://",text:$endpoint).keyboardType(.URL)
    SecureField("Authorization (isteğe bağlı)",text:$auth)
    if method != "GET" {TextEditor(text:$payload).frame(minHeight:100).font(.body.monospaced())}
    Button("Gönder"){
     guard let url=URL(string:endpoint),url.scheme=="https" else{result="HTTPS adresi gir.";return}
     busy=true
     Task{
      defer{busy=false}
      do {
       var r=URLRequest(url:url);r.httpMethod=method
       if !auth.isEmpty{r.setValue(auth,forHTTPHeaderField:"Authorization")}
       if method != "GET"{r.httpBody=Data(payload.utf8);r.setValue("application/json",forHTTPHeaderField:"Content-Type")}
       let (data,response)=try await URLSession(configuration:.ephemeral).data(for:r)
       result="HTTP \((response as? HTTPURLResponse)?.statusCode ?? 0)\n"+String(decoding:data.prefix(64000),as:UTF8.self)
      }catch{result=error.localizedDescription}
     }
    }.disabled(busy)
    if busy {ProgressView()}
    Text(result).font(.caption.monospaced()).textSelection(.enabled)
   }.navigationTitle("API").textInputAutocapitalization(.never).autocorrectionDisabled().toolbar{Button("Kapat"){dismiss()}}
  }
 }
}
