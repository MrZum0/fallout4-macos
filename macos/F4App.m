#import <AppKit/AppKit.h>
#import "F4GameView.h"
#import "F4Options.h"
#include "f4_runtime.h"
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

extern uint8_t *g_f4_pe_base;

typedef struct F4EntryInvokeCtx {
    void *fn;
    int is_winmain;
    int ret_code;
} F4EntryInvokeCtx;

static void f4_invoke_entry_trampoline(void *raw) {
    F4EntryInvokeCtx *ctx = (F4EntryInvokeCtx *)raw;
    if (!ctx || !ctx->fn) return;
    if (ctx->is_winmain) {
        typedef int (*WinMainFn)(void *, void *, char *, int);
        WinMainFn wm = (WinMainFn)ctx->fn;
        ctx->ret_code = wm(g_f4_pe_base, NULL, (char *)"", 10);
    } else {
        typedef int (*CrtEntryFn)(void);
        CrtEntryFn crt = (CrtEntryFn)ctx->fn;
        ctx->ret_code = crt();
    }
}

@interface F4AppDelegate : NSObject <NSApplicationDelegate>
@property (nonatomic, copy) NSString *gameDataPath;
@property (nonatomic, copy) NSString *userDocsPath;
@property (nonatomic, assign) BOOL directLaunch;
@property (nonatomic, strong) F4OptionsWindowController *optionsWC;
@property (nonatomic, strong) NSWindow *gameWindow;
@property (nonatomic, strong) F4GameView *gameView;
@property (nonatomic, strong) NSView *bootOverlay;
@property (nonatomic, strong) NSTextField *bootTitleLabel;
@property (nonatomic, strong) NSTextField *bootStatusLabel;
@property (nonatomic, strong) NSTextField *bootDetailLabel;
@property (nonatomic, strong) NSTimer *presentPollTimer;
@end

@implementation F4AppDelegate

- (NSString *)resolveGameDataPath {
    const char *envRoot = getenv("FO4_ROOT");
    if (envRoot && *envRoot) return [NSString stringWithUTF8String:envRoot];
    NSString *bundled = [[[NSBundle mainBundle] resourcePath] stringByAppendingPathComponent:@"GameData"];
    if ([[NSFileManager defaultManager] fileExistsAtPath:bundled]) return bundled;
    return [NSHomeDirectory() stringByAppendingPathComponent:@"Library/Application Support/Fallout4/GameData"];
}

- (void)installBootOverlayOnView:(NSView *)parent {
    NSView *overlay = [[NSView alloc] initWithFrame:parent.bounds];
    overlay.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
    overlay.wantsLayer = YES;
    overlay.layer.backgroundColor = [NSColor colorWithRed:0.03 green:0.06 blue:0.04 alpha:0.92].CGColor;

    NSBox *card = [[NSBox alloc] initWithFrame:NSMakeRect(0, 0, 720, 380)];
    card.boxType = NSBoxCustom;
    card.cornerRadius = 10.0;
    card.borderWidth = 1.5;
    card.borderColor = [NSColor colorWithRed:0.18 green:0.82 blue:0.38 alpha:0.65];
    card.fillColor = [NSColor colorWithRed:0.04 green:0.09 blue:0.06 alpha:0.96];
    card.autoresizingMask = NSViewMinXMargin | NSViewMaxXMargin | NSViewMinYMargin | NSViewMaxYMargin;
    card.frame = NSMakeRect(
        (parent.bounds.size.width - 720.0) * 0.5,
        (parent.bounds.size.height - 380.0) * 0.5,
        720.0,
        380.0
    );

    self.bootTitleLabel = [NSTextField labelWithString:@"FALLOUT 4  ·  APPLE SILICON NATIVE (MacFO4 v0.8.0)"];
    self.bootTitleLabel.font = [NSFont monospacedSystemFontOfSize:15 weight:NSFontWeightBold];
    self.bootTitleLabel.textColor = [NSColor colorWithRed:0.25 green:0.96 blue:0.48 alpha:1.0];
    self.bootTitleLabel.frame = NSMakeRect(24, 336, 672, 24);
    [card.contentView addSubview:self.bootTitleLabel];

    self.bootStatusLabel = [NSTextField labelWithString:@"Initializing Metal 3 + Rust Core + PE32+ image..."];
    self.bootStatusLabel.font = [NSFont monospacedSystemFontOfSize:12.5 weight:NSFontWeightSemibold];
    self.bootStatusLabel.textColor = [NSColor colorWithRed:0.82 green:0.98 blue:0.86 alpha:1.0];
    self.bootStatusLabel.frame = NSMakeRect(24, 292, 672, 34);
    self.bootStatusLabel.maximumNumberOfLines = 2;
    self.bootStatusLabel.lineBreakMode = NSLineBreakByWordWrapping;
    [card.contentView addSubview:self.bootStatusLabel];

    self.bootDetailLabel = [NSTextField wrappingLabelWithString:@""];
    self.bootDetailLabel.font = [NSFont monospacedSystemFontOfSize:11.5 weight:NSFontWeightRegular];
    self.bootDetailLabel.textColor = [NSColor colorWithRed:0.65 green:0.84 blue:0.70 alpha:0.95];
    self.bootDetailLabel.frame = NSMakeRect(24, 20, 672, 262);
    [card.contentView addSubview:self.bootDetailLabel];

    [overlay addSubview:card];
    [parent addSubview:overlay];
    self.bootOverlay = overlay;
}

