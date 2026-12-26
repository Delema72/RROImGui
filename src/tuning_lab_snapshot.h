#pragma once
#include "tuning_lab.h"
#include <cstddef>
#include <cstdint>
#include <iomanip>
#include <limits>
#include <locale>
#include <sstream>
#include <string>
#include <type_traits>

namespace tune_lab {
static_assert(std::is_standard_layout<Bench>::value, "Bench layout must be standard");
static_assert(std::is_standard_layout<Levels>::value, "Levels layout must be standard");
static_assert(std::is_standard_layout<Model>::value, "Model layout must be standard");

// Only the fictional bench object's own declared scalar members.
template<class T>
inline void snapshotRow(std::ostream& out, const Bench& bench, const char* name,
                         const char* type, const T& value) {
    const std::uintptr_t base = reinterpret_cast<std::uintptr_t>(&bench);
    const std::uintptr_t address = reinterpret_cast<std::uintptr_t>(&value);
    out << name << '\t' << type << "\t0x" << std::hex << (address-base)
        << "\t0x" << address << std::dec << '\t' << sizeof(T) << '\t';
    if constexpr (std::is_enum<T>::value)
        out << static_cast<typename std::underlying_type<T>::type>(value);
    else if constexpr (std::is_same<T, bool>::value)
        out << (value ? "true" : "false");
    else
        out << value;
    out << '\n';
}
inline std::string snapshot(const Bench& b) {
    std::ostringstream out;
    out.imbue(std::locale::classic());
    out << std::setprecision(std::numeric_limits<double>::max_digits10);
    out << "# TUNE Lab only; fictional model, no game objects.\n";
    out << "# Bench base=0x" << std::hex << reinterpret_cast<std::uintptr_t>(&b)
        << std::dec << "; size=" << sizeof(Bench) << "; pointer_bits=" << sizeof(void*)*8
        << "; addresses valid only for this process instance.\n";
    out << "field\ttype\toffset_from_bench\taddress\tsize_bytes\tvalue\n";
    snapshotRow(out,b,"levels.engine","int",b.levels.engine);
    snapshotRow(out,b,"levels.brake","int",b.levels.brake);
    snapshotRow(out,b,"levels.handling","int",b.levels.handling);
    snapshotRow(out,b,"levels.linked","bool",b.levels.linked);
    snapshotRow(out,b,"levels.turbo","bool",b.levels.turbo);
    snapshotRow(out,b,"phase","Phase",b.phase);
    snapshotRow(out,b,"brakingTest","bool",b.brakingTest);
    snapshotRow(out,b,"seconds","double",b.seconds);
    snapshotRow(out,b,"speed","double",b.speed);
    snapshotRow(out,b,"distance","double",b.distance);
    snapshotRow(out,b,"remainder","double",b.remainder);
    snapshotRow(out,b,"activeModel.powerKW","double",b.activeModel.powerKW);
    snapshotRow(out,b,"activeModel.gripG","double",b.activeModel.gripG);
    snapshotRow(out,b,"activeModel.brakeG","double",b.activeModel.brakeG);
    return out.str();
}
} // namespace tune_lab
