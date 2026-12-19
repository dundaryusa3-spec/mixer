#include "../Kernel/Studio.h"
#include <cassert>
#include <cmath>
#include <numbers>
#include <vector>
#include <algorithm>
#include <cstdio>
using Vec=std::vector<float>;
constexpr int hz=48000, n=hz, a=12000, b=36000;
double phase(int i,double f){return 2*std::numbers::pi*i*f/hz;}
Vec tone(double f,double bias=0){
    Vec x(n*2);
    for(int i=0;i<n;i++)x[i*2]=-(x[i*2+1]=float(0.32*std::sin(phase(i,f)+bias)));
    return x;
}
double mag(const Vec& x,double f,int left=17000,int right=31000){
    double re=0,im=0;
    for(int j=left;j<right;j++){
        re+=x[j*2]*std::cos(phase(j,f));im+=x[j*2]*std::sin(phase(j,f));
    }
    return std::hypot(re,im)*2/(right-left);
}
void check(const Vec& x){
    for(int i=0;i<n;i++){assert(std::isfinite(x[i*2]));assert(std::abs(x[i*2]+x[i*2+1])<2e-4);}
}
int main(){
    auto dry=tone(440),wet=tone(2000),orig=dry;
    assert(sc_edit(dry.data(),wet.data(),n,a,b,500,0,24000,hz)==0);
    check(dry);
    for(int i=0;i<n;i++)if(i<=a||i>=b-1)for(int c=0;c<2;c++)assert(dry[2*i+c]==orig[2*i+c]);
    assert(mag(dry,2000)>.31 && mag(dry,440)<.001);
    dry=orig;
    assert(sc_edit(dry.data(),wet.data(),n,a,b,200,1600,2300,hz)==0);
    assert(mag(dry,440)>.31 && mag(dry,2000)>.31);
    auto inverted=tone(440,std::numbers::pi);
    assert(sc_edit(dry.data(),inverted.data(),n,0,1000,500,0,22050,44100)==0);
    assert(sc_edit(dry.data(),wet.data(),n,-2,200,5,0,20000,hz)==1);
    assert(sc_edit(dry.data(),wet.data(),n,a,b,1,10,40000,hz)==1);
    dry=orig;
    assert(sc_voice(dry.data(),n,0,0)==0);assert(dry==orig);
    for(float semitones:{-12.f,-5.f,7.f,12.f}){
        dry=orig;
        assert(sc_voice(dry.data(),n,semitones,0)==0);
        const auto expected=440*std::exp2(semitones/12.);
        printf("pitch %g -> %.2f Hz, magnitude %.4f; residual %.4f\n",semitones,expected,mag(dry,expected),mag(dry,440));
        check(dry);assert(mag(dry,expected)>.02);assert(mag(dry,440)<.01);
    }
    auto voice=orig;
    assert(sc_voice(voice.data(),n,0,5)==0);assert(mag(voice,440)>.02);
    assert(sc_voice(voice.data(),n,13,0)==1);
    for(int n0:{1,2,3,16,255,256,257,511,2047,2051}){
        Vec tiny(n0*2,.1f),dst(n0*2,0);
        assert(sc_edit(dst.data(),tiny.data(),n0,0,n0,120,0,24000,hz)==0);
        assert(sc_voice(tiny.data(),n0,-2,1)==0);
    }
    puts("PASS phase vocoder, stereo coherence, band splice, timing edges and safety checks");
}
