#if os(iOS)
import Foundation
import SwiftUI
import UIKit
import QuartzCore
import CoreHaptics
@preconcurrency import Metal
import MetalKit

// x grows left-to-right; y grows upwards. No UI work runs in the audio callback.
struct FluidPad: View {
    let device: StudioDevice
    @Binding var x: Double
    @Binding var y: Double
    var sampleRate: Double
    init(device: StudioDevice, x: Binding<Double>, y: Binding<Double>, sampleRate: Double = 48_000) {
        self.device = device
        _x = x
        _y = y
        self.sampleRate = sampleRate
    }

    var body: some View {
        MetalPadSurface(source: device, x: $x, y: $y, rate: sampleRate)
            .id(ObjectIdentifier(device))
            .overlay(alignment: .top) {
                HStack {
                    Text("MORPH").tracking(2.3)
                    Spacer()
                    Text(String(format: "X %02d   Y %02d", Int(x*100), Int(y*100)))
                }
                .font(.system(size: 11,weight: .semibold,design: .monospaced))
                .padding(.horizontal,20).padding(.top,12)
                .foregroundStyle(.white.opacity(0.87))
                .allowsHitTesting(false)
            }
            .overlay(alignment: .bottom) {
                HStack {
                    ForEach(["20","100","500","2K","10K","20K Hz"],id: \.self) { label in
                        if label != "20" { Spacer() }
                        Text(label)
                    }
                }
                .font(.system(size: 9,weight:.medium,design:.monospaced))
                .foregroundStyle(.white.opacity(0.58))
                .padding(.horizontal,16).padding(.bottom,5)
                .allowsHitTesting(false)
            }
            .clipShape(RoundedRectangle(cornerRadius: 28,style:.continuous))
    }
}

private struct MetalPadSurface: UIViewRepresentable {
    let source: StudioDevice
    @Binding var x: Double
    @Binding var y: Double
    let rate: Double
    func makeUIView(context: Context) -> FluidDisplay {
        let display = FluidDisplay(frame:.zero,device:MTLCreateSystemDefaultDevice())
        display.start(source:source,rate:rate)
        return display
    }
    func updateUIView(_ view: FluidDisplay,context: Context) {
        let xBinding = $x, yBinding = $y
        view.change = { sample in
            xBinding.wrappedValue = Double(sample.x)
            yBinding.wrappedValue = Double(sample.y)
        }
        view.updateExternal(Float(x),Float(y))
    }
    static func dismantleUIView(_ view: FluidDisplay, coordinator: ()) { view.shutdown() }
}

// Only the spectrum queue calls the analyzer. Its CPU mailbox has no dependency
// on audio-device timing. A missed try-lock costs a visual update, never audio.
private nonisolated final class FFTReader: @unchecked Sendable {
    static let sampleCount = 1025+2048
    let source: StudioDevice
    private let analyzer: OpaquePointer
    private let scratch: UnsafeMutablePointer<Float>
    private let shared: UnsafeMutablePointer<Float>
    private let lock = NSLock()
    private var finalSample: UInt64 = 0
    private let timer: DispatchSourceTimer
    private let queue = DispatchQueue(label:"com.mixer.spectrum",qos:.userInitiated)
    init?(_ source: StudioDevice) {
        guard let ptr = sc_analyzer_create() else {return nil}
        scratch = .allocate(capacity:Self.sampleCount)
        shared = .allocate(capacity:Self.sampleCount)
        self.source = source
        analyzer = ptr
        timer = DispatchSource.makeTimerSource(queue:queue)
        shared.initialize(repeating:0,count:Self.sampleCount)
        timer.schedule(deadline:.now(),repeating:.milliseconds(4),leeway:.milliseconds(1))
        timer.setEventHandler { [weak self] in self?.poll() }
        timer.resume()
    }
    private func poll(){
        var end: UInt64 = 0
        for _ in 0..<16 {
            if sc_spectrum(source.ptr,analyzer,scratch,scratch.advanced(by:1025),&end) != 1 { break }
            lock.lock()
            shared.update(from:scratch,count:Self.sampleCount)
            finalSample = end
            lock.unlock()
        }
    }
    func copy(to dest: UnsafeMutablePointer<Float>) -> UInt64? {
        guard lock.try() else { return nil }
        defer {lock.unlock()}
        dest.update(from:shared,count:Self.sampleCount)
        return finalSample
    }
    func stop(){ timer.cancel() }
    deinit {
        timer.cancel()
        sc_analyzer_destroy(analyzer)
        scratch.deallocate()
        shared.deallocate()
    }
}

