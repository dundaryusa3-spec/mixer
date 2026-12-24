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
@MainActor final class Desk: ObservableObject {
 @Published var tab=0
 @Published var files:[URL]=[]
 @Published var message=""
 @Published var target: URL?
 @Published var transfers=0
 func scan() {
  let key=URLResourceKey.contentModificationDateKey
  func date(_ u:URL)->Date { (try? u.resourceValues(forKeys:[key]).contentModificationDate) ?? .distantPast }
  files=((try? FileManager.default.contentsOfDirectory(at:folder,includingPropertiesForKeys:[key],options:.skipsHiddenFiles)) ?? []).sorted{date($0)>date($1)}
 }
 func open(_ url:URL){ target=url; tab=0 }
}
@main struct GlassFlow:App {
 @StateObject var desk=Desk()
 @AppStorage("theme") var theme=0
 @AppStorage("accent") var accent=0
 var body:some Scene {
  WindowGroup {
   TabView(selection:$desk.tab){
    Tab("Glass",systemImage:"globe",value:0){ Browser() }
    Tab("Flow",systemImage:"waveform.path",value:1){ Flow() }
    Tab("Dosyalar",systemImage:"arrow.down.circle",value:2){ Downloads() }
    Tab("Ayarlar",systemImage:"slider.horizontal.3",value:3){ Preferences() }
   }.environmentObject(desk).tint([Color.cyan,.indigo,.mint,.orange][accent])
   .preferredColorScheme(theme==0 ? nil : (theme==1 ? .dark : .light))
   .sensoryFeedback(.selection,trigger:desk.tab)
   .alert("GlassFlow",isPresented:Binding(get:{!desk.message.isEmpty},set:{if !$0 {desk.message=""}})){ Button("Tamam"){desk.message=""} } message:{Text(desk.message)}
  }
 }
}
struct Downloads:View {
 @EnvironmentObject var desk:Desk
 var body:some View {
  NavigationStack {
   List {
    if desk.transfers>0 { ProgressView("\(desk.transfers) dosya indiriliyor") }
    ForEach(desk.files,id:\.self){ url in
     HStack {
      Image(systemName:url.pathExtension.lowercased()=="ipa" ? "app.badge" : "doc.fill").font(.title2).foregroundStyle(.tint)
      VStack(alignment:.leading){
       Text(String(url.lastPathComponent.dropFirst(7))).lineLimit(2)
       Text(Int64((try? url.resourceValues(forKeys:[.fileSizeKey]).fileSize) ?? 0),format:.byteCount(style:.file)).font(.caption).foregroundStyle(.secondary)
      }
      Spacer()
      ShareLink(item:url){Image(systemName:"square.and.arrow.up")}.accessibilityLabel("ESign ile paylaş")
     }.swipeActions {Button("Sil",role:.destructive){do{try FileManager.default.removeItem(at:url);desk.scan()}catch{desk.message=error.localizedDescription}}}
    }
   }.overlay{if desk.files.isEmpty && desk.transfers==0 {ContentUnavailableView("Henüz dosya yok",systemImage:"tray",description:Text("Glass üzerinden indirdiğin IPA dosyaları burada görünür."))}}
   .navigationTitle("İndirilenler").onAppear{desk.scan()}.refreshable{desk.scan()}
  }
 }
}
struct Preferences:View {
 @EnvironmentObject var desk:Desk
 @AppStorage("theme") var theme=0
 @AppStorage("accent") var accent=0
 @AppStorage("ads") var ads=true
 @AppStorage("notify") var notify=false
 @AppStorage("pulse") var pulse=true
 @State var gh=Vault.get("github")
 @State var eas=Vault.get("expo")
 var body:some View {
  NavigationStack {
   Form {
    Section("Görünüm"){
     Picker("Tema",selection:$theme){Text("Sistem").tag(0);Text("OLED").tag(1);Text("Açık").tag(2)}
     Picker("Vurgu",selection:$accent){Text("Buz").tag(0);Text("İndigo").tag(1);Text("Nane").tag(2);Text("Amber").tag(3)}
     Toggle("Yeni sekmelerde takip ve reklam filtresi",isOn:$ads)
     Toggle("Canlı Etkinlik",isOn:$pulse)
     Toggle("Derleme bildirimleri",isOn:$notify).onChange(of:notify){_,v in if v {Task{notify=(try? await UNUserNotificationCenter.current().requestAuthorization(options:[.alert,.sound])) ?? false}}}
    }
    Section("Bağlantılar"){
     SecureField("GitHub token",text:$gh)
     SecureField("Expo token",text:$eas)
     Button("Anahtar Zinciri’ne kaydet"){let a=Vault.save("github",gh);let b=Vault.save("expo",eas);desk.message=a && b ? "Kaydedildi." : "Anahtar Zinciri kullanılamadı. İmzayı kontrol et."}
    }.textInputAutocapitalization(.never).autocorrectionDisabled()
    Text("Boş kaydetmek anahtarı siler. Durum takibi uygulama açıkken yenilenir. Gizli sekmelerden indirilen dosyalar da Dosyalar’a kaydedilir.").font(.footnote).foregroundStyle(.secondary)
   }.navigationTitle("Ayarlar")
  }
 }
}
