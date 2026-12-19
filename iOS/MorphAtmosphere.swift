#if os(iOS)
import Foundation
import SwiftUI
import UIKit
import QuartzCore
@preconcurrency import Metal
import MetalKit

struct MorphAtmosphere: View {
    let rage: Bool
    let active: Bool
    let x: Double
    let y: Double
    let z: Double
    let width: Double
    let bpm: Double
    let playing: Bool
    let haptics: Bool
    let overlay: Bool
    let audioEnergy: Float?
    let spectrumSource: (() -> SIMD3<Float>)?

    @AppStorage("mixer.rage.max") private var rageMax = false
    @Environment(\.scenePhase) private var scene
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorScheme) private var scheme
    @State private var keepSurface = false
    @State private var visible = false
    @State private var epoch = CACurrentMediaTime()
    @State private var pulse = 0

    init(rage: Bool, active: Bool, x: Double, y: Double, z: Double, width: Double,
         bpm: Double, playing: Bool, haptics: Bool, overlay: Bool, audioEnergy: Float? = nil, spectrumSource: (() -> SIMD3<Float>)? = nil) {
        self.rage = rage
        self.active = active
        self.x = x
        self.y = y
        self.z = z
        self.width = width
        self.bpm = bpm
        self.playing = playing
        self.haptics = haptics
        self.overlay = overlay
        self.audioEnergy = audioEnergy
        self.spectrumSource = spectrumSource
    }

    private var tempo: Double { bpm.isFinite && bpm > 0 ? min(260, max(30, bpm)) : 120 }
    private var shown: Bool { visible && scene == .active && (active || rage) }
    private var tempoKey: Double { shown && playing ? tempo : 0 }
    private func normalized(_ value: Double) -> Float {
        Float(value.isFinite ? min(1, max(0, value)) : 0.5)
    }
    private var parameters: MAFSettings {
        let attenuate: Float = reduceTransparency ? 0.36 : (scheme == .light ? 0.72 : 1)
        let hue: Float = normalized(x)
        return MAFSettings(
            appearance: SIMD4(hue, normalized(y), normalized(z), normalized(width)),
            display: SIMD4(rageMax && rage ? 2 : (rage ? 1 : 0), overlay ? 1 : 0, overlay ? attenuate : (scheme == .light ? -1 : 1), Float(tempo / 60)),
            playing: playing, epoch: epoch, still: reduceMotion, audioEnergy: audioEnergy, spectrumSource: spectrumSource
        )
    }

    var body: some View {
        ZStack {
            if !overlay {
                LinearGradient(colors: scheme == .light ? [.white,Color(red:0.96,green:0.97,blue:0.99)] : rage ? [Color(red:0.16,green:0.003,blue:0.018), .black] :
                                (scheme == .light ? [Color(red:0.91,green:0.97,blue:0.98), .white] : [Color(red:0.036,green:0.079,blue:0.095), .black]),
                               startPoint:.topLeading, endPoint:.bottomTrailing)
            }
            if visible && scene == .active && (keepSurface || shown) {
                MAFSurface(settings: parameters)
                    .opacity(shown ? 1 : 0)
                    .transition(.opacity)
                    .animation(reduceMotion ? nil : .easeInOut(duration:MixerModeTween.duration),value:shown)
            }
        }
        .animation(.easeInOut(duration:0.95),value:rage)
        .animation(.easeInOut(duration:0.95),value:rageMax)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        .task(id: shown) {
            if shown { keepSurface = true; return }
            if !reduceMotion {
                do { try await Task.sleep(for:.seconds(MixerModeTween.duration + 0.05)) }
                catch { return }
            }
            if !Task.isCancelled && !shown { keepSurface = false }
        }
        .onAppear { visible = true }
        .onDisappear { visible = false }
        .onChange(of: tempoKey) { _, _ in epoch = CACurrentMediaTime() }
        .task(id: haptics ? tempoKey : 0) {
            guard haptics, tempoKey > 0 else { return }
            let seconds = 60 / tempo
            let clock = ContinuousClock()
            var next = clock.now
            while !Task.isCancelled {
                // Advance off an absolute deadline. Missed beats are skipped, never replayed.
                repeat { next = next.advanced(by: .seconds(seconds)) } while next <= clock.now
                do { try await clock.sleep(until: next, tolerance: .milliseconds(3)) }
                catch { return }
                guard !Task.isCancelled else { return }
                if next.duration(to: clock.now) < .milliseconds(45) { pulse &+= 1 }
            }
        }
        .sensoryFeedback(.impact(weight: .light, intensity: rage ? 0.59 : 0.31), trigger: pulse)
    }
}

