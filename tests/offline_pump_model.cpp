#include "../src/offline_pump_model.h"
#include <cassert>
#include <cmath>
using namespace offline_pump;
static bool near(double a,double b) { return std::abs(a-b)<1e-8; }
int main() {
    Levels l;
    Input active{2,true,false,false,true};
    auto p=profile(l,active);
    assert(near(p.power,1.2) && near(p.brake,1.2) && !p.boost);
    l.engine=100;p=profile(l,active);
    assert(p.boost && near(p.power,6.2) && near(p.brake,5.25) && near(p.sideGrip,2.8));
    active.brake=true;p=profile(l,active);
    assert(!p.boost && near(p.power,1.2));
    active.brake=false;active.gear=1;p=profile(l,active);
    assert(!p.boost && near(p.power,1.2));
    l.linked=false;l.brake=1;l.handling=20;p=profile(l,active);
    assert(near(p.brake,1.01) && near(p.sideGrip,1.2));
    assert(near(shiftTime(l,.3),.015) && near(inputTime(100,.3,.01),.01));
    assert(near(inputTime(100,.3,.06),.06));
}
