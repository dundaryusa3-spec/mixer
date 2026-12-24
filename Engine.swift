import Foundation
import UIKit
import AVFAudio
import AVFoundation
import CoreImage
import Vision

struct Issue:LocalizedError {
 let text:String
 init(_ text:String){self.text=text}
 var errorDescription:String?{text}
}
func mediaTime(_ seconds:Double)->CMTime{CMTime(seconds:seconds,preferredTimescale:600)}
let looks=["Rage","AMV","Phonk","Emotional","Manga","Cinematic","Dark Aura"]
let effects=["Speed Ramp","Motion Blur","Beat Shake","RGB Split","Flash","Glow","Velocity","Manga Panel","3D Zoom","Impact","Glitch","VHS","Mask"]
let defaultsFX:[[Int]]=[[0,2,9],[1,5,8],[2,3,6,10],[5],[7,9,12],[1,8],[3,5,11]]
struct Shot:Identifiable {
 var id=UUID()
 var start:Double
 var length:Double
 var rate=1.0
 var focus=0.5
 var pan=0.5
 var title=""
 var image:UIImage?
 var duration:Double{length/rate}
}
struct Score {
 var video:URL
 var music:URL?
 var shots:[Shot]
 var look=1
 var fx=Set(defaultsFX[1])
 var strength=0.65
 var original:Float=1
 var backing:Float=0.8
 var beats=[Double]()
 var total:Double{shots.reduce(0){$0+$1.duration}}
}
struct Frame {
 var second:Double
 var thumb:UIImage
 var power:Double
 var center:Double
 var print:VNFeaturePrintObservation?
}
enum Scout {
 static func focus(_ cg:CGImage)->Double {
  let r=VNGenerateAttentionBasedSaliencyImageRequest()
  try? VNImageRequestHandler(cgImage:cg,options:[:]).perform([r])
  if let obs=r.results?.first as? VNSaliencyImageObservation,let box=obs.salientObjects?.first?.boundingBox{return Double(box.midX)}
  return 0.5
 }
 static func scan(_ url:URL,progress:@escaping(Double)->Void)throws->([Frame],Double){
  let asset=AVURLAsset(url:url)
  let length=asset.duration.seconds
  guard length.isFinite,length>=0.5,!asset.tracks(withMediaType:.video).isEmpty else{throw Issue("Video okunamadı. En az yarım saniyelik bir video seç.")}
  let gen=AVAssetImageGenerator(asset:asset)
  gen.maximumSize=CGSize(width:320,height:320);gen.appliesPreferredTrackTransform=true
  gen.requestedTimeToleranceAfter=mediaTime(0.18);gen.requestedTimeToleranceBefore=mediaTime(0.18)
  var frames=[Frame](),prev=[UInt8]()
  let n=min(180,max(1,Int(min(length/0.85,180))))
  for i in 0..<n{
   try Task.checkCancellation()
   progress(Double(i+1)/Double(n))
   autoreleasepool {
    let t=Double(i)*length/Double(n)
    guard let cg=try? gen.copyCGImage(at:mediaTime(t),actualTime:nil) else{return}
    var pixels=[UInt8](repeating:0,count:32*18)
    pixels.withUnsafeMutableBytes{p in
     let ctx=CGContext(data:p.baseAddress,width:32,height:18,bitsPerComponent:8,bytesPerRow:32,space:CGColorSpaceCreateDeviceGray(),bitmapInfo:0)
     ctx?.draw(cg,in:CGRect(x:0,y:0,width:32,height:18))
    }
    let delta=zip(pixels,prev).reduce(0){sum,pair in sum+abs(Int(pair.0)-Int(pair.1))}
    let total:Int=pixels.reduce(0){$0+Int($1)}
    let brightness:Double=Double(total)/576.0
    prev=pixels
    let feature=VNGenerateImageFeaturePrintRequest()
    try? VNImageRequestHandler(cgImage:cg,options:[:]).perform([feature])
    let power=Double(delta)/576.0+min(brightness,255-brightness)*0.15
    frames.append(Frame(second:t,thumb:UIImage(cgImage:cg),power:power,center:focus(cg),print:feature.results?.first as? VNFeaturePrintObservation))
   }
  }
  guard !frames.isEmpty else{throw Issue("Bu videodan kare alınamadı.")}
  return (frames,length)
 }
 static func rhythm(_ url:URL)throws->[Double]{
  let file=try AVAudioFile(forReading:url)
  let fmt=file.processingFormat
  let size=AVAudioFrameCount(fmt.sampleRate*0.025)
  guard let buf=AVAudioPCMBuffer(pcmFormat:fmt,frameCapacity:size) else{return []}
  var prev=0.0,flux=[Double]()
  for _ in 0..<4800{
   try file.read(into:buf,frameCount:size)
   guard buf.frameLength>0,let p=buf.floatChannelData?[0] else{break}
   var energy=0.0
   for i in 0..<Int(buf.frameLength){energy+=Double(p[i]*p[i])}
   energy=sqrt(energy/Double(buf.frameLength));flux.append(max(0,energy-prev));prev=energy
  }
  let avg=flux.reduce(0,+)/Double(max(1,flux.count))
  var beats=[Double]()
  if flux.count>2{
   for i in 1..<(flux.count-1) where flux[i]>avg*1.7 && flux[i]>=flux[i-1] && flux[i]>flux[i+1]{
    let t=Double(i)*Double(size)/fmt.sampleRate
    if t-(beats.last ?? -1)>0.24 {beats.append(t)}
   }
  }
  return beats
 }
 static func arrange(_ frames:[Frame],_ length:Double,_ style:Int,_ seconds:Double,_ variant:Int,_ beats:[Double],_ match:Double?)->[Shot]{
  let ref=match.flatMap{time in frames.min{abs($0.second-time)<abs($1.second-time)}?.print}
  func rank(_ f:Frame)->Double{
   var distance:Float=0
   if let ref,let feat=f.print{try? feat.computeDistance(&distance,to:ref)}
   let value=style==3 || style==5 ? -abs(f.power-24):f.power
   let variation=variant==0 ? 0:sin(Double(variant)*13.7+f.second*2.4)*36
   return value+variation-Double(distance)*130
  }
  let ranked:[(Frame,Double)]=frames.map{frame in (frame,rank(frame))}
  let sorted:[Frame]=ranked.sorted{a,b in a.1>b.1}.map{pair in pair.0}
  var result=[Shot](),cursor=0.0
  let goal=min(length,seconds)
  let pace=[1.15,2.25,1.35,3.8,1.8,3.5,2.15][style]
  for f in sorted{
   if goal-cursor<0.18{break}
   let aim=cursor+(result.isEmpty ? min(2.7,pace):pace)
   let near=beats.min{abs($0-aim)<abs($1-aim)} ?? aim
   let boundary=abs(near-aim)<0.42 ? near:aim
   let duration=min(goal-cursor,boundary-cursor)
   let start=max(0,min(f.second-0.25,length-duration))
   if result.contains(where:{start<$0.start+$0.length && start+duration>$0.start}){continue}
   let stop:Double=start+duration
   let later:Frame?=frames.min{left,right in abs(left.second-stop) < abs(right.second-stop)}
   result.append(Shot(start:start,length:duration,focus:f.center,pan:later?.center ?? f.center,image:f.thumb))
   cursor+=duration
  }
  return result
 }
}
struct Layer {
 let start:Double
 let end:Double
 let x:Double
 let y:Double
 let text:CIImage?
}
struct Render {
 let comp:AVMutableComposition
 let video:AVMutableVideoComposition
 let audio:AVMutableAudioMix
}
enum Engine{
 static func caption(_ text:String,_ w:CGFloat)->CIImage?{
  if text.isEmpty{return nil}
  let fmt=UIGraphicsImageRendererFormat();fmt.scale=1
  let size=CGSize(width:w,height:w*0.36)
  let img=UIGraphicsImageRenderer(size:size,format:fmt).image{_ in
   let p=NSMutableParagraphStyle();p.alignment = .center
   let shadow=NSShadow();shadow.shadowColor=UIColor.black;shadow.shadowBlurRadius=w*0.012
   let attrs:[NSAttributedString.Key:Any]=[.paragraphStyle:p,.font:UIFont.systemFont(ofSize:w*0.056,weight:.heavy),.foregroundColor:UIColor.white,.strokeWidth:-3,.strokeColor:UIColor.black,.shadow:shadow]
   (text as NSString).draw(in:CGRect(x:w*0.055,y:0,width:w*0.89,height:size.height),with:[.usesLineFragmentOrigin,.usesFontLeading],attributes:attrs,context:nil)
  }
  return img.cgImage.map{CIImage(cgImage:$0)}
 }
 static func make(_ score:Score,width:Int)throws->Render{
  let asset=AVURLAsset(url:score.video)
  let comp=AVMutableComposition()
  guard let source=asset.tracks(withMediaType:.video).first,let track=comp.addMutableTrack(withMediaType:.video,preferredTrackID:kCMPersistentTrackID_Invalid),!score.shots.isEmpty else{throw Issue("Klip seçilmedi.")}
  track.preferredTransform=source.preferredTransform
  let original=asset.tracks(withMediaType:.audio).first
  let sound=comp.addMutableTrack(withMediaType:.audio,preferredTrackID:kCMPersistentTrackID_Invalid)
  var layers=[Layer]()
  let w=CGFloat(width),h=w*16/9
  var at=CMTime.zero
  for shot in score.shots {
   let start=at.seconds
   let curve:[Double]=score.fx.contains(0) ? [0.15,0.25,0.40,0.20] : score.fx.contains(6) ? [0.33,0.17,0.17,0.33]:[1]
   for (i,fraction) in curve.enumerated(){
    let piece=shot.length/Double(curve.count)
    let first=mediaTime(shot.start+piece*Double(i))
    let last=min(CMTimeRangeGetEnd(source.timeRange),mediaTime(shot.start+piece*Double(i+1)))
    guard last > first else{throw Issue("Klip video süresini aşıyor.")}
    let range=CMTimeRange(start:first,end:last)
    let time=mediaTime(shot.duration*fraction)
    let placed=CMTimeRange(start:at,duration:range.duration)
    try track.insertTimeRange(range,of:source,at:at)
    track.scaleTimeRange(placed,toDuration:time)
    if let original,let sound,score.original>0{
     do {try sound.insertTimeRange(range,of:original,at:at);sound.scaleTimeRange(placed,toDuration:time)} catch {}
    }
    at=CMTimeAdd(at,time)
   }
   layers.append(Layer(start:start,end:at.seconds,x:shot.focus,y:shot.pan,text:caption(shot.title,w)))
  }
  let mix=AVMutableAudioMix()
  var params=[AVAudioMixInputParameters]()
  if let sound,sound.segments.isEmpty{comp.removeTrack(sound)}
  else if let sound{
   let p=AVMutableAudioMixInputParameters(track:sound);p.setVolume(score.original,at:.zero);params.append(p)
  }
  if let url=score.music {
   let music=AVURLAsset(url:url)
   guard let src=music.tracks(withMediaType:.audio).first,let dest=comp.addMutableTrack(withMediaType:.audio,preferredTrackID:kCMPersistentTrackID_Invalid) else{throw Issue("Müzik dosyası açılamadı.")}
   try dest.insertTimeRange(CMTimeRange(start:.zero,duration:min(at,music.duration)),of:src,at:.zero)
   let p=AVMutableAudioMixInputParameters(track:dest);p.setVolume(score.backing,at:.zero);params.append(p)
  }
  mix.inputParameters=params
  let list=layers
  let vc=AVVideoComposition(asset:comp,applyingCIFiltersWithHandler:{(request:AVAsynchronousCIImageFilteringRequest) in
   let t=request.compositionTime.seconds
   let layer=list.first(where:{$0.end>t}) ?? list.last!
   let frame=paint(request.sourceImage,t,layer,score,w,h)
   request.finish(with:frame,context:nil)
  })
  guard let mutable=vc.mutableCopy() as? AVMutableVideoComposition else{throw Issue("Video kompozisyonu hazırlanamadı.")}
  mutable.renderSize=CGSize(width:w,height:h);mutable.frameDuration=CMTime(value:1,timescale:30)
  return Render(comp:comp,video:mutable,audio:mix)
 }
 static func paint(_ source:CIImage,_ time:Double,_ layer:Layer,_ s:Score,_ w:CGFloat,_ h:CGFloat)->CIImage{
  let rect=CGRect(x:0,y:0,width:w,height:h)
  let e=source.extent
  let u=CGFloat(max(0,min(1,(time-layer.start)/max(0.01,layer.end-layer.start))))
  let a=CGFloat(s.strength),fx=s.fx
  let delta=time-layer.start
  let hit=CGFloat(max(0,1-delta/0.21))*a
  var zoom:CGFloat=1
  if fx.contains(8){zoom+=(0.13*u+0.16*hit)*a}
  if fx.contains(2){zoom+=0.1*a}
  let scale=max(w/e.width,h/e.height)*zoom
  let blend:CGFloat=u*u*(3-2*u)
  let focus:CGFloat=CGFloat(layer.x)+CGFloat(layer.y-layer.x)*blend
  let dx=fx.contains(2) ? sin(CGFloat(time)*118)*w*0.04*hit:0
  let x=min(0,max(w-e.width*scale,w/2-focus*e.width*scale+dx))
  var im=source.transformed(by:CGAffineTransform(a:scale,b:0,c:0,d:scale,tx:x-e.minX*scale,ty:(h-e.height*scale)/2-e.minY*scale)).cropped(to:rect)
  let contrast=[1.32,1.07,1.22,0.92,1.55,1.15,1.36][s.look]
  let sat=[1.35,1.2,1.18,0.88,0,0.8,0.7][s.look]
  im=im.applyingFilter("CIColorControls",parameters:["inputContrast":1+(contrast-1)*s.strength,"inputSaturation":1+(sat-1)*s.strength,"inputBrightness":s.look==6 ? -0.12*s.strength:0])
  if fx.contains(7){im=im.applyingFilter("CIComicEffect").applyingFilter("CIPhotoEffectNoir")}
  if fx.contains(5){im=im.applyingFilter("CIBloom",parameters:["inputRadius":w*0.014,"inputIntensity":a*0.7])}
  if fx.contains(1) && hit>0 {im=im.clampedToExtent().applyingFilter("CIMotionBlur",parameters:["inputRadius":w*hit*0.032,"inputAngle":0.15])}
  if fx.contains(3){
   let split=w*(0.002*a+0.024*hit)
   let zero=CIVector(x:0,y:0,z:0,w:0)
   let r=im.applyingFilter("CIColorMatrix",parameters:["inputGVector":zero,"inputBVector":zero]).transformed(by:CGAffineTransform(translationX:split,y:0))
   let other=im.applyingFilter("CIColorMatrix",parameters:["inputRVector":zero])
   im=r.applyingFilter("CIAdditionCompositing",parameters:[kCIInputBackgroundImageKey:other])
  }
  if fx.contains(10) && hit>0 {
   let band=CGRect(x:0,y:h*(0.46+0.3*sin(CGFloat(time)*92)),width:w,height:h*0.12)
   im=im.transformed(by:CGAffineTransform(translationX:w*0.13*hit,y:0)).cropped(to:band).composited(over:im)
  }
  if fx.contains(11){
   im=im.applyingFilter("CILineScreen",parameters:["inputWidth":w/260,"inputSharpness":0.28,"inputAngle":1.57])
  }
  if fx.contains(9) && delta<0.065{im=im.applyingFilter("CIPhotoEffectNoir").applyingFilter("CIColorInvert")}
  if fx.contains(4) && hit>0{im=im.applyingFilter("CIExposureAdjust",parameters:["inputEV":hit*2.4])}
  if fx.contains(12) && delta<0.22 {
   let radius=w*CGFloat(delta/0.21)
   let mask=CIFilter(name:"CIRadialGradient",parameters:["inputCenter":CIVector(x:w/2,y:h/2),"inputRadius0":radius,"inputRadius1":radius+w*0.06,"inputColor0":CIColor.white,"inputColor1":CIColor.black])!.outputImage!
   im=im.applyingFilter("CIBlendWithMask",parameters:["inputMaskImage":mask,kCIInputBackgroundImageKey:CIImage(color:.black)])
  }
  if let text=layer.text{im=text.transformed(by:CGAffineTransform(translationX:0,y:h*0.11)).composited(over:im)}
  return im.cropped(to:rect)
 }
}