private struct MAFSettings {
    var appearance: SIMD4<Float>
    var display: SIMD4<Float>
    var playing: Bool
    var epoch: Double
    var still: Bool
    var audioEnergy: Float?
    var spectrumSource: (() -> SIMD3<Float>)?
}

private struct MAFSurface: UIViewRepresentable {
    let settings: MAFSettings
    func makeUIView(context: Context) -> MAFView {
        let v = MAFView(frame: .zero, device: MTLCreateSystemDefaultDevice())
        v.begin(settings)
        return v
    }
    func updateUIView(_ uiView: MAFView, context: Context) {
        uiView.update(settings)
    }
    static func dismantleUIView(_ uiView: MAFView, coordinator: ()) {
        uiView.shutdown()
    }
}

private final class MAFView: MTKView, @preconcurrency MTKViewDelegate {
    private var pipeline: MAFPipeline?
    private var setup: Task<Void,Never>?
    private var settings: MAFSettings?
    private let born = CACurrentMediaTime()
    private let slots = DispatchSemaphore(value: 2)
    private var smoothed = SIMD3<Float>.zero
    private var lastFrame = CACurrentMediaTime()
    private var modeTween = MixerModeTween()

    func begin(_ value: MAFSettings) {
        isPaused = true
        isUserInteractionEnabled = false
        isAccessibilityElement = false
        isOpaque = false
        backgroundColor = .clear
        clearColor = MTLClearColorMake(0,0,0,0)
        colorPixelFormat = .bgra8Unorm
        autoResizeDrawable = false
        framebufferOnly = true
        delegate = self
        update(value)
        guard let device else { return }
        setup = Task { [weak self] in
            let task = Task.detached(priority: .userInitiated) { try MAFPipeline(device: device) }
            guard let p = try? await task.value, !Task.isCancelled else { return }
            self?.pipeline = p
            self?.refresh()
        }
    }

    func update(_ value: MAFSettings) {
        settings = value
        refresh()
    }

    private func refresh() {
        guard let settings, window != nil, pipeline != nil, !isHidden else {
            isPaused = true
            return
        }
        let frameRate = 120
        preferredFramesPerSecond = min(frameRate, window?.windowScene?.screen.maximumFramesPerSecond ?? 60)
        isPaused = settings.still
        enableSetNeedsDisplay = settings.still
        if settings.still { setNeedsDisplay() }
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        refresh()
    }
    override func layoutSubviews() {
        super.layoutSubviews()
        // Keep the atmospheric layer cheap. The controls above it retain native resolution.
        let scale = min(0.85, 720 / max(1, max(bounds.width, bounds.height)))
        let pixels = CGSize(width:max(1,(bounds.width * scale).rounded()),
                            height:max(1,(bounds.height * scale).rounded()))
        if drawableSize != pixels { drawableSize = pixels }
        if settings?.still == true { setNeedsDisplay() }
    }
    func shutdown() {
        setup?.cancel()
        setup = nil
        isPaused = true
        delegate = nil
        pipeline = nil
    }
    func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {}
    func draw(in view: MTKView) {
        guard let settings, let pipeline, window != nil, !bounds.isEmpty else { return }
        let gate = slots
        guard gate.wait(timeout: .now()) == .success else { return }
        guard let pass = currentRenderPassDescriptor, let drawable = currentDrawable,
              let cmd = pipeline.queue.makeCommandBuffer(), let encoder = cmd.makeRenderCommandEncoder(descriptor: pass)
        else { gate.signal();return }
        let now = CACurrentMediaTime()
        let motion: Float = settings.still ? 0 : Float(now-born)
        let phase = (max(0,now-settings.epoch) * Double(settings.display.w)).truncatingRemainder(dividingBy:1)
        let dt = Float(min(0.05,max(0.001,now-lastFrame)))
        lastFrame = now
        var target = SIMD3<Float>.zero
        if settings.playing && !settings.still {
            if let read = settings.spectrumSource {
                let raw = read()
                target = SIMD3(min(1,max(0,raw.x*5)),min(1,max(0,raw.y*6)),min(1,max(0,raw.z*9)))
            } else {
                target.x = settings.audioEnergy.map { min(1,max(0,$0*4)) } ?? Float(exp(-6.5*phase))
            }
        }
        for i in 0..<3 {
            let time: Float = target[i] > smoothed[i] ? 0.018 : 0.16
            smoothed[i] += (target[i]-smoothed[i])*(1-exp(-dt/time))
        }
        let beat = smoothed.x
        var a = settings.appearance
        var b = settings.display
        b.x = modeTween.value(toward:b.x,at:now,instant:settings.still)
        var c = SIMD4<Float>(motion,beat,Float(drawableSize.width),Float(drawableSize.height))
        var audio = SIMD4(smoothed.x,smoothed.y,smoothed.z,0)
        encoder.setRenderPipelineState(pipeline.state)
        encoder.setFragmentBytes(&a,length:16,index:0)
        encoder.setFragmentBytes(&b,length:16,index:1)
        encoder.setFragmentBytes(&c,length:16,index:2)
        encoder.setFragmentBytes(&audio,length:16,index:3)
        encoder.drawPrimitives(type:.triangle,vertexStart:0,vertexCount:3)
        encoder.endEncoding()
        cmd.addCompletedHandler { _ in gate.signal() }
        cmd.present(drawable)
        cmd.commit()
    }
}

