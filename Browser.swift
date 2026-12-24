import SwiftUI
import WebKit
import LocalAuthentication

@MainActor final class Page:NSObject,ObservableObject,WKNavigationDelegate,WKDownloadDelegate,Identifiable {
 let id=UUID()
 let web:WKWebView
 let secret:Bool
 @Published var address=""
 @Published var locked:Bool
 @Published var desktop=false
 @Published var busy=false
 weak var desk:Desk?
 private var tasks:[ObjectIdentifier:WKDownload]=[:]
 init(_ hidden:Bool=false){
  secret=hidden;locked=hidden
  let config=WKWebViewConfiguration()
  if hidden { config.websiteDataStore = .nonPersistent() }
  web=WKWebView(frame:.zero,configuration:config)
  super.init()
  web.navigationDelegate=self;web.allowsBackForwardNavigationGestures=true
  if (UserDefaults.standard.object(forKey:"ads") as? Bool ?? true) {
   let rules = #"[{"trigger":{"url-filter":".*","if-domain":["*doubleclick.net","*google-analytics.com","*googlesyndication.com","*connect.facebook.net"],"load-type":["third-party"]},"action":{"type":"block"}}]"#
   WKContentRuleListStore.default().compileContentRuleList(forIdentifier:"GF1",encodedContentRuleList:rules){[weak self] list,_ in
    if let list {self?.web.configuration.userContentController.add(list)}
   }
  }
 }
 func unlock() async {
  let ctx=LAContext()
  if (try? await ctx.evaluatePolicy(.deviceOwnerAuthentication,localizedReason:"Gizli sekmeyi aç"))==true {locked=false}
 }
 func go(_ query:String){
  let q=query.trimmingCharacters(in:.whitespacesAndNewlines)
  guard !q.isEmpty else{return}
  var search=URLComponents(string:"https://duckduckgo.com/")!
  search.queryItems=[URLQueryItem(name:"q",value:q)]
  let input=q.contains("://") ? q : "https://"+q
  let u=q.contains(".") && !q.contains(" ") ? URL(string:input) : search.url
  guard let u, ["https","http"].contains(u.scheme?.lowercased() ?? "") else{return}
  address=u.absoluteString
  web.load(URLRequest(url:u))
 }
 func webView(_ webView:WKWebView,didStartProvisionalNavigation navigation:WKNavigation!){busy=true}
 func webView(_ webView:WKWebView,didFinish navigation:WKNavigation!){address=web.url?.absoluteString ?? "";busy=false}
 func webView(_ webView:WKWebView,didFailProvisionalNavigation navigation:WKNavigation!,withError error:Error){
  busy=false
  let e=error as NSError
  if e.code != -999 && e.code != 102 {desk?.message=e.localizedDescription}
 }
 func webView(_ webView:WKWebView,decidePolicyFor action:WKNavigationAction,decisionHandler:@escaping (WKNavigationActionPolicy)->Void){
  if action.shouldPerformDownload {decisionHandler(.download)}
  else if action.targetFrame==nil {decisionHandler(.cancel);web.load(action.request)}
  else {decisionHandler(.allow)}
 }
 func webView(_ webView:WKWebView,decidePolicyFor response:WKNavigationResponse,decisionHandler:@escaping (WKNavigationResponsePolicy)->Void){
  let r=response.response
  let attached=(r as? HTTPURLResponse)?.value(forHTTPHeaderField:"Content-Disposition")?.lowercased().contains("attachment") ?? false
  let save=response.isForMainFrame && (attached || !response.canShowMIMEType || ["ipa","zip"].contains(r.url?.pathExtension.lowercased() ?? ""))
  decisionHandler(save ? .download : .allow)
 }
 func take(_ d:WKDownload){busy=false;tasks[ObjectIdentifier(d)]=d;d.delegate=self;desk?.transfers += 1}
 func webView(_ webView:WKWebView,navigationAction:WKNavigationAction,didBecome download:WKDownload){take(download)}
 func webView(_ webView:WKWebView,navigationResponse:WKNavigationResponse,didBecome download:WKDownload){take(download)}
 func download(_ download:WKDownload,decideDestinationUsing response:URLResponse,suggestedFilename:String,completionHandler:@escaping (URL?)->Void){completionHandler(destination(suggestedFilename))}
 func downloadDidFinish(_ download:WKDownload){tasks[ObjectIdentifier(download)]=nil;desk?.transfers -= 1;desk?.scan();desk?.tab=2}
 func download(_ download:WKDownload,didFailWithError error:Error,resumeData:Data?){tasks[ObjectIdentifier(download)]=nil;desk?.transfers -= 1;desk?.message=error.localizedDescription}
}
struct Surface:UIViewRepresentable {
 let web:WKWebView
 func makeUIView(context:Context)->WKWebView{web}
 func updateUIView(_ view:WKWebView,context:Context){}
}
struct Browser:View {
 @State private var pages=[Page()]
 @State private var index=0
 @State private var sheet=false
 @EnvironmentObject var desk:Desk
 @Environment(\.scenePhase) var phase
 func route(){
  guard let url=desk.target else{return}
  let p=Page();p.desk=desk;pages.append(p);index=pages.count-1;p.go(url.absoluteString);desk.target=nil
 }
 var body:some View {
  Reader(page:pages[index],count:pages.count){sheet=true}.id(pages[index].id)
  .onChange(of:desk.target,initial:true){_,_ in route()}
  .onChange(of:phase){_,p in if p == .background {for page in pages where page.secret {page.locked=true}}}
  .sheet(isPresented:$sheet){
   NavigationStack {
    List {
     ForEach(pages){ p in
      Button{index=pages.firstIndex(where:{$0===p}) ?? 0;sheet=false}label:{
       Label(p.secret ? "Gizli sekme" : (p.web.title ?? "Yeni sekme"),systemImage:p.secret ? "lock.fill":"globe").lineLimit(1)
      }
     }.onDelete{set in
      guard desk.transfers==0 else{desk.message="İndirme bitince sekmeyi kapatabilirsin.";return}
      let selected=pages[index];pages.remove(atOffsets:set);if pages.isEmpty {pages=[Page()]};index=pages.firstIndex(where:{$0===selected}) ?? 0
     }
    }.navigationTitle("Sekmeler")
    .toolbar{ToolbarItemGroup(placement:.bottomBar){
     Button("Gizli",systemImage:"lock"){pages.append(Page(true));index=pages.count-1;sheet=false}
     Spacer()
     Button("Yeni",systemImage:"plus"){pages.append(Page());index=pages.count-1;sheet=false}
    }}
   }.presentationDetents([.medium,.large])
  }
 }
}
struct Reader:View {
 @ObservedObject var page:Page
 let count:Int
 let tabs:()->Void
 @EnvironmentObject var desk:Desk
 @Environment(\.scenePhase) var phase
 var body:some View {
  VStack(spacing:6){
   if page.secret && (page.locked || phase != .active) {
    Spacer()
    Button("Gizli sekmeyi aç",systemImage:"faceid"){Task{await page.unlock()}}.buttonStyle(.glassProminent)
    Spacer()
   } else {
    if page.address.isEmpty && page.web.url==nil && !page.busy {
     VStack(spacing:24){
      Image(systemName:"waveform.path").font(.system(size:58,weight:.medium)).foregroundStyle(.linearGradient(colors:[.cyan,.indigo],startPoint:.leading,endPoint:.trailing))
      Text("GlassFlow").font(.system(size:42,weight:.bold,design:.rounded)).tracking(-2)
      HStack{
       Button("GitHub"){page.go("github.com")}
       Button("Expo"){page.go("expo.dev")}
       Button("Flow"){desk.tab=1}
      }.buttonStyle(.glass)
     }.frame(maxWidth:.infinity,maxHeight:.infinity).background(RadialGradient(colors:[.indigo.opacity(0.22),.clear],center:.center,startRadius:0,endRadius:270))
    }else{Surface(web:page.web)}
    HStack{
     Image(systemName:page.secret ? "lock.fill":"magnifyingglass")
     TextField("Ara veya adres gir",text:$page.address).textInputAutocapitalization(.never).autocorrectionDisabled().keyboardType(.webSearch).submitLabel(.go).onSubmit{page.go(page.address)}
     if page.busy {ProgressView()} else {Button{page.web.reload()}label:{Image(systemName:"arrow.clockwise")}}
    }.padding(14).glassEffect().padding(.horizontal)
   }
   HStack{
    Button{page.web.goBack()}label:{Image(systemName:"chevron.left")}.disabled(page.locked)
    Spacer()
    Button{page.web.goForward()}label:{Image(systemName:"chevron.right")}.disabled(page.locked)
    Spacer()
    if !page.locked {
     Menu {
      Button(page.desktop ? "Mobil sürüm":"Masaüstü sürümü"){
       page.desktop.toggle();page.web.customUserAgent=page.desktop ? "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 Version/26.0 Safari/605.1.15" : nil;page.web.reload()
      }
      if let url=page.web.url {ShareLink(item:url)}
     } label:{Image(systemName:"ellipsis.circle")}
     Spacer()
    }
    Button(action:tabs){Label("\(count)",systemImage:"square.on.square")}
   }.padding(.horizontal,26).frame(height:42)
  }.onAppear{page.desk=desk}
 }
}
