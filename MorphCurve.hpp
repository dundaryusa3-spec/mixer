#pragma once
#include <algorithm>
#include <array>
#include <cmath>
#include <cstdint>
#include <vector>

namespace studio {
struct Point {
    double x=.5,y=.5,z=0,width=.5;
    double mix(double u) const noexcept {
        return std::clamp(x+std::min(x,1.-x)*(2*y-1)*(2*u-1),0.,1.);
    }
};
struct Curve {
    Point base;
    double span=0;
    std::vector<Point> keys;
    Point at(double seconds) const noexcept {
        if(keys.empty()||span<=0)return base;
        const double k=std::clamp(seconds/span,0.,1.)*double(keys.size()-1);
        const auto j=static_cast<size_t>(k);
        if(j+1>=keys.size())return keys.back();
        const Point& a=keys[j];const Point& b=keys[j+1];
        auto lerp=[t=k-j](double u,double v){return u+t*(v-u);};
        return {lerp(a.x,b.x),lerp(a.y,b.y),lerp(a.z,b.z),lerp(a.width,b.width)};
    }
    // Planar stereo from the VAE. A neutral point leaves both channels bit-identical.
    void space(float* pcm,int n) const noexcept {
        if(!pcm||n<=0)return;
        if(keys.empty()&&base.width==.5&&base.z==0)return;
        for(int i=0;i<n;++i){
            const auto p=at(double(i)/48000.);
            const float g=float(1.+.5*p.z),w=float(2.*p.width);
            const float m=.5f*(pcm[i]+pcm[n+i]),s=.5f*(pcm[i]-pcm[n+i])*w;
            auto shape=[g](float a){return a*g/(1.f+(g-1.f)*std::abs(a));};
            pcm[i]=shape(m+s);pcm[n+i]=shape(m-s);
        }
    }
};
}
