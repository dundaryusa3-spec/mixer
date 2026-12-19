#include "../MorphCurve.hpp"
#include <cassert>
#include <cstdio>
int main(){
    studio::Curve c;
    float pcm[]={.2f,-.1f,.4f,-.3f};
    c.space(pcm,2);
    assert(pcm[0]==.2f&&pcm[3]==-.3f);
    c.base.width=0;
    c.space(pcm,2);
    assert(pcm[0]==pcm[2]&&pcm[1]==pcm[3]);
    c.span=10;c.keys={{0,.5,1,0},{1,.5,0,1}};
    assert(c.at(-1).x==0&&c.at(12).x==1&&c.at(5).mix(.5)==.5);
    for(int i=0;i<=1000;++i){
        auto p=c.at(.01*i);
        assert(p.mix(.001*i)>=0&&p.mix(.001*i)<=1);
        assert(std::abs(p.z+p.x-1.)<1e-9);
    }
    puts("PASS prompt blend trajectory, velocity and width");
}
