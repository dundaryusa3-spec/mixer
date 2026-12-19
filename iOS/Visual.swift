#if os(iOS)
import Foundation
import SwiftUI
import UIKit
#if canImport(UIKit.UIGestureRecognizerSubclass)
import UIKit.UIGestureRecognizerSubclass
#endif
import QuartzCore
import CoreHaptics
@preconcurrency import Metal
import MetalKit

private func unitValue(_ value: Double) -> Float {
    value.isFinite ? Float(max(0, min(1, value))) : 0.5
}

// x grows right, y grows up. Z is the most recent drag intensity.
struct FluidPad: View {
    @Environment(\.colorScheme) private var scheme
    @AppStorage("mixer.rage.max") private var rageMax = false
    let device: StudioDevice
    @Binding var x: Double
    @Binding var y: Double
    @Binding var z: Double
    @Binding var width: Double
    let rage, appearance, playback: Bool
    let sampleRate: Double
    let playerSource: (() -> [Float])?
    init(device: StudioDevice, x: Binding<Double>, y: Binding<Double>,
         z: Binding<Double> = .constant(0.5), width: Binding<Double> = .constant(0.5),
         rage: Bool = false, appearance: Bool = false, playback: Bool = false,
         sampleRate: Double = 48_000, playerSource: (() -> [Float])? = nil) {
        self.device = device
        _x = x
        _y = y
        _z = z
        _width = width
        self.rage = rage
        self.appearance = appearance
        self.playback = playback
        self.sampleRate = sampleRate
        self.playerSource = playerSource
    }

    private var coordinates: SIMD4<Float> {
        SIMD4(unitValue(x),unitValue(y),unitValue(z),unitValue(width))
    }
    private var readout: String {
        String(format: "X %02d  Y %02d  Z %02d  W %02d",
               Int((unitValue(x)*100).rounded()), Int((unitValue(y)*100).rounded()),
               Int((unitValue(z)*100).rounded()), Int((unitValue(width)*100).rounded()))
    }

    var body: some View {
        MetalPadSurface(source: device, links: PadLinks(x:$x,y:$y,z:$z,width:$width),
                        value:coordinates, rage:rage, appearance:appearance, playback:playback, rate:sampleRate, playerSource:playerSource, light:scheme == .light, rageMax:rageMax)
            .id(ObjectIdentifier(device))
            .background { MixerMist(warmth: Double(unitValue(x))) }
            .animation(.easeInOut(duration:0.95),value:rage)
            .animation(.easeInOut(duration:0.95),value:rageMax)
            .overlay(alignment: .top) {
                HStack(spacing:7) {
                    Image(systemName:playback ? "play.fill" : (rage ? "flame.fill" : "waveform"))
                        .foregroundStyle(rage ? Color(red:1,green:0.26,blue:0.19) : Color.primary)
                    Text(rageMax && rage ? "RAGE MAX" : rage ? "RAGE" : "MORPH").tracking(1.8).contentTransition(.opacity)
                    Spacer(minLength:4)
                    Text(verbatim:readout)
                }
                .font(.system(size:11,weight:.semibold,design:.monospaced))
                .lineLimit(1).minimumScaleFactor(0.72)
                .padding(.horizontal,18).padding(.top,12)
                .foregroundStyle(Color.primary.opacity(0.92))
                .allowsHitTesting(false)
                .accessibilityHidden(true)
            }
            .overlay(alignment: .bottom) {
                HStack {
                    ForEach(["20","100","500","2K","10K","20K Hz"],id: \.self) { label in
                        if label != "20" { Spacer() }
                        Text(label)
                    }
                }
                .font(.system(size: 9,weight:.medium,design:.monospaced))
                .foregroundStyle(Color.primary.opacity(0.66))
                .padding(.horizontal,16).padding(.bottom,5)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
            }
            .clipShape(RoundedRectangle(cornerRadius: 28,style:.continuous))
    }
}

private struct PadLinks {
    let x,y,z,width: Binding<Double>
    func publish(_ value: SIMD4<Float>) {
        if abs(x.wrappedValue-Double(value.x)) > 0.000001 { x.wrappedValue = Double(value.x) }
        if abs(y.wrappedValue-Double(value.y)) > 0.000001 { y.wrappedValue = Double(value.y) }
        if abs(z.wrappedValue-Double(value.z)) > 0.000001 { z.wrappedValue = Double(value.z) }
        if abs(width.wrappedValue-Double(value.w)) > 0.000001 { width.wrappedValue = Double(value.w) }
    }
}

