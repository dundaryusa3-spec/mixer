#include <metal_stdlib>
using namespace metal;

// Swift sends six SIMD4<Float> values. Display space UV grows downwards.
struct Controls {
    float4 band;     // bass, mid, air, elapsed seconds
    float4 pad;      // normalized display position, velocity in pad widths per second
    float4 history;  // row, valid rows, Hz per bin, elapsed fraction of 60Hz interval
    float4 screen;   // drawable width, height, pointer pressure, motion multiplier
    float4 morph;    // velocity intensity, stereo width, rage, appearance sync
    float4 theme;    // hue, glass depth, automation playback, trail vertex count
};

kernel void pressureStep(texture2d<float, access::read> last [[texture(0)]],
                         texture2d<float, access::write> next [[texture(1)]],
                         constant Controls& c [[buffer(0)]], uint2 p [[thread_position_in_grid]]) {
    uint2 dims=uint2(next.get_width(),next.get_height());
    if(any(p>=dims)) return;
    uint2 lo=max(p,uint2(1u))-1u, hi=min(p+1u,dims-1u);
    float2 state=last.read(p).xy;
    float lap=last.read(uint2(lo.x,p.y)).x+last.read(uint2(hi.x,p.y)).x+
              last.read(uint2(p.x,lo.y)).x+last.read(uint2(p.x,hi.y)).x-4.f*state.x;
    float2 uv=(float2(p)+.5)/float2(dims);
    float2 delta=uv-c.pad.xy;
    float dt=clamp(c.history.w,.08f,1.f);
    float excitation=.14f*c.band.x*sin(c.band.w*16.f)+.05f*c.band.y*sin(c.band.w*23.f)
                     +.25f*c.screen.z*min(length(c.pad.zw),2.f);
    delta.x/=0.65f+c.morph.y;
    float surge=c.morph.z*.046f*sin(c.band.w*9.3f)*(1.f+c.morph.x);
    float force=(excitation*(.65f+c.morph.x)+surge)*exp(-dot(delta,delta)*1450.f)*c.screen.w;
    float fade=min(min(uv.x,1.f-uv.x),min(uv.y,1.f-uv.y));
    float speed=(state.y+dt*(lap*.39f+force-.0012f*state.x))*exp(-dt*(.038f+.36f*(1-smoothstep(0.f,.065f,fade))));
    next.write(float4(clamp(state.x+dt*speed,-2.f,2.f),speed,0,1),p);
}

// Preserve narrow peaks under log-frequency compression.
kernel void frequencyRow(device const float* pcm [[buffer(0)]], constant Controls& c [[buffer(1)]],
                          texture2d<float,access::write> rows [[texture(0)]],
                          uint i [[thread_position_in_grid]]) {
    uint width=rows.get_width();
    if(i>=width) return;
    float ratio=min(20000.f,1024.f*c.history.z)/20.f;
    int lo=clamp(int(20.f*pow(ratio,float(i)/float(width))/c.history.z),1,1024);
    int hi=clamp(int(ceil(20.f*pow(ratio,float(i+1u)/float(width))/c.history.z)),lo,1024);
    float a=0;
    for(int k=lo;k<=hi;k++) a=max(a,pcm[k]);
    float db=20.f*log10(max(a,1.e-6f));
    rows.write(float4(saturate((db+84.f)/84.f)),uint2(i,uint(c.history.x)));
}

struct Pixel { float4 position [[position]]; float2 uv; };
vertex Pixel fillFrame(uint i [[vertex_id]]) {
    float2 uv=float2((i<<1)&2,i&2);
    return {float4(2*uv.x-1,1-2*uv.y,0,1),uv};
}

float boxSDF(float2 q,float2 b,float r) {
    float2 d=abs(q)-b+r;
    return length(max(d,float2(0)))+min(max(d.x,d.y),0.f)-r;
}

float3 wheel(float hue) {
    float3 rgb=abs(fract(hue+float3(0.f,2.f/3.f,1.f/3.f))*6.f-3.f);
    return saturate(rgb-1.f);
}

