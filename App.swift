import SwiftUI
import Security
import UserNotifications

enum Vault {
 static func query(_ key:String)->[String:Any] {
  [kSecClass as String:kSecClassGenericPassword,kSecAttrAccount as String:key,kSecAttrService as String:"GlassFlow"]
 }
 static func get(_ key:String)->String {
  var q=query(key); q[kSecReturnData as String]=true
  var value: CFTypeRef?
  guard SecItemCopyMatching(q as CFDictionary,&value)==errSecSuccess, let data=value as? Data else{return ""}
  return String(decoding:data,as:UTF8.self)
 }
 static func save(_ key:String,_ value:String)->Bool {
  var q=query(key)
  if value.isEmpty { let code=SecItemDelete(q as CFDictionary);return code==errSecSuccess || code==errSecItemNotFound }
  let fields:[String:Any]=[kSecValueData as String:Data(value.utf8),kSecAttrAccessible as String:kSecAttrAccessibleWhenUnlockedThisDeviceOnly]
  let code=SecItemUpdate(q as CFDictionary,fields as CFDictionary)
  if code==errSecItemNotFound {q.merge(fields){_,b in b};return SecItemAdd(q as CFDictionary,nil)==errSecSuccess}
  return code==errSecSuccess
 }
}
let folder=URL.documentsDirectory
func destination(_ name:String)->URL {
 let safe=String(name.split(separator:"/").last ?? "download")
 return folder.appendingPathComponent(String(UUID().uuidString.prefix(6))+"-"+safe)
}