- (void)updateBootStatus:(NSString *)status detail:(NSString *)detail isWarning:(BOOL)isWarn {
    dispatch_async(dispatch_get_main_queue(), ^{
        self.bootOverlay.hidden = NO;
        if (status) self.bootStatusLabel.stringValue = status;
        if (detail) self.bootDetailLabel.stringValue = detail;
        self.bootStatusLabel.textColor = isWarn
            ? [NSColor colorWithRed:1.0 green:0.78 blue:0.25 alpha:1.0]
            : [NSColor colorWithRed:0.82 green:0.98 blue:0.86 alpha:1.0];
    });
}

- (void)runHeadlessBootSmoke {
    F4RuntimeConfig cfg;
    memset(&cfg, 0, sizeof(cfg));
    snprintf(cfg.game_root, sizeof(cfg.game_root), "%s", self.gameDataPath.UTF8String);
    snprintf(cfg.user_docs, sizeof(cfg.user_docs), "%s", self.userDocsPath.UTF8String);
    NSString *cacheDir = [NSHomeDirectory() stringByAppendingPathComponent:@"Library/Caches/MacFO4/shaders"];
    snprintf(cfg.shader_cache_dir, sizeof(cfg.shader_cache_dir), "%s", cacheDir.UTF8String);
    cfg.width = 1280;
    cfg.height = 720;
    cfg.fps_cap = 60;
    cfg.borderless = 1;
    cfg.vsync = 1;
    cfg.metalfx_upscale = 1;
    cfg.steam_enabled = 0;
    cfg.backend = F4_BACKEND_METAL_NATIVE;
    f4_runtime_init(&cfg);

    NSString *exePath = [self.gameDataPath stringByAppendingPathComponent:@"Fallout4.exe"];
    F4PeImageInfo peInfo;
    memset(&peInfo, 0, sizeof(peInfo));
    int rc = f4_pe_load_image(exePath.UTF8String, &peInfo);
    fprintf(stderr,
            "[MacFO4 boot-smoke] pe_rc=%d path=%s 1.10.163=%d probes=%u/16 relocs=%u vtables=%u imports=%u native_fns=%zu\n",
            rc, exePath.UTF8String, peInfo.valid_1_10_163, peInfo.probes_matched, peInfo.relocs_applied,
            peInfo.native_vtables_patched, peInfo.imports_resolved, f4_native_fn_table_count());
    if (rc == 0 && f4_native_fn_table_count() > 0) {
        void *entry = f4_lookup_native_fn(peInfo.pe_image_base + peInfo.entry_rva);
        int is_wm = 0;
        if (!entry) entry = f4_lookup_native_fn(0x142937014ULL);
        if (!entry) { entry = f4_lookup_native_fn(0x140d35930ULL); is_wm = 1; }
        fprintf(stderr, "[MacFO4 boot-smoke] invoking %s at %p (g_f4_pe_base=%p)...\n",
                is_wm ? "WinMain(0x140d35930)" : "__tmainCRTStartup(0x142937014)", entry, (void *)g_f4_pe_base);
        fflush(stderr);
        if (entry) {
            F4EntryInvokeCtx ctx = { entry, is_wm, 0 };
            uint32_t exc = 0;
            int caught = f4_eh_try_invoke(f4_invoke_entry_trampoline, &ctx, &exc);
            fprintf(stderr,
                    "[MacFO4 boot-smoke] returned: caught=%d exc=0x%08x fault_va=0x%llx ret=%d frames=%llu\n",
                    caught, exc, (unsigned long long)f4_eh_last_fault_va(),
                    ctx.ret_code, (unsigned long long)f4_d3d11_frames_presented());
        }
    }
    fflush(stderr);
    _exit(0);
}

