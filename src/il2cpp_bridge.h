#pragma once
#include <cstdint>
#include <cstddef>

#ifdef __cplusplus
extern "C" {
#endif

int  il2cpp_boot(const char* assembly_name);
void* find_class_raw(const char* name);
int  find_field_offset(void* klass, const char* name);
int  find_static_field_offset(void* klass, const char* name);
void* get_static_instance(void* klass, const char* field_name);
void* il2cpp_str(const char* s);
void* call_method0(void* klass, void* instance, const char* method);
void* call_method1(void* klass, void* instance, const char* method, void* arg0);
void* get_component(void* game_object, void* component_klass);
void* find_object_of_type(void* klass);

#ifdef __cplusplus
}
#endif
