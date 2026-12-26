#import "ios_overlay.h"
#import "cheats.h"
#import <Metal/Metal.h>
#import <QuartzCore/CADisplayLink.h>
#import <QuartzCore/CAMetalLayer.h>
#import <QuartzCore/CAGradientLayer.h>
#include <cmath>
#include <algorithm>
#include <cfloat>
#import <UIKit/UIKit.h>
#import <CommonCrypto/CommonDigest.h>

#include "imgui.h"
#include "imgui_impl_metal.h"
#include "tuning_lab.h"
#include "offline_pump.h"
#include "tuning_lab_snapshot.h"
#import "metadata_export.h"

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
static float g_menu_alpha = 0.0f;
static bool g_runtime_ready = false;
static bool g_runtime_attempted = false;
static CGRect g_menu_rect = CGRectNull;
static __weak UITouch* g_primaryTouch = nil;
static ImVec2 g_last_display(0, 0);
static void drawMenu();

// This diagnostic never changes the OS IDFV or authentication data.
// Only a one-way digest of the local device identifier is retained.
static const char* probeState(NSData* previous, NSData* current) {
    if (!previous) return "FIRST";
    if (previous.length != CC_SHA256_DIGEST_LENGTH) return "INVALID";
    return [previous isEqualToData:current] ? "SAME" : "CHANGED";
}