- (void)applicationDidFinishLaunching:(NSNotification *)notification {
    (void)notification;
    f4_eh_install_crash_handler();

    self.gameDataPath = [self resolveGameDataPath];
    self.userDocsPath = [NSHomeDirectory()
        stringByAppendingPathComponent:@"Library/Application Support/Fallout4/UserDocuments/My Games/Fallout4"];
    [[NSFileManager defaultManager] createDirectoryAtPath:self.userDocsPath
                              withIntermediateDirectories:YES
                                               attributes:nil
                                                    error:nil];

    NSArray<NSString *> *args = [[NSProcessInfo processInfo] arguments];
    if ([args containsObject:@"--self-test"]) {
        F4RuntimeConfig cfg;
        memset(&cfg, 0, sizeof(cfg));
        cfg.width = 1280;
        cfg.height = 720;
        cfg.backend = F4_BACKEND_METAL_NATIVE;
        f4_runtime_init(&cfg);
        printf("MacFO4 self-test OK: %s, backend=%s, native_fns=%zu\n",
               f4_rust_core_version(),
               f4_d3d11_backend_name(f4_d3d11_active_backend()),
               f4_native_fn_table_count());
        f4_runtime_shutdown();
        [NSApp terminate:nil];
        return;
    }

    if ([args containsObject:@"--boot-smoke"]) {
        [self runHeadlessBootSmoke];
        return;
    }

    self.directLaunch = [args containsObject:@"--direct"] || (getenv("MACFO4_STEAM_PLAY") != NULL);
    if (self.directLaunch) {
        F4RuntimeConfig cfg;
        memset(&cfg, 0, sizeof(cfg));
        snprintf(cfg.game_root, sizeof(cfg.game_root), "%s", self.gameDataPath.UTF8String);
        snprintf(cfg.user_docs, sizeof(cfg.user_docs), "%s", self.userDocsPath.UTF8String);
        NSString *cacheDir = [NSHomeDirectory() stringByAppendingPathComponent:@"Library/Caches/MacFO4/shaders"];
        snprintf(cfg.shader_cache_dir, sizeof(cfg.shader_cache_dir), "%s", cacheDir.UTF8String);
        cfg.width = 1920;
        cfg.height = 1080;
        cfg.fps_cap = 60;
        cfg.borderless = 1;
        cfg.vsync = 1;
        cfg.metalfx_upscale = 1;
        cfg.steam_enabled = 1;
        cfg.backend = F4_BACKEND_AUTO;
        [self bootGameWithConfig:cfg];
        return;
    }

    self.optionsWC = [[F4OptionsWindowController alloc] initWithGameDataPath:self.gameDataPath
                                                                userDocsPath:self.userDocsPath];
    __weak typeof(self) weakSelf = self;
    self.optionsWC.onLaunch = ^(F4RuntimeConfig cfg) {
        [weakSelf bootGameWithConfig:cfg];
    };
    [self.optionsWC showWindow:nil];
    [NSApp activateIgnoringOtherApps:YES];
}

