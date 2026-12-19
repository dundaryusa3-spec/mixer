#include "../Kernel/Kernel.hpp"
#include <Accelerate/Accelerate.h>
#include <new>
#include <numbers>
#include <limits>
struct SCAnalyzer {
    static constexpr unsigned N=2048, half=N/2, hop=256;
    FFTSetup setup=vDSP_create_fftsetup(11,kFFTRadix2);
    alignas(64) float signal[2][N]{},window[N]{},time[N]{},re[half]{},im[half]{};
    float sum=0;
    unsigned pos=0,filled=0,since=0;
    uint64_t next=0;
    SCAnalyzer(){
        for(unsigned i=0;i<N;++i){
            window[i]=float(0.5-0.5*std::cos(2*std::numbers::pi*i/N));sum+=window[i];
        }
    }
    ~SCAnalyzer(){if(setup)vDSP_destroy_fftsetup(setup);}
    void tap(const sc::Tap &t) noexcept {
        if(next!=t.frame){pos=filled=since=0;}
        next=t.frame+1;
        signal[0][pos]=t.value.l;signal[1][pos]=t.value.r;
        pos=(pos+1)&(N-1);filled=std::min(filled+1,N);++since;
    }
    void fft(float *power,float *wave){
        std::fill_n(power,half+1,0.f);
        for(unsigned c=0;c<2;++c){
            for(unsigned i=0;i<N;++i)time[i]=signal[c][(pos+i)&(N-1)];
            if(c==0)for(unsigned j=0;j<half;++j){
                wave[2*j]=std::min(time[2*j],time[2*j+1]);
                wave[2*j+1]=std::max(time[2*j],time[2*j+1]);
            }
            vDSP_vmul(time,1,window,1,time,1,N);
            DSPSplitComplex z{re,im};
            vDSP_ctoz(reinterpret_cast<const DSPComplex*>(time),2,&z,1,half);
            vDSP_fft_zrip(setup,&z,1,11,FFT_FORWARD);
            // Real vDSP forward transform has a factor of two. DC and Nyquist
            // are packed separately and have no negative-frequency partner.
            power[0]+=0.25f*re[0]*re[0];
            power[half]+=0.25f*im[0]*im[0];
            for(unsigned i=1;i<half;++i)power[i]+=re[i]*re[i]+im[i]*im[i];
        }
        for(unsigned i=0;i<=half;++i)power[i]=std::sqrt(power[i]*0.5f)/sum;
    }
};
SCAnalyzer *sc_analyzer_create(){
    auto a=new(std::nothrow) SCAnalyzer;
    if(a&&!a->setup){delete a;return nullptr;}return a;
}
void sc_analyzer_destroy(SCAnalyzer *a){delete a;}
int sc_spectrum(SCDevice *d,SCAnalyzer *a,float *mag,float *wave,uint64_t *end){
    if(!d||!a||!mag||!wave||!end)return -1;
    const auto need=a->filled<a->N?a->N-a->filled:a->hop-a->since;
    d->analysis.read(need,[a](const sc::Tap&t,uint32_t) noexcept {a->tap(t);});
    if(a->filled<a->N||a->since<a->hop)return 0;
    a->since=0;a->fft(mag,wave);*end=a->next;return 1;
}
