#import "ios_overlay.h"
#import "cheats.h"
#import <Metal/Metal.h>
#import <QuartzCore/CADisplayLink.h>
#import <QuartzCore/CAMetalLayer.h>
#include <algorithm>
#import <UIKit/UIKit.h>

#include "imgui.h"
#include "imgui_impl_metal.h"

@interface RROImGuiViewController : UIViewController
@property (nonatomic, strong) CADisplayLink* displayLink;
@property (nonatomic, strong) id<MTLDevice> device;
@property (nonatomic, strong) id<MTLCommandQueue> commandQueue;
@property (nonatomic, strong) UIButton* menuButton;
- (void)toggleMenu;
- (void)render:(CADisplayLink*)dl;
@end

static RROImGuiViewController* g_vc = nil;
static UIWindow* g_window = nil;
static ImGuiContext* g_context = nullptr;
static bool g_menu_open = true;
static bool g_runtime_ready = false;
static bool g_runtime_attempted = false;
static CGRect g_menu_rect = CGRectNull;
static void drawMenu();

@interface RROImGuiPassthroughWindow : UIWindow
@end
@implementation RROImGuiPassthroughWindow
- (UIView*)hitTest:(CGPoint)point withEvent:(UIEvent*)event {
    UIView* v = [super hitTest:point withEvent:event];
    if (!v) return nil;
    UIView* root = self.rootViewController.view;
    if (v != root && v != self) return v;
    CGPoint local = [root convertPoint:point fromView:self];
    if (g_menu_open && CGRectContainsPoint(g_menu_rect, local)) return root;
    return nil;
}
@end

@implementation RROImGuiViewController {
    CAMetalLayer* _layer;
    MTLRenderPassDescriptor* _pass;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.view.backgroundColor = [UIColor clearColor];
    self.view.opaque = NO;
    self.menuButton = [UIButton buttonWithType:UIButtonTypeSystem];
    [self.menuButton setTitle:@"RRO" forState:UIControlStateNormal];
    [self.menuButton setTitleColor:UIColor.whiteColor forState:UIControlStateNormal];
    self.menuButton.backgroundColor = [UIColor colorWithRed:0.18 green:0.15 blue:0.35 alpha:0.9];
    self.menuButton.layer.cornerRadius = 10;
    [self.menuButton addTarget:self action:@selector(toggleMenu) forControlEvents:UIControlEventTouchUpInside];
    [self.view addSubview:self.menuButton];
    self.device = MTLCreateSystemDefaultDevice();
    self.commandQueue = [self.device newCommandQueue];
    if (!self.device || !self.commandQueue) { [self.menuButton setTitle:@"No Metal" forState:UIControlStateNormal]; return; }

    _layer = [CAMetalLayer layer];
    _layer.device = self.device;
    _layer.pixelFormat = MTLPixelFormatBGRA8Unorm;
    _layer.framebufferOnly = NO;
    _layer.opaque = NO;
    CGFloat scale = UIScreen.mainScreen.scale;
    CGSize size = self.view.bounds.size;
    _layer.drawableSize = CGSizeMake(size.width * scale, size.height * scale);
    _layer.frame = self.view.bounds;
    [self.view.layer insertSublayer:_layer atIndex:0];

    IMGUI_CHECKVERSION();
    g_context = ImGui::CreateContext();
    rro::state().free_purchase = false;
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

    if (!ImGui_ImplMetal_Init(self.device)) {
        ImGui::DestroyContext(g_context); g_context = nullptr;
        [self.menuButton setTitle:@"No ImGui" forState:UIControlStateNormal]; return;
    }

    self.displayLink = [CADisplayLink displayLinkWithTarget:self selector:@selector(render:)];
    [self.displayLink addToRunLoop:[NSRunLoop mainRunLoop] forMode:NSRunLoopCommonModes];
}

- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];
    CGRect bounds = self.view.bounds;
    UIEdgeInsets safe = self.view.safeAreaInsets;
    self.menuButton.frame = CGRectMake(MAX(safe.left + 12, CGRectGetWidth(bounds) - safe.right - 78), safe.top + 10, 64, 36);
    _layer.frame = bounds;
    CGFloat scale = self.view.window.screen.scale ?: UIScreen.mainScreen.scale;
    _layer.contentsScale = scale;
    _layer.drawableSize = CGSizeMake(bounds.size.width * scale, bounds.size.height * scale);
}

- (void)toggleMenu {
    g_menu_open = !g_menu_open;
    if (!g_menu_open) { g_menu_rect = CGRectNull; }
    if (g_context) { ImGui::SetCurrentContext(g_context); ImGui::GetIO().AddMouseButtonEvent(0, false); }
}