let jade=Color(red:0.025,green:0.61,blue:0.45)
let violet=Color(red:0.33,green:0.26,blue:0.85)
extension View {
 func pane(_ radius:CGFloat=25,_ alpha:Double=0.72)->some View{
  background(.white.opacity(alpha),in:RoundedRectangle(cornerRadius:radius,style:.continuous))
  .overlay(RoundedRectangle(cornerRadius:radius,style:.continuous).stroke(.white.opacity(0.72),lineWidth:0.8))
  .shadow(color:.indigo.opacity(0.065),radius:14,y:7)
 }
 func field()->some View{padding(12).background(.gray.opacity(0.075),in:RoundedRectangle(cornerRadius:14)).autocorrectionDisabled().textInputAutocapitalization(.never)}
}
@main struct GlassFlow:App {
 @StateObject var m=Model()
 var body:some Scene{WindowGroup{Home(m:m).preferredColorScheme(.light)}}
}
struct Home:View {
 @ObservedObject var m:Model
 @State var key=Vault.get("expo")
 @State var search=""
 @State var searching=false
 @State var presets=false
 @AppStorage("notify") var notify=false
 @AppStorage("pulse") var pulse=true
 @Environment(\.accessibilityReduceMotion) var reduced
 let titles=["İstek","Dosyalar","Geçmiş","Ayarlar"]
 let icons=["paperplane.fill","folder.fill","clock.arrow.circlepath","gearshape.fill"]
 var body:some View{
  ZStack{
   LinearGradient(colors:[Color(red:0.83,green:0.94,blue:0.92),Color(white:0.95),Color(red:0.92,green:0.91,blue:0.99)],startPoint:.topLeading,endPoint:.bottomTrailing).ignoresSafeArea()
   RadialGradient(colors:[jade.opacity(0.12),.clear],center:.topLeading,startRadius:0,endRadius:360).ignoresSafeArea()
   VStack(spacing:11){
    header
    VStack(spacing:11){page}.id(m.tab).transition(reveal)
    navigation
   }.padding(.horizontal,14).padding(.vertical,6)
   .animation(motion,value:m.tab)
   .animation(motion,value:m.working)
   .animation(motion,value:m.response)
   .animation(motion,value:m.state)
   .animation(motion,value:m.parameter)
   .animation(motion,value:m.panel)
   .overlay(alignment:.bottom){if confirmed {confirmation.transition(reveal)}}
  }.tint(jade).buttonStyle(SoftPress()).sensoryFeedback(.selection,trigger:m.tab)
  .alert("GlassFlow",isPresented:Binding(get:{!m.message.isEmpty},set:{if !$0{m.message=""}})){Button("Tamam"){m.message=""}}message:{Text(m.message)}
  .task(id:m.completed){
   guard m.completed>0 else{return}
   withAnimation(motion){confirmed=true}
   try? await Task.sleep(for:.seconds(1.8))
   if !Task.isCancelled{withAnimation(motion){confirmed=false}}
  }.sensoryFeedback(.success,trigger:m.completed)
  .sheet(isPresented:$presets){presetList}
  .onChange(of:m.target.repo){_,_ in m.workflows=[];recent=[]}
  .onChange(of:m.response){_,_ in search="";searching=false}
 }
 @Namespace private var slide
 @State private var confirmed=false
 private var motion:Animation?{reduced ? nil:.spring(response:0.36,dampingFraction:0.86)}
 private var reveal:AnyTransition{
  if reduced{return .identity}
  let enter=AnyTransition.offset(x:0,y:12).combined(with:.scale(scale:0.98)).combined(with:.opacity)
  return .asymmetric(insertion:enter,removal:.opacity)
 }
 private var confirmation:some View{
  Label("İndirme tamamlandı",systemImage:"checkmark.circle.fill")
   .font(.subheadline.bold()).foregroundStyle(.white).padding(.horizontal,18).padding(.vertical,12)
   .background(jade.gradient,in:Capsule()).shadow(color:jade.opacity(0.24),radius:10,y:5)
   .padding(.bottom,78).allowsHitTesting(false)
 }
 @ViewBuilder private var page:some View{
    if m.tab==0 {
     address
     if m.working{waiting.transition(reveal)}
     else if m.response {VStack(spacing:11){result}.transition(reveal)}
     else {
      segments(["Parametre","Headers","Body","Auth"],$m.parameter)
      ScrollView{form.padding(16).id(m.parameter).transition(reveal)}.scrollDismissesKeyboard(.interactively).pane().transition(reveal)
     }
    }else{
     ScrollView{VStack(alignment:.leading,spacing:15){
      if m.tab==1 {downloads}
      if m.tab==2 {history}
      if m.tab==3 {settings}
     }.frame(maxWidth:.infinity,alignment:.leading).padding(16)}.pane()
    }
 }
 private var navigation:some View{
    HStack(spacing:1){
     ForEach(0..<4,id:\.self){i in
      Button{
       if i==1{m.scan()}
       if i==2 && m.tab != 2 && !m.working {Task{await reload()}}
       m.tab=i
      }label:{
       VStack(spacing:3){Image(systemName:icons[i]).font(.system(size:21)).scaleEffect(!reduced && m.tab==i ? 1.09:1);Text(titles[i]).font(.caption2.bold())}
       .frame(maxWidth:.infinity).padding(.vertical,7).foregroundStyle(m.tab==i ? violet:Color.black)
       .background {
        if m.tab==i {Capsule().fill(violet.opacity(0.12)).matchedGeometryEffect(id:"nav",in:slide)}
       }
      }
     }
    }.padding(4).glassEffect().padding(.horizontal,4).animation(motion,value:m.tab)
 }
 @State var recent=[Map]()
 func reload()async{
  do{
   let repo=m.target.repo
   let r=try await Expo.history(repo)
   guard repo==m.target.repo else{return}
   guard r.code==200 else{throw Problem("HTTP \(r.code) · "+str(r.object,"message"))}
   recent=r.object["workflow_runs"] as? [Map] ?? []
  }catch{m.message=error.localizedDescription}
 }
 var presetList:some View{
  NavigationStack{
   List{
    if m.saved.isEmpty{Text("Yer imi simgesiyle bir derleme kaydet.")}
    ForEach(m.saved,id:\.self){t in Button{m.prepare(.start);m.target=t;m.inputs="";presets=false}label:{VStack(alignment:.leading){Text(t.repo).bold();Text(t.branch+" · "+t.workflow).font(.caption)}}}
   }.navigationTitle("Kaydedilenler").toolbar{Button("Kapat"){presets=false}}
  }.presentationDetents([.medium,.large])
 }
 var header:some View{
  HStack(spacing:10){
   Button{presets=true}label:{Image(systemName:"square.3.layers.3d").font(.title3).foregroundStyle(.secondary).frame(width:42,height:42)}.glassEffect()
   if m.tab==0 && (m.response || m.reply != nil) {
    HStack(spacing:2){
     Button("İstek"){if !m.working{m.prepare(m.action)}}.frame(maxWidth:.infinity)
     Button{m.response=true}label:{HStack(spacing:4){Text("Yanıt");Circle().fill(jade).frame(width:6,height:6)}}.frame(maxWidth:.infinity).padding(.vertical,9).background(.white,in:Capsule())
    }.font(.subheadline.bold()).padding(4).glassEffect()
   }else{Text(m.tab==0 ? "Yeni İstek":titles[m.tab]).font(.headline).frame(maxWidth:.infinity)}
   HStack(spacing:15){
    Button{m.bookmark()}label:{Image(systemName:m.saved.contains(m.target) ? "bookmark.fill":"bookmark")}
    Menu{
     Button("Yeni istek"){m.prepare(.history);m.inputs=""}
     Button("Kaydedilenler"){presets=true}
     Button("İstek yolunu kopyala"){UIPasteboard.general.string="https://api.expo.dev/"+m.path}
     if m.tracking{Button("Takibi durdur"){m.stop()}}
    }label:{Image(systemName:"ellipsis").frame(height:38)}
   }.padding(.horizontal,13).foregroundStyle(violet).glassEffect()
  }
 }
 var address:some View{
  HStack(spacing:7){
   Menu{
    ForEach(Action.allCases,id:\.rawValue){a in Button(a.rawValue){m.prepare(a)}}
   }label:{HStack(spacing:4){Text(m.action.post ? "POST":"GET").font(.system(.caption,design:.monospaced).bold());Image(systemName:"chevron.down").font(.caption2)}.padding(11).foregroundStyle(m.action.post ? Color.blue:jade).background((m.action.post ? Color.blue:jade).opacity(0.12),in:Capsule())}.disabled(m.working)
   if m.response {
    ScrollView(.horizontal,showsIndicators:false){Text("api.expo.dev/"+m.path).font(.system(.caption,design:.monospaced)).lineLimit(1)}
   }else{
    TextField("@hesap/proje veya ID",text:$m.target.repo).font(.system(.subheadline,design:.monospaced).weight(.semibold)).autocorrectionDisabled().textInputAutocapitalization(.never)
   }
   Button{
    if m.working{m.stop();if m.reply==nil{m.response=false}}
    else if m.response && m.action == .start {m.prepare(.start)}
    else{m.send()}
   }label:{Image(systemName:m.working ? "stop.circle":m.response && m.action == .start ? "pencil":"paperplane.fill").foregroundStyle(.white).frame(width:39,height:39).background(jade.gradient,in:Circle()).shadow(color:jade.opacity(0.34),radius:7,y:3)}
  }.padding(5).glassEffect()
 }
 func segments(_ labels:[String],_ selected:Binding<Int>)->some View{
  HStack(spacing:0){
   ForEach(labels.indices,id:\.self){i in
    Button{withAnimation(motion){selected.wrappedValue=i}}label:{
     Text(labels[i]).font(.caption.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.78).frame(maxWidth:.infinity).padding(.vertical,7).foregroundStyle(selected.wrappedValue==i ? Color.black:Color.secondary)
     .background{if selected.wrappedValue==i {Capsule().fill(.white).matchedGeometryEffect(id:labels[0],in:slide)}}.shadow(color:.black.opacity(selected.wrappedValue==i ? 0.08:0),radius:3,y:2)
    }
   }
  }.padding(3).background(.gray.opacity(0.11),in:Capsule()).overlay(Capsule().stroke(.gray.opacity(0.19)))
 }
 @ViewBuilder var form:some View{
  VStack(alignment:.leading,spacing:12){
   if m.parameter==0{
    Text(m.action.rawValue).font(.title3.bold())
    Text("Expo Workflows · "+m.target.repo).font(.subheadline).foregroundStyle(.secondary)
    if m.action == .start{
     TextField("Dal veya etiket",text:$m.target.branch).field()
     HStack{
      TextField("workflow.yml",text:$m.target.workflow).field()
      Button{Task{await m.discover()}}label:{Image(systemName:"arrow.clockwise.circle.fill").font(.title).foregroundStyle(jade)}
     }
     if !m.workflows.isEmpty{
      Menu("Workflow seç"){ForEach(m.workflows,id:\.self){file in Button(file){m.target.workflow=file
       if ["glassflow.yml","animeflow.yml","mixer-ipa.yml"].contains(file){m.target.branch="ios-"+file.replacingOccurrences(of:"-ipa",with:"").replacingOccurrences(of:".yml",with:"")+"-expo"}}}}.foregroundStyle(jade)
     }
     HStack{
      ForEach(["AnimeFlow","GlassFlow","Mixer"],id:\.self){n in
       Button(n){let value=n.lowercased();m.target.workflow=value+(n=="Mixer" ? "-ipa.yml":".yml");m.target.branch="ios-"+value+"-expo"}.font(.caption.bold()).foregroundStyle(violet).padding(8).background(violet.opacity(0.09),in:Capsule())
      }
     }
     Text("Elle başlatılabilen bir workflow seç. Gerekli inputs değerlerini Body’ye gir.").font(.caption).foregroundStyle(.secondary)
    }else if m.action != .history{
     TextField("Çalışma ID’si",text:$m.target.run).keyboardType(.URL).field()
    }
    HStack{
     Button("Yapıştır",systemImage:"doc.on.clipboard"){paste()}.padding(9).background(jade.opacity(0.13),in:Capsule())
     Button("Geçmiş",systemImage:"clock"){m.tab=2;Task{await reload()}}.padding(9).background(jade.opacity(0.13),in:Capsule())
    }.foregroundStyle(jade).font(.subheadline.bold())
    Text("HIZLI İŞLEMLER").font(.caption.monospaced()).tracking(1.4).foregroundStyle(.secondary).padding(.top,8)
    LazyVGrid(columns:[GridItem(.flexible()),GridItem(.flexible())],spacing:10){
     ForEach(Action.allCases,id:\.rawValue){a in tile(a)}
    }
   }else if m.parameter==1{
    Text("Headers").font(.headline)
    Text("Content-Type: application/json\nAuthorization: "+(Vault.get("expo").isEmpty ? "—":"Bearer ••••••")).font(.caption.monospaced()).textSelection(.enabled)
   }else if m.parameter==2{
    Text("Workflow inputs").font(.headline)
    if m.action == .start{
     Text("ref = "+m.target.branch).font(.caption.monospaced())
     TextEditor(text:$m.inputs).font(.body.monospaced()).frame(minHeight:165).scrollContentBackground(.hidden).field()
     Text("JSON örneği  {\"configuration\":\"Release\"}").font(.caption)
    }else{Text("GET isteğinde gövde yok.")}
   }else{auth}
  }.frame(maxWidth:.infinity,alignment:.leading)
 }
 func tile(_ a:Action)->some View{
  let c=a.post ? Color.blue:jade
  return Button{m.prepare(a);if a.post{Task{await m.discover()}}}label:{
   VStack(alignment:.leading,spacing:6){
    HStack{Image(systemName:a.icon).font(.title3);Spacer();Text(a.post ? "POST":"GET").font(.caption2.monospaced().bold()).padding(4).background(c.opacity(0.13),in:Capsule())}.foregroundStyle(c)
    Text(a.rawValue).font(.subheadline.bold()).lineLimit(1).minimumScaleFactor(0.73)
    Text(a.post ? "Workflow · JSON":a == .files ? "IPA · ZIP":a == .status ? "Jobs · Live":"Expo · Runs").font(.caption.monospaced()).foregroundStyle(.secondary)
   }.padding(12).background(c.opacity(0.075),in:RoundedRectangle(cornerRadius:15)).overlay(RoundedRectangle(cornerRadius:15).stroke(c.opacity(m.action==a ? 0.7:0.19)))
  }
 }
 func paste(){
  guard let value=UIPasteboard.general.string?.trimmingCharacters(in:.whitespacesAndNewlines) else{return}
  if let url=URL(string:value),url.host=="expo.dev",UUID(uuidString:url.lastPathComponent) != nil {m.prepare(.status);m.target.run=url.lastPathComponent}
  else if UUID(uuidString:value) != nil && (m.action == .status || m.action == .files){m.target.run=value}
  else if UUID(uuidString:value) != nil || value.hasPrefix("@"){m.target.repo=value}
  else{m.message="Expo proje ID’si veya çalışma bağlantısı yapıştır."}
 }
 var waiting:some View{
  TimelineView(.periodic(from:m.since,by:0.08)){ctx in
   let t=max(0,ctx.date.timeIntervalSince(m.since))
   VStack(spacing:12){
    ZStack{
     ForEach(0..<3,id:\.self){i in
      let p=reduced ? Double(i)/3:(t*0.49+Double(i)/3).truncatingRemainder(dividingBy:1)
      Circle().stroke(jade.opacity(0.45*(1-p)),lineWidth:1.2).frame(width:70+p*100,height:70+p*100)
     }
     Image(systemName:m.transfer ? "arrow.down":"paperplane.fill").offset(y:reduced ? 0:3*sin(t*4)).font(.title2).foregroundStyle(.white).frame(width:60,height:60).background(jade.gradient,in:Circle()).shadow(color:jade.opacity(0.4),radius:14)
    }.frame(height:175)
    Text(m.transfer ? "Dosya indiriliyor…":"Yanıt bekleniyor…").font(.headline)
    Text("\(Int(t*1000)) ms").font(.title3.monospaced().bold()).foregroundStyle(jade)
    Text("api.expo.dev").font(.caption.monospaced()).foregroundStyle(.secondary)
    Button("İptal",systemImage:"xmark"){m.stop();if m.reply==nil{m.response=false}}.padding(10).background(.gray.opacity(0.13),in:Capsule())
   }.frame(maxWidth:.infinity,maxHeight:.infinity).pane()
  }
 }
 @ViewBuilder var result:some View{
  if let r=m.reply{
   let ok=(200..<300).contains(r.code)
   let color=ok ? jade:Color.red
   VStack(alignment:.leading,spacing:9){
    HStack{
     Text("\(r.code)").font(.system(size:36,weight:.bold,design:.rounded)).foregroundStyle(color)
     VStack(alignment:.leading){
      Text(HTTPURLResponse.localizedString(forStatusCode:r.code).uppercased()).font(.subheadline.bold())
      Label(ok ? "Başarılı":"Hata",systemImage:ok ? "checkmark.circle.fill":"exclamationmark.circle.fill").foregroundStyle(color).font(.caption.bold())
     }
     Spacer()
     if m.tracking{ProgressView()}
    }
    HStack{
     badge("clock",String(r.elapsed)+" ms")
     badge("arrow.down.circle",ByteCountFormatter.string(fromByteCount:Int64(r.bytes),countStyle:.file))
     badge("doc.text","JSON")
    }
   }.padding(14).pane(22,0.55)
   segments(["Durum","Body","Headers","Süre"],$m.panel)
   ScrollView{
    VStack(alignment:.leading,spacing:12){
     if m.panel==0{details}
     else if m.panel==3{
      Text("Son istek").font(.headline)
      Text("\(r.elapsed) ms").font(.title.monospaced()).foregroundStyle(jade)
      Text("Aktif derlemeler uygulama açıkken 12 saniyede bir yenilenir.")
     }else{
      let payload=m.panel==1 ? m.raw:r.headers
      HStack{
       Text(m.panel==1 ? "APPLICATION/JSON":"HEADERS").font(.caption.monospaced()).foregroundStyle(.secondary)
       Spacer()
       Button{searching.toggle();search=""}label:{Image(systemName:"magnifyingglass")}
       Button{UIPasteboard.general.string=payload}label:{Image(systemName:"doc.on.doc")}
       ShareLink(item:payload){Image(systemName:"square.and.arrow.up")}
      }
      if searching{TextField("Ara",text:$search).field()}
      Divider()
      Text(search.isEmpty ? payload:payload.components(separatedBy:"\n").filter{$0.localizedCaseInsensitiveContains(search)}.joined(separator:"\n")).font(.system(size:12,design:.monospaced)).textSelection(.enabled)
     }
    }.frame(maxWidth:.infinity,alignment:.leading).padding(14).id(m.panel).transition(reveal)
   }.pane()
  }else{Spacer()}
 }
 func badge(_ icon:String,_ value:String)->some View{
  Label(value,systemImage:icon).font(.caption2.monospaced()).foregroundStyle(.secondary).padding(6).background(.gray.opacity(0.09),in:Capsule())
 }
 @ViewBuilder var details:some View{
  if m.action == .history && m.reply?.code==200 {rows(m.runs)}
  else {
   if !m.state.isEmpty {
    HStack(spacing:8){
     Image(systemName:m.state=="success" ? "checkmark.circle.fill":m.state=="failure" ? "xmark.circle.fill":"clock.fill")
      .foregroundStyle(m.state=="success" ? jade:m.state=="failure" ? Color.red:violet)
      .contentTransition(reduced ? .identity : .symbolEffect(.replace))
     Text(m.state).font(.headline).foregroundStyle(["failure","cancelled","timed_out"].contains(m.state) ? Color.red:Color.primary).id(m.state).transition(reveal)
    }
   }
   if m.tracking {Button("Takibi durdur"){m.stop()}.foregroundStyle(.secondary)}
   if m.action == .status || m.action == .start {
    ForEach(m.jobs.indices,id:\.self){i in
     let job=m.jobs[i]
     Text(str(job,"name")+" · "+str(job,"status")).font(.subheadline.bold())
     if let raw=m.reply?.object["url"] as? String,let url=URL(string:raw+"#job-"+str(job,"id")),url.host=="expo.dev" {Link("Expo günlüğünü aç",destination:url).foregroundStyle(violet)}
     ForEach((job["steps"] as? [Map] ?? []).indices,id:\.self){j in
      let step=(job["steps"] as? [Map] ?? [])[j]
      let status=str(step,"conclusion").isEmpty ? str(step,"status"):str(step,"conclusion")
      Label(str(step,"name"),systemImage:status=="success" ? "checkmark.circle.fill":status=="failure" ? "xmark.circle.fill":"clock").font(.caption).foregroundStyle(status=="success" ? jade:status=="failure" ? Color.red:Color.secondary)
     }
    }
   }
   if !m.artifacts.isEmpty{Text("Derleme dosyaları").bold()}
   if m.action == .files && m.artifacts.isEmpty && m.reply?.code==200 {Text("Bu çalışmada dosya bulunamadı.")}
   ForEach(m.artifacts.indices,id:\.self){i in
    let a=m.artifacts[i]
    let expired=a["expired"] as? Bool ?? false
    Button{m.get(a)}label:{
     HStack{
      Image(systemName:"shippingbox.fill")
      VStack(alignment:.leading){Text(str(a,"name")).bold();Text(expired ? "Süresi doldu":ByteCountFormatter.string(fromByteCount:(a["size_in_bytes"] as? NSNumber)?.int64Value ?? 0,countStyle:.file)).font(.caption)}
      Spacer();Image(systemName:"arrow.down.circle.fill").font(.title2)
     }.padding(12).background(jade.opacity(0.1),in:RoundedRectangle(cornerRadius:15))
    }.disabled(expired)
   }
   if m.state=="success" && m.artifacts.isEmpty && !m.tracking{Text("Bu çalışma indirilebilir dosya yayımlamadı.").font(.caption)}
  }
 }
 @ViewBuilder func rows(_ list:[Map])->some View{
  if list.isEmpty{Text("Çalışma bulunamadı.").foregroundStyle(.secondary)}
  ForEach(list.indices,id:\.self){i in
   let row=list[i]
   let status=str(row,"conclusion").isEmpty ? str(row,"status"):str(row,"conclusion")
   HStack{
    Button{m.choose(str(row,"id"),.status)}label:{
     VStack(alignment:.leading,spacing:4){
      Text(str(row,"name")+" #"+str(row,"run_number")).font(.subheadline.bold())
      Text(str(row,"head_branch")).lineLimit(1).font(.caption.monospaced()).foregroundStyle(.secondary)
      Text(status).font(.caption.bold()).foregroundStyle(status=="success" ? jade:status=="failure" ? Color.red:Color.orange)
     }.frame(maxWidth:.infinity,alignment:.leading).contentShape(Rectangle())
    }
    Button{m.choose(str(row,"id"),.files)}label:{Image(systemName:"arrow.down.circle").font(.title2).foregroundStyle(violet).frame(width:44,height:44)}
   }
   Divider()
  }
 }
 var history:some View{
  VStack(alignment:.leading,spacing:12){
   HStack{Text(m.target.repo).bold();Spacer();Button{Task{await reload()}}label:{Image(systemName:"arrow.clockwise").foregroundStyle(jade)}}
   rows(recent)
  }
 }
 @ViewBuilder var downloads:some View{
  if m.files.isEmpty{ContentUnavailableView("Henüz dosya yok",systemImage:"tray",description:Text("Geçmişten bir çalışma seç ve indirme düğmesine dokun."))}
  ForEach(m.files,id:\.self){url in
   HStack{
    Image(systemName:url.pathExtension.lowercased()=="ipa" ? "app.fill":"doc.zipper").foregroundStyle(jade).font(.title2)
    VStack(alignment:.leading){
     Text(String(url.lastPathComponent.dropFirst(7))).bold()
     Text(ByteCountFormatter.string(fromByteCount:Int64((try? url.resourceValues(forKeys:[.fileSizeKey]).fileSize) ?? 0),countStyle:.file)).font(.caption)
    }
    Spacer()
    ShareLink(item:url){Image(systemName:"square.and.arrow.up").foregroundStyle(violet).font(.title3)}
    Menu{Button("Sil",role:.destructive){do{try FileManager.default.removeItem(at:url);m.scan()}catch{m.message=error.localizedDescription}}}label:{Image(systemName:"ellipsis").frame(width:32,height:38)}
   };Divider()
  }
  Text("IPA’yı ESign’a göndermek için paylaş simgesini kullan. IPA bulunmazsa ZIP saklanır.").font(.caption).foregroundStyle(.secondary)
 }
 var auth:some View{
  VStack(alignment:.leading,spacing:12){
   Label("Expo",systemImage:"key.fill").font(.headline)
   SecureField("Expo token",text:$key).field()
   Button("Anahtar Zinciri’ne kaydet"){
    m.message=Vault.save("expo",key.trimmingCharacters(in:.whitespacesAndNewlines)) ? "Kaydedildi.":"Anahtar Zinciri’ne erişilemedi."
   }.foregroundStyle(jade).bold()
   Text("Expo erişim anahtarını gir. Anahtarı silmek için alanı boş kaydet.").font(.footnote).foregroundStyle(.secondary)
  }
 }
 var settings:some View{
  VStack(alignment:.leading,spacing:18){
   auth
   Divider()
   Toggle("Canlı Etkinlik",isOn:$pulse)
   Toggle("Sonuç bildirimleri",isOn:$notify).onChange(of:notify){_,v in if v{Task{notify=(try? await UNUserNotificationCenter.current().requestAuthorization(options:[.alert,.sound])) ?? false}}}
   Text("Takip uygulama açıkken çalışır. Takibi durdurmak Expo çalışmasını iptal etmez.").font(.caption).foregroundStyle(.secondary)
   Divider()
   Text("GlassFlow 2.1").font(.caption.monospaced())
  }
 }
}

struct SoftPress:ButtonStyle{
 @Environment(\.accessibilityReduceMotion) var reduced
 func makeBody(configuration:Configuration)->some View{
  configuration.label
   .scaleEffect(configuration.isPressed && !reduced ? 0.956:1)
   .opacity(configuration.isPressed ? 0.78:1)
   .animation(reduced ? nil:.spring(response:0.23,dampingFraction:0.76),value:configuration.isPressed)
 }
}
