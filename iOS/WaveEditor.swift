#if os(iOS)
import SwiftUI
import Foundation
import AVFoundation
import Accelerate
import CoreGraphics

/// Half-open sample intervals. Selection is always in source frames, even at high zoom.
private nonisolated struct WEWindow: Sendable {
    var origin: Double
    var count: Double

    func clamped(_ limit: Int) -> Self {
        let n = min(Double(limit), max(1, count))
        return Self(origin: min(max(0,origin), Double(limit)-n), count:n)
    }
    func frame(_ fraction: Double) -> Double {
        origin + min(1,max(0,fraction)) * count
    }
}

private nonisolated struct WEPair: Sendable {
    var low: Float
    var high: Float
    mutating func include(_ x: Float) {
        low = min(low,x)
        high = max(high,x)
    }
}

/// A read-only, bounded cache shared with the drawing closure, plus a log-frequency image.
/// All AVFoundation I/O, peak reductions and FFTs happen in a detached cancellable task.
private nonisolated struct WEScan: @unchecked Sendable {
    let rate: Double
    let samples: [Float]
    let peaks: [WEPair]
    let heat: CGImage
    let truncated: Bool
    var ceiling: Double { min(24_000,rate/2) }
    var n: Int { samples.count }

    static func load(_ url: URL) throws -> Self {
        let f = try AVAudioFile(forReading:url, commonFormat:.pcmFormatFloat32, interleaved:false)
        let format = f.processingFormat
        let rate = format.sampleRate
        guard rate >= 8_000, rate <= 192_000, format.channelCount > 0,
              let buffer = AVAudioPCMBuffer(pcmFormat:format, frameCapacity:16_384)
        else { throw CocoaError(.fileReadCorruptFile) }
        let capacity = Int(min(f.length,Int64(90 * rate)))
        guard capacity > 0 else { throw CocoaError(.fileReadCorruptFile) }
        var samples = [Float]()
        samples.reserveCapacity(capacity)
        while samples.count < capacity {
            try Task.checkCancellation()
            let requested = min(16_384, capacity - samples.count)
            try f.read(into:buffer,frameCount:AVAudioFrameCount(requested))
            guard buffer.frameLength > 0, let channels = buffer.floatChannelData else { break }
            let right = min(Int(format.channelCount)-1,1)
            for i in 0..<Int(buffer.frameLength) {
                // Display the stronger channel on large phase cancellations.
                let l = channels[0][i], r = channels[right][i]
                let v = abs(l+r) < 0.05 * max(abs(l),abs(r)) ? l : 0.5*(l+r)
                samples.append(v.isFinite ? max(-1,min(1,v)) : 0)
            }
        }
        guard !samples.isEmpty else { throw CocoaError(.fileReadCorruptFile) }
        var peaks = [WEPair]()
        peaks.reserveCapacity((samples.count+63)/64)
        for start in stride(from:0,to:samples.count,by:64) {
            var p = WEPair(low:samples[start],high:samples[start])
            for i in start..<min(start+64,samples.count) { p.include(samples[i]) }
            peaks.append(p)
        }
        let image = try spectrogram(samples,rate)
        return Self(rate:rate, samples:samples, peaks:peaks, heat:image,
                    truncated:f.length > Int64(90*rate))
    }

    func range(_ from:Int, _ to:Int) -> WEPair {
        var i = max(0,min(n-1,from))
        let end = min(n,max(i+1,to))
        var p = WEPair(low:samples[i],high:samples[i])
        while i < end && i % 64 != 0 { p.include(samples[i]); i += 1 }
        while i+64 <= end {
            let q = peaks[i/64]
            p.include(q.low); p.include(q.high); i += 64
        }
        while i < end { p.include(samples[i]); i += 1 }
        return p
    }

    static func hz(_ y:Double,_ maxHz:Double) -> Double {
        let u = 1-min(1,max(0,y))
        return 20 * (pow(1 + maxHz/20,u)-1)
    }
    func norm(_ hz:Double) -> Double {
        1 - log1p(max(0,hz)/20)/log1p(ceiling/20)
    }

    private static func spectrogram(_ samples:[Float],_ rate:Double) throws -> CGImage {
        let fftN = 2048, half = 1024, height = 144
        let width = min(1536,max(2,1+samples.count/128))
        guard let plan = vDSP_create_fftsetup(11,FFTRadix(kFFTRadix2))
        else { throw CocoaError(.fileReadUnknown) }
        defer { vDSP_destroy_fftsetup(plan) }
        var w = [Float](repeating:0,count:fftN)
        vDSP_hann_window(&w,vDSP_Length(fftN),Int32(vDSP_HANN_DENORM))
        var re = [Float](repeating:0,count:half)
        var im = re
        var rgba = [UInt8](repeating:255,count:width*height*4)
        let maxHz = min(24_000,rate/2)
        let bins = (0...height).map { y in
            Int(hz(Double(y)/Double(height),maxHz)*Double(fftN)/rate)
        }
        let colors = (0...255).map { i -> (UInt8,UInt8,UInt8) in
            let u = Double(i)/255
            return (UInt8(12+140*sin(.pi*u)+60*u),UInt8(9+229*u*u),UInt8(34+218*sqrt(u)))
        }
        for x in 0..<width {
            try Task.checkCancellation()
            let start = (samples.count-1)*x/(width-1)-half
            for i in 0..<half {
                let j = start+i*2
                re[i] = j>=0 && j<samples.count ? samples[j]*w[i*2] : 0
                im[i] = j+1>=0 && j+1<samples.count ? samples[j+1]*w[i*2+1] : 0
            }
            re.withUnsafeMutableBufferPointer { a in
                im.withUnsafeMutableBufferPointer { b in
                    var complex = DSPSplitComplex(realp:a.baseAddress!,imagp:b.baseAddress!)
                    vDSP_fft_zrip(plan,&complex,1,11,FFTDirection(FFT_FORWARD))
                }
            }
            // Packed DC / Nyquist are omitted from the logarithmic magnitude plot.
            for y in 0..<height {
                let first = min(half-1,max(1,bins[y+1]))
                let last = min(half,max(first+1,bins[y]))
                var power: Float = 0
                for k in first..<last { power = max(power,re[k]*re[k]+im[k]*im[k]) }
                let db = 10 * log10(max(Float(1e-12), power / Float(half*half)))
                let level = Int((db + 88) * Float(255.0 / 88.0))
                let c = colors[max(0,min(255,level))]
                let index = (y*width+x)*4
                rgba[index] = c.0; rgba[index+1] = c.1; rgba[index+2] = c.2
            }
        }
        guard let provider = CGDataProvider(data:Data(rgba) as CFData),
              let image = CGImage(width:width,height:height,bitsPerComponent:8,bitsPerPixel:32,
                                  bytesPerRow:width*4,space:CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo:CGBitmapInfo(rawValue:CGImageAlphaInfo.premultipliedLast.rawValue),
                                  provider:provider,decode:nil,shouldInterpolate:true,intent:.defaultIntent)
        else { throw CocoaError(.fileReadUnknown) }
        return image
    }
}