- (void)render:(CADisplayLink*)dl {
    @autoreleasepool {
        if (!g_context || !self.view.window || !self.commandQueue || !_layer || self.view.window.hidden || UIApplication.sharedApplication.applicationState != UIApplicationStateActive) return;
        CGRect bounds = self.view.bounds;
        if (bounds.size.width <= 0 || bounds.size.height <= 0) return;
        ImGui::SetCurrentContext(g_context);
        ImGuiIO& io = ImGui::GetIO();
        CGFloat scale = self.view.window.screen.scale ?: UIScreen.mainScreen.scale;
        io.DisplaySize = ImVec2(bounds.size.width, bounds.size.height);
        io.DisplayFramebufferScale = ImVec2(scale, scale);
        CFTimeInterval duration = dl.targetTimestamp - dl.timestamp;
        io.DeltaTime = duration > 0 && duration < 1 ? (float)duration : 1.0f / 60.0f;
        id<CAMetalDrawable> drawable = [_layer nextDrawable];
        if (!drawable) return;

        _pass = [MTLRenderPassDescriptor renderPassDescriptor];
        _pass.colorAttachments[0].texture = drawable.texture;
        _pass.colorAttachments[0].loadAction = MTLLoadActionClear;
        _pass.colorAttachments[0].clearColor = MTLClearColorMake(0, 0, 0, 0);
        _pass.colorAttachments[0].storeAction = MTLStoreActionStore;

        id<MTLCommandBuffer> cmd = [self.commandQueue commandBuffer];
        if (!cmd) return;
        id<MTLRenderCommandEncoder> enc = [cmd renderCommandEncoderWithDescriptor:_pass];
        if (!enc) return;

        ImGui_ImplMetal_NewFrame(_pass);
        ImGui::NewFrame();

        // No game-memory work occurs during overlay startup or while all controls are off.
        if (g_runtime_ready) {
            rro::CheatState& s = rro::state();
            bool active = s.speed_enabled || s.brake_enabled || s.steer_enabled || s.throttle_enabled || s.no_handbrake || s.free_purchase || s.all_cars_owned || s.pump.enabled;
            static bool previouslyActive = false;
            if (active || previouslyActive) rro::tick();
            previouslyActive = active;
        }
        if (g_menu_open) drawMenu();
        else g_menu_rect = CGRectNull;

        ImGui::Render();
        ImGui_ImplMetal_RenderDrawData(ImGui::GetDrawData(), cmd, enc);
        [enc endEncoding];
        [cmd presentDrawable:drawable];
        [cmd commit];
    }
}

static void drawMenu() {
    ImGui::SetNextWindowPos(ImVec2(20, 60), ImGuiCond_FirstUseEver);
    const ImVec2 display = ImGui::GetIO().DisplaySize;
    ImGui::SetNextWindowSize(ImVec2(std::min(340.0f, display.x - 40.0f), std::min(480.0f, display.y - 80.0f)), ImGuiCond_FirstUseEver);
    ImGui::SetNextWindowSizeConstraints(ImVec2(160, 100), ImVec2(std::max(160.0f, display.x - 20.0f), std::max(100.0f, display.y - 20.0f)));
    bool contents = ImGui::Begin("RRO ImGui", &g_menu_open);
    ImVec2 pos = ImGui::GetWindowPos(), size = ImGui::GetWindowSize();
    g_menu_rect = g_menu_open ? CGRectMake(pos.x, pos.y, size.x, size.y) : CGRectNull;
    if (!contents) { ImGui::End(); return; }
    ImGui::TextUnformatted(g_runtime_ready ? "IL2CPP: connected (features unverified)" : (g_runtime_attempted ? "IL2CPP: unavailable" : "IL2CPP: not initialized"));
    if (!g_runtime_ready && ImGui::Button("Initialize runtime")) { g_runtime_attempted = true; g_runtime_ready = rro::init(); }
    ImGui::BeginDisabled(!g_runtime_ready);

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

    ImGui::EndDisabled();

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
    if (!g_context) return;
    ImGui::SetCurrentContext(g_context);
    UITouch* t = [touches anyObject];
    CGPoint p = [t locationInView:self.view];
    ImGuiIO& io = ImGui::GetIO();
    io.AddMousePosEvent(p.x, p.y);
    io.AddMouseButtonEvent(0, true);
}
- (void)touchesMoved:(NSSet<UITouch*>*)touches withEvent:(UIEvent*)event {
    if (!g_context) return;
    ImGui::SetCurrentContext(g_context);
    UITouch* t = [touches anyObject];
    CGPoint p = [t locationInView:self.view];
    ImGui::GetIO().AddMousePosEvent(p.x, p.y);
}
- (void)touchesEnded:(NSSet<UITouch*>*)touches withEvent:(UIEvent*)event {
    if (!g_context) return;
    ImGui::SetCurrentContext(g_context);
    UITouch* t = [touches anyObject];
    CGPoint p = [t locationInView:self.view];
    ImGuiIO& io = ImGui::GetIO();
    io.AddMousePosEvent(p.x, p.y);
    io.AddMouseButtonEvent(0, false);
}
- (void)touchesCancelled:(NSSet<UITouch*>*)touches withEvent:(UIEvent*)event {
    if (!g_context) return;
    ImGui::SetCurrentContext(g_context);
    ImGui::GetIO().AddMouseButtonEvent(0, false);
}

@end

static UIWindowScene* active_scene() {
    if (@available(iOS 13.0, *)) {
        for (UIScene* s in UIApplication.sharedApplication.connectedScenes) {
            if (s.activationState == UISceneActivationStateForegroundActive && [s isKindOfClass:UIWindowScene.class])
                return (UIWindowScene*)s;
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
        g_window.frame = sc.coordinateSpace.bounds;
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

// Compiled by Makefile as Objective-C++; the old root Tweak.x was not included.
__attribute__((constructor)) static void RROOverlayBootstrap(void) {
    dispatch_async(dispatch_get_main_queue(), ^{
        NSNotificationCenter* center = NSNotificationCenter.defaultCenter;
        [center addObserverForName:UIApplicationDidBecomeActiveNotification object:nil queue:NSOperationQueue.mainQueue usingBlock:^(NSNotification* note) { (void)note; ImGuiOverlay_Show(); }];
        [center addObserverForName:UISceneDidActivateNotification object:nil queue:NSOperationQueue.mainQueue usingBlock:^(NSNotification* note) { (void)note; ImGuiOverlay_Show(); }];
        ImGuiOverlay_Show();
    });
}
