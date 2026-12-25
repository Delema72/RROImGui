#import "ios_overlay.h"
#import "cheats.h"
#import <Metal/Metal.h>
#import <QuartzCore/CADisplayLink.h>
#import <UIKit/UIKit.h>

#include "imgui.h"
#include "imgui_impl_metal.h"

@interface RROImGuiViewController : UIViewController
@property (nonatomic, strong) CADisplayLink* displayLink;
@property (nonatomic, strong) id<MTLDevice> device;
@property (nonatomic, strong) id<MTLCommandQueue> commandQueue;
@end

static RROImGuiViewController* g_vc = nil;
static UIWindow* g_window = nil;

@interface RROImGuiPassthroughWindow : UIWindow
@end
@implementation RROImGuiPassthroughWindow
- (UIView*)hitTest:(CGPoint)point withEvent:(UIEvent*)event {
    UIView* v = [super hitTest:point withEvent:event];
    if (v == self.rootViewController.view) return nil;
    return v;
}
@end

@implementation RROImGuiViewController {
    CAMetalLayer* _layer;
    MTLRenderPassDescriptor* _pass;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.view.backgroundColor = [UIColor clearColor];
    self.device = MTLCreateSystemDefaultDevice();
    self.commandQueue = [self.device newCommandQueue];

    _layer = [CAMetalLayer layer];
    _layer.device = self.device;
    _layer.pixelFormat = MTLPixelFormatBGRA8Unorm;
    _layer.framebufferOnly = NO;
    CGFloat scale = UIScreen.mainScreen.scale;
    CGSize size = self.view.bounds.size;
    _layer.drawableSize = CGSizeMake(size.width * scale, size.height * scale);
    _layer.frame = self.view.bounds;
    [self.view.layer addSublayer:_layer];

    IMGUI_CHECKVERSION();
    ImGui::CreateContext();
    ImGuiIO& io = ImGui::GetIO();
    io.IniFilename = nullptr;
    io.ConfigFlags |= ImGuiConfigFlags_NavEnableKeyboard;
    io.DisplaySize = ImVec2(size.width, size.height);
    io.DisplayFramebufferScale = ImVec2(scale, scale);

    ImGui::StyleColorsDark();
    ImGuiStyle& style = ImGui::GetStyle();
    style.WindowRounding = 10.0f;
    style.FrameRounding = 6.0f;
    style.Colors[ImGuiCol_WindowBg] = ImVec4(0.05f, 0.06f, 0.08f, 0.92f);
    style.Colors[ImGuiCol_TitleBg]  = ImVec4(0.02f, 0.02f, 0.03f, 1.00f);
    style.Colors[ImGuiCol_TitleBgActive] = ImVec4(0.00f, 0.35f, 0.55f, 1.00f);

    ImGui_ImplMetal_Init(self.device);

    self.displayLink = [CADisplayLink displayLinkWithTarget:self selector:@selector(render:)];
    [self.displayLink addToRunLoop:[NSRunLoop mainRunLoop] forMode:NSRunLoopCommonModes];
}

- (void)render:(CADisplayLink*)dl {
    @autoreleasepool {
        id<CAMetalDrawable> drawable = [_layer nextDrawable];
        if (!drawable) return;

        _pass = [MTLRenderPassDescriptor renderPassDescriptor];
        _pass.colorAttachments[0].texture = drawable.texture;
        _pass.colorAttachments[0].loadAction = MTLLoadActionClear;
        _pass.colorAttachments[0].clearColor = MTLClearColorMake(0, 0, 0, 0);
        _pass.colorAttachments[0].storeAction = MTLStoreActionStore;

        id<MTLCommandBuffer> cmd = [self.commandQueue commandBuffer];
        id<MTLRenderCommandEncoder> enc = [cmd renderCommandEncoderWithDescriptor:_pass];

        ImGui_ImplMetal_NewFrame(_pass);
        ImGui::NewFrame();

        rro::tick();
        drawMenu();

        ImGui::Render();
        ImGui_ImplMetal_RenderDrawData(ImGui::GetDrawData(), cmd, enc);
        [enc endEncoding];
        [cmd presentDrawable:drawable];
        [cmd commit];
    }
}

