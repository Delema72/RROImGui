#pragma once
#include <cstdint>

namespace rro {

struct PumpOptions {
    bool  enabled        = false;
    bool  combine_levels = true;
    int   level_engine   = 20;
    int   level_brake    = 20;
    int   level_handle   = 20;
};

struct CheatState {
    // из v16-v17
    float speed_mult      = 1.0f;
    float brake_mult      = 1.0f;
    float steer_damp      = 1.0f;
    float velocity_boost  = 1.0f;
    float auto_throttle   = 0.0f;
    bool  no_handbrake    = false;
    bool  free_purchase   = false;
    bool  all_cars_owned  = false;
    // из Android-файла
    PumpOptions pump;
    // тумблеры
    bool  speed_enabled   = false;
    bool  brake_enabled   = false;
    bool  steer_enabled   = false;
    bool  velocity_enabled = false;
    bool  throttle_enabled = false;
};

CheatState& state();
bool        init();
const char* garage_diagnostics();
void        tick();      // вызывать из render loop 60 fps
const char* last_log();
void        logf(const char* fmt, ...);

} // namespace rro
