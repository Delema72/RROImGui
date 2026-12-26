#include "offline_pump.h"
#include "offline_pump_model.h"
#include <dlfcn.h>
#include <cstdint>
#include <cstring>
#include <cmath>
#include <chrono>
#include <initializer_list>
#include <array>
#include <vector>
#include <string>

namespace offline_pump {
namespace {
using P=void*;
struct Api {
    P (*domain_get)();
    const P* (*assemblies)(P,size_t*);
    P (*image)(P);
    const char* (*image_name)(P);
    P (*klass)(P,const char*,const char*);
    P (*class_type)(P);
    P (*type_object)(P);
    P (*methods)(P,P*);
    const char* (*method_name)(P);
    uint32_t (*param_count)(P);
    P (*param_type)(P,uint32_t);
    P (*return_type)(P);
    P (*invoke)(P,P,P*,P*);
    P (*unbox)(P);
    char* (*type_name)(P);
    void (*release)(P);
    P (*object_class)(P);
    bool (*assignable)(P,P);
    P (*field)(P,const char*);
    P (*field_type)(P);
    size_t (*field_offset)(P);
    uint32_t (*field_flags)(P);
    void (*read)(P,P,P);
    void (*write)(P,P,P);
    uint32_t (*hold)(P,bool);
    P (*target)(uint32_t);
    void (*drop)(uint32_t);
    uintptr_t (*array_length)(P);
    bool load() {
#define GET(F,S) F=reinterpret_cast<decltype(F)>(dlsym(RTLD_DEFAULT,S)); if(!F)return false
        GET(domain_get,"il2cpp_domain_get"); GET(assemblies,"il2cpp_domain_get_assemblies");
        GET(image,"il2cpp_assembly_get_image"); GET(image_name,"il2cpp_image_get_name");
        GET(klass,"il2cpp_class_from_name"); GET(class_type,"il2cpp_class_get_type");
        GET(type_object,"il2cpp_type_get_object"); GET(methods,"il2cpp_class_get_methods");
        GET(method_name,"il2cpp_method_get_name"); GET(param_count,"il2cpp_method_get_param_count");
        GET(param_type,"il2cpp_method_get_param"); GET(return_type,"il2cpp_method_get_return_type"); GET(invoke,"il2cpp_runtime_invoke");
        GET(unbox,"il2cpp_object_unbox"); GET(type_name,"il2cpp_type_get_name"); GET(release,"il2cpp_free");
        GET(object_class,"il2cpp_object_get_class"); GET(assignable,"il2cpp_class_is_assignable_from");
        GET(field,"il2cpp_class_get_field_from_name"); GET(field_type,"il2cpp_field_get_type");
        GET(field_offset,"il2cpp_field_get_offset"); GET(field_flags,"il2cpp_field_get_flags");
        GET(read,"il2cpp_field_get_value"); GET(write,"il2cpp_field_set_value");
        GET(hold,"il2cpp_gchandle_new"); GET(target,"il2cpp_gchandle_get_target");
        GET(drop,"il2cpp_gchandle_free"); GET(array_length,"il2cpp_array_length");
#undef GET
        return true;
    }
};
static Api a{};
static bool ready=false;
static const char* info="Disabled";
static P photon=nullptr, app=nullptr, unityObject=nullptr, behaviour=nullptr;
static P ctrl=nullptr, dt=nullptr, axles=nullptr, axle=nullptr, wheel=nullptr, clutch=nullptr;
static P offlineGetter=nullptr, reachGetter=nullptr, findOne=nullptr, findMany=nullptr, aliveMethod=nullptr, enabledMethod=nullptr;
static uint32_t typeHandle=0;
static auto nextScan=std::chrono::steady_clock::time_point{};
static P findClass(const char* image,const char* ns,const char* name) {
    P domain=a.domain_get();if(!domain)return nullptr;
    size_t n=0;const P* list=a.assemblies(domain,&n);if(!list||n>4096)return nullptr;
    for(size_t i=0;i<n;++i){P im=list[i]?a.image(list[i]):nullptr; const char* nm=im?a.image_name(im):nullptr;
        if(nm&&strcmp(nm,image)==0)return a.klass(im,ns,name);}
    return nullptr;
}
static bool typeEquals(P t,const char* expected) {
    if(!t)return false;
    char* n=a.type_name(t);bool result=n&&strcmp(n,expected)==0;if(n)a.release(n);return result;
}
static P method(P c,const char* name,const char* arg=nullptr) {
    if(!c)return nullptr;
    P it=nullptr;
    while(P m=a.methods(c,&it)){
        const char* n=a.method_name(m);if(!n||strcmp(n,name))continue;
        if(a.param_count(m)!=(arg?1u:0u))continue;
        if(!arg||typeEquals(a.param_type(m,0),arg))return m;
    }
    return nullptr;
}
static P invoke(P m,P instance,P* args=nullptr) {
    if(!m)return nullptr;
    P ex=nullptr;P result=a.invoke(m,instance,args,&ex);return ex?nullptr:result;
}
template<class T> static bool result(P m,P instance,T& out,P* args=nullptr) {
    P obj=invoke(m,instance,args);if(!obj)return false;P data=a.unbox(obj);if(!data)return false;memcpy(&out,data,sizeof out);return true;
}
static bool isa(P obj,P c) { return obj&&c&&a.assignable(c,a.object_class(obj)); }
static bool alive(P p) {
    if(!isa(p,unityObject))return false;
    bool ok=false;P args[]={p};return result(aliveMethod,nullptr,ok,args)&&ok;
}
static bool offline() {
    bool isOffline=false;int reach=-1;
    // Do not set offline mode or modify network state. Both read-only gates must pass.
    return result(offlineGetter,nullptr,isOffline)&&isOffline &&
           result(reachGetter,nullptr,reach)&&reach==0;
}
struct Field { const char* name;const char* type;size_t offset;P id=nullptr; };
#define F(N,T,O) Field{N,T,O,nullptr}
static Field ctrlDt=F("drivetrain","Drivetrain",0x78), ctrlAx=F("axles","Axles",0x88);
static Field ctrlStarted=F("gameStarted","System.Boolean",0x18), ctrlGas=F("throttleInput","System.Single",0x60);
static Field ctrlThrTime=F("throttleTime","System.Single",0xA0), ctrlBrakeTime=F("brakesTime","System.Single",0xAC);
static Field ctrlTCS=F("TCS","System.Boolean",0xD0), dtRevLimiter=F("revLimiter","System.Boolean",0xA6);
static Field dtClutch=F("clutch","Clutch",0x28), dtCtrl=F("carController","CarController",0x30), dtAx=F("axles","Axles",0x40);
static Field dtCurve=F("engineTorqueFromFile","System.Boolean",0x18),dtGear=F("gear","System.Int32",0x184),dtGas=F("throttle","System.Single",0x134);
static Field dtPower=F("maxPower","System.Single",0x68),dtTorque=F("maxTorque","System.Single",0x70),
 dtOriginal=F("originalMaxPower","System.Single",0x78),dtNetPower=F("maxNetPower","System.Single",0x7C),
 dtNetTorque=F("maxNetTorque","System.Single",0x84),dtEngineInertia=F("engineInertia","System.Single",0xB4),
 dtDriveInertia=F("drivetrainInertia","System.Single",0xB8),dtShift=F("shiftTime","System.Single",0x100),
 dtClutchTorque=F("clutchMaxTorque","System.Single",0x104),dtMultiplier=F("powerMultiplier","System.Single",0x1D0);
static Field clutchTorque=F("maxTorque","System.Single",0x10);
static Field axFront=F("frontAxle","Axle",0x28),axRear=F("rearAxle","Axle",0x30);
static Field axleLeft=F("leftWheel","Wheel",0x10),axleRight=F("rightWheel","Wheel",0x18);
static Field axleBrake=F("brakeFrictionTorque","System.Single",0x48),axleHB=F("handbrakeFrictionTorque","System.Single",0x4C),
 axleFwd=F("forwardGripFactor","System.Single",0x58),axleSide=F("sidewaysGripFactor","System.Single",0x5C);
static Field wheelBrake=F("brakeFrictionTorque","System.Single",0x180),wheelHB=F("handbrakeFrictionTorque","System.Single",0x184),
 wheelFwd=F("forwardGripFactor","System.Single",0x1A8),wheelSide=F("sidewaysGripFactor","System.Single",0x1A4),
 wheelInput=F("brake","System.Single",0x218),wheelHand=F("handbrake","System.Single",0x21C);
#undef F
static bool bind(P c,std::initializer_list<Field*> fields){
    if(!c)return false;
    for(auto f:fields){
        f->id=a.field(c,f->name);
        if(!f->id||!typeEquals(a.field_type(f->id),f->type)||
           a.field_offset(f->id)!=f->offset||(a.field_flags(f->id)&0x10))return false;
    }
    return true;
}
template<class T>static T get(P obj,const Field& f){T v{};a.read(obj,f.id,&v);return v;}
static bool initialize() {
    if(ready)return true;
    if(!a.load()){info="Runtime APIs unavailable";return false;}
    const char* game="Assembly-CSharp.dll";const char* unity="UnityEngine.CoreModule.dll";
    photon=findClass(game,"","PhotonNetwork");app=findClass(unity,"UnityEngine","Application");
    unityObject=findClass(unity,"UnityEngine","Object");behaviour=findClass(unity,"UnityEngine","Behaviour");
    ctrl=findClass(game,"","CarController");dt=findClass(game,"","Drivetrain");axles=findClass(game,"","Axles");
    axle=findClass(game,"","Axle");wheel=findClass(game,"","Wheel");clutch=findClass(game,"","Clutch");
    offlineGetter=method(photon,"get_offlineMode");reachGetter=method(app,"get_internetReachability");
    findOne=method(unityObject,"FindObjectOfType","System.Type");findMany=method(unityObject,"FindObjectsOfType","System.Type");
    aliveMethod=method(unityObject,"op_Implicit","UnityEngine.Object");enabledMethod=method(behaviour,"get_isActiveAndEnabled");
    if(!offlineGetter||!reachGetter||!findOne||!findMany||!aliveMethod||!enabledMethod||!ctrl||
       !typeEquals(a.return_type(offlineGetter),"System.Boolean")||
       !typeEquals(a.return_type(reachGetter),"UnityEngine.NetworkReachability")||
       !typeEquals(a.return_type(findOne),"UnityEngine.Object")||
       !typeEquals(a.return_type(findMany),"UnityEngine.Object[]")||
       !typeEquals(a.return_type(aliveMethod),"System.Boolean")||
       !typeEquals(a.return_type(enabledMethod),"System.Boolean")){info="Offline/vehicle API unavailable";return false;}
    if(!bind(ctrl,{&ctrlDt,&ctrlAx,&ctrlStarted,&ctrlGas,&ctrlThrTime,&ctrlBrakeTime,&ctrlTCS})||
       !bind(dt,{&dtClutch,&dtCtrl,&dtAx,&dtCurve,&dtGear,&dtGas,&dtPower,&dtTorque,&dtOriginal,&dtNetPower,&dtNetTorque,
          &dtEngineInertia,&dtDriveInertia,&dtShift,&dtClutchTorque,&dtMultiplier,&dtRevLimiter})||
       !bind(clutch,{&clutchTorque})||!bind(axles,{&axFront,&axRear})||
       !bind(axle,{&axleLeft,&axleRight,&axleBrake,&axleHB,&axleFwd,&axleSide})||
       !bind(wheel,{&wheelBrake,&wheelHB,&wheelFwd,&wheelSide,&wheelInput,&wheelHand})){
       info="Unsupported vehicle field layout";return false;
    }
    P typeObject=a.type_object(a.class_type(ctrl));
    typeHandle=typeObject?a.hold(typeObject,false):0;
    if(!typeHandle||a.target(typeHandle)!=typeObject){if(typeHandle)a.drop(typeHandle);typeHandle=0;info="Vehicle type unavailable";return false;}
    ready=true;return true;
}
struct Held {
    uint32_t h=0;
    Held()=default;Held(const Held&)=delete;Held& operator=(const Held&)=delete;
    ~Held(){clear();}
    bool set(P p){clear();h=p?a.hold(p,false):0;return h&&a.target(h)==p;}
    P get() const{return h?a.target(h):nullptr;}
    void clear(){if(h)a.drop(h);h=0;}
};
enum Role { Power,Torque,Original,NetPower,NetTorque,EngineInertia,DriveInertia,Shift,DtClutch,Multiplier,
    ClutchTorque,ThrottleTime,BrakeTime,AxleBrake,AxleHand,AxleFwd,AxleSide,WheelBrake,WheelHand,WheelFwd,WheelSide };
struct Slot { int owner; const Field* field; Role role; float base;bool rear; };
static Held owners[10]; // ctrl, drivetrain, axles, clutch, two axles, four wheels
static std::vector<Slot> slots;
static bool savedTCS=false,savedLimiter=false, capturedBools=false;
static P selected(){return owners[0].get();}
static bool attachedLive(int i) {
    P p=owners[i].get();if(!p)return false;
    return i==0||i==1||i==2||i>=6?alive(p):true;
}
static void restore() {
    if(!slots.empty()&&selected()&&alive(selected())){
        if(capturedBools){
            if(attachedLive(0))a.write(owners[0].get(),ctrlTCS.id,&savedTCS);
            if(attachedLive(1))a.write(owners[1].get(),dtRevLimiter.id,&savedLimiter);
        }
        for(auto& s:slots){
            if(attachedLive(s.owner)){
                P p=owners[s.owner].get();float v=s.base;a.write(p,s.field->id,&v);
            }
        }
    }
    slots.clear();capturedBools=false;for(auto& x:owners)x.clear();
}
static P uniqueCar() {
    P typeObject=typeHandle?a.target(typeHandle):nullptr;if(!typeObject)return nullptr;
    P args[]={typeObject};P arr=invoke(findMany,nullptr,args);
    if(!arr||a.array_length(arr)!=1)return nullptr;
    P car=invoke(findOne,nullptr,args);bool on=false;
    if(!isa(car,ctrl)||!alive(car)||!result(enabledMethod,car,on)||!on||!get<bool>(car,ctrlStarted))return nullptr;
    return car;
}
static bool graph(P car,P (&o)[10]) {
    o[0]=car;o[1]=get<P>(car,ctrlDt);o[2]=get<P>(car,ctrlAx);
    if(!isa(o[1],dt)||!alive(o[1])||!isa(o[2],axles)||!alive(o[2]))return false;
    if(get<P>(o[1],dtCtrl)!=car||get<P>(o[1],dtAx)!=o[2])return false;
    o[3]=get<P>(o[1],dtClutch);o[4]=get<P>(o[2],axFront);o[5]=get<P>(o[2],axRear);
    if(!isa(o[3],clutch)||!isa(o[4],axle)||!isa(o[5],axle)||o[4]==o[5])return false;
    for(int i=0;i<2;++i){o[6+i*2]=get<P>(o[4+i],axleLeft);o[7+i*2]=get<P>(o[4+i],axleRight);}
    for(int i=6;i<10;++i){if(!isa(o[i],wheel)||!alive(o[i]))return false;for(int j=6;j<i;++j)if(o[j]==o[i])return false;}
    return true;
}
static bool capture(P (&o)[10]){
    for(int i=0;i<10;++i)if(!owners[i].set(o[i])){restore();return false;}
    auto add=[&](int owner,const Field& f,Role role,bool rear=false){
        float v=get<float>(o[owner],f);
        if(!std::isfinite(v)||v<0||v>1e8f)return false;
        slots.push_back({owner,&f,role,v,rear});return true;
    };
    bool ok=add(0,ctrlThrTime,ThrottleTime)&&add(0,ctrlBrakeTime,BrakeTime)&&
       add(1,dtPower,Power)&&add(1,dtTorque,Torque)&&add(1,dtOriginal,Original)&&
       add(1,dtNetPower,NetPower)&&add(1,dtNetTorque,NetTorque)&&add(1,dtEngineInertia,EngineInertia)&&
       add(1,dtDriveInertia,DriveInertia)&&add(1,dtShift,Shift)&&add(1,dtClutchTorque,DtClutch)&&
       add(1,dtMultiplier,Multiplier)&&add(3,clutchTorque,ClutchTorque);
    for(int i=4;ok&&i<6;++i)ok=add(i,axleBrake,AxleBrake,i==5)&&add(i,axleHB,AxleHand,i==5)&&
         add(i,axleFwd,AxleFwd,i==5)&&add(i,axleSide,AxleSide,i==5);
    for(int i=6;ok&&i<10;++i)ok=add(i,wheelBrake,WheelBrake,i>=8)&&add(i,wheelHB,WheelHand,i>=8)&&
         add(i,wheelFwd,WheelFwd,i>=8)&&add(i,wheelSide,WheelSide,i>=8);
    if(!ok||get<float>(o[1],dtPower)<=0||get<float>(o[1],dtTorque)<=0||get<float>(o[1],dtMultiplier)<=0){slots.clear();restore();return false;}
    savedTCS=get<bool>(o[0],ctrlTCS);savedLimiter=get<bool>(o[1],dtRevLimiter);capturedBools=true;return true;
}
} // namespace
void tick(rro::PumpOptions& opt) {
    if(!opt.enabled){if(!slots.empty()){restore();info="Disabled; baseline restored";}return;}
    if(!initialize()){opt.enabled=false;return;}
    if(!offline()){restore();opt.enabled=false;info="Blocked: offline mode + no internet required";return;}
    const auto now=std::chrono::steady_clock::now();
    P car=selected();bool active=false;
    if(now>=nextScan){car=uniqueCar();nextScan=now+std::chrono::milliseconds(250);}
    if(car&&(!alive(car)||!result(enabledMethod,car,active)||!active||!get<bool>(car,ctrlStarted)))car=nullptr;
    P o[10]{};
    if(!car||!graph(car,o)){restore(); info="Awaiting one active offline car with valid components";return;}
    bool changed=false;for(int i=0;i<10;++i)if(owners[i].get()!=o[i])changed=true;
    if(changed){restore();if(!capture(o)){opt.enabled=false;info="Baseline unavailable";return;}}
    if(slots.empty())return;
    Levels l{opt.level_engine,opt.level_brake,opt.level_handle,opt.combine_levels};
    Input i{get<int>(o[1],dtGear),get<float>(o[1],dtGas)>=.01f||get<float>(o[0],ctrlGas)>=.01f,false,false,get<bool>(o[1],dtCurve)};
    for(int w=6;w<10;++w){if(get<float>(o[w],wheelInput)>.05f)i.brake=true;if(w>=8&&get<float>(o[w],wheelHand)>.1f)i.handbrake=true;}
    const auto p=profile(l,i);
    std::array<float,37> values{};
    if(slots.size()!=values.size()){restore();opt.enabled=false;info="Incomplete baseline";return;}
    size_t index=0;
    for(const auto& s:slots) {
        double base=s.base,v=base;bool slip=s.rear&&i.handbrake&&(clampLevel(l.linked?l.engine:l.handling)>20||clampLevel(l.linked?l.engine:l.brake)>20);
        switch(s.role){
            case Power:case Torque:case Original:case NetPower:case NetTorque:v*=p.power;break;
            case EngineInertia:case DriveInertia:v*=p.inertia;break;
            case Shift:v=shiftTime(l,base);break;
            case DtClutch:case ClutchTorque:v=std::max(base*p.clutch,p.clutchFloor);break;
            case Multiplier:if(i.torqueCurve)v*=p.power;break;
            case ThrottleTime:v=inputTime(l.engine,base,.01);break;
            case BrakeTime:v=inputTime(l.linked?l.engine:l.brake,base,.06);break;
            case AxleBrake:case WheelBrake:v*=p.brake;break;
            case AxleHand:case WheelHand:v*=p.handbrake;break;
            case AxleFwd:case WheelFwd:v*=slip?1:p.forwardGrip;break;
            case AxleSide:case WheelSide:v*=slip?.65:p.sideGrip;break;
        }
        if(!std::isfinite(v)||v<0||v>1e8){restore();opt.enabled=false;info="Invalid calculated value";return;}
        values[index++]=static_cast<float>(v);
    }
    if(!offline()){restore();opt.enabled=false;info="Offline gate changed";return;}
    for(size_t n=0;n<slots.size();++n)a.write(o[slots[n].owner],slots[n].field->id,&values[n]);
    bool tcs=clampLevel(l.engine)>20?false:savedTCS;bool limiter=p.boost?false:savedLimiter;
    a.write(o[0],ctrlTCS.id,&tcs);a.write(o[1],dtRevLimiter.id,&limiter);
    info="Applied to verified offline car; no network changes";
}
const char* status(){return info;}
} // namespace offline_pump