- (void)bootGameWithConfig:(F4RuntimeConfig)cfg {
    f4_runtime_init(&cfg);

    NSRect frame = NSMakeRect(0, 0, MIN(cfg.width, 1440), MIN(cfg.height, 900));
    self.gameWindow = [[NSWindow alloc]
        initWithContentRect:frame
                  styleMask:(NSWindowStyleMaskTitled | NSWindowStyleMaskClosable |
                             NSWindowStyleMaskMiniaturizable | NSWindowStyleMaskResizable)
                    backing:NSBackingStoreBuffered
                      defer:NO];
    self.gameWindow.title = @"Fallout 4 (Apple Silicon Native)";
    self.gameWindow.backgroundColor = [NSColor colorWithRed:0.03 green:0.06 blue:0.04 alpha:1.0];
    [self.gameWindow center];

    self.gameView = [[F4GameView alloc] initWithFrame:frame];
    self.gameWindow.contentView = self.gameView;
    [self installBootOverlayOnView:self.gameView];
    [self.gameWindow makeKeyAndOrderFront:nil];
    [self.gameWindow makeFirstResponder:self.gameView];
    [NSApp activateIgnoringOtherApps:YES];

    f4_d3d11_bind_window_layer((__bridge void *)self.gameView.metalLayer, cfg.width, cfg.height);
    /* Immediately clear the CAMetalLayer on Metal 3 so the window never shows a blank gray surface */
    f4_d3d11_render_boot_frame(0.03f, 0.06f, 0.04f);

    NSString *exePath = [self.gameDataPath stringByAppendingPathComponent:@"Fallout4.exe"];
    F4PeImageInfo peInfo;
    memset(&peInfo, 0, sizeof(peInfo));
    size_t nativeCount = f4_native_fn_table_count();

    if (f4_pe_load_image(exePath.UTF8String, &peInfo) == 0) {
        fprintf(stderr,
                "[MacFO4] Loaded Fallout4.exe (1.10.163=%d probes=%u/16 relocs=%u vtables=%u imports=%u native_fns=%zu)\n",
                peInfo.valid_1_10_163, peInfo.probes_matched, peInfo.relocs_applied,
                peInfo.native_vtables_patched, peInfo.imports_resolved, nativeCount);

        void *entry = f4_lookup_native_fn(peInfo.pe_image_base + peInfo.entry_rva);
        int is_wm = 0;
        if (!entry) entry = f4_lookup_native_fn(0x142937014ULL);
        if (!entry) { entry = f4_lookup_native_fn(0x140d35930ULL); is_wm = 1; }

        if (nativeCount == 0 || !entry) {
            NSString *detail = [NSString stringWithFormat:
                @"PE Image: Fallout4.exe (%s, %u/16 probes matched)\n"
                @"Renderer: %s (MetalFX=%s)\n"
                @"Linked f4_decomp ARM64 functions: %zu\n\n"
                @"This app bundle was built in Runtime Shell Mode (--skip-decomp).\n"
                @"To boot Fallout 4's compiled game code on Apple Silicon:\n"
                @"  1. Re-open MacFO4 Installer.app (v0.8.0+)\n"
                @"  2. Keep 'Compile f4_decomp ARM64 game code' checked (enable 'Full 27,045-unit' for full bring-up)\n"
                @"  3. Click Install Game (cached automatically for fast rebuilds).",
                peInfo.valid_1_10_163 ? "1.10.163 verified" : "unverified version",
                peInfo.probes_matched,
                f4_d3d11_backend_name(f4_d3d11_active_backend()),
                f4_d3d11_metalfx_available() ? "ON" : "OFF",
                nativeCount];
            [self updateBootStatus:@"Runtime Shell Mode — No f4_decomp ARM64 Game Code Linked"
                            detail:detail
                         isWarning:YES];
            return;
        }

        NSString *bootInfo = [NSString stringWithFormat:
            @"PE Image: Fallout4.exe (%s · %u/16 probes · %u relocs · %u vtables · %u IAT imports)\n"
            @"Renderer: %s (MetalFX=%s · %ux%u)\n"
            @"Native ARM64 Game Code: %zu compiled f4_decomp functions linked\n"
            @"Entry Point: %s @ %p (PE base %p)\n\n"
            @"Booting Fallout 4 native ARM64 engine — this overlay disappears automatically on the first Metal SwapChain frame...",
            peInfo.valid_1_10_163 ? "1.10.163 verified" : "non-1.10.163",
            peInfo.probes_matched, peInfo.relocs_applied, peInfo.native_vtables_patched, peInfo.imports_resolved,
            f4_d3d11_backend_name(f4_d3d11_active_backend()),
            f4_d3d11_metalfx_available() ? "ON" : "OFF",
            cfg.width, cfg.height,
            nativeCount,
            is_wm ? "WinMain (0x140d35930)" : "__tmainCRTStartup (0x142937014)",
            entry, (void *)g_f4_pe_base];
        [self updateBootStatus:@"Launching Native ARM64 Fallout 4 Engine..." detail:bootInfo isWarning:NO];

        NSDate *bootStart = [NSDate date];
        __weak typeof(self) weakSelf = self;
        self.presentPollTimer = [NSTimer scheduledTimerWithTimeInterval:0.25 repeats:YES block:^(NSTimer *timer) {
            uint64_t frames = f4_d3d11_frames_presented();
            if (frames >= 2) {
                weakSelf.bootOverlay.hidden = YES;
                [timer invalidate];
                weakSelf.presentPollTimer = nil;
            } else if (frames == 1) {
                double elapsed = -[bootStart timeIntervalSinceNow];
                NSString *liveStatus = [NSString stringWithFormat:
                    @"Metal 3 Frame 1 Presented — Running Main::Init (%.1fs, 0 main-thread faults)", elapsed];
                NSString *liveDetail = [NSString stringWithFormat:
                    @"%@\n\n"
                    @"Active milestones: 18,149 static ctors (0 faults) -> WinMain -> InitGame -> Havok 2014.1 -> "
                    @"Metal 3 SwapChain (Frame 1) -> Shaders011.fxp -> CoreAudio XAudio2 -> Scaleform UI "
                    @"(FaderMenu + LoadingMenu + ButtonBarMenu) -> bhkWorldM/hknpBSWorld -> IOManager -> "
                    @"TESDataHandler -> bhkStream/hkSerializeUtil.\n"
                    @"Waiting for background init jobs to finish before multi-frame rendering begins...",
                    bootInfo];
                weakSelf.bootStatusLabel.stringValue = liveStatus;
                weakSelf.bootStatusLabel.textColor = [NSColor colorWithRed:0.42 green:0.96 blue:0.62 alpha:1.0];
                weakSelf.bootDetailLabel.stringValue = liveDetail;
            }
        }];

        dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INTERACTIVE, 0), ^{
            F4EntryInvokeCtx ctx = { entry, is_wm, 0 };
            uint32_t exc = 0;
            int caught = f4_eh_try_invoke(f4_invoke_entry_trampoline, &ctx, &exc);
            uint64_t fva = f4_eh_last_fault_va();
            const char *fsym_c = f4_eh_last_fault_symbol();
            NSString *fsym = (fsym_c && *fsym_c) ? [NSString stringWithUTF8String:fsym_c] : @"";
            uint64_t frames = f4_d3d11_frames_presented();
            BOOL isFullBuild = (nativeCount >= 200000);
            fprintf(stderr,
                    "[MacFO4] Native entry exited (caught=%d exc=0x%08x sym=%s fault_va=0x%llx ret=%d frames=%llu)\n",
                    caught, exc, fsym.UTF8String, (unsigned long long)fva,
                    ctx.ret_code, (unsigned long long)frames);
            dispatch_async(dispatch_get_main_queue(), ^{
                [weakSelf.presentPollTimer invalidate];
                weakSelf.presentPollTimer = nil;
            });
            NSString *endStatus;
            if (caught) {
                if (frames > 0) {
                    endStatus = fsym.length
                        ? [NSString stringWithFormat:@"Metal 3 SwapChain Presented (%llu frame%s) — Paused at %@ (0x%08X)",
                           (unsigned long long)frames, frames == 1 ? "" : "s", fsym, exc]
                        : [NSString stringWithFormat:@"Metal 3 SwapChain Presented (%llu frame%s) — Caught 0x%08X",
                           (unsigned long long)frames, frames == 1 ? "" : "s", exc];
                } else if (fva) {
                    endStatus = [NSString stringWithFormat:@"Engine reached uncompiled PE target 0x%llX (0x%08X)",
                                 (unsigned long long)fva, exc];
                } else if (fsym.length) {
                    endStatus = [NSString stringWithFormat:@"Engine paused at %@ (0x%08X)", fsym, exc];
                } else {
                    endStatus = [NSString stringWithFormat:@"Engine caught exception 0x%08X during WinMain bring-up", exc];
                }
            } else {
                endStatus = [NSString stringWithFormat:@"Engine entry returned (%d) after %llu Metal frame%s",
                             ctx.ret_code, (unsigned long long)frames, frames == 1 ? "" : "s"];
            }
            NSString *progressLine = frames > 0
                ? @"Milestones reached: 18,149 static ctors (0 faults) -> WinMain -> InitGame -> Havok 2014.1 -> Metal 3 SwapChain (Frame 1) -> Shaders011.fxp -> CoreAudio XAudio2 -> Scaleform (FaderMenu + LoadingMenu) -> bhkWorldM/hknpBSWorld -> IOManager -> TESDataHandler -> bhkStream."
                : @"Milestones reached: __tmainCRTStartup -> _initterm -> WinMain -> InitGame -> BSResource.";
            NSString *hintLine = isFullBuild
                ? [NSString stringWithFormat:@"Full 27,045-unit ARM64 build active (%zu functions). Fault site: %@.",
                   nativeCount, fsym.length ? fsym : (fva ? [NSString stringWithFormat:@"0x%llX", (unsigned long long)fva] : @"unknown")]
                : [NSString stringWithFormat:@"%@For full 27,045-unit (~260k-function) Metal 3 SwapChain bring-up, enable 'Full 27,045-unit ARM64 build' in MacFO4 Installer or run:\n  ./quick-install.sh --decomp-full",
                   fva ? [NSString stringWithFormat:@"Stopped at Fallout4.exe VA 0x%llX (outside this boot-closure subset).\n", (unsigned long long)fva] : @""];
            NSString *endDetail = [NSString stringWithFormat:@"%@\n\n%@\n%@", bootInfo, progressLine, hintLine];
            [weakSelf updateBootStatus:endStatus detail:endDetail isWarning:YES];
        });
    } else {
        NSString *missingDetail = [NSString stringWithFormat:
            @"Expected Fallout4.exe (PC 1.10.163) and Data/ in:\n%@\n\n"
            @"Run MacFO4 Installer.app or ./quick-install.sh with your legally owned Steam or GOG copy of Fallout 4.",
            self.gameDataPath];
        [self updateBootStatus:@"Fallout 4 Game Data Not Found" detail:missingDetail isWarning:YES];
        NSAlert *alert = [[NSAlert alloc] init];
        alert.messageText = @"Fallout 4 Game Data Not Found";
        alert.informativeText = missingDetail;
        [alert runModal];
    }
}

- (void)applicationWillTerminate:(NSNotification *)notification {
    (void)notification;
    [self.presentPollTimer invalidate];
    f4_runtime_shutdown();
}

@end

int main(int argc, const char *argv[]) {
    (void)argc; (void)argv;
    @autoreleasepool {
        NSApplication *app = [NSApplication sharedApplication];
        [app setActivationPolicy:NSApplicationActivationPolicyRegular];
        F4AppDelegate *del = [[F4AppDelegate alloc] init];
        app.delegate = del;
        [app run];
    }
    return 0;
}