float3 pigment(constant Controls& c, float across) {
    float3 normal=mix(float3(.39f,.17f,.94f),float3(.021f,.85f,.91f),across);
    if (c.morph.w>.5f) {
        float offset=(across-.5f)*(.044f+.21f*c.morph.y);
        normal=mix(wheel(c.theme.x+offset),float3(1.f),.08f+.22f*c.theme.y);
    }
    float3 red=mix(float3(.88f,.012f,.076f),float3(1.f,.23f,.052f),across);
    float3 dual=mix(float3(.95f,.025f,.07f),float3(.025f,.32f,1.f),smoothstep(.15f,.85f,across));
    return mix(mix(normal,red,saturate(c.morph.z)),dual,saturate(c.morph.z-1.f));
}

fragment half4 liquid(Pixel inputPixel [[stage_in]],constant Controls& c [[buffer(0)]],
                      device const float* pcm [[buffer(1)]],
                      texture2d<float> field [[texture(0)]]) {
    constexpr sampler sam(coord::normalized,address::clamp_to_edge,filter::linear);
    float2 uv=inputPixel.uv;
    float power=c.morph.x, spread=c.morph.y;
    float t=c.band.w*.44f;
    float rage=saturate(c.morph.z);
    float glass=c.morph.w>.5f ? c.theme.y : .48f;
    float2 d=1.f/float2(field.get_width(),field.get_height());
    float2 pressure=float2(field.sample(sam,uv+float2(d.x,0)).r-field.sample(sam,uv-float2(d.x,0)).r,
                           field.sample(sam,uv+float2(0,d.y)).r-field.sample(sam,uv-float2(0,d.y)).r);
    float2 center=float2(.5f,.393f);
    float2 q=uv-center;
    float edge=boxSDF(q,float2(.462f,.296f),.073f);
    float pane=1.f-smoothstep(-.001f,.001f,edge);
    float2 p=uv+pressure*.085f*(.24f+.76f*pane)*c.screen.w;
    float refraction=(.017f+.058f*glass+.046f*c.band.x+.02f*power);
    p+=pane*q*refraction*exp(-abs(edge)*27.f);
    float2 warp=float2(sin(5.5f*p.y+t*1.7f),cos(6.3f*p.x-t*1.33f));
    float2 vort=p-float2(.5f+.12f*sin(t*.7f),.44f+.11f*cos(t*.9f));
    float spin=(.28f+.40f*c.band.y)*exp(-dot(vort,vort)*7.f);
    p+=(warp*float2(.043f+.085f*c.band.x,.036f+.070f*c.band.y)+float2(-vort.y,vort.x)*spin)*c.screen.w;
    float3 accent=pigment(c,.5f);
    float3 plasmaColor=float3(0.f),normalColor=float3(0.f);
    if (rage>0.f) {
        // Warped counter-moving fronts create bright filaments within dark plasma.
        float v=c.band.w*1.21f+.19f*c.band.x;
        float2 plasma=(p-float2(.5f,.388f))*float2(1.23f-spread*.53f,1.f);
        plasma.y+=.055f*sin(plasma.x*8.f+v*.72f)+.026f*sin(plasma.x*19.f-v*1.07f);
        float bend=sin(8.f*plasma.x+6.f*plasma.y+v);
        float filament=sin(22.f*plasma.y+2.6f*bend-v*.8f+sin(15.f*plasma.x-v*1.12f));
        float wave=sin(34.f*plasma.y-2.4f*bend+v*.52f+1.27f*filament);
        float radius=abs(plasma.y+.029f*filament+.034f*bend);
        float plasmaCore=exp(-radius*(11.f-3.f*power));
        float flare=exp(-abs(wave)*10.f)*(.5f+.5f*filament);
        float filamentGlow=exp(-abs(filament+.11f*wave)*19.f);
        float drive=.72f+.5f*power+.47f*c.band.x+.23f*c.band.y;
        plasmaColor=float3(.018f,.003f,.009f);
        plasmaColor+=float3(.79f,.003f,.032f)*plasmaCore*drive*(.43f+.34f*bend*bend);
        plasmaColor+=plasmaCore*drive*(float3(1.f,.034f,.015f)*flare*1.65f
                           +float3(1.f,.184f,.053f)*filamentGlow*(.73f+c.band.z*.56f));
        plasmaColor+=float3(1.f,.35f,.18f)*exp(-radius*174.f)*(.18f+.49f*power);
        plasmaColor+=float3(.06f,.002f,.006f)*pane*(.5f+glass);
    }
    if(rage<1.f) {
        float crest=p.y-.363f-(.082f+.067f*power)*sin((7.f-2.f*spread)*p.x+t)
                    -.056f*cos(12.f*p.x-1.65f*t);
        float flux=exp(-abs(crest)*(6.4f-2.f*c.band.y-2.f*spread));
        float3 tint=pigment(c,smoothstep(.14f,.85f,p.x-.14f*sin(t)));
        float3 base=c.morph.w>.5f ? float3(.011f)+accent*(.026f+.078f*glass) : float3(.014f,.024f,.064f);
        normalColor=base+tint*(.12f+c.band.x*.34f+.10f*power)*flux;
        float ribbon=pow(max(0.f,cos((32.f+12.f*power)*crest+4.f*p.x+t)),10.f);
        normalColor+=tint*(.12f+.24f*c.band.z)*ribbon*flux;
        normalColor+=tint*(.08f+.11f*power)*exp(-abs(crest+.081f*sin(t+9.f*p.x))*80.f);
        normalColor+=pane*(normalColor*(.08f+.21f*glass)+(.013f+.073f*glass)*(.64f+.36f*accent));
    }
    float3 color=mix(normalColor,plasmaColor,rage);
    if(c.morph.z>1.f) { float b=saturate(c.morph.z-1.f)*smoothstep(.30f,.70f,uv.x+.10f*sin(t+uv.y*8.f)); color=mix(color,color.bgr*float3(.7f,1.5f,1.2f),b); }
    float3 rim=mix(accent,float3(1.f),mix(.43f,.09f,rage));
    color+=rim*exp(-abs(edge)*500.f)*(.18f+.32f*glass+.37f*max(0.f,-q.y+q.x));
    color+=max(0.f,dot(pressure,float2(-.5,.38)))*accent*c.screen.w;
    float2 grid=(uv-float2(.08,.14))/float2(.84,.50);
    if(all(grid>=0.f)&&all(grid<=1.f)){
        float2 gv=abs(fract(grid*float2(16,10)+.5f)-.5f);
        color+=rim*.68f*(1.f-smoothstep(0.f,.055f,length(gv)));
        float2 crossD=abs(uv-c.pad.xy);
        float crosshair=exp(-min(crossD.x,crossD.y)*850.f);
        color+=rim*.55f*crosshair;
    }
    float2 orb=(uv-c.pad.xy)*float2(c.screen.x/c.screen.y,1);
    float rad=length(orb),size=.026f+.017f*power+.004f*c.screen.z+.006f*c.band.x;
    float2 ellipse=orb/float2(.78f+1.58f*spread,1.f);
    float halo=abs(length(ellipse)-(.061f+.012f*power));
    float wing=smoothstep(.028f,.050f,abs(ellipse.x));
    color+=accent*exp(-rad*(31.f-12.f*power))*(.69f+.43f*power);
    color+=rim*exp(-halo*520.f)*(.21f+.58f*wing);
    color+=mix(rim,float3(1.f),.6f)*exp(-abs(rad-size)*620.f);
    color+=float3(.97f,1.f,1.f)*(1.f-smoothstep(.008f+.006f*power,.011f+.006f*power,rad));
    // Min/max of each adjacent pair of actual left-channel samples.
    uint idx=min(1023u,uint(uv.x*1024.f));
    float a=pcm[1025u+2u*idx],b=pcm[1026u+2u*idx];
    float dist=max(.727f-.026f*b-uv.y,uv.y-.727f+.026f*a);
    color+=rim*(1-smoothstep(.0004f,.002f,max(0.f,dist)))*(.2f+.6f*c.band.y);
    // Premultiply the fluid layer so the static mist stays visible between highlights.
    float magnitude=max(color.r,max(color.g,color.b));
    float opacity=1.f-exp(-4.f*max(0.f,magnitude-.035f));
    float3 ink=saturate(color);
    if(c.theme.z>1.5f) {
        float3 hue=saturate(color/max(.001f,magnitude));
        ink=.12f+.66f*hue;
    }
    return half4(half3(ink*opacity),half(opacity));
}

