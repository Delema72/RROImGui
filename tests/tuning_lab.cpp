#include "../src/tuning_lab.h"
#include <cassert>
#include <cmath>
#include <cstdio>
using namespace tune_lab;
static Bench run(Levels l, bool braking, double dt) {
    Bench b; b.levels=l; b.start(braking);
    for (int i=0; i<20000 && b.running(); ++i) b.advance(dt);
    assert(b.phase==Phase::Complete);
    assert(std::isfinite(b.seconds) && b.seconds>0);
    assert(std::isfinite(b.distance) && b.distance>0);
    assert(std::abs(b.speed-(braking?0:target))<1e-8);
    return b;
}
int main() {
    Levels base, full;
    full.full();
    auto a=run(base,false,1.0/60), b=run(full,false,1.0/60);
    auto c=run(base,true,1.0/60), d=run(full,true,1.0/60);
    assert(b.seconds<a.seconds && d.distance<c.distance);
    Levels turbo=base; turbo.turbo=true;
    auto t=run(turbo,false,1.0/120);
    assert(t.seconds<a.seconds);
    auto f=run(full,false,1.0/120);
    assert(std::abs(f.seconds-b.seconds)<1e-7);
    Levels bounds; bounds.engine=500; bounds.brake=-1; bounds.handling=500; bounds.linked=false;
    assert(std::abs(model(bounds).powerKW-model(full).powerKW)<1e-7);
    assert(model(bounds).brakeG<=model(bounds).gripG);
    Bench idle; idle.advance(5.0); assert(idle.speed==0);
    idle.start(false); idle.advance(NAN); assert(idle.speed==0);
    idle.reset(); assert(idle.phase==Phase::Idle);
    std::printf("0-100 base %.2fs; full %.2fs; base turbo %.2fs; braking %.1fm -> %.1fm\n",
               a.seconds,b.seconds,t.seconds,c.distance,d.distance);
}