private struct WEPlot: View {
    let scan: WEScan
    let window: WEWindow
    let selection: Range<Int>
    let low:Double
    let high:Double
    static let split: CGFloat = 156
    private let mint = Color(red:0.32,green:1,blue:0.87)
    var body:some View {
        Canvas(opaque:true, rendersAsynchronously:true) { ctx,size in
            let width = size.width
            let top = Self.split
            let middle = (size.height+top)*0.5
            let amp = (size.height-top)*0.43
            ctx.fill(Path(CGRect(origin:.zero,size:size)), with:.color(Color(red:0.05,green:0.035,blue:0.095)))
            let dx = width/CGFloat(window.count)
            func x(_ i:Double)->CGFloat { CGFloat(i-window.origin)*dx }
            // Crop before drawing to avoid a huge offscreen texture at sample-level zoom.
            let px = Double(scan.heat.width)/Double(scan.n)
            let first = max(0,Int(floor(window.origin*px)))
            let last = max(first+1,Int(ceil((window.origin+window.count)*px)))
            let sub = CGRect(x:first,y:0,width:last-first,height:scan.heat.height)
            if let crop = scan.heat.cropping(to:sub) {
                let image = Image(decorative:crop,scale:1)
                let rect = CGRect(x:x(Double(first)/px),y:0,width:CGFloat(Double(crop.width)/px)*dx,height:top)
                var layer = ctx
                layer.clip(to:Path(CGRect(x:0,y:0,width:width,height:top)))
                layer.draw(image,in:rect)
            }
            var grid = Path()
            for i in 1..<8 {
                let xx = width*CGFloat(i)/8
                grid.move(to:CGPoint(x:xx,y:0));grid.addLine(to:CGPoint(x:xx,y:size.height))
            }
            for hz in [100.0,1000,10_000] where hz < scan.ceiling {
                let y = top*CGFloat(scan.norm(hz))
                grid.move(to:CGPoint(x:0,y:y));grid.addLine(to:CGPoint(x:width,y:y))
                let label = hz>=1000 ? "\(Int(hz/1000))k" : "100"
                ctx.draw(Text(label).font(.system(size:9,design:.monospaced)).foregroundColor(.white),at:CGPoint(x:6,y:y-7),anchor:.leading)
            }
            grid.move(to:CGPoint(x:0,y:middle));grid.addLine(to:CGPoint(x:width,y:middle))
            ctx.stroke(grid,with:.color(.white.opacity(0.18)),lineWidth:0.6)

            var wave = Path()
            if window.count < Double(width) {
                let firstSample = Int(window.origin)
                let lastSample = min(scan.n,Int(ceil(window.origin+window.count))+1)
                for f in firstSample..<lastSample {
                    let point = CGPoint(x:x(Double(f)),y:middle-amp*CGFloat(scan.samples[f]))
                    if f==firstSample { wave.move(to:point) } else { wave.addLine(to:point) }
                    if dx>6 {
                        ctx.fill(Path(ellipseIn:CGRect(x:point.x-2,y:point.y-2,width:4,height:4)),with:.color(mint))
                    }
                }
            } else {
                for i in 0..<Int(width) {
                    let a = Int(window.frame(Double(i)/Double(width)))
                    let b = Int(window.frame(Double(i+1)/Double(width)))
                    let p = scan.range(a,b)
                    wave.move(to:CGPoint(x:CGFloat(i),y:middle-amp*CGFloat(p.high)-0.5))
                    wave.addLine(to:CGPoint(x:CGFloat(i),y:middle-amp*CGFloat(p.low)+0.5))
                }
            }
            ctx.stroke(wave,with:.color(mint),lineWidth:1.1)
            let a = x(Double(selection.lowerBound)), b = x(Double(selection.upperBound))
            let y = top*CGFloat(scan.norm(high))
            let h = top*CGFloat(scan.norm(low))-y
            let rect = CGRect(x:a,y:y,width:max(1,b-a),height:max(1,h))
            ctx.fill(Path(rect),with:.color(mint.opacity(0.19)))
            ctx.stroke(Path(rect),with:.color(mint),lineWidth:1.4)
            let range = CGRect(x:a,y:top,width:max(1,b-a),height:size.height-top)
            ctx.fill(Path(range),with:.color(mint.opacity(0.17)))
            ctx.stroke(Path(range),with:.color(mint.opacity(0.8)),lineWidth:1)
        }
        .drawingGroup(opaque:true,colorMode:.nonLinear)
        .clipShape(RoundedRectangle(cornerRadius:19,style:.continuous))
    }
}

