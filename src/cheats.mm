#import "cheats.h"
#import "il2cpp_bridge.h"
#import <Foundation/Foundation.h>
#include <stdarg.h>
#include <stdio.h>
#include <string.h>
#include <pthread.h>
#include <unistd.h>

namespace rro {

static CheatState g_state;
static FILE* g_log_file = nullptr;
static pthread_mutex_t g_log_mu = PTHREAD_MUTEX_INITIALIZER;
static char g_log_buf[16384];
static int  g_log_len = 0;
static char g_log_path[1024] = {0};

CheatState& state() { return g_state; }

void logf(const char* fmt, ...) {
    pthread_mutex_lock(&g_log_mu);
    char tmp[1024];
    va_list ap; va_start(ap, fmt);
    int n = vsnprintf(tmp, sizeof(tmp), fmt, ap);
    va_end(ap);
    if (n > 0) {
        if (g_log_len + n >= (int)sizeof(g_log_buf)) {
            memmove(g_log_buf, g_log_buf + (g_log_len - 12000), 12000);
            g_log_len = 12000;
        }
        memcpy(g_log_buf + g_log_len, tmp, n);
        g_log_len += n;
        g_log_buf[g_log_len] = 0;
    }
    if (!g_log_path[0]) {
        NSArray* dirs = NSSearchPathForDirectoriesInDomains(NSDocumentDirectory, NSUserDomainMask, YES);
        NSString* doc = dirs.count ? dirs[0] : @"/tmp";
        snprintf(g_log_path, sizeof(g_log_path), "%s/rroimgui_log.txt", doc.UTF8String);
    }
    if (!g_log_file) g_log_file = fopen(g_log_path, "w");
    if (g_log_file) { fputs(g_log_buf, g_log_file); fflush(g_log_file); }
    pthread_mutex_unlock(&g_log_mu);
}

const char* last_log() { return g_log_buf; }

// --- pointer validation ---
static inline bool valid_ptr(void* p) {
    uintptr_t u = (uintptr_t)p;
    return u > 0x10000 && u < 0x7FFFFFFFFFFFULL;
}

// --- resolved classes/offsets ---
static void* g_car_select_class = nullptr;
static void* g_belaz_class      = nullptr;
static void* g_drivetrain_class = nullptr;
static void* g_car_ctrl_class   = nullptr;
static void* g_axles_class      = nullptr;
static void* g_wheel_class      = nullptr;

// CarSelect offsets
static int g_off_car_obscured = -1;
static int g_off_cena         = -1;
static int g_off_gemprice     = -1;
static int g_off_car_price    = -1;
static int g_off_pump_price   = -1;
static int g_off_pump_price_btn = -1;
static int g_off_car_prog     = -1;
static int g_off_pump_prog    = -1;
static int g_off_car_info     = -1;
static int g_off_pump_info    = -1;

// BelazEngine offsets
static int g_off_b_torque = -1;
static int g_off_b_brake  = -1;
static int g_off_b_damp   = -1;
static int g_off_b_angle  = -1;
static int g_off_b_thr    = -1;
static int g_off_b_hbrk   = -1;
static int g_off_b_rb     = -1;

// UILabel
static int g_off_ul_mtext = -1;
static int g_off_ul_mchanged = -1;

static void* g_s_zero = nullptr;
static void* g_belaz_inst = nullptr;
static float g_b_orig_torque = 0, g_b_orig_brake = 0, g_b_orig_damp = 0, g_b_orig_angle = 0;
static bool  g_b_captured = false;

static void* g_dt_inst = nullptr;
static void* g_cc_inst = nullptr;
static void* g_axles_inst = nullptr;
static void* g_wheels[4] = {0,0,0,0};
static void* g_axle_ptrs[2] = {0,0};
static void* g_clutch_ptr = nullptr;

// pump baseline
struct PumpBase {
    float maxPower = 0, maxTorque = 0, origMaxPower = 0, maxNetPower = 0, maxNetTorque = 0;
    float engineInertia = 0.3f, drivetrainInertia = 0.1f, shiftTime = 0.3f;
    float clutchMaxTorque = 0, clutchObjMaxTorque = 0, powerMult = 1.0f;
    float axleBrake[2] = {0,0}, axleHBrake[2] = {0,0};
    float axleGripFwd[2] = {1,1}, axleGripSide[2] = {1,1};
    float wheelBrake[4] = {0,0,0,0}, wheelHBrake[4] = {0,0,0,0};
    float wheelGripSide[4] = {1,1,1,1}, wheelGripFwd[4] = {1,1,1,1};
    float ctrlThrottleTime = 0.2f, ctrlBrakesTime = 0.2f;
    bool  ctrlTcs = false;
    bool  applied = false;
    void* applied_car = nullptr;
};
static PumpBase g_pump;

// --- ObscuredInt helpers ---
static inline void obscured_set_zero(void* base, int off) {
    if (!base || off <= 0) return;
    int* p = (int*)((uint8_t*)base + off);
    int key = p[0];
    if (key == 0) { key = 0x6B8B4567; p[0] = key; }
    p[1] = 0 ^ key;   // hidden
    p[2] = 0;         // fake
    *(uint8_t*)&p[3] = 1;
}
static inline void obscuredbool_true(uint8_t* p) {
    if (p[0] == 0) p[0] = 0x5A;
    p[1] = (uint8_t)(1 ^ p[0]);
    p[2] = 1;
    p[3] = 1;
}

// --- array helpers (Il2CppArray layout) ---
static inline int arr_len(void* arr) {
    if (!arr) return 0;
    int32_t l18 = *(int32_t*)((uint8_t*)arr + 0x18);
    if (l18 > 0 && l18 < 512) return l18;
    int32_t l10 = *(int32_t*)((uint8_t*)arr + 0x10);
    if (l10 > 0 && l10 < 512) return l10;
    return 0;
}
static inline void** arr_data(void* arr) {
    if (!arr) return nullptr;
    int32_t l18 = *(int32_t*)((uint8_t*)arr + 0x18);
    if (l18 > 0 && l18 < 512) return (void**)((uint8_t*)arr + 0x20);
    return (void**)((uint8_t*)arr + 0x18);
}

// --- init ---
bool init() {
    int rc = il2cpp_boot("Assembly-CSharp.dll");
    logf("il2cpp_boot rc=%d\n", rc);
    if (rc != 0) return false;

    g_car_select_class = find_class_raw("CarSelect");
    g_belaz_class      = find_class_raw("BelazEngine");
    logf("CarSelect=%p BelazEngine=%p\n", g_car_select_class, g_belaz_class);

    // pump-классы — Android-имена, проверим есть ли на iOS
    g_drivetrain_class = find_class_raw("Drivetrain");
    g_car_ctrl_class   = find_class_raw("CarController");
    g_axles_class      = find_class_raw("Axles");
    g_wheel_class      = find_class_raw("Wheel");
    logf("Drivetrain=%p CarController=%p Axles=%p Wheel=%p\n",
         g_drivetrain_class, g_car_ctrl_class, g_axles_class, g_wheel_class);

    if (g_car_select_class) {
        g_off_car_obscured = find_field_offset(g_car_select_class, "carObscured");
        g_off_cena         = find_field_offset(g_car_select_class, "cena");
        g_off_gemprice     = find_field_offset(g_car_select_class, "gemprice");
        g_off_car_price    = find_field_offset(g_car_select_class, "carPrice");
        g_off_pump_price   = find_field_offset(g_car_select_class, "pumpPrice");
        g_off_pump_price_btn = find_field_offset(g_car_select_class, "pumpPriceButton");
        g_off_car_prog     = find_field_offset(g_car_select_class, "carProgress");
        g_off_pump_prog    = find_field_offset(g_car_select_class, "pumpProgress");
        g_off_car_info     = find_field_offset(g_car_select_class, "carInfo");
        g_off_pump_info    = find_field_offset(g_car_select_class, "pumpInfo");
        logf("CarSelect cena=0x%x gem=0x%x obsc=0x%x\n", g_off_cena, g_off_gemprice, g_off_car_obscured);
    }
    if (g_belaz_class) {
        g_off_b_torque = find_field_offset(g_belaz_class, "torqueForce");
        g_off_b_brake  = find_field_offset(g_belaz_class, "brakeForce");
        g_off_b_damp   = find_field_offset(g_belaz_class, "turnDamp");
        g_off_b_angle  = find_field_offset(g_belaz_class, "turnAngle");
        g_off_b_thr    = find_field_offset(g_belaz_class, "throttleInput");
        g_off_b_hbrk   = find_field_offset(g_belaz_class, "handbrakeInput");
        g_off_b_rb     = find_field_offset(g_belaz_class, "carRigidbody");
        logf("Belaz torque=0x%x brake=0x%x damp=0x%x\n", g_off_b_torque, g_off_b_brake, g_off_b_damp);
    }

    g_s_zero = il2cpp_str("0");
    return true;
}

// --- tick helpers ---
static void push_car_select() {
    if (!g_car_select_class) return;
    void* inst = get_static_instance(g_car_select_class, "instance");
    if (!inst) return;

    if (g_state.free_purchase) {
        if (g_off_cena > 0) obscured_set_zero(inst, g_off_cena);
        if (g_off_gemprice > 0) obscured_set_zero(inst, g_off_gemprice);
    }

    if (g_state.all_cars_owned && g_off_car_obscured > 0) {
        void* arr = *(void**)((uint8_t*)inst + g_off_car_obscured);
        if (arr) {
            int len = arr_len(arr);
            uint8_t* data = (uint8_t*)arr_data(arr);
            if (len > 0 && data) {
                for (int i = 0; i < len; i++) obscuredbool_true(data + i * 4);
            }
        }
    }
}

static void belaz_tick() {
    if (!g_belaz_class) return;
    if (!g_belaz_inst) g_belaz_inst = find_object_of_type(g_belaz_class);
    if (!g_belaz_inst) return;

    uint8_t* p = (uint8_t*)g_belaz_inst;
    if (!g_b_captured) {
        if (g_off_b_torque > 0) g_b_orig_torque = *(float*)(p + g_off_b_torque);
        if (g_off_b_brake  > 0) g_b_orig_brake  = *(float*)(p + g_off_b_brake);
        if (g_off_b_damp   > 0) g_b_orig_damp   = *(float*)(p + g_off_b_damp);
        if (g_off_b_angle  > 0) g_b_orig_angle  = *(float*)(p + g_off_b_angle);
        g_b_captured = true;
        logf("belaz captured torque=%.3f brake=%.3f damp=%.3f angle=%.3f\n",
             g_b_orig_torque, g_b_orig_brake, g_b_orig_damp, g_b_orig_angle);
    }

    if (g_off_b_torque > 0)
        *(float*)(p + g_off_b_torque) = g_b_orig_torque * (g_state.speed_enabled ? g_state.speed_mult : 1.0f);
    if (g_off_b_brake > 0)
        *(float*)(p + g_off_b_brake)  = g_b_orig_brake  * (g_state.brake_enabled ? g_state.brake_mult : 1.0f);
    if (g_off_b_damp > 0)
        *(float*)(p + g_off_b_damp)   = g_b_orig_damp   * (g_state.steer_enabled ? g_state.steer_damp : 1.0f);
    if (g_off_b_angle > 0 && g_state.steer_enabled) {
        float d = g_state.steer_damp < 0.1f ? 0.1f : g_state.steer_damp;
        *(float*)(p + g_off_b_angle) = g_b_orig_angle / d;
    }
    if (g_off_b_thr > 0 && g_state.throttle_enabled)
        *(float*)(p + g_off_b_thr) = g_state.auto_throttle;
    if (g_off_b_hbrk > 0 && g_state.no_handbrake)
        *(float*)(p + g_off_b_hbrk) = 0.0f;
}

// --- pump unlock ---
static int clamp_lvl(int v) { return v < 1 ? 1 : (v > 100 ? 100 : v); }

static void pump_tick() {
    const PumpOptions& opt = g_state.pump;
    if (!opt.enabled) {
        // restore если было применено
        if (g_pump.applied && g_pump.applied_car && valid_ptr(g_dt_inst)) {
            uint8_t* dt = (uint8_t*)g_dt_inst;
            memcpy(dt + 0x70,  &g_pump.maxPower, sizeof(float));
            memcpy(dt + 0x78,  &g_pump.maxTorque, sizeof(float));
            memcpy(dt + 0x80,  &g_pump.origMaxPower, sizeof(float));
            memcpy(dt + 0x84,  &g_pump.maxNetPower, sizeof(float));
            memcpy(dt + 0x8C,  &g_pump.maxNetTorque, sizeof(float));
            memcpy(dt + 0xBC,  &g_pump.engineInertia, sizeof(float));
            memcpy(dt + 0xC0,  &g_pump.drivetrainInertia, sizeof(float));
            memcpy(dt + 0x108, &g_pump.shiftTime, sizeof(float));
            if (g_pump.clutchMaxTorque > 0.1f)
                memcpy(dt + 0x10C, &g_pump.clutchMaxTorque, sizeof(float));
            if (valid_ptr(g_clutch_ptr) && g_pump.clutchObjMaxTorque > 0.1f)
                memcpy((uint8_t*)g_clutch_ptr + 0x10, &g_pump.clutchObjMaxTorque, sizeof(float));
            memcpy(dt + 0x1D8, &g_pump.powerMult, sizeof(float));
            g_pump.applied = false;
            g_pump.applied_car = nullptr;
            logf("pump restored\n");
        }
        return;
    }

    // классы должны резолвиться — если нет, лог один раз
    if (!g_drivetrain_class || !g_car_ctrl_class || !g_axles_class || !g_wheel_class) {
        static bool logged = false;
        if (!logged) { logf("pump: classes missing (need iOS dump of Drivetrain/CarController/Axles/Wheel)\n"); logged = true; }
        return;
    }

    // instance игры — берём CarSelect.instance, из него тянем drivetrain/cc/axles через GetComponent
    void* car_inst = get_static_instance(g_car_select_class, "instance");
    if (!car_inst) return;
    // В Android-файле getCarControllerFromInstance — это отдельный путь. На iOS мы используем
    // CarSelect.instance → компоненты через GetComponent / поля.
    // Здесь каркас: если у CarSelect есть поле carController / drivetrain / axles — используем.
    if (!g_dt_inst) {
        void* dt = get_component(car_inst, g_drivetrain_class);
        if (dt) { g_dt_inst = dt; logf("pump: dt resolved %p\n", dt); }
    }
    if (!g_cc_inst) {
        void* cc = get_component(car_inst, g_car_ctrl_class);
        if (cc) { g_cc_inst = cc; logf("pump: cc resolved %p\n", cc); }
    }
    if (!g_axles_inst) {
        void* ax = get_component(car_inst, g_axles_class);
        if (ax) {
            g_axles_inst = ax;
            // axle pointers из dump: axles+0x30, axles+0x38
            memcpy(&g_axle_ptrs[0], (uint8_t*)ax + 0x30, sizeof(void*));
            memcpy(&g_axle_ptrs[1], (uint8_t*)ax + 0x38, sizeof(void*));
            for (int a = 0; a < 2; a++) {
                if (valid_ptr(g_axle_ptrs[a])) {
                    memcpy(&g_wheels[a*2+0], (uint8_t*)g_axle_ptrs[a] + 0x10, sizeof(void*));
                    memcpy(&g_wheels[a*2+1], (uint8_t*)g_axle_ptrs[a] + 0x18, sizeof(void*));
                }
            }
            logf("pump: axles=%p w0=%p w1=%p w2=%p w3=%p\n",
                 ax, g_wheels[0], g_wheels[1], g_wheels[2], g_wheels[3]);
        }
    }
    if (!valid_ptr(g_dt_inst)) return;

    // capture baseline
    if (g_pump.applied_car != g_dt_inst) {
        memset(&g_pump, 0, sizeof(g_pump));
        uint8_t* dt = (uint8_t*)g_dt_inst;
        memcpy(&g_pump.maxPower,          dt + 0x70, sizeof(float));
        memcpy(&g_pump.maxTorque,         dt + 0x78, sizeof(float));
        memcpy(&g_pump.origMaxPower,      dt + 0x80, sizeof(float));
        memcpy(&g_pump.maxNetPower,       dt + 0x84, sizeof(float));
        memcpy(&g_pump.maxNetTorque,      dt + 0x8C, sizeof(float));
        memcpy(&g_pump.engineInertia,     dt + 0xBC, sizeof(float));
        memcpy(&g_pump.drivetrainInertia, dt + 0xC0, sizeof(float));
        memcpy(&g_pump.shiftTime,         dt + 0x108, sizeof(float));
        memcpy(&g_pump.clutchMaxTorque,   dt + 0x10C, sizeof(float));
        memcpy(&g_pump.powerMult,         dt + 0x1D8, sizeof(float));
        if (g_pump.powerMult < 0.1f || g_pump.powerMult > 10.0f) g_pump.powerMult = 1.0f;
        if (g_pump.engineInertia <= 0.001f) g_pump.engineInertia = 0.3f;
        if (g_pump.drivetrainInertia <= 0.001f) g_pump.drivetrainInertia = 0.1f;
        void* cp = nullptr; memcpy(&cp, dt + 0x30, sizeof(void*));
        if (valid_ptr(cp)) {
            g_clutch_ptr = cp;
            memcpy(&g_pump.clutchObjMaxTorque, (uint8_t*)cp + 0x10, sizeof(float));
        }
        for (int a = 0; a < 2; a++) {
            if (valid_ptr(g_axle_ptrs[a])) {
                memcpy(&g_pump.axleBrake[a],    (uint8_t*)g_axle_ptrs[a] + 0x48, sizeof(float));
                memcpy(&g_pump.axleHBrake[a],   (uint8_t*)g_axle_ptrs[a] + 0x4C, sizeof(float));
                memcpy(&g_pump.axleGripFwd[a],  (uint8_t*)g_axle_ptrs[a] + 0x58, sizeof(float));
                memcpy(&g_pump.axleGripSide[a], (uint8_t*)g_axle_ptrs[a] + 0x5C, sizeof(float));
            }
        }
        for (int w = 0; w < 4; w++) {
            if (valid_ptr(g_wheels[w])) {
                memcpy(&g_pump.wheelBrake[w],    (uint8_t*)g_wheels[w] + 0x188, sizeof(float));
                memcpy(&g_pump.wheelHBrake[w],   (uint8_t*)g_wheels[w] + 0x18C, sizeof(float));
                memcpy(&g_pump.wheelGripSide[w], (uint8_t*)g_wheels[w] + 0x1AC, sizeof(float));
                memcpy(&g_pump.wheelGripFwd[w],  (uint8_t*)g_wheels[w] + 0x1B0, sizeof(float));
            }
        }
        g_pump.applied_car = g_dt_inst;
        logf("pump: baseline captured maxPower=%.1f maxTorque=%.1f\n", g_pump.maxPower, g_pump.maxTorque);
    }

    int engLvl = clamp_lvl(opt.combine_levels ? opt.level_engine : opt.level_engine);
    int brkLvl = clamp_lvl(opt.combine_levels ? opt.level_engine : opt.level_brake);
    int hdlLvl = clamp_lvl(opt.combine_levels ? opt.level_engine : opt.level_handle);

    float powerScale    = 1.0f + (float)engLvl * 0.01f;
    float brakeScale    = 1.0f + (float)brkLvl * 0.01f;
    float hbrakeScale   = 1.0f + (float)brkLvl * 0.01f;
    float gripSideScale = 1.0f + (float)hdlLvl * 0.01f;
    float gripFwdScale  = 1.0f;
    float inertiaScale  = 1.0f;
    float clutchMult    = powerScale * 1.5f;
    float clutchFloor   = 0.0f;
    float extraEng = 0, extraBrk = 0, extraHdl = 0;
    if (engLvl > 20) {
        extraEng = (float)(engLvl - 20) / 80.0f;
        powerScale = 1.20f + extraEng * 5.00f;
        gripFwdScale = 1.00f + extraEng * 1.80f;
        clutchMult = powerScale * 2.5f;
        clutchFloor = 3500.0f;
    }
    if (brkLvl > 20) {
        extraBrk = (float)(brkLvl - 20) / 80.0f;
        brakeScale = 1.20f + extraBrk * 4.05f;
        hbrakeScale = 1.20f + extraBrk * 0.55f;
    }
    if (hdlLvl > 20) {
        extraHdl = (float)(hdlLvl - 20) / 80.0f;
        gripSideScale = 1.20f + extraHdl * 1.60f;
        gripFwdScale = fmaxf(gripFwdScale, 1.00f + extraHdl * 1.80f);
    }

    uint8_t* dt = (uint8_t*)g_dt_inst;
    float newMaxPower     = g_pump.maxPower      * powerScale;
    float newMaxTorque    = g_pump.maxTorque     * powerScale;
    float newOrigMaxPower = g_pump.origMaxPower  * powerScale;
    float newMaxNetPower  = g_pump.maxNetPower   * powerScale;
    float newMaxNetTorque = g_pump.maxNetTorque  * powerScale;
    float newPowerMult    = g_pump.powerMult     * powerScale;
    float newEngInertia   = g_pump.engineInertia * inertiaScale;
    float newDtInertia    = g_pump.drivetrainInertia * inertiaScale;
    float newShiftTime    = fmaxf(0.015f, g_pump.shiftTime * (1.0f - (float)engLvl * 0.02f));
    float fallbackClutch  = fmaxf(g_pump.maxNetTorque, g_pump.maxTorque) * 1.5f;
    if (fallbackClutch < 500.0f) fallbackClutch = 500.0f;
    float baseClutch      = g_pump.clutchMaxTorque > 1.0f ? g_pump.clutchMaxTorque : fallbackClutch;
    float baseClutchObj   = g_pump.clutchObjMaxTorque > 1.0f ? g_pump.clutchObjMaxTorque : baseClutch;
    float newClutchTorque    = fmaxf(baseClutch * clutchMult, clutchFloor);
    float newClutchObjTorque = fmaxf(baseClutchObj * clutchMult, clutchFloor);

    memcpy(dt + 0x70,  &newMaxPower,      sizeof(float));
    memcpy(dt + 0x78,  &newMaxTorque,     sizeof(float));
    memcpy(dt + 0x80,  &newOrigMaxPower,  sizeof(float));
    memcpy(dt + 0x84,  &newMaxNetPower,   sizeof(float));
    memcpy(dt + 0x8C,  &newMaxNetTorque,  sizeof(float));
    memcpy(dt + 0xBC,  &newEngInertia,    sizeof(float));
    memcpy(dt + 0xC0,  &newDtInertia,     sizeof(float));
    memcpy(dt + 0x108, &newShiftTime,     sizeof(float));
    memcpy(dt + 0x10C, &newClutchTorque,  sizeof(float));
    if (valid_ptr(g_clutch_ptr))
        memcpy((uint8_t*)g_clutch_ptr + 0x10, &newClutchObjTorque, sizeof(float));
    memcpy(dt + 0x1D8, &newPowerMult,     sizeof(float));

    for (int a = 0; a < 2; a++) {
        if (valid_ptr(g_axle_ptrs[a])) {
            float nb  = g_pump.axleBrake[a]  * brakeScale;
            float nhb = g_pump.axleHBrake[a] * hbrakeScale;
            memcpy((uint8_t*)g_axle_ptrs[a] + 0x48, &nb,  sizeof(float));
            memcpy((uint8_t*)g_axle_ptrs[a] + 0x4C, &nhb, sizeof(float));
            float ngf = g_pump.axleGripFwd[a]  * gripFwdScale;
            float ngs = g_pump.axleGripSide[a] * gripSideScale;
            memcpy((uint8_t*)g_axle_ptrs[a] + 0x58, &ngf, sizeof(float));
            memcpy((uint8_t*)g_axle_ptrs[a] + 0x5C, &ngs, sizeof(float));
        }
    }
    for (int w = 0; w < 4; w++) {
        if (valid_ptr(g_wheels[w])) {
            float nwb  = g_pump.wheelBrake[w]  * brakeScale;
            float nwhb = g_pump.wheelHBrake[w] * hbrakeScale;
            memcpy((uint8_t*)g_wheels[w] + 0x188, &nwb,  sizeof(float));
            memcpy((uint8_t*)g_wheels[w] + 0x18C, &nwhb, sizeof(float));
            float nwgs = g_pump.wheelGripSide[w] * gripSideScale;
            float nwgf = g_pump.wheelGripFwd[w]  * gripFwdScale;
            memcpy((uint8_t*)g_wheels[w] + 0x1AC, &nwgs, sizeof(float));
            memcpy((uint8_t*)g_wheels[w] + 0x1B0, &nwgf, sizeof(float));
        }
    }
    g_pump.applied = true;
}

void tick() {
    push_car_select();
    belaz_tick();
    pump_tick();
}

} // namespace rro
