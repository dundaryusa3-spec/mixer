import Foundation

enum Archive {
 static func extract(_ file:URL) throws -> [URL] {
  let data=try Data(contentsOf:file,options:.mappedIfSafe)
  let bad=Problem("ZIP okunamadı veya IPA doğrulanamadı.")
  guard data.count>=22 else{throw bad}
  func u16(_ p:Int)->Int{Int(data[p]) | (Int(data[p+1]) << 8)}
  func u32(_ p:Int)->Int{u16(p) | (u16(p+2) << 16)}
  guard let footer=stride(from:data.count-22,through:max(0,data.count-65557),by:-1).first(where:{u32($0)==0x06054b50 && $0+22+u16($0+20)==data.count}) else{throw bad}
  var p=u32(footer+16)
  var files=[URL]()
  var total=0
  do {
   for _ in 0..<u16(footer+10) {
    try Task.checkCancellation()
    guard p+46<=footer,u32(p)==0x02014b50 else{throw bad}
    let length=u16(p+28), next=p+46+length+u16(p+30)+u16(p+32)
    guard next<=footer else{throw bad}
    defer{p=next}
    let name=String(decoding:data[(p+46)..<(p+46+length)],as:UTF8.self)
    guard name.lowercased().hasSuffix(".ipa"),!name.hasPrefix("__MACOSX/") else{continue}
    let local=u32(p+42), size=u32(p+24), packed=u32(p+20)
    total+=size
    guard total<=1073741824,files.count<20,local+30<=footer,u32(local)==0x04034b50,u16(p+8)&1==0 else{throw bad}
    let start=local+30+u16(local+26)+u16(local+28)
    guard start+packed<=footer else{throw bad}
    let safe=String(name.split(separator:"/").last ?? "App.ipa").filter{$0.isLetter || $0.isNumber || "._- ".contains($0)}
    let dest=destination(String(safe.suffix(120)))
    let crc=UInt32(u32(p+16)), method=Int32(u16(p+10))
    let ok=data.withUnsafeBytes{(buffer:UnsafeRawBufferPointer)->Int32 in
     unpackIPA(buffer.baseAddress!.advanced(by:start).assumingMemoryBound(to:UInt8.self),UInt32(packed),UInt32(size),crc,method,dest.path)
    }
    guard ok==1 else{throw bad}
    files.append(dest)
   }
  }catch{for url in files{try? FileManager.default.removeItem(at:url)};throw error}
  return files
 }
}
