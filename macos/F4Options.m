#import "F4Options.h"
#import "F4ModManager.h"

@interface F4OptionsWindowController ()
@property (nonatomic, strong) NSPopUpButton *resPopup;
@property (nonatomic, strong) NSPopUpButton *backendPopup;
@property (nonatomic, strong) NSPopUpButton *fpsPopup;
@property (nonatomic, strong) NSButton *borderlessCheck;
@property (nonatomic, strong) NSButton *metalfxCheck;
@property (nonatomic, strong) NSButton *steamCheck;
@property (nonatomic, strong) F4ModManagerWindowController *modWindow;
@end

@implementation F4OptionsWindowController

- (instancetype)initWithGameDataPath:(NSString *)gameDataPath userDocsPath:(NSString *)userDocsPath {
    NSWindow *win = [[NSWindow alloc]
        initWithContentRect:NSMakeRect(0, 0, 480, 340)
                  styleMask:(NSWindowStyleMaskTitled | NSWindowStyleMaskClosable)
                    backing:NSBackingStoreBuffered
                      defer:NO];
    win.title = @"Fallout 4 — MacFO4 Native Apple Silicon";
    [win center];
    self = [super initWithWindow:win];
    if (self) {
        _gameDataPath = [gameDataPath copy];
        _userDocsPath = [userDocsPath copy];
        [self buildUI];
    }
    return self;
}

- (void)buildUI {
    NSView *v = self.window.contentView;

    NSTextField *hdr = [NSTextField labelWithString:@"Fallout 4 • Apple Silicon Metal + Rust Core"];
    hdr.font = [NSFont systemFontOfSize:16 weight:NSFontWeightSemibold];
    hdr.frame = NSMakeRect(20, 296, 440, 24);
    [v addSubview:hdr];

    NSTextField *sub = [NSTextField labelWithString:
        [NSString stringWithFormat:@"Engine: f4_decomp 1.10.163 ARM64 (%zu native fns) • %s",
         f4_native_fn_table_count(), f4_rust_core_version()]];
    sub.font = [NSFont systemFontOfSize:11];
    sub.textColor = NSColor.secondaryLabelColor;
    sub.frame = NSMakeRect(20, 274, 440, 18);
    [v addSubview:sub];

    NSTextField *resLbl = [NSTextField labelWithString:@"Resolution:"];
    resLbl.frame = NSMakeRect(20, 234, 120, 20);
    [v addSubview:resLbl];
    self.resPopup = [[NSPopUpButton alloc] initWithFrame:NSMakeRect(150, 230, 300, 26)];
    [self.resPopup addItemsWithTitles:@[@"1280 × 720", @"1920 × 1080", @"2560 × 1440", @"3840 × 2160"]];
    [self.resPopup selectItemAtIndex:1];
    [v addSubview:self.resPopup];

    NSTextField *beLbl = [NSTextField labelWithString:@"D3D11 Backend:"];
    beLbl.frame = NSMakeRect(20, 198, 120, 20);
    [v addSubview:beLbl];
    self.backendPopup = [[NSPopUpButton alloc] initWithFrame:NSMakeRect(150, 194, 300, 26)];
    [self.backendPopup addItemsWithTitles:@[
        @"Auto (Native Metal / DXMT)",
        @"Native Metal + Rust f4-dxbc",
        @"DXMT (D3D11 on Metal 3)"
    ]];
    [v addSubview:self.backendPopup];

    NSTextField *fpsLbl = [NSTextField labelWithString:@"FPS Limit:"];
    fpsLbl.frame = NSMakeRect(20, 162, 120, 20);
    [v addSubview:fpsLbl];
    self.fpsPopup = [[NSPopUpButton alloc] initWithFrame:NSMakeRect(150, 158, 300, 26)];
    [self.fpsPopup addItemsWithTitles:@[@"60 FPS (Havok Safe)", @"120 FPS (ProMotion)", @"Unlocked"]];
    [v addSubview:self.fpsPopup];

    self.borderlessCheck = [NSButton checkboxWithTitle:@"Borderless Fullscreen Window" target:nil action:nil];
    self.borderlessCheck.frame = NSMakeRect(150, 124, 300, 20);
    self.borderlessCheck.state = NSControlStateValueOn;
    [v addSubview:self.borderlessCheck];

    self.metalfxCheck = [NSButton checkboxWithTitle:@"Enable Apple MetalFX Spatial Upscaling" target:nil action:nil];
    self.metalfxCheck.frame = NSMakeRect(150, 98, 300, 20);
    self.metalfxCheck.state = NSControlStateValueOn;
    [v addSubview:self.metalfxCheck];

    self.steamCheck = [NSButton checkboxWithTitle:@"Enable Steamworks Overlay, Achievements & DLC Check" target:nil action:nil];
    self.steamCheck.frame = NSMakeRect(150, 72, 320, 20);
    self.steamCheck.state = NSControlStateValueOn;
    [v addSubview:self.steamCheck];

    NSButton *modsBtn = [NSButton buttonWithTitle:@"DLCs & Mods..." target:self action:@selector(onOpenMods:)];
    modsBtn.bezelStyle = NSBezelStyleRounded;
    modsBtn.frame = NSMakeRect(20, 20, 140, 32);
    [v addSubview:modsBtn];

    NSButton *playBtn = [NSButton buttonWithTitle:@"Play Fallout 4" target:self action:@selector(onPlay:)];
    playBtn.bezelStyle = NSBezelStyleRounded;
    playBtn.keyEquivalent = @"\r";
    playBtn.frame = NSMakeRect(320, 20, 140, 32);
    [v addSubview:playBtn];
}

