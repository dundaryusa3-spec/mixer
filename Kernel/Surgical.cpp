// Offline workers only. No allocations or file access are added to the audio callback.
// Paired real FFT packs L + iR. Per-call memory is bounded independently of song length.
#include "Studio.h"
#include <algorithm>
#include <array>
#include <cmath>
#include <complex>
#include <numbers>
#include <limits>
#include <memory>

namespace {
using C = std::complex<float>;
constexpr int N=2048, H=256, K=N/2;
constexpr float pi=std::numbers::pi_v<float>, tau=2*pi;
constexpr float normOLA=8.f*H/(3*N); // sum of squared periodic Hann windows = 3N/(8H)
using Time=std::array<C,N>;
using Spectrum=std::array<C,K+1>;
struct Pair { Spectrum l{},r{}; };
using Curve=std::array<float,K+1>;

inline float clean(float v){return std::isfinite(v)?v:0.f;}
inline float raised(float t){
    if(t<=0)return 0;
    if(t>=1)return 1;
    return .5f-.5f*std::cos(pi*t);
}
inline C unit(float t){return C(std::cos(t),std::sin(t));}
inline float sign(int k){return (k&1)?-1.f:1.f;}
inline C dot(const Pair& a,const Pair& b,int k){
    return a.l[k]*std::conj(b.l[k])+a.r[k]*std::conj(b.r[k]);
}
struct Transform {
    Time work{},ola{};
    std::array<C,K> tw{};
    std::array<float,N> window{};
    std::array<int,N> rev{};
    Transform(){
        for(int k=0;k<K;k++)tw[k]=unit(-tau*k/N);
        for(int i=0;i<N;i++){
            window[i]=.5f-.5f*std::cos(tau*i/N);
            rev[i]=(rev[i/2]>>1)|((i&1)*K);
        }
    }
    void fft(bool inverse){
        for(int i=0;i<N;i++)if(i<rev[i])std::swap(work[i],work[rev[i]]);
        for(int m=1;m<N;m*=2){
            const int stride=K/m;
            for(int base=0;base<N;base+=2*m){
                for(int j=0;j<m;j++){
                    const C a=work[base+j],b=work[base+j+m]*(inverse?std::conj(tw[j*stride]):tw[j*stride]);
                    work[base+j]=a+b;
                    work[base+j+m]=a-b;
                }
            }
        }
    }
    void analyze(const float* in,int frames,int start,Pair& s){
        for(int i=0;i<N;i++){
            int t=start+i;
            work[i]=(t<0||t>=frames)?C{}:window[i]*C(clean(in[2*t]),clean(in[2*t+1]));
        }
        fft(false);
        for(int i=0;i<=K;i++){
            C a=work[i],b=std::conj(work[(N-i)&(N-1)]);
            s.l[i]=(a+b)*.5f;
            s.r[i]=(a-b)*C(0,-.5f);
        }
    }
    void synthesize(const Pair& s,int start){
        for(int k=0;k<=K;k++){
            const C ilr=C(0,1)*s.r[k];
            work[k]=s.l[k]+ilr;
            if(k>0&&k<K)work[N-k]=std::conj(s.l[k]-ilr);
        }
        fft(true);
        for(int j=0;j<N;j++)ola[(start+j)&(N-1)]+=work[j]*(window[j]*normOLA/N);
    }
    C take(int t){
        auto& slot=ola[t&(N-1)];
        auto y=slot;slot={};return y;
    }
};
struct Edit {
    Transform tr;
    Pair before,after;
    Curve band{},leftAngle{},rightAngle{};
    // One common phase correction per stereo bin preserves interchannel delay.
    // Estimate at both seams from Hann-windowed contextual spectra.
    void estimate(const float* dry,const float* wet,int n,int seam,Curve& angle){
        Spectrum cross{};
        Curve magA{},magB{};
        for(int i=-2;i<=2;i++){
            const int offset=seam-K+i*H;
            tr.analyze(dry,n,offset,before);
            tr.analyze(wet,n,offset,after);
            for(int k=1;k<K;k++){
                cross[k]+=dot(before,after,k);
                magA[k]+=dot(before,before,k).real();
                magB[k]+=dot(after,after,k).real();
            }
        }
        for(int k=1;k<K;k++){
            float confidence=std::abs(cross[k])/std::sqrt(magA[k]*magB[k]+1e-18f);
            angle[k]=std::arg(cross[k])*raised((confidence-.3f)/.5f);
        }
    }
    void run(float* dry,const float* wet,int n,int start,int end,int fade,float lo,float hi,float rate){
        const float low=lo*N/rate,high=hi*N/rate;
        // Two-bin anti-ringing transition, also effective for a sub-bin selection.
        for(int k=0;k<=K;k++){
            const float l=lo<=0?1.f:raised((k-low+1.f)*.5f);
            const float r=hi>=rate*.5f?1.f:raised((high-k+1.f)*.5f);
            band[k]=l*r;
        }
        estimate(dry,wet,n,start,leftAngle);
        estimate(dry,wet,n,end,rightAngle);
        const int size=end-start;
        const int ramp=std::min(std::max(1,fade),(size-1)/2);
        const int lock=std::min(std::max(N,2*ramp),size/2);
        for(int t=start-N+H;t<end;t+=H){
            tr.analyze(dry,n,t,before);
            tr.analyze(wet,n,t,after);
            const int mid=std::clamp(t+K,start,end);
            float a=lock?raised(1-float(mid-start)/lock):0;
            float b=lock?raised(1-float(end-mid)/lock):0;
            for(int k=0;k<=K;k++){
                C rot=unit(a*leftAngle[k]+b*rightAngle[k]);
                after.l[k]=band[k]*(after.l[k]*rot-before.l[k]);
                after.r[k]=band[k]*(after.r[k]*rot-before.r[k]);
            }
            tr.synthesize(after,t);
            for(int j=t;j<t+H;j++){
                const C diff=tr.take(j);
                if(j<start||j>=end)continue;
                const float w=ramp?raised(float(std::min(j-start,end-1-j))/ramp):1.f;
                if(w==0)continue;
                dry[2*j]=clean(dry[2*j]+diff.real()*w);
                dry[2*j+1]=clean(dry[2*j+1]+diff.imag()*w);
            }
        }
    }
};

struct Voice {
    Transform tr;
    Pair prev,in,out;
    Curve power{},env{},phase{},lastPhase{},frequency{};
    std::array<int,K+1> owner{},lastOwner{};
    std::array<double,K+2> integral{};
    static C shifted(const Spectrum& src,float x){
        int k=int(x);
        float f=x-k;
        return sign(k)*((1.f-f)*src[k]-f*src[k+1]);
    }
    void frame(float ratio,float formant,bool first){
        for(int k=0;k<=K;k++){
            power[k]=std::max(0.f,dot(in,in,k).real());
            integral[k+1]=integral[k]+power[k];
        }
        // RMS spectral envelope (roughly 400 Hz span at 48 kHz).
        for(int k=0;k<=K;k++){
            int lo=std::max(0,k-8), hi=std::min(K,k+8);
            env[k]=std::sqrt(float((integral[hi+1]-integral[lo])/(hi+1-lo))+1e-12f);
        }
        int prior=0;
        for(int k=1;k<=K;k++){
            if(k<K && !(power[k]>=power[k-1] && power[k]>power[k+1]))continue;
            // Assign each identity-locked region to its closest spectral peak.
            int boundary=(k+prior)/2;
            for(int j=prior;j<k;j++)owner[j]=j<=boundary?prior:k;
            prior=k;
        }
        owner[K]=K;
        for(int k=0;k<=K;k++)if(owner[k]==k){
            float expected=tau*k*H/N;
            const C cross=dot(in,prev,k);
            float offset=first||std::norm(cross)<1e-16f?0:std::remainder(std::arg(cross)-expected,tau);
            const float advance=expected+offset;
            frequency[k]=advance*N/(tau*H);
            phase[k]=first?0:std::remainder(lastPhase[lastOwner[k]]+(ratio-1)*advance,tau);
        }
        out.l.fill({});out.r.fill({});
        for(int j=1;j<K;j++){
            float x=j/ratio;
            if(x>=K)continue;
            const int pk=owner[std::clamp(int(x+.5f),0,K)];
            const float source=j-(ratio-1)*frequency[pk];
            if(source<0||source>=K)continue;
            const int src=std::clamp(int(source+.5f),0,K);
            const int target=std::clamp(int(j/formant+.5f),0,K);
            const float correction=std::clamp(env[target]/env[src],.16f,6.f);
            C z=sign(j)*correction*unit(phase[pk]);
            out.l[j]=shifted(in.l,source)*z;
            out.r[j]=shifted(in.r,source)*z;
        }
        lastOwner=owner;lastPhase=phase;prev=in;
    }
    void run(float* stereo,int n,float pitch,float formant){
        float ratio=std::exp2(pitch/12.f),color=std::exp2(formant/12.f);
        for(int t=-N+H;t<n;t+=H){
            tr.analyze(stereo,n,t,in);
            frame(ratio,color,t==-N+H);
            tr.synthesize(out,t);
            for(int j=t;j<t+H;j++){
                C y=tr.take(j);
                if(j<0||j>=n)continue;
                stereo[2*j]=std::clamp(clean(y.real()),-1.f,1.f);
                stereo[2*j+1]=std::clamp(clean(y.imag()),-1.f,1.f);
            }
        }
    }
};
constexpr int maxFrames=(std::numeric_limits<int>::max()-4*N)/2;
}

extern "C" int sc_edit(float* dry,const float* wet,int frames,int start,int end,int fade,float low,float high,float hz) try {
    if(!dry||!wet||frames<=0||frames>maxFrames||start<0||start>=end||end>frames||fade<0||
       !std::isfinite(hz)||hz<8000||hz>192000||!(low>=0&&high>low&&high<=hz*.5f))return 1;
    if(dry!=wet)std::make_unique<Edit>()->run(dry,wet,frames,start,end,fade,low,high,hz);
    return 0;
} catch(...){return 2;}
extern "C" int sc_voice(float* stereo,int frames,float pitch,float formant) try {
    if(!stereo||frames<1||frames>maxFrames||!(std::abs(pitch)<=12&&std::abs(formant)<=12))return 1;
    if(pitch!=0||formant!=0)std::make_unique<Voice>()->run(stereo,frames,pitch,formant);
    return 0;
} catch(...){return 2;}
