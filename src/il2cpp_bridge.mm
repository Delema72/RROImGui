#import "il2cpp_bridge.h"
#import <Foundation/Foundation.h>
#import <dlfcn.h>
#include <string.h>
#include <pthread.h>

typedef void Il2CppDomain;
typedef void Il2CppAssembly;
typedef void Il2CppImage;
typedef void Il2CppClass;
typedef void Il2CppThread;
typedef void MethodInfo;
typedef void FieldInfo;
typedef void Il2CppType;

static void* (*p_domain_get)(void);
static void* (*p_thread_attach)(void*);
static void** (*p_get_assemblies)(void*, size_t*);
static void* (*p_asm_get_image)(void*);
static const char* (*p_image_get_name)(void*);
static const char* (*p_class_get_name)(void*);
static size_t (*p_image_class_count)(void*);
static void* (*p_image_class_at)(void*, size_t);
static void* (*p_class_get_fields)(void*, void**);
static const char* (*p_field_get_name)(void*);
static size_t (*p_field_get_offset)(void*);
static void* (*p_class_get_field)(void*, const char*);
static void (*p_field_static_get)(void*, void*);
static void* (*p_string_new)(const char*);
static void* (*p_class_get_method)(void*, const char*, int);
static void* (*p_runtime_invoke)(void*, void*, void**, void**);
static void* (*p_class_get_type)(void*);
static void* (*p_type_get_object)(void*);
static void* (*p_object_unbox)(void*);

static void* g_domain = nullptr;
static void* g_image  = nullptr;
static char g_assembly_name[128] = {0};

int il2cpp_boot(const char* assembly_name) {
    if (!assembly_name || !*assembly_name) return -1;
    g_domain = nullptr;
    g_image = nullptr;
    strncpy(g_assembly_name, assembly_name, sizeof(g_assembly_name)-1);
    g_assembly_name[sizeof(g_assembly_name)-1] = 0;

    void* h = RTLD_DEFAULT;
    p_domain_get = reinterpret_cast<decltype(p_domain_get)>(dlsym(h, "il2cpp_domain_get"));
    if (!p_domain_get) {
        void* uh = dlopen("@executable_path/Frameworks/UnityFramework.framework/UnityFramework",
                          RTLD_NOW | RTLD_GLOBAL);
        if (uh) { h = uh; p_domain_get = reinterpret_cast<decltype(p_domain_get)>(dlsym(h, "il2cpp_domain_get")); }
    }
    if (!p_domain_get) return -1;

    p_thread_attach   = reinterpret_cast<decltype(p_thread_attach)>(dlsym(h, "il2cpp_thread_attach"));
    p_get_assemblies  = reinterpret_cast<decltype(p_get_assemblies)>(dlsym(h, "il2cpp_domain_get_assemblies"));
    p_asm_get_image   = reinterpret_cast<decltype(p_asm_get_image)>(dlsym(h, "il2cpp_assembly_get_image"));
    p_image_get_name  = reinterpret_cast<decltype(p_image_get_name)>(dlsym(h, "il2cpp_image_get_name"));
    p_class_get_name  = reinterpret_cast<decltype(p_class_get_name)>(dlsym(h, "il2cpp_class_get_name"));
    p_image_class_count = reinterpret_cast<decltype(p_image_class_count)>(dlsym(h, "il2cpp_image_get_class_count"));
    p_image_class_at  = reinterpret_cast<decltype(p_image_class_at)>(dlsym(h, "il2cpp_image_get_class"));
    p_class_get_fields = reinterpret_cast<decltype(p_class_get_fields)>(dlsym(h, "il2cpp_class_get_fields"));
    p_field_get_name  = reinterpret_cast<decltype(p_field_get_name)>(dlsym(h, "il2cpp_field_get_name"));
    p_field_get_offset = reinterpret_cast<decltype(p_field_get_offset)>(dlsym(h, "il2cpp_field_get_offset"));
    p_class_get_field = reinterpret_cast<decltype(p_class_get_field)>(dlsym(h, "il2cpp_class_get_field_from_name"));
    p_field_static_get = reinterpret_cast<decltype(p_field_static_get)>(dlsym(h, "il2cpp_field_static_get_value"));
    p_string_new      = reinterpret_cast<decltype(p_string_new)>(dlsym(h, "il2cpp_string_new"));
    p_class_get_method = reinterpret_cast<decltype(p_class_get_method)>(dlsym(h, "il2cpp_class_get_method_from_name"));
    p_runtime_invoke  = reinterpret_cast<decltype(p_runtime_invoke)>(dlsym(h, "il2cpp_runtime_invoke"));
    p_class_get_type  = reinterpret_cast<decltype(p_class_get_type)>(dlsym(h, "il2cpp_class_get_type"));
    p_type_get_object = reinterpret_cast<decltype(p_type_get_object)>(dlsym(h, "il2cpp_type_get_object"));
    p_object_unbox    = reinterpret_cast<decltype(p_object_unbox)>(dlsym(h, "il2cpp_object_unbox"));

    if (!p_thread_attach || !p_get_assemblies || !p_asm_get_image || !p_image_get_name || !p_class_get_name || !p_image_class_count || !p_image_class_at || !p_class_get_fields || !p_field_get_name || !p_field_get_offset || !p_class_get_field || !p_field_static_get || !p_string_new || !p_class_get_method || !p_runtime_invoke || !p_class_get_type || !p_type_get_object) return -5;
    g_domain = p_domain_get();
    if (!g_domain) return -2;
    if (p_thread_attach) p_thread_attach(g_domain);

    size_t count = 0;
    void** asms = (void**)p_get_assemblies(g_domain, &count);
    if (!asms) return -3;
    for (size_t i = 0; i < count; i++) {
        void* img = p_asm_get_image(asms[i]);
        if (!img) continue;
        const char* n = p_image_get_name(img);
        if (n && strcmp(n, assembly_name) == 0) { g_image = img; break; }
    }
    return g_image ? 0 : -4;
}