private struct MetalPadSurface: UIViewRepresentable {
    let source: StudioDevice
    let links: PadLinks
    let value: SIMD4<Float>
    let rage,appearance,playback: Bool
    let rate: Double
    let playerSource: (() -> [Float])?
    let light: Bool
    let rageMax: Bool
    func makeUIView(context: Context) -> FluidDisplay {
        let display = FluidDisplay(frame:.zero,device:MTLCreateSystemDefaultDevice())
        display.playerSource = playerSource
        display.start(source:source,rate:rate)
        return display
    }
    func updateUIView(_ view: FluidDisplay,context: Context) {
        view.light = light
        view.rageMax = rageMax
        view.updateExternal(links,value:value,rage:rage,appearance:appearance,playback:playback)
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

// Claim the playing surface before the containing scroll view begins a pan.
// Finger identity stays fixed even if UIKit delivers the touch set in another order.
private final class PadGesture: UIGestureRecognizer {
    private var first: UITouch?
    private var second: UITouch?
    private var surface: FluidDisplay? { view as? FluidDisplay }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        guard let surface else { state = .failed; return }
        let initial = first == nil
        for finger in touches {
            if first == nil {
                let y = finger.location(in:surface).y / max(surface.bounds.height,1)
                guard y >= 0.085, y <= 0.70 else { state = .failed; return }
                first = finger
            } else if second == nil {
                second = finger
            } else {
                ignore(finger,for:event)
            }
        }
        guard let first else { return }
        state = initial ? .began : .changed
        surface.anchor(first,second,initial:initial)
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent) {
        guard let first else { return }
        state = .changed
        surface?.move(first,second,now:event.timestamp)
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) {
        if let second, touches.contains(second) { self.second = nil }
        if let first, touches.contains(first) { self.first = second; second = nil }
        if let first {
            surface?.anchor(first,second,initial:false)
            state = .changed
        } else {
            surface?.lift()
            state = .ended
        }
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent) {
        surface?.lift()
        state = .cancelled
    }
    override func reset() {
        super.reset()
        first = nil
        second = nil
        surface?.lift()
    }
}

private struct FluidUniforms {
    var band,pad,history,screen,morph,theme: SIMD4<Float>
}

private final class FluidDisplay: MTKView, @preconcurrency MTKViewDelegate {
    var playerSource: (() -> [Float])?
    var light = false
    var rageMax = false
    private var links: PadLinks?
    private let padGesture = PadGesture(target:nil,action:nil)
    private var rage = false, appearance = false, playback = false
    private var intensity: Float = 0.5
    private var stereo: Float = 0.5
    private var relativeOffset = SIMD2<Float>.zero
    private var pinchOrigin: Float = 0
    private var pinchWidth: Float = 0.5
    private var pinchCell: Int = 0
    private var firstUpdate = true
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
    private var modeTween = MixerModeTween()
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
        autoResizeDrawable = false
        preferredFramesPerSecond = 120
        clearColor = MTLClearColorMake(0,0,0,0)
        backgroundColor = .clear
        isOpaque = false
        layer.isOpaque = false
        isAccessibilityElement = true
        isMultipleTouchEnabled = true
        addGestureRecognizer(padGesture)
        accessibilityLabel = "Morph pad"
        accessibilityTraits = .adjustable
        accessibilityCustomActions = [
            UIAccessibilityCustomAction(name:"Raise Y",target:self,selector:#selector(raiseY)),
            UIAccessibilityCustomAction(name:"Lower Y",target:self,selector:#selector(lowerY)),
            UIAccessibilityCustomAction(name:"Raise Z",target:self,selector:#selector(raiseZ)),
            UIAccessibilityCustomAction(name:"Lower Z",target:self,selector:#selector(lowerZ)),
            UIAccessibilityCustomAction(name:"Wider",target:self,selector:#selector(wider)),
            UIAccessibilityCustomAction(name:"Narrower",target:self,selector:#selector(narrower))
        ]
        binHz = rate.isFinite && (8_000...384_000).contains(rate) ? Float(rate/2048) : 48_000/2048
        guard let device else {fail("Metal unavailable");return}
        if playerSource == nil {
            guard let analyzer = FFTReader(source) else {fail("Spectrum analyzer unavailable");return}
            reader = analyzer
        }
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
    override func layoutSubviews() {
        super.layoutSubviews()
        let scale = min(1.25, 720 / max(1,max(bounds.width,bounds.height)))
        let pixels = CGSize(width:max(1,(bounds.width*scale).rounded()),height:max(1,(bounds.height*scale).rounded()))
        if drawableSize != pixels { drawableSize = pixels }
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
        links=nil
        padGesture.isEnabled = false
        delegate=nil
        haptics.stop()
    }
    func updateExternal(_ links:PadLinks,value:SIMD4<Float>,rage:Bool,appearance:Bool,playback:Bool) {
        self.links = links
        self.rage = rage
        self.appearance = appearance
        if playback != self.playback {
            self.playback = playback
            padGesture.isEnabled = !playback
            lift()
            accessibilityTraits = playback ? .updatesFrequently : .adjustable
        }
        guard !active else { return }
        target = SIMD2(value.x,value.y)
        intensity = value.z
        stereo = value.w
        if firstUpdate || playback { orbCenter = target; velocity = .zero }
        firstUpdate = false
    }

    override var accessibilityValue:String? {
        get {
            String(format:"X %.0f percent, Y %.0f percent, Z %.0f percent, width %.0f percent",
                   target.x*100,target.y*100,intensity*100,stereo*100)
        }
        set { super.accessibilityValue = newValue }
    }

    private func publish() {
        guard !playback else { return }
        links?.publish(SIMD4(target.x,target.y,intensity,stereo))
    }
    @discardableResult private func shift(_ axis:Int,_ by:Float)->Bool {
        guard !playback, !active else { return false }
        var value = SIMD4(target.x,target.y,intensity,stereo)
        value[axis] = max(0,min(1,value[axis]+by))
        target = SIMD2(value.x,value.y)
        intensity = value.z
        stereo = value.w
        publish()
        return true
    }
    override func accessibilityIncrement(){ shift(0,0.05) }
    override func accessibilityDecrement(){ shift(0,-0.05) }
    @objc private func raiseY()->Bool { shift(1,0.05) }
    @objc private func lowerY()->Bool { shift(1,-0.05) }
    @objc private func raiseZ()->Bool { shift(2,0.05) }
    @objc private func lowerZ()->Bool { shift(2,-0.05) }
    @objc private func wider()->Bool { shift(3,0.05) }
    @objc private func narrower()->Bool { shift(3,-0.05) }

    private func measure(_ first:UITouch,_ second:UITouch?) -> (point:SIMD2<Float>,span:Float) {
        let a = first.location(in:self), b = second?.location(in:self) ?? a
        let width = max(1,bounds.width), height = max(1,bounds.height)
        let x = Float((a.x+b.x)/(2*width)), y = Float((a.y+b.y)/(2*height))
        let point = SIMD2<Float>((x-0.08)/0.84,(0.64-y)/0.50)
        let span = Float(hypot(a.x-b.x,a.y-b.y)/(min(width,height)*0.65))
        return (point,span)
    }
    func anchor(_ first:UITouch,_ second:UITouch?,initial:Bool) {
        guard !playback else { return }
        let sample = measure(first,second)
        active = true
        if initial { haptics.start() }
        // Rebase on each change of finger count to avoid centroid jumps.
        relativeOffset = initial && second == nil ? .zero : target-sample.point
        previousTouch = sample.point
        previousTime = max(first.timestamp,second?.timestamp ?? 0)
        pinchOrigin = sample.span
        pinchWidth = stereo
        pinchCell = Int((stereo*8).rounded())
        moveSpeed = 0
        if initial && second == nil { move(first,nil,now:first.timestamp) }
    }
    func move(_ first:UITouch,_ second:UITouch?,now:TimeInterval) {
        guard active, !playback else { return }
        let sample = measure(first,second)
        let location = sample.point+relativeOffset
        let position = SIMD2<Float>(max(0,min(1,location.x)),max(0,min(1,location.y)))
        let delta = sample.point-previousTouch
        let elapsed = Float(max(0.002,now-previousTime))
        let distance = sqrt(delta.x*delta.x+delta.y*delta.y)
        if distance > 0.0001 {
            moveSpeed = min(6,distance/elapsed)
            let blend = 1-exp(-elapsed/(moveSpeed > intensity*3 ? 0.019 : 0.058))
            intensity += (min(1,moveSpeed/3)-intensity)*blend
        }
        previousTime = now
        previousTouch = sample.point
        if second != nil {
            stereo = min(1,max(0,pinchWidth+sample.span-pinchOrigin))
            let cell = Int((stereo*8).rounded())
            if cell != pinchCell {
                haptics.crossing(SIMD2<Float>(stereo,-1),speed:moveSpeed,time:now)
                pinchCell = cell
            }
            target = position
        } else {
            let detent = SIMD2<Float>((position.x*8).rounded()/8,(position.y*8).rounded()/8)
            let diff = detent-position
            let pull = 0.82/(1+moveSpeed*3)
            target = position+SIMD2<Float>(diff.x*exp(-diff.x*diff.x*1600),diff.y*exp(-diff.y*diff.y*1600))*pull
            haptics.crossing(position,speed:moveSpeed,time:now)
        }
        publish()
    }
    func lift() {
        active = false
        moveSpeed = 0
    }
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
        guard let gpu,drawableSize.width>0,drawableSize.height>0 else {return}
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
        if (active || playback) && !reduced {
            trail[trailHead]=SIMD4<Float>(cursor.x,cursor.y,age,intensity)
            trailHead=(trailHead+1)%trail.count
        }
        let data=gpu.slots[slot]
        let values=data.contents().assumingMemoryBound(to:Float.self)
        var fresh=false
        if let end=reader?.copy(to:values),end != sampleIndex {
            sampleIndex=end
            lastData=now
            fresh=true
            latestRow=(latestRow+1)%gpu.rows.height
            ridges=min(ridges+1,gpu.rows.height)
        }
        if let playerSource {
            let pcm = playerSource()
            if pcm.count == 3073 {
                pcm.withUnsafeBufferPointer { src in
                    if let base = src.baseAddress { values.update(from:base,count:3073) }
                }
                fresh = true
                lastData = now
                latestRow = (latestRow+1)%gpu.rows.height
                ridges = min(ridges+1,gpu.rows.height)
            }
        }
        if now-lastData>0.12 {memset(values,0,data.length)}
        let bands=SIMD3<Float>(band(values,20,60),band(values,200,3000),band(values,6000,19000))
        for i in 0..<3 {
            let tau:Float = bands[i]>energy[i] ? 0.015:0.19
            energy[i]+=(bands[i]-energy[i])*(1-exp(-dt/tau))
        }
        let modeBlend = modeTween.value(toward:rageMax && rage ? 2 : (rage ? 1 : 0),at:now,instant:reduced)
        var params = FluidUniforms(
            band:SIMD4(energy.x,energy.y,energy.z,reduced ? 0:age),
            pad:SIMD4(cursor.x,cursor.y,velocity.x*0.84,-velocity.y*0.5),
            history:SIMD4(Float(latestRow),Float(ridges),binHz,dt*60),
            screen:SIMD4(Float(drawableSize.width),Float(drawableSize.height),active || playback ? 1:0,reduced ? 0:1),
            morph:SIMD4(intensity,stereo,modeBlend,appearance ? 1:0),
            theme:SIMD4(target.x,target.y,light ? 2 : (playback ? 1:0),Float(trail.count*3)))
        let next=1-phase
        kernel.setComputePipelineState(gpu.step)
        kernel.setTexture(gpu.pressure[phase],index:0)
        kernel.setTexture(gpu.pressure[next],index:1)
        withUnsafeBytes(of:&params) { kernel.setBytes($0.baseAddress!,length:$0.count,index:0) }
        kernel.dispatchThreads(MTLSize(width:192,height:160,depth:1),threadsPerThreadgroup:MTLSize(width:16,height:8,depth:1))
        if fresh {
            kernel.setComputePipelineState(gpu.spectrum)
            kernel.setBuffer(data,offset:0,index:0)
            withUnsafeBytes(of:&params) {kernel.setBytes($0.baseAddress!,length:$0.count,index:1)}
            kernel.setTexture(gpu.rows,index:0)
            kernel.dispatchThreads(MTLSize(width:256,height:1,depth:1),threadsPerThreadgroup:MTLSize(width:64,height:1,depth:1))
        }
        kernel.endEncoding()
        guard let render=command.makeRenderCommandEncoder(descriptor:descriptor) else {return}
        render.setRenderPipelineState(gpu.fill)
        render.setFragmentTexture(gpu.pressure[next],index:0)
        render.setFragmentBuffer(data,offset:0,index:1)
        withUnsafeBytes(of:&params) {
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
            render.drawPrimitives(type:.point,vertexStart:0,vertexCount:trail.count*3 + (modeBlend > 0.001 ? 128 : 0))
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


