#pragma once
#include <algorithm>
#include <cmath>

namespace tune_lab {
constexpr double g = 9.80665;
constexpr double target = 100.0 / 3.6;
constexpr double mass = 1100.0; // kg, fictional bench vehicle
constexpr double step = 0.01;

struct Levels {
    int engine = 1, brake = 1, handling = 1;
    bool linked = true, turbo = false;
    void full() { engine = brake = handling = 100; }
};
struct Model {
    double powerKW, gripG, brakeG;
};
inline Model model(Levels l) {
    const double e = (std::clamp(l.engine, 1, 100) - 1) / 99.0;
    const double b = (std::clamp(l.linked ? l.engine : l.brake, 1, 100) - 1) / 99.0;
    const double h = (std::clamp(l.linked ? l.engine : l.handling, 1, 100) - 1) / 99.0;
    const double grip = 0.72 + 0.48 * h;
    return {70.0 * (1.0 + 5.2 * e) * (l.turbo ? 1.35 : 1.0),
            grip, std::min(grip, 0.55 + 0.75 * b)};
}

enum class Phase { Idle, Accelerating, Braking, Complete, Timeout };
struct Bench {
    Levels levels{};
    Phase phase = Phase::Idle;
    bool brakingTest = false;
    double seconds = 0, speed = 0, distance = 0, remainder = 0;
    Model activeModel{};
    bool running() const {
        return phase == Phase::Accelerating || phase == Phase::Braking;
    }
    void reset() {
        phase = Phase::Idle; brakingTest = false;
        seconds = speed = distance = remainder = 0;
    }
    void start(bool braking) {
        reset();
        brakingTest = braking;
        phase = braking ? Phase::Braking : Phase::Accelerating;
        speed = braking ? target : 0.0;
        activeModel = model(levels);
    }
    void advance(double dt) {
        if (!running() || !std::isfinite(dt) || dt <= 0) return;
        remainder += std::min(dt, 0.25);
        while (remainder + 1e-10 >= step && running()) {
            remainder -= step;
            const double drag = 0.38 * speed * speed + 115.0;
            const double force = brakingTest
                ? -(activeModel.brakeG * mass * g + drag)
                : std::min(activeModel.gripG * mass * g,
                           activeModel.powerKW * 1000.0 / std::max(speed, 5.0)) - drag;
            const double accel = force / mass;
            const double next = speed + accel * step;
            const bool reached = brakingTest ? next <= 0 : next >= target;
            const double end = brakingTest ? 0.0 : target;
            const double used = reached
                ? std::clamp((end - speed) / accel, 0.0, step) : step;
            const double nextSpeed = reached ? end : std::max(0.0, next);
            distance += (speed + nextSpeed) * 0.5 * used;
            seconds += used;
            speed = nextSpeed;
            if (reached) phase = Phase::Complete;
            else if (seconds >= 60.0) phase = Phase::Timeout;
        }
    }
};
} // namespace tune_lab