static void probeSessionPersistence() {
    static bool didRun = false;
    if (didRun) return;

    NSString* identifier = UIDevice.currentDevice.identifierForVendor.UUIDString;
    NSData* input = [identifier dataUsingEncoding:NSUTF8StringEncoding];
    if (!input.length) {
        rro::logf("SESSION: IDFV unavailable; no state changed.\n");
        return;
    }
    didRun = true;

    unsigned char digest[CC_SHA256_DIGEST_LENGTH];
    CC_SHA256(input.bytes, (CC_LONG)input.length, digest);
    NSData* current = [NSData dataWithBytes:digest length:sizeof(digest)];

    NSUserDefaults* defaults = NSUserDefaults.standardUserDefaults;
    NSString* key = @"com.gauge.rroimgui.probe.idfv.v1";
    NSData* previousPrefs = [defaults dataForKey:key];
    const char* prefsState = probeState(previousPrefs, current);
    [defaults setObject:current forKey:key];

    NSFileManager* manager = NSFileManager.defaultManager;
    NSURL* support = [[manager URLsForDirectory:NSApplicationSupportDirectory inDomains:NSUserDomainMask] firstObject];
    NSURL* directory = [support URLByAppendingPathComponent:@"com.gauge.rroimgui.probe" isDirectory:YES];
    NSURL* marker = [directory URLByAppendingPathComponent:@"idfv-v1.dat" isDirectory:NO];
    NSError* error = nil;
    const char* fileState = "UNAVAILABLE";
    bool written = false;
    if (directory && marker &&
        [manager createDirectoryAtURL:directory withIntermediateDirectories:YES attributes:nil error:&error]) {
        BOOL existed = [manager fileExistsAtPath:marker.path];
        NSData* previousFile = existed ? [NSData dataWithContentsOfURL:marker options:0 error:&error] : nil;
        fileState = existed && !previousFile ? "READ_ERROR" : probeState(previousFile, current);
        // Keep the original marker on an unexpected read error.
        if (!existed || previousFile) {
            written = [current writeToURL:marker options:NSDataWritingAtomic error:&error];
        }
    }

    rro::logf("SESSION: IDFV prefs=%s file=%s persisted=%s\n",
              prefsState, fileState, written ? "YES" : "NO");
    rro::logf("SESSION: diagnostic only; no account or identifier modifications.\n");
}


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
    CAGradientLayer* _buttonGradient;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    probeSessionPersistence();
    self.view.backgroundColor = [UIColor clearColor];
    self.view.opaque = NO;
    self.menuButton = [UIButton buttonWithType:UIButtonTypeSystem];
    [self.menuButton setTitle:@"HIDE" forState:UIControlStateNormal];
    [self.menuButton setTitleColor:UIColor.whiteColor forState:UIControlStateNormal];
    self.menuButton.backgroundColor = UIColor.clearColor;
    self.menuButton.titleLabel.font = [UIFont systemFontOfSize:13 weight:UIFontWeightSemibold];
    self.menuButton.layer.cornerRadius = 20;
    self.menuButton.layer.borderWidth = 0.75;
    self.menuButton.layer.borderColor = [UIColor colorWithRed:0.88 green:0.77 blue:1.0 alpha:0.65].CGColor;
    self.menuButton.layer.shadowColor = [UIColor colorWithRed:0.52 green:0.28 blue:0.95 alpha:1].CGColor;
    self.menuButton.layer.shadowOpacity = 0.38;
    self.menuButton.layer.shadowRadius = 13;
    self.menuButton.layer.shadowOffset = CGSizeMake(0, 4);
    _buttonGradient = [CAGradientLayer layer];
    _buttonGradient.colors = @[
        (__bridge id)[UIColor colorWithRed:0.44 green:0.25 blue:0.77 alpha:0.94].CGColor,
        (__bridge id)[UIColor colorWithRed:0.23 green:0.12 blue:0.43 alpha:0.94].CGColor
    ];
    _buttonGradient.startPoint = CGPointMake(0, 0);
    _buttonGradient.endPoint = CGPointMake(1, 1);
    _buttonGradient.cornerRadius = 20;
    [self.menuButton.layer insertSublayer:_buttonGradient atIndex:0];
    self.menuButton.accessibilityLabel = @"RRO overlay menu";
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
    io.FontGlobalScale = 1.12f;
    io.ConfigFlags &= ~ImGuiConfigFlags_NavEnableKeyboard;
    io.DisplaySize = ImVec2(size.width, size.height);
    io.DisplayFramebufferScale = ImVec2(scale, scale);

    ImGui::StyleColorsDark();
    ImGuiStyle& style = ImGui::GetStyle();
    // Anidelux-inspired translucent violet palette. Presentation only.
    style.WindowRounding = 24.0f;
    style.ChildRounding = 18.0f;
    style.FrameRounding = 14.0f;
    style.TabRounding = 12.0f;
    style.GrabRounding = 12.0f;
    style.ScrollbarRounding = 10.0f;
    style.ScrollbarSize = 10.0f;
    style.GrabMinSize = 24.0f;
    style.WindowBorderSize = 1.0f;
    style.FrameBorderSize = 0.0f;
    style.WindowPadding = ImVec2(16, 15);
    style.FramePadding = ImVec2(12, 9);
    style.ItemSpacing = ImVec2(10, 11);
    style.TouchExtraPadding = ImVec2(2, 2);
    style.Colors[ImGuiCol_Text] = ImVec4(0.98f, 0.96f, 1.00f, 1);
    style.Colors[ImGuiCol_TextDisabled] = ImVec4(0.71f, 0.67f, 0.80f, 1);
    style.Colors[ImGuiCol_WindowBg] = ImVec4(0.09f, 0.07f, 0.16f, 0.92f);
    style.Colors[ImGuiCol_ChildBg] = ImVec4(0.17f, 0.13f, 0.27f, 0.68f);
    style.Colors[ImGuiCol_Border] = ImVec4(0.71f, 0.56f, 0.95f, 0.32f);
    style.Colors[ImGuiCol_TitleBg] = ImVec4(0.19f, 0.13f, 0.32f, 0.95f);
    style.Colors[ImGuiCol_TitleBgActive] = ImVec4(0.25f, 0.17f, 0.43f, 0.96f);
    style.Colors[ImGuiCol_FrameBg] = ImVec4(0.24f, 0.18f, 0.37f, 0.84f);
    style.Colors[ImGuiCol_FrameBgHovered] = ImVec4(0.36f, 0.24f, 0.55f, 0.96f);
    style.Colors[ImGuiCol_FrameBgActive] = ImVec4(0.45f, 0.29f, 0.65f, 1);
    style.Colors[ImGuiCol_CheckMark] = ImVec4(0.97f, 0.76f, 1.0f, 1);
    style.Colors[ImGuiCol_SliderGrab] = ImVec4(0.77f, 0.57f, 1.0f, 1);
    style.Colors[ImGuiCol_SliderGrabActive] = ImVec4(0.97f, 0.72f, 0.99f, 1);
    style.Colors[ImGuiCol_Button] = ImVec4(0.39f, 0.25f, 0.65f, 0.92f);
    style.Colors[ImGuiCol_ButtonHovered] = ImVec4(0.52f, 0.33f, 0.80f, 1);
    style.Colors[ImGuiCol_ButtonActive] = ImVec4(0.64f, 0.41f, 0.89f, 1);
    style.Colors[ImGuiCol_Header] = ImVec4(0.35f, 0.23f, 0.59f, 0.86f);
    style.Colors[ImGuiCol_HeaderHovered] = ImVec4(0.48f, 0.31f, 0.75f, 1);
    style.Colors[ImGuiCol_HeaderActive] = ImVec4(0.58f, 0.37f, 0.86f, 1);
    style.Colors[ImGuiCol_Tab] = ImVec4(0.20f, 0.15f, 0.31f, 0.72f);
    style.Colors[ImGuiCol_TabHovered] = ImVec4(0.51f, 0.32f, 0.76f, 1);
    style.Colors[ImGuiCol_TabActive] = ImVec4(0.43f, 0.28f, 0.69f, 1);
    style.Colors[ImGuiCol_Separator] = ImVec4(0.66f, 0.53f, 0.88f, 0.24f);
    style.Colors[ImGuiCol_ScrollbarBg] = ImVec4(0.13f, 0.10f, 0.21f, 0.45f);
    style.Colors[ImGuiCol_ScrollbarGrab] = ImVec4(0.60f, 0.46f, 0.81f, 0.68f);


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
    self.menuButton.frame = CGRectMake(MAX(safe.left + 12, CGRectGetWidth(bounds) - safe.right - 78), safe.top + 48, 64, 40);
    _buttonGradient.frame = self.menuButton.bounds;
    _layer.frame = bounds;
    CGFloat scale = self.view.window.screen.scale ?: UIScreen.mainScreen.scale;
    _layer.contentsScale = scale;
    _layer.drawableSize = CGSizeMake(bounds.size.width * scale, bounds.size.height * scale);
}