private enum FluidFailure: Error { case metal, shaders, resources }

private nonisolated final class FluidGPU: @unchecked Sendable {
    let commandQueue: MTLCommandQueue
    let step, spectrum: MTLComputePipelineState
    let fill, ridges, sparks: MTLRenderPipelineState
    let pressure: [MTLTexture]
    let rows: MTLTexture
    let slots: [MTLBuffer]
    let available = [DispatchSemaphore(value:1),DispatchSemaphore(value:1),DispatchSemaphore(value:1)]
    init(device: MTLDevice) throws {
        guard let queue = device.makeCommandQueue() else { throw FluidFailure.metal }
        commandQueue = queue
        let library: MTLLibrary
        if let file = Bundle.main.url(forResource:"Fluid",withExtension:"metal") {
            library = try device.makeLibrary(source:String(contentsOf:file,encoding:.utf8), options:nil)
        } else if let prebuilt = device.makeDefaultLibrary() { library = prebuilt }
        else {throw FluidFailure.shaders}
        func fn(_ name: String) throws -> MTLFunction {
            guard let function = library.makeFunction(name:name) else {throw FluidFailure.shaders}
            return function
        }
        func pipeline(_ a: String,_ b: String,_ blend: Bool) throws -> MTLRenderPipelineState {
            let d = MTLRenderPipelineDescriptor()
            d.vertexFunction = try fn(a)
            d.fragmentFunction = try fn(b)
            let component = d.colorAttachments[0]!
            component.pixelFormat = .bgra8Unorm
            component.isBlendingEnabled = blend
            component.sourceRGBBlendFactor = .sourceAlpha
            component.destinationRGBBlendFactor = .oneMinusSourceAlpha
            component.sourceAlphaBlendFactor = .one
            component.destinationAlphaBlendFactor = .oneMinusSourceAlpha
            return try device.makeRenderPipelineState(descriptor:d)
        }
        func texture(_ format: MTLPixelFormat,_ width:Int,_ height:Int) throws -> MTLTexture {
            let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat:format,width:width,height:height,mipmapped:false)
            d.storageMode = .shared
            d.usage = [.shaderRead,.shaderWrite]
            guard let tex = device.makeTexture(descriptor:d) else {throw FluidFailure.resources}
            let stride = width*(format == .rg16Float ? 4 : 2)
            let start = [UInt8](repeating:0,count:stride*height)
            start.withUnsafeBytes { bytes in
                tex.replace(region:MTLRegionMake2D(0,0,width,height),mipmapLevel:0,withBytes:bytes.baseAddress!,bytesPerRow:stride)
            }
            return tex
        }
        step = try device.makeComputePipelineState(function:fn("pressureStep"))
        spectrum = try device.makeComputePipelineState(function:fn("frequencyRow"))
        fill = try pipeline("fillFrame","liquid",false)
        ridges = try pipeline("mountain","contour",true)
        sparks = try pipeline("particle","glow",true)
        pressure = [try texture(.rg16Float,192,160),try texture(.rg16Float,192,160)]
        rows = try texture(.r16Float,256,80)
        slots = try (0..<3).map { _ in
            guard let buf = device.makeBuffer(length:FFTReader.sampleCount*4,options:.storageModeShared)
            else {throw FluidFailure.resources}
            memset(buf.contents(),0,buf.length)
            return buf
        }
    }
}