struct WaveEditor: View {
    let url: URL
    let onRepaint:(Double,Double,Double,Double)->Void
    @State private var scan:WEScan?
    @State private var failure:String?
    @State private var window=WEWindow(origin:0,count:1)
    @State private var selection=0..<1
    @State private var low=0.0
    @State private var high=24_000.0
    @State private var startWindow:WEWindow?
    @State private var panWindow:WEWindow?
    @State private var moving=false
    @State private var tap=0
    private let tint=Color(red:0.38,green:1,blue:0.87)

    init(url: URL, onRepaint: @escaping (Double,Double,Double,Double)->Void) {
        self.url=url; self.onRepaint=onRepaint
    }
    var body:some View {
        VStack(alignment:.leading,spacing:12) {
            if let scan {
                header(scan)
                GeometryReader { geo in
                    WEPlot(scan:scan,window:window,selection:selection,low:low,high:high)
                        .contentShape(Rectangle())
                        .gesture(drag(scan,width:max(1,geo.size.width)))
                        .simultaneousGesture(pinch(scan))
                        .onTapGesture(count:2) { window=WEWindow(origin:0,count:Double(scan.n)) }
                }.frame(height:242)
                actions(scan)
            } else if let failure {
                Text(failure).foregroundStyle(.pink)
            } else { ProgressView("Analyzing waveform…").tint(tint) }
        }
        .foregroundStyle(.white)
        .sensoryFeedback(.selection,trigger:tap)
        .task(id:url) {
            scan=nil;failure=nil
            let input=url
            let work=Task.detached(priority:.userInitiated){try WEScan.load(input)}
            do {
                let data=try await withTaskCancellationHandler(operation:{try await work.value},onCancel:{work.cancel()})
                try Task.checkCancellation()
                window=WEWindow(origin:0,count:Double(data.n))
                selection=0..<min(data.n,Int(data.rate*6));low=0;high=data.ceiling
                scan=data
            } catch { if !Task.isCancelled {failure=error.localizedDescription} }
        }
    }
    private func header(_ s:WEScan)->some View {
        HStack {
            VStack(alignment:.leading,spacing:4) {
                Text("SPECTRAL CUT").font(.system(size:11,weight:.bold,design:.monospaced)).tracking(1.4).foregroundStyle(tint)
                Text(String(format:"%.5f – %.5f s",Double(selection.lowerBound)/s.rate,Double(selection.upperBound)/s.rate)).font(.system(size:12,design:.monospaced))
            }
            Spacer()
            Text(window.count<64 ? "\(Int(window.count)) samples" : String(format:"%.1f×",Double(s.n)/window.count))
                .font(.system(size:12,weight:.semibold,design:.monospaced)).foregroundStyle(tint)
        }
    }
    private func actions(_ s:WEScan)->some View {
        VStack(alignment:.leading,spacing:10) {
            Text(String(format:"%.0f – %.0f Hz    ·    %d frames",low,high,selection.count))
                .font(.system(size:11,design:.monospaced)).foregroundStyle(.white.opacity(0.8))
            HStack(spacing:8) {
                Button { moving.toggle();tap+=1 } label: {
                    Image(systemName:moving ? "hand.draw.fill":"selection.pin.in.out")
                        .frame(width:44,height:44).background(moving ? tint.opacity(0.3):.white.opacity(0.1),in:Circle())
                }.accessibilityLabel(moving ? "Switch to selection":"Switch to pan")
                Button { low=0;high=s.ceiling;tap+=1 } label: {
                    Image(systemName:"waveform").frame(width:44,height:44).background(.white.opacity(0.1),in:Circle())
                }.accessibilityLabel("Full frequency band")
                Button {
                    tap+=1
                    onRepaint(Double(selection.lowerBound)/s.rate,Double(selection.upperBound)/s.rate,low,high)
                } label: {
                    Label("Repaint",systemImage:"wand.and.stars")
                        .font(.system(size:15,weight:.semibold)).frame(maxWidth:.infinity,minHeight:44)
                        .background(tint,in:Capsule()).foregroundStyle(.black)
                }
            }.buttonStyle(.plain)
            Text((s.truncated ? "First 90 s. " : "")+(moving ? "Drag to pan. Pinch to zoom." : "Draw a region above or select time below. Pinch to zoom. Double tap to fit."))
                .font(.caption).foregroundStyle(.white.opacity(0.63))
        }
    }
    private func drag(_ scan:WEScan,width:CGFloat)->some Gesture {
        DragGesture(minimumDistance:2).onChanged { g in
            guard startWindow == nil else { return }
            if moving {
                let base=panWindow ?? window
                panWindow=base
                let delta=Double(g.translation.width/width)*base.count
                window=WEWindow(origin:base.origin-delta,count:base.count).clamped(scan.n)
                return
            }
            let a=window.frame(Double(g.startLocation.x/width))
            let b=window.frame(Double(g.location.x/width))
            let left=min(scan.n-1,Int(floor(min(a,b))))
            let right=min(scan.n,max(left+1,Int(ceil(max(a,b)))))
            selection=left..<right
            if g.startLocation.y < WEPlot.split && abs(g.translation.height)>3 {
                let f=WEScan.hz(Double(g.startLocation.y/WEPlot.split),scan.ceiling)
                let h=WEScan.hz(Double(g.location.y/WEPlot.split),scan.ceiling)
                low=min(scan.ceiling-1,min(f,h));high=min(scan.ceiling,max(low+1,max(f,h)))
            }
        }.onEnded { _ in panWindow=nil;tap+=1 }
    }
    private func pinch(_ scan:WEScan)->some Gesture {
        MagnifyGesture().onChanged { g in
            let base=startWindow ?? window
            startWindow=base
            let anchor=Double(g.startAnchor.x)
            let span=min(Double(scan.n),max(1,base.count/max(0.001,Double(g.magnification))))
            window=WEWindow(origin:base.frame(anchor)-anchor*span,count:span).clamped(scan.n)
        }.onEnded { _ in startWindow=nil;panWindow=nil }
    }
}
#endif
