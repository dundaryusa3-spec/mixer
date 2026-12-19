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
    return d->audio.write(n,[p](sc::Stereo& v,uint32_t i) noexcept {
        float a=p[2*i],b=p[2*i+1];
        v={isfinite(a)?a:0.f,isfinite(b)?b:0.f};
    });
}
uint32_t sc_space(SCDevice *d){return d?d->audio.space():0;}
SCStats sc_stats(SCDevice *d){
    if(!d)return {};
    return {d->rendered.load(),d->missing.load(),d->underruns.load(),d->drops.load(),
        d->invalid.load(),d->maxTicks.load(),d->audio.approximate(),d->peak.load()};
}
uint32_t SCDevice::render(float *l,float *r,uint32_t n) noexcept {
    const float g=target.load(memory_order_relaxed);
    const uint64_t base=rendered.load(memory_order_relaxed);
    float p=0;
    const auto got=audio.read(n,[&](const sc::Stereo& v,uint32_t i) noexcept {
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
    const auto sent=analysis.write(n,[&](sc::Tap& t,uint32_t i) noexcept {t={{l[i],r[i]},base+i};});
    if(sent<n)drops.store(drops.load(memory_order_relaxed)+n-sent,memory_order_relaxed);
    peak.store(p,memory_order_relaxed);
    rendered.store(base+n,memory_order_relaxed);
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