private final class MagneticFeedback {
    private var engine: CHHapticEngine?
    private var last = -1.0
    private var cell = SIMD2<Int32>(-1,-1)
    private var player: CHHapticPatternPlayer?
    func start() {
        guard CHHapticEngine.capabilitiesForHardware().supportsHaptics else { return }
        do {
            if engine == nil {
                let value = try CHHapticEngine()
                value.playsHapticsOnly = true
                value.isAutoShutdownEnabled = true
                engine = value
            }
            try engine?.start()
        } catch { engine = nil }
    }
    func crossing(_ point:SIMD2<Float>,speed:Float,time:Double) {
        let index = SIMD2<Int32>(Int32((point.x*8).rounded()),Int32((point.y*8).rounded()))
        guard index != cell, time-last>0.036, let engine else { return }
        last = time
        cell = index
        let power = min(1,max(0,speed/3))
        let event = CHHapticEvent(eventType:.hapticTransient,parameters:[
            .init(parameterID:.hapticIntensity,value:0.17+0.66*power),
            .init(parameterID:.hapticSharpness,value:0.34+0.57*power)
        ],relativeTime:0)
        do {
            let pattern = try CHHapticPattern(events:[event],parameters:[])
            player = try engine.makePlayer(with:pattern)
            try player?.start(atTime:CHHapticTimeImmediate)
        } catch { self.engine = nil }
    }
    func stop(){engine?.stop(completionHandler:nil); engine = nil}
}

private final class FluidDisplay: MTKView, @preconcurrency MTKViewDelegate {
    var change: ((SIMD2<Float>)->Void)?
    private var reader: FFTReader?
    private var gpu: FluidGPU?
    private var pipelineTask: Task<Void,Never>?
    private let haptics = MagneticFeedback()
    private var active = false
    private var orbCenter = SIMD2<Float>(repeating:0.5)
    private var target = SIMD2<Float>(repeating:0.5)
    private var velocity = SIMD2<Float>.zero
    private var previousTouch = SIMD2<Float>.zero
    private var previousTime = 0.0
    private var previousDraw = 0.0
    private var binHz: Float = 48_000/2048
    private var energy = SIMD3<Float>.zero
    private var sampleIndex: UInt64 = 0
    private var lastData = 0.0
    private var ridges = 0, latestRow = 0, phase = 0, slot = 0
    private var trail = Array(repeating:SIMD4<Float>(0,0,-10,0),count:64)
    private var trailHead = 0
    private let epoch = CACurrentMediaTime()
    private var moveSpeed:Float = 0
    private var cursor:SIMD2<Float> { SIMD2<Float>(0.08+orbCenter.x*0.84,0.64-orbCenter.y*0.50) }

