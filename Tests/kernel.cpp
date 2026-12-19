#include "../Kernel/Kernel.hpp"
#include <thread>
#include <vector>
#include <cassert>
#include <cstdio>
#include <cstdlib>
#include <new>
#include <numbers>
static thread_local bool inRender=false;
void* operator new(std::size_t size) {
    if(inRender)std::abort();
    if(auto p=std::malloc(size?size:1))return p;
    throw std::bad_alloc();
}
void operator delete(void*p) noexcept{std::free(p);}
void operator delete(void*p,std::size_t) noexcept{std::free(p);}
void* operator new(std::size_t size, std::align_val_t alignment) {
    if(inRender)std::abort();
    void *p=nullptr;
    if(posix_memalign(&p,static_cast<std::size_t>(alignment),size?size:1)==0)return p;
    throw std::bad_alloc();
}
void operator delete(void*p,std::align_val_t) noexcept{std::free(p);}
void operator delete(void*p,std::size_t,std::align_val_t) noexcept{std::free(p);}

static void testAlignedTracks(){
    constexpr unsigned frames=384;
    for(double hz:{44100.,48000.}){
        auto d=sc_create(hz);assert(d);
        d->gain=1;sc_gain(d,1);
        std::array<float,frames*8> input{};
        std::array<float,frames> left{},right{},expectedL{},expectedR{};
        for(unsigned k=0;k<4;++k){
            // Distinct gains expose swapped stems. Start with smoothing settled.
            const float gain=(k+1)*.25f;
            d->strips[k].g=gain;sc_channel(d,k,gain,0,0);
            const float a=(1u<<k)/32.f,b=-(1<<(3-k))/32.f;
            // Isolated impulses and four-way coincidences around block edges.
            for(unsigned t:{7u+13*k,62u,63u,126u,127u,383u}){
                input[8*t+2*k]=a;input[8*t+2*k+1]=b;
                expectedL[t]+=a*gain;expectedR[t]+=b*gain;
            }
        }
        assert(sc_tracks(d,input.data(),92)==92);
        assert(sc_tracks(d,input.data()+8*92,frames-92)==frames-92);
        unsigned offset=0;
        for(unsigned n:{63u,64u,257u}){
            inRender=true;
            const auto got=d->render(left.data()+offset,right.data()+offset,n);
            inRender=false;
            assert(got==n);offset+=got;
        }
        assert(offset==frames&&sc_stats(d).missing==0);
        for(unsigned t=0;t<frames;++t){
            assert(left[t]==expectedL[t]&&right[t]==expectedR[t]);
        }
        sc_destroy(d);
    }
    puts("PASS sc_tracks four stereo stems, sample alignment, render new guard at 44.1/48 kHz");
}
int main(){
    testAlignedTracks();
    sc::Ring<uint64_t,64> ring;
    constexpr uint64_t end=2000000;
    std::thread sender([&]{
        uint64_t k=0;
        while(k<end){auto n=ring.write(uint32_t(std::min<uint64_t>(end-k,37)),[&](auto& x,auto i){x=k+i;});k+=n;}
    });
    uint64_t j=0;
    while(j<end)ring.read(19,[&](auto x,auto){assert(j==x);++j;});
    sender.join();
    assert(!sc_create(0));
    auto d=sc_create(48000);assert(d);
    float l[512]{},r[512]{};
    std::array<float,34000> input{}; input.fill(0.25f);
    input[0]=NAN;input[1]=INFINITY;
    assert(sc_push(d,input.data(),17000)==16384);
    assert(!sc_push(d,input.data(),1));
    for(int i=0;i<32;i++){
        inRender=true;auto n=d->render(l,r,512);inRender=false;
        assert(n==512);
        for(int k=0;k<512;k++)assert(std::isfinite(l[k])&&std::isfinite(r[k]));
    }
    assert(sc_space(d)==16384);
    assert(sc_push(d,input.data()+2,7)==7);
    assert(d->render(l,r,128)==7);
    auto s=sc_stats(d);
    assert(s.tapDrops==128&&s.missing==121&&s.underruns==1&&l[127]==0&&r[127]==0);
    sc_destroy(d);
    puts("PASS SPSC 2M, full/empty, nonfinite samples, allocation guard, underrun, tap overflow");
#ifdef __APPLE__
    for(double rate:{44100.,48000.}){
        auto dev=sc_create(rate);
        auto a=sc_analyzer_create();assert(a);
        float m[1025]{},wave[2048]{};uint64_t frame=0;
        for(int test=0;test<3;++test){
            for(int i=0;i<2048;++i){
                float x=test==0?float(0.5*std::sin(2*std::numbers::pi*32*i/2048)):test==1?0.25f:(i%2?-0.25f:0.25f);
                input[2*i]=x;input[2*i+1]=-x;
            }
            dev->gain=1;sc_gain(dev,1);
            assert(sc_push(dev,input.data(),2048)==2048);
            for(int k=0;k<4;k++)dev->render(l,r,512);
            int n=0;
            while(sc_spectrum(dev,a,m,wave,&frame)>0)++n;
            assert(n==(test==0?1:8));assert(frame==uint64_t(test+1)*2048);
            assert(std::abs(m[test==0?32:test==1?0:1024]-(test==0?.5f:.25f))<1e-4);
        }
        sc_analyzer_destroy(a);sc_destroy(dev);
    }
    puts("PASS vDSP 44.1/48 kHz, stereo anti-phase, DC, Nyquist, hop timing");
#endif
}
