#import <AppKit/AppKit.h>
#import "F4GameView.h"
#import "F4Options.h"
#include "f4_runtime.h"
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

@interface F4AppDelegate : NSObject <NSApplicationDelegate>
@property (nonatomic, copy) NSString *gameDataPath;
@property (nonatomic, copy) NSString *userDocsPath;
@property (nonatomic, assign) BOOL directLaunch;
@property (nonatomic, strong) F4OptionsWindowController *optionsWC;
@property (nonatomic, strong) NSWindow *gameWindow;
@property (nonatomic, strong) F4GameView *gameView;
@end

@implementation F4AppDelegate

- (NSString *)resolveGameDataPath {
    const char *envRoot = getenv("FO4_ROOT");
    if (envRoot && *envRoot) return [NSString stringWithUTF8String:envRoot];
    NSString *bundled = [[[NSBundle mainBundle] resourcePath] stringByAppendingPathComponent:@"GameData"];
    if ([[NSFileManager defaultManager] fileExistsAtPath:bundled]) return bundled;
    return [NSHomeDirectory() stringByAppendingPathComponent:@"Library/Application Support/Fallout4/GameData"];
}

- (void)applicationDidFinishLaunching:(NSNotification *)notification {
    (void)notification;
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
    [self.gameWindow center];

    self.gameView = [[F4GameView alloc] initWithFrame:frame];
    self.gameWindow.contentView = self.gameView;
    [self.gameWindow makeKeyAndOrderFront:nil];
    [self.gameWindow makeFirstResponder:self.gameView];
    [NSApp activateIgnoringOtherApps:YES];

    f4_d3d11_bind_window_layer((__bridge void *)self.gameView.metalLayer, cfg.width, cfg.height);

    NSString *exePath = [self.gameDataPath stringByAppendingPathComponent:@"Fallout4.exe"];
    F4PeImageInfo peInfo;
    memset(&peInfo, 0, sizeof(peInfo));
    if (f4_pe_load_image(exePath.UTF8String, &peInfo) == 0) {
        fprintf(stderr,
                "[MacFO4] Loaded Fallout4.exe (1.10.163=%d probes=%u/16 relocs=%u vtables=%u imports=%u native_fns=%zu)\n",
                peInfo.valid_1_10_163, peInfo.probes_matched, peInfo.relocs_applied,
                peInfo.native_vtables_patched, peInfo.imports_resolved, f4_native_fn_table_count());
        void *entry = f4_lookup_native_fn(peInfo.pe_image_base + peInfo.entry_rva);
        if (entry) {
            dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INTERACTIVE, 0), ^{
                int (*entry_fn)(void) = (int (*)(void))entry;
                entry_fn();
            });
        }
    } else {
        NSAlert *alert = [[NSAlert alloc] init];
        alert.messageText = @"Fallout 4 Game Data Not Found";
        alert.informativeText = [NSString stringWithFormat:
            @"Expected Fallout4.exe (PC 1.10.163) and Data/ in:\n%@\n\n"
            @"Run MacFO4 Installer.app or ./quick-install.sh with your legally owned Steam or GOG copy of Fallout 4.",
            self.gameDataPath];
        [alert runModal];
    }
}

- (void)applicationWillTerminate:(NSNotification *)notification {
    (void)notification;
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