    func start(source:StudioDevice,rate:Double) {
        isPaused = true
        colorPixelFormat = .bgra8Unorm
        framebufferOnly = true
        preferredFramesPerSecond = 120
        clearColor = MTLClearColorMake(0.015,0.02,0.05,1)
        backgroundColor = UIColor(white:0.04,alpha:1)
        isAccessibilityElement = true
        accessibilityLabel = "Morph pad"
        accessibilityTraits = .adjustable
        accessibilityCustomActions = [
            UIAccessibilityCustomAction(name:"Raise Y",target:self,selector:#selector(raiseY)),
            UIAccessibilityCustomAction(name:"Lower Y",target:self,selector:#selector(lowerY))
        ]
        binHz = Float(rate/2048)
        guard let device,let analyzer = FFTReader(source) else {fail("Metal or spectrum analyzer unavailable");return}
        reader = analyzer
        delegate = self
        pipelineTask = Task { [weak self] in
            do {
                let prepared = try await Task.detached(priority:.userInitiated) {try FluidGPU(device:device)}.value
                guard !Task.isCancelled,let self else {return}
                self.gpu = prepared
                self.isPaused = self.window == nil
            } catch {self?.fail(error.localizedDescription)}
        }
    }
    override func didMoveToWindow(){
        super.didMoveToWindow()
        preferredFramesPerSecond = min(120,window?.windowScene?.screen.maximumFramesPerSecond ?? 60)
        isPaused = window == nil || gpu == nil
    }
    private func fail(_ message:String){
        let label = UILabel(frame:bounds.insetBy(dx:20,dy:20))
        label.numberOfLines = 0
        label.textColor = .white
        label.font = .preferredFont(forTextStyle:.caption1)
        label.text = message
        label.autoresizingMask = [.flexibleWidth,.flexibleHeight]
        addSubview(label)
    }
    func shutdown(){
        isPaused = true
        pipelineTask?.cancel()
        reader?.stop()
        reader=nil
        change=nil
        delegate=nil
        haptics.stop()
    }
    func updateExternal(_ x:Float,_ y:Float){
        if !active {target=SIMD2<Float>(max(0,min(x,1)),max(0,min(y,1)))}
        accessibilityValue=String(format:"X %.0f percent, Y %.0f percent",x*100,y*100)
    }
    private func shift(_ dx:Float,_ dy:Float) {
        updateExternal(target.x+dx,target.y+dy)
        change?(target)
    }
    override func accessibilityIncrement(){ shift(0.05,0) }
    override func accessibilityDecrement(){ shift(-0.05,0) }
    @objc private func raiseY()->Bool {shift(0,0.05);return true}
    @objc private func lowerY()->Bool {shift(0,-0.05);return true}
    private func touch(_ input:UITouch,first:Bool){
        let loc=input.location(in:self)
        let x=Float(loc.x/max(1,bounds.width)),y=Float(loc.y/max(1,bounds.height))
        let position=SIMD2<Float>(max(0,min(1,(x-0.08)/0.84)),max(0,min(1,(0.64-y)/0.50)))
        let now=input.timestamp
        let delta=position-previousTouch
        moveSpeed=first ? 0 : min(6,sqrt(delta.x*delta.x+delta.y*delta.y)/Float(max(0.002,now-previousTime)))
        previousTime=now
        previousTouch=position
        // Soft detents. Slow drags gravitate towards eighths, fast drags pass freely.
        let detent=SIMD2<Float>((position.x*8).rounded()/8,(position.y*8).rounded()/8)
        let diff=detent-position
        let pull=0.82/(1+moveSpeed*3)
        target=position+SIMD2<Float>(diff.x*exp(-diff.x*diff.x*1600),diff.y*exp(-diff.y*diff.y*1600))*pull
        haptics.crossing(position,speed:moveSpeed,time:now)
        change?(target)
    }
    override func touchesBegan(_ touches:Set<UITouch>,with event:UIEvent?){
        if let t=touches.first {active=true;haptics.start();touch(t,first:true)}
    }
    override func touchesMoved(_ touches:Set<UITouch>,with event:UIEvent?){
        if let t=touches.first {touch(t,first:false)}
    }
    override func touchesEnded(_ touches:Set<UITouch>,with event:UIEvent?){
        if let t=touches.first {touch(t,first:false)}
        active=false
    }
    override func touchesCancelled(_ touches:Set<UITouch>,with event:UIEvent?){active=false}
    func mtkView(_ view:MTKView,drawableSizeWillChange size:CGSize){}
    private func band(_ ptr:UnsafePointer<Float>,_ low:Float,_ high:Float)->Float{
        let first=max(1,min(1024,Int(ceil(low/binHz))))
        let end=max(first,min(1024,Int(floor(high/binHz))))
        var energy:Float=0
        for i in first...end {energy+=ptr[i]*ptr[i]}
        // Periodic Hann: sum of squared amplitudes / 1.5 for a bin-aligned sine.
        return max(0,min(1,(10*log10(max(1e-10,energy/1.5))+65)/65))
    }
    func draw(in view:MTKView){
        guard let gpu,let reader,drawableSize.width>0,drawableSize.height>0 else {return}
        let gate=gpu.available[slot]
        guard gate.wait(timeout:.now()) == .success else {return}
        var submitted=false
        defer { if !submitted {gate.signal()} }
        guard let descriptor=currentRenderPassDescriptor,let drawable=currentDrawable,
              let command=gpu.commandQueue.makeCommandBuffer(),let kernel=command.makeComputeCommandEncoder() else {return}
        let now=CACurrentMediaTime()
        let dt=Float(min(1.0/30,max(0.001,now-previousDraw)))
        previousDraw=now
        let age=Float(now-epoch)
        let reduced=UIAccessibility.isReduceMotionEnabled
        // Stable semi-implicit spring, at most 4.2 ms per integration step.
        let count=max(1,Int(ceil(dt*240)))
        let h=dt/Float(count)
        for _ in 0..<count {
            velocity+=((target-orbCenter)*1720-velocity*62)*h
            orbCenter+=velocity*h
        }
        if reduced {orbCenter=target;velocity = .zero}
        if active && !reduced {
            trail[trailHead]=SIMD4<Float>(cursor.x,cursor.y,age,min(1,moveSpeed/3))
            trailHead=(trailHead+1)%trail.count
        }
        let data=gpu.slots[slot]
        let values=data.contents().assumingMemoryBound(to:Float.self)
        var fresh=false
        if let end=reader.copy(to:values),end != sampleIndex {
            sampleIndex=end
            lastData=now
            fresh=true
            latestRow=(latestRow+1)%gpu.rows.height
            ridges=min(ridges+1,gpu.rows.height)
        }
        if now-lastData>0.12 {memset(values,0,data.length)}
        let bands=SIMD3<Float>(band(values,20,60),band(values,200,3000),band(values,6000,19000))
        for i in 0..<3 {
            let tau:Float = bands[i]>energy[i] ? 0.015:0.19
            energy[i]+=(bands[i]-energy[i])*(1-exp(-dt/tau))
        }
        let params:[SIMD4<Float>]=[
            SIMD4(energy.x,energy.y,energy.z,reduced ? 0:age),
            SIMD4(cursor.x,cursor.y,velocity.x*0.84,-velocity.y*0.5),
            SIMD4(Float(latestRow),Float(ridges),binHz,dt*60),
            SIMD4(Float(drawableSize.width),Float(drawableSize.height),active ? 1:0,reduced ? 0:1)
        ]
        let next=1-phase
        kernel.setComputePipelineState(gpu.step)
        kernel.setTexture(gpu.pressure[phase],index:0)
        kernel.setTexture(gpu.pressure[next],index:1)
        params.withUnsafeBytes { kernel.setBytes($0.baseAddress!,length:$0.count,index:0) }
        kernel.dispatchThreads(MTLSize(width:192,height:160,depth:1),threadsPerThreadgroup:MTLSize(width:16,height:8,depth:1))
        if fresh {
            kernel.setComputePipelineState(gpu.spectrum)
            kernel.setBuffer(data,offset:0,index:0)
            params.withUnsafeBytes {kernel.setBytes($0.baseAddress!,length:$0.count,index:1)}
            kernel.setTexture(gpu.rows,index:0)
            kernel.dispatchThreads(MTLSize(width:256,height:1,depth:1),threadsPerThreadgroup:MTLSize(width:64,height:1,depth:1))
        }
        kernel.endEncoding()
        guard let render=command.makeRenderCommandEncoder(descriptor:descriptor) else {return}
        render.setRenderPipelineState(gpu.fill)
        render.setFragmentTexture(gpu.pressure[next],index:0)
        render.setFragmentBuffer(data,offset:0,index:1)
        params.withUnsafeBytes {
            render.setFragmentBytes($0.baseAddress!,length:$0.count,index:0)
            render.setVertexBytes($0.baseAddress!,length:$0.count,index:0)
            render.setVertexBytes($0.baseAddress!,length:$0.count,index:1)
        }
        render.drawPrimitives(type:.triangle,vertexStart:0,vertexCount:3)
        if ridges>0 {
            render.setRenderPipelineState(gpu.ridges)
            render.setVertexTexture(gpu.rows,index:0)
            render.drawPrimitives(type:.lineStrip,vertexStart:0,vertexCount:gpu.rows.width,instanceCount:ridges)
        }
        if !reduced {
            render.setRenderPipelineState(gpu.sparks)
            trail.withUnsafeBytes {render.setVertexBytes($0.baseAddress!,length:$0.count,index:0)}
            render.drawPrimitives(type:.point,vertexStart:0,vertexCount:trail.count*3)
        }
        render.endEncoding()
        command.addCompletedHandler {_ in gate.signal()}
        command.present(drawable)
        phase=next
        slot=(slot+1)%gpu.slots.count
        submitted=true
        command.commit()
    }
}
#endif