struct Mesh { float4 position [[position]]; float4 color [[user(tint)]]; };
vertex Mesh mountain(uint i [[vertex_id]],uint row [[instance_id]],
                     texture2d<float,access::read> tex [[texture(0)]],
                     constant Controls& c [[buffer(0)]]) {
    // Older rows retreat along Z. W division supplies perspective.
    uint age=uint(c.history.y)-1u-row;
    uint j=(uint(c.history.x)+tex.get_height()-age)%tex.get_height();
    float magnitude=tex.read(uint2(i,j)).x;
    float z=float(age)/float(tex.get_height());
    float w=1.f+.51f*z;
    float x=2.f*float(i)/float(tex.get_width()-1)-1.f;
    float height=pow(magnitude,1.9f)*.20f;
    float y=-.928f+.026f*z+height;
    float3 col=pigment(c,.5f+.5f*x);
    col+=.15f*magnitude*float3(1.f);
    return {float4(x+.07f*z,y,z,w),float4(col*(.56f+magnitude*.66f),(.20f+.66f*magnitude)*(1-.83f*z))};
}
fragment half4 contour(Mesh p [[stage_in]]) {return half4(p.color);}

struct Spark { float4 position [[position]]; float radius [[point_size]]; float4 color [[user(tint)]]; };
vertex Spark particle(uint id [[vertex_id]], device const float4* trail [[buffer(0)]],
                      constant Controls& c [[buffer(1)]]) {
    uint trailCount=uint(c.theme.w);
    if (id>=trailCount) {
        // Deterministic per-vertex embers need no CPU-side particle state.
        float seed=float(id-trailCount)+.5f;
        float u=fract(seed*.61803398875f);
        float randomPhase=fract(seed*.41421356237f);
        float rise=fract(randomPhase+c.band.w*(.11f+.21f*u));
        float h=.72f-rise*.68f;
        float x=.5f+(u-.5f)*(.71f+.38f*c.morph.y)+.032f*sin(seed*7.21f+6.f*rise);
        float shine=sin(3.14159265f*rise)*(.65f+.35f*sin(5.f*c.band.w+seed));
        float radius=2.f+(4.f+7.f*c.morph.x+4.f*c.band.z)*fract(31.7f*seed);
        float3 warm=mix(float3(1.f,.04f,.012f),float3(1.f,.57f,.22f),randomPhase);
        warm=mix(warm,float3(.08f,.4f,1.f),saturate(c.morph.z-1.f)*smoothstep(.48f,.52f,u));
        shine*=saturate(c.morph.z);
        return {float4(x*2.f-1.f,1.f-2.f*h,0.f,1.f),radius,float4(warm,shine)};
    }
    float4 a=trail[id/3u];
    float age=max(c.band.w-a.z,0.f);
    float k=saturate(1.f-age*2.1f);
    float phase=float(id)*2.399963f;
    float2 uv=a.xy+float2(cos(phase)*(.5f+c.morph.y),sin(phase))*age*(.10f+.13f*a.w);
    uv.y-=age*age*.12f;
    float3 hue=mix(pigment(c,.5f+.5f*sin(phase)),float3(1.f),k*.32f);
    return {float4(2*uv.x-1,1-2*uv.y,0,1),1.f+10.f*k,float4(hue,k*k)};
}
fragment half4 glow(Mesh p [[stage_in]],float2 uv [[point_coord]]) {
    float2 q=uv-.5f;
    return half4(half3(p.color.xyz),half(p.color.w*exp(-dot(q,q)*21.f)));
}