- (void)toggleMenu {
    g_menu_open = !g_menu_open;
    if (!g_menu_open) g_menu_alpha = 0.0f;
    g_primaryTouch = nil;
    [self.menuButton setTitle:g_menu_open ? @"HIDE" : @"RRO" forState:UIControlStateNormal];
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
            // Independent, fail-closed offline tuning path.
            offline_pump::tick(s.pump);
            bool active = s.speed_enabled || s.brake_enabled || s.steer_enabled || s.throttle_enabled || s.no_handbrake || s.free_purchase;
            static bool previouslyActive = false;
            if (active || previouslyActive) rro::tick();
            previouslyActive = active;
        }
        if (g_menu_open) {
            g_menu_alpha = std::min(1.0f, g_menu_alpha + io.DeltaTime * 6.0f);
            const float eased = 1.0f - std::pow(1.0f - g_menu_alpha, 3.0f);
            ImGui::PushStyleVar(ImGuiStyleVar_Alpha, eased);
            drawMenu();
            ImGui::PopStyleVar();
        } else {
            g_menu_alpha = 0.0f;
            g_menu_rect = CGRectNull;
        }
        NSString* title = g_menu_open ? @"HIDE" : @"RRO";
        if (![self.menuButton.currentTitle isEqualToString:title]) [self.menuButton setTitle:title forState:UIControlStateNormal];

        ImGui::Render();
        ImGui_ImplMetal_RenderDrawData(ImGui::GetDrawData(), cmd, enc);
        [enc endEncoding];
        [cmd presentDrawable:drawable];
        [cmd commit];
    }
}

static void featureSlider(const char* label, bool* enabled, const char* slider, float* value, float low, float high, const char* format) {
    ImGui::Checkbox(label, enabled);
    ImGui::SameLine();
    ImGui::TextDisabled(*enabled ? "ON" : "OFF");
    ImGui::BeginDisabled(!*enabled);
    ImGui::SetNextItemWidth(-FLT_MIN);
    ImGui::SliderFloat(slider, value, low, high, format);
    ImGui::EndDisabled();
}