private nonisolated final class MAFPipeline: @unchecked Sendable {
    let queue: MTLCommandQueue
    let state: MTLRenderPipelineState
    init(device: MTLDevice) throws {
        let source = try device.makeLibrary(source: Self.shader, options: nil)
        guard let q = device.makeCommandQueue(),
              let v = source.makeFunction(name: "morphPlane"), let f = source.makeFunction(name: "morphMist")
        else { throw CocoaError(.fileReadUnknown) }
        queue = q
        let descriptor = MTLRenderPipelineDescriptor()
        descriptor.vertexFunction = v
        descriptor.fragmentFunction = f
        descriptor.colorAttachments[0].pixelFormat = .bgra8Unorm
        state = try device.makeRenderPipelineState(descriptor: descriptor)
    }
    private static let shader = """
    #include <metal_stdlib>
    using namespace metal;
    vertex float4 morphPlane(uint id [[vertex_id]]) {
        float2 p = float2(float((id << 1u) & 2u),float(id & 2u));
        return float4(p * 2.0f - 1.0f,0.0f,1.0f);
    }
    float seed(float2 p) {
        float3 s=fract(float3(p.xyx)*float3(0.1031f,0.11369f,0.13787f));
        s+=dot(s,s.yzx+19.19f);
        return fract((s.x+s.y)*s.z);
    }
    float grain(float2 p) {
        float2 k=floor(p), r=fract(p);
        r=r*r*(3.0f-2.0f*r);
        return mix(mix(seed(k),seed(k+float2(1,0)),r.x),
                   mix(seed(k+float2(0,1)),seed(k+float2(1,1)),r.x),r.y);
    }
    float3 hue(float h) {
        float3 u=abs(fract(float3(h)+float3(0,0.6666667,0.3333333))*6.0f-3.0f);
        return saturate(u-1.0f);
    }
    float ember(float2 uv,float t) {
        float2 p = uv*float2(21,14);
        p.x+=0.48f*sin(t*0.7f+uv.y*5.3f);
        p.y+=t;
        float2 cell=floor(p);
        float h=seed(cell);
        float2 centre=0.17f+0.66f*float2(seed(cell+35.7f),seed(cell-9.23f));
        float2 d=(fract(p)-centre)*float2(1.0f,0.55f);
        float r=dot(d,d);
        float sparkle=0.55f+0.45f*sin(30.0f*h+t*2.0f);
        return smoothstep(0.73f,1.0f,h)*sparkle*(exp(-r*1220.0f)+0.12f*exp(-r*89.0f));
    }
    fragment half4 morphMist(float4 position [[position]],
                             constant float4 &look [[buffer(0)]],
                             constant float4 &flags [[buffer(1)]],
                             constant float4 &clockData [[buffer(2)]],
                             constant float4 &audio [[buffer(3)]]) {
        float2 uv = position.xy/clockData.zw;
        float2 edge = min(uv,1.0f-uv);
        float spread=0.16f+0.20f*look.w+0.22f*clockData.y;
        float fall=min(edge.x,edge.y*1.42f);
        float fringe=1.0f-smoothstep(0.0f,spread,fall);
        bool overlay=flags.y>0.5f;
        if(overlay && fringe<=0.001f) return half4(0.0h);
        float rage=min(1.0f,flags.x);
        float intensity=mix(0.19f,0.83f,look.y)+0.24f*rage;
        float t=clockData.x*(0.72f+0.42f*look.z);
        float pulse=audio.x*(0.30f+0.20f*look.z);
        float aspect=clockData.z/max(1.0f,clockData.w);
        float2 p=(uv-0.5f)*float2(3.7f*aspect,3.7f);
        // Two independent travelling fields plus a moving vortex: continuous XY flow.
        float2 drift=float2(sin(t*0.61f),cos(t*0.47f))*0.64f;
        float2 core=float2(0.36f*sin(t*0.37f),0.44f*cos(t*0.43f));
        float2 rel=p-core;
        float swirl=(0.78f+0.55f*audio.x)*exp(-dot(rel,rel)*0.5f);
        float ca=cos(swirl),sa=sin(swirl);
        float2 spun=float2(ca*rel.x-sa*rel.y,sa*rel.x+ca*rel.y)+core;
        float2 warp=float2(sin(spun.y*2.8f+t*1.08f),cos(spun.x*3.4f-t*0.91f));
        p=spun+drift+warp*(0.25f+0.23f*audio.y);
        float a=grain(p+float2(0.34f*t,-0.21f*t));
        float b=grain(float2(1.59f*p.x-0.69f*p.y,0.69f*p.x+1.59f*p.y)+float2(a*1.4f,-a*1.2f)+float2(-0.28f*t,0.39f*t));
        float folded=0.62f*a+0.38f*b;
        float flow=sin(p.x*3.7f+p.y*4.1f+folded*5.4f-t*1.4f);
        float crossFlow=cos(p.y*4.8f-p.x*2.3f+t*1.1f+b*3.0f);
        float ribbon=flow+0.40f*crossFlow-pulse*0.32f;
        float thin=exp(-ribbon*ribbon*(13.0f+5.0f*audio.z));
        float smoke=exp(-ribbon*ribbon*2.7f)*(0.35f+0.65f*b);
        float rim=0.29f+0.71f*fringe;
        rim*=0.42f+0.74f*folded;
        float spark=0.0f;
        float3 deep=mix(hue(look.x-0.06f),float3(0.79f,0.002f,0.046f),rage);
        float3 bright=mix(hue(look.x+0.035f),float3(1.0f,0.025f,0.028f),rage);
        float3 hot=mix(mix(hue(look.x+0.095f),float3(1.0f),0.42f),float3(1.0f,0.38f,0.095f),rage);
        if(flags.x>1.0f) { float b=saturate(flags.x-1.0f)*smoothstep(0.25f,0.75f,uv.x+0.13f*flow); deep=mix(deep,float3(0.015f,0.12f,0.85f),b); bright=mix(bright,float3(0.03f,0.35f,1.f),b); hot=mix(hot,float3(0.32f,0.65f,1.f),b); }
        float glint=thin*(0.31f+b*0.68f)+0.54f*spark;
        float3 light=deep*(rim*0.43f+0.12f*fringe)+bright*(0.53f*smoke+thin*0.21f)+hot*(glint*0.56f);
        light*=intensity*(0.83f+look.z*0.19f+pulse);
        if(overlay) {
            float alpha=saturate((0.14f+0.24f*smoke+0.25f*glint+0.055f*rage)*intensity*fringe*flags.z);
            float3 tone=saturate(bright*0.72f+light*0.65f);
            return half4(half3(tone*alpha),half(alpha));
        }
        float vignette=0.38f+0.62f*smoothstep(0.08f,0.49f,length((uv-0.5f)*float2(1.0f,0.8f)));
        float3 black=mix(float3(0.024f,0.025f,0.043f),float3(0.029f,0.004f,0.011f),rage);
        if(flags.z<0.0f) {
            float3 paper=float3(0.96f,0.98f,0.99f);
            float strength=max(light.r,max(light.g,light.b));
            float3 pigment=saturate(light/max(0.001f,strength));
            return half4(half3(mix(paper,0.25f+0.64f*pigment,saturate(strength*vignette*0.48f))),1.0h);
        }
        return half4(half3(saturate(black+light*vignette+deep*0.028f*folded)),1.0h);
    }
    """
}
#endif

