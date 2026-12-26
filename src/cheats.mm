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
    va_list ap;
    va_start(ap, fmt);
    int n = vsnprintf(tmp, sizeof(tmp), fmt, ap);
    va_end(ap);
    if (n > 0) {
        size_t len = strnlen(tmp, sizeof(tmp));
        const size_t capacity = sizeof(g_log_buf) - 1;
        if (len > capacity) len = capacity;
        if ((size_t)g_log_len + len > capacity) {
            size_t drop = (size_t)g_log_len + len - capacity;
            memmove(g_log_buf, g_log_buf + drop, (size_t)g_log_len - drop);
            g_log_len -= (int)drop;
        }
        memcpy(g_log_buf + g_log_len, tmp, len);
        g_log_len += (int)len;
        g_log_buf[g_log_len] = 0;
        if (!g_log_path[0]) {
            NSArray* dirs = NSSearchPathForDirectoriesInDomains(NSDocumentDirectory, NSUserDomainMask, YES);
            NSString* doc = dirs.count ? dirs[0] : @"/tmp";
            snprintf(g_log_path, sizeof(g_log_path), "%s/rroimgui_log.txt", doc.UTF8String);
        }
        if (!g_log_file) g_log_file = fopen(g_log_path, "a");
        if (g_log_file) { fwrite(tmp, 1, len, g_log_file); fflush(g_log_file); }
    }
    pthread_mutex_unlock(&g_log_mu);
}

const char* last_log() { return g_log_buf; }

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

static void* g_s_zero = nullptr;
static void* g_belaz_inst = nullptr;
static float g_b_orig_torque = 0, g_b_orig_brake = 0, g_b_orig_damp = 0, g_b_orig_angle = 0;
static bool  g_b_captured = false;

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

const char* garage_diagnostics() {
    static char status[256];
    if (!g_car_select_class) {
        snprintf(status, sizeof(status), "CarSelect: not resolved (runtime or class unavailable)");
    } else {
        snprintf(status, sizeof(status),
                 "CarSelect: found | carObscured: %s | carPrice: %s | carProgress: %s",
                 g_off_car_obscured >= 0 ? "found" : "missing",
                 g_off_car_price >= 0 ? "found" : "missing",
                 g_off_car_prog >= 0 ? "found" : "missing");
    }
    return status;
}

// --- tick helpers ---
static void push_car_select() {
    // Ownership write path is disabled: its array layout is unverified.
    if (g_state.all_cars_owned) {
        g_state.all_cars_owned = false;
        logf("All cars owned disabled: unverified array layout.\n");
    }
    if (!g_state.free_purchase || !g_car_select_class) return;
    void* inst = get_static_instance(g_car_select_class, "instance");
    if (!inst) return;
    if (g_off_cena > 0) obscured_set_zero(inst, g_off_cena);
    if (g_off_gemprice > 0) obscured_set_zero(inst, g_off_gemprice);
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
        g_b_captured = g_off_b_torque > 0 || g_off_b_brake > 0 || g_off_b_damp > 0 || g_off_b_angle > 0;
        logf("belaz captured torque=%.3f brake=%.3f damp=%.3f angle=%.3f\n",
             g_b_orig_torque, g_b_orig_brake, g_b_orig_damp, g_b_orig_angle);
    }

    if (g_off_b_torque > 0)
        *(float*)(p + g_off_b_torque) = g_b_orig_torque * (g_state.speed_enabled ? g_state.speed_mult : 1.0f);
    if (g_off_b_brake > 0)
        *(float*)(p + g_off_b_brake)  = g_b_orig_brake  * (g_state.brake_enabled ? g_state.brake_mult : 1.0f);
    if (g_off_b_damp > 0)
        *(float*)(p + g_off_b_damp)   = g_b_orig_damp   * (g_state.steer_enabled ? g_state.steer_damp : 1.0f);
    if (g_off_b_angle > 0) {
        float d = g_state.steer_damp < 0.1f ? 0.1f : g_state.steer_damp;
        *(float*)(p + g_off_b_angle) = g_state.steer_enabled ? g_b_orig_angle / d : g_b_orig_angle;
    }
    if (g_off_b_thr > 0 && g_state.throttle_enabled)
        *(float*)(p + g_off_b_thr) = g_state.auto_throttle;
    if (g_off_b_hbrk > 0 && g_state.no_handbrake)
        *(float*)(p + g_off_b_hbrk) = 0.0f;
}

void tick() {
    push_car_select();
    belaz_tick();
}

} // namespace rro

