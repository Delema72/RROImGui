#pragma once
#include <algorithm>
#include <cmath>

namespace offline_pump {
struct Levels { int engine=20, brake=20, handling=20; bool linked=true; };
struct Input { int gear=1; bool gas=false, brake=false, handbrake=false, torqueCurve=false; };
struct Profile {
    double power=1, brake=1, handbrake=1, sideGrip=1, forwardGrip=1;
    double inertia=1, clutch=1, clutchFloor=0, shift=1, throttle=1, brakeInput=1;
    bool boost=false;
};
inline int clampLevel(int v) { return std::clamp(v, 1, 100); }
inline Profile profile(Levels l, Input i) {
    const int e=clampLevel(l.engine), b=clampLevel(l.linked?l.engine:l.brake),
              h=clampLevel(l.linked?l.engine:l.handling);
    const double ex=std::max(0,e-20)/80.0, bx=std::max(0,b-20)/80.0, hx=std::max(0,h-20)/80.0;
    Profile p;
    p.boost=e>20 && i.gear>=2 && i.gas && !i.brake && !i.handbrake;
    p.power=e>20?(p.boost?1.20+ex*5.00:1.20):1+e*.01;
    p.brake=b>20?1.20+bx*4.05:1+b*.01;
    p.handbrake=b>20?1.20+bx*.55:1+b*.01;
    p.sideGrip=h>20?1.20+hx*1.60:1+h*.01;
    p.forwardGrip=std::max(1+ex*1.80,1+hx*1.80);
    p.inertia=i.torqueCurve?1/p.power:1;
    p.clutch=p.power*(p.boost?2.5:1.5);
    p.clutchFloor=p.boost?3500:0;
    p.shift=e<=20?1-e*.025:.50*(1-ex);
    p.throttle=e<=20?1-e*.020:.60*(1-ex);
    p.brakeInput=b<=20?1-b*.020:.60*(1-bx);
    return p;
}
inline double shiftTime(Levels l,double base) {
    int e=clampLevel(l.engine); double ex=std::max(0,e-20)/80.0;
    return e<=20?base*(1-e*.025):std::max(.015,base*.50*(1-ex)+.015*ex);
}
inline double inputTime(int level,double base,double floor) {
    int n=clampLevel(level);double x=std::max(0,n-20)/80.0;
    return n<=20?base*(1-n*.020):std::max(floor,base*.60*(1-x)+floor*x);
}
} // namespace offline_pump