static void drawMenu() {
    ImGui::SetNextWindowPos(ImVec2(20, 60), ImGuiCond_FirstUseEver);
    ImGui::SetNextWindowSize(ImVec2(340, 480), ImGuiCond_FirstUseEver);
    if (!ImGui::Begin("RRO ImGui")) { ImGui::End(); return; }

    rro::CheatState& s = rro::state();

    if (ImGui::CollapsingHeader("Physics", ImGuiTreeNodeFlags_DefaultOpen)) {
        ImGui::Checkbox("Speed", &s.speed_enabled);
        ImGui::SliderFloat("Speed x##sp", &s.speed_mult, 1.0f, 10.0f, "%.1f");
        ImGui::Checkbox("Brake", &s.brake_enabled);
        ImGui::SliderFloat("Brake x##br", &s.brake_mult, 1.0f, 10.0f, "%.1f");
        ImGui::Checkbox("Steer damp", &s.steer_enabled);
        ImGui::SliderFloat("Steer##st", &s.steer_damp, 0.1f, 1.0f, "%.2f");
        ImGui::Checkbox("Auto throttle", &s.throttle_enabled);
        ImGui::SliderFloat("Throttle##th", &s.auto_throttle, 0.0f, 1.0f, "%.2f");
        ImGui::Checkbox("No handbrake", &s.no_handbrake);
    }

    if (ImGui::CollapsingHeader("Shop", ImGuiTreeNodeFlags_DefaultOpen)) {
        ImGui::Checkbox("Free purchase", &s.free_purchase);
        ImGui::Checkbox("All cars owned", &s.all_cars_owned);
    }

    if (ImGui::CollapsingHeader("Pump unlock", ImGuiTreeNodeFlags_DefaultOpen)) {
        ImGui::Checkbox("Enable", &s.pump.enabled);
        ImGui::Checkbox("Combine levels", &s.pump.combine_levels);
        if (s.pump.combine_levels) {
            ImGui::SliderInt("Level##combo", &s.pump.level_engine, 1, 100);
        } else {
            ImGui::SliderInt("Engine", &s.pump.level_engine, 1, 100);
            ImGui::SliderInt("Brake",  &s.pump.level_brake,  1, 100);
            ImGui::SliderInt("Handle", &s.pump.level_handle, 1, 100);
        }
    }

    if (ImGui::CollapsingHeader("Log")) {
        ImGui::BeginChild("log", ImVec2(0, 160), true);
        const char* l = rro::last_log();
        ImGui::TextUnformatted(l);
        ImGui::SetScrollHereY(1.0f);
        ImGui::EndChild();
        if (ImGui::Button("Copy log")) {
            [UIPasteboard generalPasteboard].string = [NSString stringWithUTF8String:l];
        }
    }

    ImGui::End();
}

// --- touch forwarding ---
- (void)touchesBegan:(NSSet<UITouch*>*)touches withEvent:(UIEvent*)event {
    UITouch* t = [touches anyObject];
    CGPoint p = [t locationInView:self.view];
    ImGuiIO& io = ImGui::GetIO();
    io.AddMousePosEvent(p.x, p.y);
    io.AddMouseButtonEvent(0, true);
}
- (void)touchesMoved:(NSSet<UITouch*>*)touches withEvent:(UIEvent*)event {
    UITouch* t = [touches anyObject];
    CGPoint p = [t locationInView:self.view];
    ImGui::GetIO().AddMousePosEvent(p.x, p.y);
}
- (void)touchesEnded:(NSSet<UITouch*>*)touches withEvent:(UIEvent*)event {
    UITouch* t = [touches anyObject];
    CGPoint p = [t locationInView:self.view];
    ImGuiIO& io = ImGui::GetIO();
    io.AddMousePosEvent(p.x, p.y);
    io.AddMouseButtonEvent(0, false);
}
- (void)touchesCancelled:(NSSet<UITouch*>*)touches withEvent:(UIEvent*)event {
    ImGui::GetIO().AddMouseButtonEvent(0, false);
}

@end

static UIWindowScene* active_scene() {
    if (@available(iOS 13.0, *)) {
        for (UIScene* s in UIApplication.sharedApplication.connectedScenes) {
            if (s.activationState == UISceneActivationStateForegroundActive && [s isKindOfClass:UIWindowScene.class])
                return (UIWindowScene*)s;
        }
        for (UIScene* s in UIApplication.sharedApplication.connectedScenes) {
            if ([s isKindOfClass:UIWindowScene.class]) return (UIWindowScene*)s;
        }
    }
    return nil;
}

void ImGuiOverlay_Show(void) {
    dispatch_async(dispatch_get_main_queue(), ^{
        if (g_window) { g_window.hidden = NO; return; }
        UIWindowScene* sc = active_scene();
        if (!sc) return;
        g_window = [[RROImGuiPassthroughWindow alloc] initWithWindowScene:sc];
        g_window.windowLevel = UIWindowLevelAlert + 100;
        g_window.backgroundColor = [UIColor clearColor];
        g_vc = [[RROImGuiViewController alloc] init];
        g_window.rootViewController = g_vc;
        g_window.hidden = NO;
    });
}

void ImGuiOverlay_Hide(void) {
    dispatch_async(dispatch_get_main_queue(), ^{
        if (g_window) g_window.hidden = YES;
    });
}
