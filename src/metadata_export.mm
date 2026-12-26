#import "metadata_export.h"
#import <Foundation/Foundation.h>
#import <dlfcn.h>
#include <cstdint>
#include <cstddef>
#include <cstdio>
#include <string>

namespace {
enum class Status { Idle, Running, Complete, Partial, Unavailable, Failed };
static Status status = Status::Idle; // main queue only
static NSURL* exportURL = nil;

struct API {
    void* (*domain_get)();
    const void** (*assemblies)(const void*, size_t*);
    const void* (*image)(const void*);
    const char* (*image_name)(const void*);
    size_t (*class_count)(const void*);
    void* (*class_at)(const void*, size_t);
    const char* (*class_name)(void*);
    const char* (*class_namespace)(void*);
    void* (*fields)(void*, void**);
    const char* (*field_name)(void*);
    const void* (*field_type)(void*);
    const void* (*methods)(void*, void**);
    const char* (*method_name)(const void*);
    uint32_t (*param_count)(const void*);
    const void* (*param_type)(const void*, uint32_t);
    const void* (*return_type)(const void*);
    char* (*type_name)(const void*);
    void (*release)(void*);
    void* (*thread_current)();
    void* (*attach)(void*);
    void (*detach)(void*);
    bool load() {
#define RESOLVE(field, symbol) field = reinterpret_cast<decltype(field)>(dlsym(RTLD_DEFAULT, symbol)); if (!field) return false
        RESOLVE(domain_get, "il2cpp_domain_get");
        RESOLVE(assemblies, "il2cpp_domain_get_assemblies");
        RESOLVE(image, "il2cpp_assembly_get_image");
        RESOLVE(image_name, "il2cpp_image_get_name");
        RESOLVE(class_count, "il2cpp_image_get_class_count");
        RESOLVE(class_at, "il2cpp_image_get_class");
        RESOLVE(class_name, "il2cpp_class_get_name");
        RESOLVE(class_namespace, "il2cpp_class_get_namespace");
        RESOLVE(fields, "il2cpp_class_get_fields");
        RESOLVE(field_name, "il2cpp_field_get_name");
        RESOLVE(field_type, "il2cpp_field_get_type");
        RESOLVE(methods, "il2cpp_class_get_methods");
        RESOLVE(method_name, "il2cpp_method_get_name");
        RESOLVE(param_count, "il2cpp_method_get_param_count");
        RESOLVE(param_type, "il2cpp_method_get_param");
        RESOLVE(return_type, "il2cpp_method_get_return_type");
        RESOLVE(type_name, "il2cpp_type_get_name");
        RESOLVE(release, "il2cpp_free");
        RESOLVE(thread_current, "il2cpp_thread_current");
        RESOLVE(attach, "il2cpp_thread_attach");
        RESOLVE(detach, "il2cpp_thread_detach");
#undef RESOLVE
        return true;
    }
};
static std::string escape(const char* x) {
    std::string out;
    if (!x) return "?";
    // Bounded text from metadata getters, never read instance fields or method bodies.
    for (size_t i = 0; i < 8192; ++i) {
        const char c = x[i];
        if (!c) return out;
        if (c == '\\') out += "\\\\";
        else if (c == '\t') out += "\\t";
        else if (c == '\r') out += "\\r";
        else if (c == '\n') out += "\\n";
        else out += c;
    }
    out += "...[truncated]";
    return out;
}
static std::string typeName(API& a, const void* type) {
    if (!type) return "?";
    char* n = a.type_name(type);
    std::string result = escape(n);
    if (n) a.release(n);
    return result;
}
struct Writer {
    FILE* f = nullptr;
    size_t bytes = 0;
    bool partial = false, failed = false;
    bool write(const std::string& line) {
        constexpr size_t limit = 32 * 1024 * 1024;
        if (line.size() > limit || bytes > limit - line.size()) {
            partial = true; return false;
        }
        if (fwrite(line.data(), 1, line.size(), f) != line.size()) {
            failed = true; return false;
        }
        bytes += line.size(); return true;
    }
};
struct Attachment {
    API& api; void* owned;
    ~Attachment() { if (owned) api.detach(owned); }
};
static Status collect(NSURL* url) {
    API api{};
    if (!api.load()) return Status::Unavailable;
    void* domain = api.domain_get();
    if (!domain) return Status::Unavailable;
    Attachment thread{api, api.thread_current() ? nullptr : api.attach(domain)};
    if (!api.thread_current()) return Status::Unavailable;
    size_t imageCount = 0;
    const void** list = api.assemblies(domain, &imageCount);
    if (!list || !imageCount || imageCount > 4096) return Status::Unavailable;
    Writer w{};
    w.f = fopen(url.fileSystemRepresentation, "wb");
    if (!w.f) return Status::Failed;
    w.write("# IL2CPP metadata signatures only; no instance values or addresses.\n");
    w.write("kind\tassembly\tnamespace\tclass\tmember\ttype_or_return\tparameter_types\n");
    size_t totalClasses = 0;
    bool stop = false;
    for (size_t i = 0; i < imageCount && !stop; ++i) {
        if (!list[i]) { w.partial=true; continue; }
        const void* img = api.image(list[i]);
        if (!img) { w.partial=true; continue; }
        const auto assembly = escape(api.image_name(img));
        const size_t count = api.class_count(img);
        if (count > 200000 || totalClasses > 200000 - count) { w.partial=true; break; }
        totalClasses += count;
        for (size_t k = 0; k < count && !stop; ++k) {
            void* cls = api.class_at(img,k);
            if (!cls) { w.partial=true; continue; }
            const auto prefix = assembly + "\t" + escape(api.class_namespace(cls)) + "\t" + escape(api.class_name(cls)) + "\t";
            if (!w.write("class\t"+prefix+"\t\t\n")) { stop=true; break; }
            void* it = nullptr; size_t members = 0;
            while (void* field = api.fields(cls,&it)) {
                if (++members > 10000) { w.partial=true; break; }
                if (!w.write("field\t"+prefix+escape(api.field_name(field))+"\t"+typeName(api,api.field_type(field))+"\t\n")) { stop=true; break; }
            }
            if (stop) break;
            it=nullptr; members=0;
            while (const void* method = api.methods(cls,&it)) {
                if (++members > 10000) { w.partial=true; break; }
                uint32_t params=api.param_count(method);
                std::string signature;
                if (params > 256) { w.partial=true; signature="[truncated]"; }
                else for (uint32_t j=0;j<params;++j) {
                    if (j) signature += ", ";
                    signature += typeName(api,api.param_type(method,j));
                }
                if (!w.write("method\t"+prefix+escape(api.method_name(method))+"\t"+typeName(api,api.return_type(method))+"\t"+signature+"\n")) { stop=true; break; }
            }
        }
    }
    if (fclose(w.f) != 0) w.failed=true;
    if (w.failed) return Status::Failed;
    if (w.partial) return Status::Partial;
    return Status::Complete;
}
} // namespace

void RROMetadataExportStart(void) {
    if (status == Status::Running) return;
    status = Status::Running; exportURL = nil;
    NSURL* dir = [NSURL fileURLWithPath:NSTemporaryDirectory() isDirectory:YES];
    NSURL* url = [dir URLByAppendingPathComponent:@"RRO_metadata.tsv"];
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY,0), ^{
        @autoreleasepool {
            const Status result = collect(url);
            dispatch_async(dispatch_get_main_queue(), ^{
                status = result;
                if (status == Status::Complete || status == Status::Partial) exportURL = url;
            });
        }
    });
}
const char* RROMetadataExportStatus(void) {
    switch (status) {
        case Status::Idle: return "Ready";
        case Status::Running: return "Exporting...";
        case Status::Complete: return "Complete";
        case Status::Partial: return "Partial: limit or unavailable metadata";
        case Status::Unavailable: return "Metadata API unavailable; finish loading first";
        case Status::Failed: return "File write failed";
    }
    return "Unknown";
}
NSURL* RROMetadataExportURL(void) { return exportURL; }