static void* find_class_in_image(void* image, const char* name) {
    if (!image || !name || !p_image_class_count || !p_image_class_at || !p_class_get_name)
        return nullptr;
    size_t count = p_image_class_count(image);
    if (count > 1000000) return nullptr;
    for (size_t i = 0; i < count; ++i) {
        void* klass = p_image_class_at(image, i);
        if (!klass) continue;
        const char* class_name = p_class_get_name(klass);
        if (class_name && strcmp(class_name, name) == 0) return klass;
    }
    return nullptr;
}

void* find_class_raw(const char* name) {
    if (!name || !*name) return nullptr;
    // Prefer the selected game assembly to avoid matching unrelated classes.
    if (void* klass = find_class_in_image(g_image, name)) return klass;
    // UnityEngine.Object and Component live outside Assembly-CSharp.
    // Search other loaded images only for these runtime types.
    if (strcmp(name, "Object") != 0 && strcmp(name, "Component") != 0)
        return nullptr;
    if (!g_domain || !p_get_assemblies || !p_asm_get_image || !p_image_get_name)
        return nullptr;
    size_t count = 0;
    void** assemblies = p_get_assemblies(g_domain, &count);
    if (!assemblies || count > 100000) return nullptr;
    for (size_t i = 0; i < count; ++i) {
        void* image = p_asm_get_image(assemblies[i]);
        if (!image || image == g_image) continue;
        const char* image_name = p_image_get_name(image);
        if (!image_name || strncmp(image_name, "UnityEngine.", 12) != 0) continue;
        if (void* klass = find_class_in_image(image, name)) return klass;
    }
    return nullptr;
}

int find_field_offset(void* klass, const char* name) {
    if (!klass || !name || !p_class_get_fields || !p_field_get_name || !p_field_get_offset) return -1;
    void* it = nullptr; void* f;
    while ((f = p_class_get_fields(klass, &it))) {
        const char* nm = p_field_get_name(f);
        if (nm && strcmp(nm, name) == 0) return (int)p_field_get_offset(f);
    }
    return -1;
}

int find_static_field_offset(void* klass, const char* name) {
    if (!klass || !name || !p_class_get_field || !p_field_get_offset) return -1;
    void* f = p_class_get_field(klass, name);
    if (!f) return -1;
    return (int)p_field_get_offset(f);
}

void* get_static_instance(void* klass, const char* field_name) {
    if (!klass || !p_class_get_field || !p_field_static_get) return nullptr;
    void* f = p_class_get_field(klass, field_name);
    if (!f) return nullptr;
    void* val = nullptr;
    p_field_static_get(f, &val);
    return val;
}

void* il2cpp_str(const char* s) {
    if (!p_string_new) return nullptr;
    return p_string_new(s);
}

void* call_method0(void* klass, void* instance, const char* method) {
    if (!klass || !p_class_get_method || !p_runtime_invoke) return nullptr;
    void* m = p_class_get_method(klass, method, 0);
    if (!m) return nullptr;
    return p_runtime_invoke(m, instance, nullptr, nullptr);
}

void* call_method1(void* klass, void* instance, const char* method, void* arg0) {
    if (!klass || !p_class_get_method || !p_runtime_invoke) return nullptr;
    void* m = p_class_get_method(klass, method, 1);
    if (!m) return nullptr;
    void* args[] = { arg0 };
    return p_runtime_invoke(m, instance, args, nullptr);
}

void* get_component(void* game_object, void* component_klass) {
    if (!game_object || !component_klass || !p_class_get_type || !p_type_get_object) return nullptr;
    void* t = p_class_get_type(component_klass);
    if (!t) return nullptr;
    void* tobj = p_type_get_object(t);
    if (!tobj) return nullptr;
    // Component.GetComponent(Type) — ищем класс Component и вызываем
    void* comp_klass = find_class_raw("Component");
    if (!comp_klass) return nullptr;
    return call_method1(comp_klass, game_object, "GetComponent", tobj);
}

void* find_object_of_type(void* klass) {
    if (!klass || !p_class_get_type || !p_type_get_object || !p_class_get_method || !p_runtime_invoke) return nullptr;
    void* obj_klass = find_class_raw("Object");
    if (!obj_klass) return nullptr;
    void* t = p_class_get_type(klass);
    if (!t) return nullptr;
    void* tobj = p_type_get_object(t);
    if (!tobj) return nullptr;
    void* m = p_class_get_method(obj_klass, "FindObjectOfType", 1);
    if (!m) return nullptr;
    void* args[] = { tobj, nullptr };
    return p_runtime_invoke(m, nullptr, args, nullptr);
}
