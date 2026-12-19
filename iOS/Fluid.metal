#include <metal_stdlib>
using namespace metal;

// Swift sends four SIMD4<Float> values. Display space UV grows downwards.
struct Controls {
    float4 band;     // bass, mid, air, elapsed seconds
    float4 pad;      // normalized display position, velocity in pad widths per second
    float4 history;  // row, valid rows, Hz per bin, elapsed fraction of 60Hz interval
    float4 screen;   // drawable width, height, pointer pressure, motion multiplier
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
    float force=excitation*exp(-dot(delta,delta)*1650.f);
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

fragment half4 liquid(Pixel inputPixel [[stage_in]],constant Controls& c [[buffer(0)]],
                      device const float* pcm [[buffer(1)]],
                      texture2d<float> field [[texture(0)]]) {
    constexpr sampler sam(coord::normalized,address::clamp_to_edge,filter::linear);
    float2 uv=inputPixel.uv;
    float t=c.band.w*.44f;
    float2 d=1.f/float2(field.get_width(),field.get_height());
    float2 pressure=float2(field.sample(sam,uv+float2(d.x,0)).r-field.sample(sam,uv-float2(d.x,0)).r,
                           field.sample(sam,uv+float2(0,d.y)).r-field.sample(sam,uv-float2(0,d.y)).r);
    float2 center=float2(.5f,.393f);
    float2 q=uv-center;
    float edge=boxSDF(q,float2(.462f,.296f),.073f);
    float pane=1.f-smoothstep(-.001f,.001f,edge);
    float2 p=uv+pressure*.085f*(.24f+.76f*pane)*c.screen.w;
    p+=pane*q*(.044f+.046f*c.band.x)*exp(-abs(edge)*27.f);
    p.x+=sin(5.5f*p.y+t)*(.042f+.085f*c.band.x)*c.screen.w;
    float crest=p.y-.363f-.116f*sin(6.f*p.x+t)-.056f*cos(12.f*p.x-1.65f*t);
    float flux=exp(-abs(crest)*(5.5f-2.f*c.band.y));
    float3 violet=float3(.39,.17,.94),cyan=float3(.021,.85,.91);
    float3 tint=mix(violet,cyan,smoothstep(.14f,.85f,p.x-.14f*sin(t)));
    float3 color=float3(.014,.024,.064)+tint*(.13f+c.band.x*.34f)*flux;
    float ribbon=pow(max(0.f,cos(38.f*crest+4.f*p.x+t)),10.f);
    color+=tint*(.12f+.24f*c.band.z)*ribbon*flux;
    color=mix(color,color*1.2f+float3(.037,.046,.076),pane*.87f);
    color+=float3(.51,.82,1)*exp(-abs(edge)*500.f)*(.14f+.37f*max(0.f,-q.y+q.x));
    color+=max(0.f,dot(pressure,float2(-.5,.38)))*tint*c.screen.w;
    float2 grid=(uv-float2(.08,.14))/float2(.84,.50);
    if(all(grid>=0.f)&&all(grid<=1.f)){
        float2 gv=abs(fract(grid*float2(16,10)+.5f)-.5f);
        color+=float3(.32,.56,.63)*(1.f-smoothstep(0.f,.055f,length(gv)));
        float2 crossD=abs(uv-c.pad.xy);
        float crosshair=exp(-min(crossD.x,crossD.y)*850.f);
        color+=float3(.13,.49,.58)*crosshair;
    }
    float2 orb=(uv-c.pad.xy)*float2(c.screen.x/c.screen.y,1);
    float rad=length(orb),size=.035f+.005f*c.screen.z+.006f*c.band.x;
    color+=float3(.33,.93,.89)*exp(-rad*24.f)*.72f;
    color+=float3(.61,.98,1)*exp(-abs(rad-size)*620.f);
    color+=float3(.9,1,1)*(1-smoothstep(.011f,.014f,rad));
    // Min/max of each adjacent pair of actual left-channel samples.
    uint idx=min(1023u,uint(uv.x*1024.f));
    float a=pcm[1025u+2u*idx],b=pcm[1026u+2u*idx];
    float dist=max(.727f-.026f*b-uv.y,uv.y-.727f+.026f*a);
    color+=float3(.36,.75,.91)*(1-smoothstep(.0004f,.002f,max(0.f,dist)))*(.2f+.6f*c.band.y);
    return half4(half3(color),1);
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
    float3 col=mix(float3(.43,.24,1),float3(.17,.93,.84),.5f+.5f*x);
    return {float4(x+.07f*z,y,z,w),float4(col*(.56f+magnitude*.66f),(.20f+.66f*magnitude)*(1-.83f*z))};
}
fragment half4 contour(Mesh p [[stage_in]]) {return half4(p.color);}

struct Spark { float4 position [[position]]; float radius [[point_size]]; float4 color [[user(tint)]]; };
vertex Spark particle(uint id [[vertex_id]], device const float4* trail [[buffer(0)]],
                      constant Controls& c [[buffer(1)]]) {
    float4 a=trail[id/3];
    float age=max(c.band.w-a.z,0.f);
    float k=saturate(1.f-age*2.1f);
    float phase=float(id)*2.399963f;
    float2 uv=a.xy+float2(cos(phase),sin(phase))*age*(.10f+.13f*a.w);
    uv.y-=age*age*.12f;
    float3 hue=mix(float3(.18,.87,.96),float3(.96,.69,1),.5f+.5f*sin(phase));
    return {float4(2*uv.x-1,1-2*uv.y,0,1),1.f+10.f*k,float4(hue,k*k)};
}
fragment half4 glow(Mesh p [[stage_in]],float2 uv [[point_coord]]) {
    float2 q=uv-.5f;
    return half4(half3(p.color.xyz),half(p.color.w*exp(-dot(q,q)*21.f)));
}