static void drawMenu() {
    const ImVec2 display = ImGui::GetIO().DisplaySize;
    if (display.x < 140 || display.y < 120) { g_menu_rect = CGRectNull; return; }
    const float width = std::min(400.0f, display.x - 24.0f);
    const float height = std::min(535.0f, display.y - 36.0f);
    const bool screenChanged = display.x != g_last_display.x || display.y != g_last_display.y;
    if (screenChanged) {
        ImGui::SetNextWindowPos(ImVec2(12, 12), ImGuiCond_Always);
        ImGui::SetNextWindowSize(ImVec2(width, height), ImGuiCond_Always);
        g_last_display = display;
    } else {
        ImGui::SetNextWindowPos(ImVec2(12, 12), ImGuiCond_FirstUseEver);
        ImGui::SetNextWindowSize(ImVec2(width, height), ImGuiCond_FirstUseEver);
    }
    ImGui::SetNextWindowSizeConstraints(ImVec2(std::min(250.0f, width), std::min(180.0f, height)), ImVec2(width, height));
    const bool contents = ImGui::Begin("RRO  /  AURA###RRO", &g_menu_open, ImGuiWindowFlags_NoCollapse | ImGuiWindowFlags_NoSavedSettings);
    ImVec2 pos = ImGui::GetWindowPos(), size = ImGui::GetWindowSize();
    g_menu_rect = g_menu_open ? CGRectMake(pos.x, pos.y, size.x, size.y) : CGRectNull;
    if (!contents) { ImGui::End(); return; }

    rro::CheatState& s = rro::state();
    const ImVec4 connected(0.42f, 0.90f, 0.66f, 1);
    const ImVec4 pending(0.96f, 0.72f, 0.39f, 1);
    ImGui::TextColored(g_runtime_ready ? connected : pending, "%s", g_runtime_ready ? "CONNECTED" : (g_runtime_attempted ? "NOT AVAILABLE" : "OFFLINE"));
    ImGui::SameLine();
    ImGui::TextDisabled("IL2CPP");
    if (!g_runtime_ready) {
        if (ImGui::Button(g_runtime_attempted ? "Retry connection" : "Initialize runtime", ImVec2(-1, 0))) {
            g_runtime_attempted = true;
            g_runtime_ready = rro::init();
        }
    }
    ImGui::Spacing();
    ImGui::Separator();
    ImGui::Spacing();

    if (ImGui::BeginTabBar("RROControls", ImGuiTabBarFlags_FittingPolicyScroll)) {
        if (ImGui::BeginTabItem("DRIVE")) {
            ImGui::BeginDisabled(!g_runtime_ready);
            featureSlider("Speed", &s.speed_enabled, "##speed", &s.speed_mult, 1.0f, 10.0f, "%.1f x");
            featureSlider("Brake", &s.brake_enabled, "##brake", &s.brake_mult, 1.0f, 10.0f, "%.1f x");
            featureSlider("Steering", &s.steer_enabled, "##steer", &s.steer_damp, 0.1f, 1.0f, "%.2f");
            featureSlider("Auto throttle", &s.throttle_enabled, "##throttle", &s.auto_throttle, 0.0f, 1.0f, "%.2f");
            ImGui::Checkbox("No handbrake", &s.no_handbrake);
            ImGui::EndDisabled();
            ImGui::EndTabItem();
        }
        if (ImGui::BeginTabItem("GARAGE")) {
            ImGui::TextDisabled("Experimental controls");
            ImGui::BeginDisabled(!g_runtime_ready);
            ImGui::Checkbox("Free purchase", &s.free_purchase);
            s.all_cars_owned = false;
            ImGui::BeginDisabled();
            ImGui::Checkbox("All cars owned", &s.all_cars_owned);
            ImGui::EndDisabled();
            ImGui::TextWrapped("Ownership override unavailable: unverified layout.");
            ImGui::Separator();
            ImGui::TextWrapped("Garage diagnostics (read-only):");
            ImGui::TextWrapped("%s", rro::garage_diagnostics());
            ImGui::EndDisabled();
            ImGui::EndTabItem();
        }
        if (ImGui::BeginTabItem("TUNE")) {
            ImGui::TextColored(connected, "OFFLINE VEHICLE TUNING");
            ImGui::TextWrapped("Requires actual offline mode and no internet. Never changes network state or account progression.");
            ImGui::BeginDisabled(!g_runtime_ready);
            ImGui::Checkbox("Enable offline tuning", &s.pump.enabled);
            ImGui::Checkbox("Link engine / brakes / handling", &s.pump.combine_levels);
            ImGui::SetNextItemWidth(-FLT_MIN);
            ImGui::SliderInt("##PumpEngine", &s.pump.level_engine, 1, 100,
                s.pump.combine_levels ? "All %d" : "Engine %d");
            if (!s.pump.combine_levels) {
                ImGui::SetNextItemWidth(-FLT_MIN);
                ImGui::SliderInt("##PumpBrake", &s.pump.level_brake, 1, 100, "Brake %d");
                ImGui::SetNextItemWidth(-FLT_MIN);
                ImGui::SliderInt("##PumpHandling", &s.pump.level_handle, 1, 100, "Handling %d");
            }
            if (ImGui::Button("Full level 100##OfflinePump", ImVec2(-1, 0))) {
                s.pump.level_engine = s.pump.level_brake = s.pump.level_handle = 100;
            }
            ImGui::EndDisabled();
            ImGui::TextWrapped("%s", offline_pump::status());
            ImGui::Separator();
            static tune_lab::Bench bench;
            ImGui::TextColored(pending, "OFFLINE VEHICLE LAB");
            ImGui::TextWrapped("Fictional 1100 kg vehicle. No game objects or account changes.");
            ImGui::BeginDisabled(bench.running());
            ImGui::Checkbox("Link levels", &bench.levels.linked);
            ImGui::SetNextItemWidth(-FLT_MIN);
            ImGui::SliderInt("##LabEngine", &bench.levels.engine, 1, 100,
                             bench.levels.linked ? "All levels %d" : "Engine %d");
            if (!bench.levels.linked) {
                ImGui::SetNextItemWidth(-FLT_MIN);
                ImGui::SliderInt("##LabBrake", &bench.levels.brake, 1, 100, "Brake %d");
                ImGui::SetNextItemWidth(-FLT_MIN);
                ImGui::SliderInt("##LabHandling", &bench.levels.handling, 1, 100, "Handling %d");
            }
            ImGui::Checkbox("Always Turbo (lab)", &bench.levels.turbo);
            if (ImGui::Button("Full level 100", ImVec2(-1, 0))) bench.levels.full();
            const auto stats = tune_lab::model(bench.levels);
            ImGui::Text("Power %.0f kW  |  Grip %.2f g", stats.powerKW, stats.gripG);
            ImGui::Text("Braking %.2f g", stats.brakeG);
            if (ImGui::Button("0-100 test")) bench.start(false);
            ImGui::SameLine();
            if (ImGui::Button("Brake test")) bench.start(true);
            ImGui::EndDisabled();
            ImGui::SameLine();
            if (ImGui::Button("Reset##Lab")) bench.reset();
            bench.advance(ImGui::GetIO().DeltaTime);
            ImGui::Separator();
            const char* status = "Ready";
            if (bench.running()) status = bench.brakingTest ? "Braking" : "Accelerating";
            else if (bench.phase == tune_lab::Phase::Complete) status = "Complete";
            else if (bench.phase == tune_lab::Phase::Timeout) status = "Timeout";
            ImGui::TextColored(connected, "%s", status);
            ImGui::Text("Speed %.1f km/h", bench.speed * 3.6);
            const float progress = static_cast<float>(std::clamp(
                bench.brakingTest ? 1.0 - bench.speed / tune_lab::target : bench.speed / tune_lab::target,
                0.0, 1.0));
            ImGui::ProgressBar(progress, ImVec2(-1, 0));
            ImGui::Text("Time %.2f s  |  Distance %.1f m", bench.seconds, bench.distance);
            ImGui::TextDisabled("Simulated results; pauses outside TUNE.");
            static bool labSnapshotFailed = false;
            if (ImGui::Button("Share Lab snapshot", ImVec2(-1, 0)) && !g_vc.presentedViewController) {
                const auto snapshot = tune_lab::snapshot(bench);
                NSURL* labFile = [[NSURL fileURLWithPath:NSTemporaryDirectory() isDirectory:YES]
                    URLByAppendingPathComponent:@"TUNE_Lab_snapshot.tsv"];
                NSData* bytes = [NSData dataWithBytes:snapshot.data() length:snapshot.size()];
                labSnapshotFailed = ![bytes writeToURL:labFile atomically:YES];
                if (!labSnapshotFailed) {
                    UIActivityViewController* sheet = [[UIActivityViewController alloc]
                        initWithActivityItems:@[labFile] applicationActivities:nil];
                    if (sheet.popoverPresentationController) {
                        sheet.popoverPresentationController.sourceView = g_vc.view;
                        sheet.popoverPresentationController.sourceRect = CGRectMake(CGRectGetMidX(g_vc.view.bounds), CGRectGetMidY(g_vc.view.bounds), 1, 1);
                    }
                    [g_vc presentViewController:sheet animated:YES completion:nil];
                }
            }
            if (labSnapshotFailed) ImGui::TextColored(pending, "Snapshot write failed");

            ImGui::EndTabItem();
        }
        if (ImGui::BeginTabItem("DUMP")) {
            ImGui::TextColored(connected, "METADATA EXPORT");
            ImGui::TextWrapped("Loaded assemblies, classes, field types and method signatures. No memory contents, native code, credentials or account state.");
            ImGui::TextWrapped("%s", RROMetadataExportStatus());
            if (ImGui::Button("Export metadata", ImVec2(-1, 0))) RROMetadataExportStart();
            NSURL* url = RROMetadataExportURL();
            ImGui::BeginDisabled(url == nil);
            if (ImGui::Button("Share TSV", ImVec2(-1, 0)) && url && !g_vc.presentedViewController) {
                UIActivityViewController* sheet = [[UIActivityViewController alloc] initWithActivityItems:@[url] applicationActivities:nil];
                if (sheet.popoverPresentationController) {
                    sheet.popoverPresentationController.sourceView = g_vc.view;
                    sheet.popoverPresentationController.sourceRect = CGRectMake(CGRectGetMidX(g_vc.view.bounds), CGRectGetMidY(g_vc.view.bounds), 1, 1);
                }
                [g_vc presentViewController:sheet animated:YES completion:nil];
            }
            ImGui::EndDisabled();
            ImGui::EndTabItem();
        }
        if (ImGui::BeginTabItem("LOG")) {
            ImGui::Text("Overlay %.0f fps | %.0f x %.0f pt", ImGui::GetIO().Framerate, display.x, display.y);
            ImGui::TextDisabled("Class and field discovery / runtime log");
            const char* l = rro::last_log();
            if (ImGui::Button("Copy log", ImVec2(100, 0))) {
                NSString* value = l ? [NSString stringWithUTF8String:l] : nil;
                if (value) UIPasteboard.generalPasteboard.string = value;
            }
            ImGui::SameLine();
            if (ImGui::Button("Reset controls", ImVec2(-1, 0))) {
                s = rro::CheatState{};
                s.free_purchase = false;
            }
            if (ImGui::BeginChild("log", ImVec2(0, 0), true)) {
                const bool atBottom = ImGui::GetScrollY() >= ImGui::GetScrollMaxY() - 3.0f;
                ImGui::TextUnformatted((l && *l) ? l : "No messages yet.");
                if (atBottom) ImGui::SetScrollHereY(1.0f);
            }
            ImGui::EndChild();
            ImGui::EndTabItem();
        }
        ImGui::EndTabBar();
    }
    ImGui::End();
}

