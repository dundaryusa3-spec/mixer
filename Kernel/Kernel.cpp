#include "Kernel.hpp"
#include <new>
#ifdef __APPLE__
#include <mach/mach_time.h>
#endif
using namespace std;
static inline float safe(float x) noexcept {
    return std::isfinite(x) ? std::clamp(x,-1.f,1.f) : 0.f;
}
SCDevice *sc_create(double hz) {
    if(!std::isfinite(hz)||hz<8000||hz>192000)return nullptr;
    return new(std::nothrow) SCDevice(hz);
}
void sc_destroy(SCDevice *d){delete d;}
void sc_gain(SCDevice *d,float v){ if(d)d->target.store(std::isfinite(v)?std::clamp(v,0.f,2.f):0.f,memory_order_relaxed); }
uint32_t sc_push(SCDevice *d,const float* p,uint32_t n){
    if(!d||!p)return 0;
    return d->audio.write(n,[p](sc::Group& grp,uint32_t i) noexcept {
        float a=p[2*i],b=p[2*i+1];
        grp={};grp.part[0]={isfinite(a)?a:0.f,isfinite(b)?b:0.f};
    });
}
void sc_channel(SCDevice*d,uint32_t i,float g,float b,float w){
    if(!d||i>=4||!isfinite(g)||!isfinite(b)||!isfinite(w))return;
    d->strips[i].level.store(clamp(g,0.f,2.f),memory_order_relaxed);
    d->strips[i].pan.store(clamp(b,-1.f,1.f),memory_order_relaxed);
    d->strips[i].send.store(clamp(w,0.f,1.f),memory_order_relaxed);
}
void sc_color(SCDevice*d,float x,float y){
    sc_morph(d,x,y,0.f,.5f);
}
void sc_morph(SCDevice*d,float x,float y,float z,float width){
    if(!d||!isfinite(x)||!isfinite(y)||!isfinite(z)||!isfinite(width))return;
    d->x.store(clamp(x,0.f,1.f),memory_order_relaxed);
    d->y.store(clamp(y,0.f,1.f),memory_order_relaxed);
    d->z.store(clamp(z,0.f,1.f),memory_order_relaxed);
    d->width.store(clamp(width,0.f,1.f),memory_order_relaxed);
}
uint32_t sc_tracks(SCDevice*d,const float* p,uint32_t n){
    if(!d||!p)return 0;
    return d->audio.write(n,[p](sc::Group& group,uint32_t i) noexcept {
        for(int k=0;k<4;k++){auto a=p[8*i+2*k],b=p[8*i+2*k+1];group.part[k]={isfinite(a)?a:0.f,isfinite(b)?b:0.f};}
    });
}
uint32_t sc_space(SCDevice *d){return d?d->audio.space():0;}
SCStats sc_stats(SCDevice *d){
    if(!d)return {};
    return {d->rendered.load(),d->missing.load(),d->underruns.load(),d->drops.load(),
        d->invalid.load(),d->maxTicks.load(),d->audio.approximate(),d->peak.load()};
}
static inline float drive(float sample,float amount) noexcept {
    const float hot=1.3f*sample;
    return sample+amount*(hot/sqrtf(1.f+hot*hot)-sample);
}
uint32_t SCDevice::render(float *l,float *r,uint32_t n,bool capture) noexcept {
    const float g=target.load(memory_order_relaxed);
    const uint64_t base=rendered.load(memory_order_relaxed);
    float p=0;
    float level[4],pan[4],send[4];
    for(int k=0;k<4;k++){
        level[k]=strips[k].level.load(memory_order_relaxed);
        pan[k]=strips[k].pan.load(memory_order_relaxed);
        send[k]=strips[k].send.load(memory_order_relaxed);
    }
    const float X=x.load(memory_order_relaxed),Y=y.load(memory_order_relaxed);
    const float Z=z.load(memory_order_relaxed),W=width.load(memory_order_relaxed);
    const auto got=audio.read(n,[&](const sc::Group& grp,uint32_t i) noexcept {
        sc::Stereo v{},aux{};
        for(int k=0;k<4;k++){
            auto& s=strips[k];s.g+=smooth*(level[k]-s.g);s.b+=smooth*(pan[k]-s.b);s.w+=smooth*(send[k]-s.w);
            auto a=grp.part[k];a.l*=s.g*(1-max(0.f,s.b));a.r*=s.g*(1+min(0.f,s.b));
            v.l+=a.l;v.r+=a.r;aux.l+=s.w*a.l;aux.r+=s.w*a.r;
        }
        intensity+=smooth*(Z-intensity);
        spread+=smooth*(W-spread);
        if(fabs(Z-intensity)<1.e-5f)intensity=Z;
        if(fabs(W-spread)<1.e-5f)spread=W;
        // Send pre-effect audio to the opposite delay. Feedback stays below unity.
        aux.l+=.2f*intensity*v.r;aux.r+=.2f*intensity*v.l;
        const auto echo=delay[cursor];delay[cursor]={aux.l+echo.r*.42f,aux.r+echo.l*.42f};cursor=(cursor+1)&8191;
        v.l+=echo.l*.4f;v.r+=echo.r*.4f;
        tone+=smooth*(X-tone);wet+=smooth*(Y-wet);
        low.l+=.09f*(v.l-low.l);low.r+=.09f*(v.r-low.r);
        bass.l+=bassRate*(v.l-bass.l);bass.r+=bassRate*(v.r-bass.r);
        const float attackL=v.l-low.l,attackR=v.r-low.r;
        v.l+=(tone-.5f)*(v.l-2*low.l);v.r+=(tone-.5f)*(v.r-2*low.r);
        if(intensity>0.f){
            v.l+=intensity*(.14f*bass.l+.08f*attackL);
            v.r+=intensity*(.14f*bass.r+.08f*attackR);
        }
        const float center=(v.l+v.r)*.5f, side=(v.l-v.r)*wet*(2.f*spread);
        v={center+side,center-side};
        if(intensity>0.f){
            v.l=drive(v.l,intensity);v.r=drive(v.r,intensity);
        }
        gain+=smooth*(g-gain);
        l[i]=safe(gain*v.l); r[i]=safe(gain*v.r);
        p=max(p,max(fabs(l[i]),fabs(r[i])));
    });
    if(got)last={l[got-1],r[got-1]};
    if(got<n){
        const auto fade=min(32u,n-got);
        for(uint32_t i=got;i<n;++i){
            float k=i-got<fade?float(fade-1-(i-got))/float(fade):0.f;
            l[i]=last.l*k;r[i]=last.r*k;
        }
        p=max(p,max(fabs(last.l),fabs(last.r)));
        last={};gain=0;
        // Each metric has exactly one writer; no atomic read-modify-write loop.
        missing.store(missing.load(memory_order_relaxed)+n-got,memory_order_relaxed);
        underruns.store(underruns.load(memory_order_relaxed)+1,memory_order_relaxed);
    }
    if(capture){
        const auto sent=analysis.write(n,[&](sc::Tap& t,uint32_t i) noexcept {t={{l[i],r[i]},base+i};});
        if(sent<n)drops.store(drops.load(memory_order_relaxed)+n-sent,memory_order_relaxed);
    }
    peak.store(p,memory_order_relaxed);
    rendered.store(base+n,memory_order_relaxed);
    return got;
}
uint32_t sc_offline(SCDevice*d,float*out,uint32_t frames){
    if(!d||!out||!frames||frames>512)return 0;
    float left[512],right[512];
    const uint32_t got=d->render(left,right,frames,false);
    for(uint32_t i=0;i<frames;++i){
        out[2*i]=left[i];out[2*i+1]=right[i];
    }
    return got;
}
#ifdef __APPLE__
static OSStatus output(void *ctx, AudioUnitRenderActionFlags *flags,const AudioTimeStamp*,
                       UInt32,UInt32 n,AudioBufferList *io) noexcept {
    const auto start=mach_absolute_time();
    auto *d=static_cast<SCDevice*>(ctx);
    if(!d||!io)return kAudio_ParamError;
    if(!n)return noErr;
    if(io->mNumberBuffers!=2 || n>16384 || io->mBuffers[0].mNumberChannels!=1 ||
       io->mBuffers[1].mNumberChannels!=1 || !io->mBuffers[0].mData || !io->mBuffers[1].mData ||
       io->mBuffers[0].mDataByteSize<n*sizeof(float) || io->mBuffers[1].mDataByteSize<n*sizeof(float)){
        d->invalid.store(d->invalid.load(memory_order_relaxed)+1,memory_order_relaxed);
        if(flags)*flags|=kAudioUnitRenderAction_OutputIsSilence;
        return kAudio_ParamError;
    }
    d->render(static_cast<float*>(io->mBuffers[0].mData),static_cast<float*>(io->mBuffers[1].mData),n);
    const auto elapsed=mach_absolute_time()-start;
    if(elapsed>d->maxTicks.load(memory_order_relaxed))d->maxTicks.store(elapsed,memory_order_relaxed);
    return noErr;
}
OSStatus sc_install(SCDevice *d,AudioUnit unit){
    if(!d||!unit)return kAudio_ParamError;
    AURenderCallbackStruct cb{output,d};
    return AudioUnitSetProperty(unit,kAudioUnitProperty_SetRenderCallback,kAudioUnitScope_Input,0,&cb,sizeof(cb));
}
double sc_ticks_us(uint64_t ticks){
    mach_timebase_info_data_t t{};
    if(mach_timebase_info(&t)!=KERN_SUCCESS||!t.denom)return 0;
    return double(ticks)*double(t.numer)/double(t.denom)/1000.;
}
#endif