- (void)onOpenMods:(id)sender {
    (void)sender;
    NSString *dataSub = [self.gameDataPath stringByAppendingPathComponent:@"Data"];
    self.modWindow = [[F4ModManagerWindowController alloc] initWithGameDataPath:dataSub userDocsPath:self.userDocsPath];
    [self.modWindow showWindow:self];
}

- (void)onPlay:(id)sender {
    (void)sender;
    static const uint32_t kW[] = { 1280, 1920, 2560, 3840 };
    static const uint32_t kH[] = { 720, 1080, 1440, 2160 };
    static const uint32_t kF[] = { 60, 120, 0 };
    NSInteger ri = MAX(0, MIN(3, self.resPopup.indexOfSelectedItem));
    NSInteger fi = MAX(0, MIN(2, self.fpsPopup.indexOfSelectedItem));

    F4RuntimeConfig cfg;
    memset(&cfg, 0, sizeof(cfg));
    snprintf(cfg.game_root, sizeof(cfg.game_root), "%s", self.gameDataPath.UTF8String ?: "");
    snprintf(cfg.user_docs, sizeof(cfg.user_docs), "%s", self.userDocsPath.UTF8String ?: "");
    NSString *cacheDir = [NSHomeDirectory() stringByAppendingPathComponent:@"Library/Caches/MacFO4/shaders"];
    snprintf(cfg.shader_cache_dir, sizeof(cfg.shader_cache_dir), "%s", cacheDir.UTF8String);
    cfg.width = kW[ri];
    cfg.height = kH[ri];
    cfg.fps_cap = kF[fi];
    cfg.borderless = self.borderlessCheck.state == NSControlStateValueOn ? 1 : 0;
    cfg.vsync = 1;
    cfg.metalfx_upscale = self.metalfxCheck.state == NSControlStateValueOn ? 1 : 0;
    cfg.steam_enabled = self.steamCheck.state == NSControlStateValueOn ? 1 : 0;
    cfg.backend = (F4RenderBackend)self.backendPopup.indexOfSelectedItem;

    [self.window close];
    if (self.onLaunch) self.onLaunch(cfg);
}

@end