// Track one direct touch; never convert a second finger into a new mouse-down.
- (void)touchesBegan:(NSSet<UITouch*>*)touches withEvent:(UIEvent*)event {
    if (!g_context || !g_menu_open || g_primaryTouch) return;
    UITouch* touch = [touches anyObject];
    if (!touch) return;
    g_primaryTouch = touch;
    ImGui::SetCurrentContext(g_context);
    ImGuiIO& io = ImGui::GetIO();
    CGPoint p = [touch locationInView:self.view];
    io.AddMouseSourceEvent(ImGuiMouseSource_TouchScreen);
    io.AddMousePosEvent(p.x, p.y);
    io.AddMouseButtonEvent(0, true);
}
- (void)touchesMoved:(NSSet<UITouch*>*)touches withEvent:(UIEvent*)event {
    UITouch* primary = g_primaryTouch;
    if (!g_context || !primary || ![touches containsObject:primary]) return;
    ImGui::SetCurrentContext(g_context);
    CGPoint p = [primary locationInView:self.view];
    ImGui::GetIO().AddMouseSourceEvent(ImGuiMouseSource_TouchScreen);
    ImGui::GetIO().AddMousePosEvent(p.x, p.y);
}
- (void)touchesEnded:(NSSet<UITouch*>*)touches withEvent:(UIEvent*)event {
    UITouch* primary = g_primaryTouch;
    if (!g_context || !primary || ![touches containsObject:primary]) return;
    ImGui::SetCurrentContext(g_context);
    ImGuiIO& io = ImGui::GetIO();
    CGPoint p = [primary locationInView:self.view];
    io.AddMouseSourceEvent(ImGuiMouseSource_TouchScreen);
    io.AddMousePosEvent(p.x, p.y);
    io.AddMouseButtonEvent(0, false);
    g_primaryTouch = nil;
}
- (void)touchesCancelled:(NSSet<UITouch*>*)touches withEvent:(UIEvent*)event {
    if (!g_context) return;
    ImGui::SetCurrentContext(g_context);
    ImGui::GetIO().AddMouseButtonEvent(0, false);
    g_primaryTouch = nil;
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

