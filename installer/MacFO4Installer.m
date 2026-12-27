/* MacFO4 Installer — Native Apple Silicon macOS GUI Installer & Steam Integration Utility.
 * Modeled after `pedroh77/MacBeth`'s `MacBethInstaller.m` for Fallout 4 + all 6 official DLCs. */
#import <AppKit/AppKit.h>
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>
#import "F4TaskRunner.h"

@interface F4DropZoneView : NSView
@property (nonatomic, copy) void (^onPathDropped)(NSString *path);
@property (nonatomic, assign) BOOL highlighted;
@property (nonatomic, strong) NSTextField *titleLabel;
@property (nonatomic, strong) NSTextField *detailLabel;
@end

@implementation F4DropZoneView

- (BOOL)isFlipped { return YES; }

- (instancetype)initWithFrame:(NSRect)frameRect {
    self = [super initWithFrame:frameRect];
    if (self) {
        self.wantsLayer = YES;
        self.layer.cornerRadius = 8.0;
        self.layer.borderWidth = 1.5;
        [self registerForDraggedTypes:@[NSPasteboardTypeFileURL]];

        _titleLabel = [NSTextField labelWithString:@"Drop your Fallout 4 game folder here (or click Browse)"];
        _titleLabel.font = [NSFont systemFontOfSize:13 weight:NSFontWeightMedium];
        _titleLabel.alignment = NSTextAlignmentCenter;

        _detailLabel = [NSTextField labelWithString:@"Supports Fallout 4 (1.10.163 / Next-Gen) + Automatron, Far Harbor, Nuka-World & all 3 Workshops"];
        _detailLabel.font = [NSFont systemFontOfSize:11];
        _detailLabel.textColor = NSColor.secondaryLabelColor;
        _detailLabel.alignment = NSTextAlignmentCenter;

        [self addSubview:_titleLabel];
        [self addSubview:_detailLabel];
        [self updateAppearance];
    }
    return self;
}

- (void)layout {
    [super layout];
    CGFloat w = self.bounds.size.width;
    self.titleLabel.frame = NSMakeRect(12, 12, MAX(0, w - 24), 20);
    self.detailLabel.frame = NSMakeRect(12, 34, MAX(0, w - 24), 16);
}

- (void)updateAppearance {
    if (self.highlighted) {
        self.layer.borderColor = NSColor.controlAccentColor.CGColor;
        self.layer.backgroundColor = [NSColor.controlAccentColor colorWithAlphaComponent:0.12].CGColor;
    } else {
        self.layer.borderColor = [NSColor.separatorColor colorWithAlphaComponent:0.85].CGColor;
        self.layer.backgroundColor = [NSColor.controlBackgroundColor colorWithAlphaComponent:0.55].CGColor;
    }
}

- (NSDragOperation)draggingEntered:(id<NSDraggingInfo>)sender {
    NSPasteboard *pb = [sender draggingPasteboard];
    if ([pb canReadObjectForClasses:@[[NSURL class]] options:@{NSPasteboardURLReadingFileURLsOnlyKey: @YES}]) {
        self.highlighted = YES;
        [self updateAppearance];
        return NSDragOperationCopy;
    }
    return NSDragOperationNone;
}

- (void)draggingExited:(id<NSDraggingInfo>)sender {
    (void)sender;
    self.highlighted = NO;
    [self updateAppearance];
}

- (BOOL)performDragOperation:(id<NSDraggingInfo>)sender {
    self.highlighted = NO;
    [self updateAppearance];
    NSPasteboard *pb = [sender draggingPasteboard];
    NSArray<NSURL *> *urls = [pb readObjectsForClasses:@[[NSURL class]]
                                               options:@{NSPasteboardURLReadingFileURLsOnlyKey: @YES}];
    if (urls.count > 0 && self.onPathDropped) {
        self.onPathDropped(urls.firstObject.path);
        return YES;
    }
    return NO;
}

@end

@interface MacFO4InstallerApp : NSObject <NSApplicationDelegate>
@property (nonatomic, strong) NSWindow *window;
@property (nonatomic, strong) NSSegmentedControl *sourceSeg;
@property (nonatomic, strong) F4DropZoneView *dropZone;
@property (nonatomic, strong) NSTextField *pathField;
@property (nonatomic, strong) NSButton *steamCloudCheck;
@property (nonatomic, strong) NSButton *nextGenCheck;
@property (nonatomic, strong) NSButton *dmgCheck;
@property (nonatomic, strong) NSButton *installBtn;
@property (nonatomic, strong) NSButton *cancelBtn;
@property (nonatomic, strong) NSProgressIndicator *progressBar;
@property (nonatomic, strong) NSTextField *statusLabel;
@property (nonatomic, strong) NSTextView *logView;
@property (nonatomic, strong) F4TaskRunner *runner;
@end

@implementation MacFO4InstallerApp

- (void)applicationDidFinishLaunching:(NSNotification *)notification {
    (void)notification;
    self.runner = [[F4TaskRunner alloc] init];

    self.window = [[NSWindow alloc]
        initWithContentRect:NSMakeRect(0, 0, 680, 560)
                  styleMask:(NSWindowStyleMaskTitled | NSWindowStyleMaskClosable |
                             NSWindowStyleMaskMiniaturizable | NSWindowStyleMaskResizable)
                    backing:NSBackingStoreBuffered
                      defer:NO];
    self.window.title = @"MacFO4 Installer — Fallout 4 + All DLCs for Apple Silicon";
    [self.window center];

    NSView *v = self.window.contentView;

    NSTextField *title = [NSTextField labelWithString:@"MacFO4 — Native Fallout 4 Port Installer"];
    title.font = [NSFont systemFontOfSize:18 weight:NSFontWeightBold];
    title.frame = NSMakeRect(20, 514, 640, 26);
    [v addSubview:title];

    NSTextField *sub = [NSTextField labelWithString:
        @"Powered by momusdigital/f4_decomp ARM64 + OpenFO4-inspired Rust Core + Apple Metal & Steam Play"];
    sub.font = [NSFont systemFontOfSize:11];
    sub.textColor = NSColor.secondaryLabelColor;
    sub.frame = NSMakeRect(20, 492, 640, 18);
    [v addSubview:sub];

    self.sourceSeg = [NSSegmentedControl segmentedControlWithLabels:@[@"Local Game Folder", @"Steam (steamcmd)", @"GOG GOTY (gogdl)"]
                                                       trackingMode:NSSegmentSwitchTrackingSelectOne
                                                             target:self
                                                             action:@selector(onSourceChanged:)];
    self.sourceSeg.selectedSegment = 0;
    self.sourceSeg.frame = NSMakeRect(20, 452, 420, 28);
    [v addSubview:self.sourceSeg];

    self.dropZone = [[F4DropZoneView alloc] initWithFrame:NSMakeRect(20, 380, 640, 62)];
    __weak typeof(self) weakSelf = self;
    self.dropZone.onPathDropped = ^(NSString *path) {
        weakSelf.pathField.stringValue = path;
        weakSelf.sourceSeg.selectedSegment = 0;
    };
    [v addSubview:self.dropZone];

    self.pathField = [[NSTextField alloc] initWithFrame:NSMakeRect(20, 344, 540, 24)];
    self.pathField.placeholderString = @"/path/to/Fallout 4 (contains Fallout4.exe and Data/)";
    [v addSubview:self.pathField];

    NSButton *browseBtn = [NSButton buttonWithTitle:@"Browse..." target:self action:@selector(onBrowse:)];
    browseBtn.bezelStyle = NSBezelStyleRounded;
    browseBtn.frame = NSMakeRect(570, 342, 90, 28);
    [v addSubview:browseBtn];

    self.steamCloudCheck = [NSButton checkboxWithTitle:@"Register Steam Play (macfo4_proton) + Steam Overlay & Auto-Cloud" target:nil action:nil];
    self.steamCloudCheck.frame = NSMakeRect(20, 308, 460, 20);
    self.steamCloudCheck.state = NSControlStateValueOn;
    [v addSubview:self.steamCloudCheck];

    self.nextGenCheck = [NSButton checkboxWithTitle:@"Auto-enable Next-Gen BA2 v7/v8 compatibility & All 6 Official DLCs" target:nil action:nil];
    self.nextGenCheck.frame = NSMakeRect(20, 282, 460, 20);
    self.nextGenCheck.state = NSControlStateValueOn;
    [v addSubview:self.nextGenCheck];

    self.dmgCheck = [NSButton checkboxWithTitle:@"Also create distributable Fallout4-macOS-arm64.dmg" target:nil action:nil];
    self.dmgCheck.frame = NSMakeRect(20, 256, 360, 20);
    self.dmgCheck.state = NSControlStateValueOff;
    [v addSubview:self.dmgCheck];

    self.progressBar = [[NSProgressIndicator alloc] initWithFrame:NSMakeRect(20, 224, 640, 18)];
    self.progressBar.indeterminate = NO;
    self.progressBar.minValue = 0;
    self.progressBar.maxValue = 100;
    [v addSubview:self.progressBar];

    self.statusLabel = [NSTextField labelWithString:@"Ready. Bring your own legally owned copy of Fallout 4 (Steam or GOG)."];
    self.statusLabel.font = [NSFont systemFontOfSize:11];
    self.statusLabel.textColor = NSColor.secondaryLabelColor;
    self.statusLabel.frame = NSMakeRect(20, 202, 640, 18);
    [v addSubview:self.statusLabel];

    NSScrollView *logScroll = [[NSScrollView alloc] initWithFrame:NSMakeRect(20, 62, 640, 134)];
    logScroll.hasVerticalScroller = YES;
    logScroll.borderType = NSBezelBorder;
    self.logView = [[NSTextView alloc] initWithFrame:logScroll.bounds];
    self.logView.editable = NO;
    self.logView.font = [NSFont monospacedSystemFontOfSize:11 weight:NSFontWeightRegular];
    logScroll.documentView = self.logView;
    [v addSubview:logScroll];

    self.cancelBtn = [NSButton buttonWithTitle:@"Cancel" target:self action:@selector(onCancel:)];
    self.cancelBtn.bezelStyle = NSBezelStyleRounded;
    self.cancelBtn.frame = NSMakeRect(430, 18, 100, 32);
    self.cancelBtn.enabled = NO;
    [v addSubview:self.cancelBtn];

    self.installBtn = [NSButton buttonWithTitle:@"Build & Install" target:self action:@selector(onInstall:)];
    self.installBtn.bezelStyle = NSBezelStyleRounded;
    self.installBtn.keyEquivalent = @"\r";
    self.installBtn.frame = NSMakeRect(540, 18, 120, 32);
    [v addSubview:self.installBtn];

    [self.window makeKeyAndOrderFront:nil];
    [NSApp activateIgnoringOtherApps:YES];
}

- (void)appendLog:(NSString *)text {
    for (NSString *line in [text componentsSeparatedByString:@"\n"]) {
        if ([line hasPrefix:@"@@PROGRESS "]) {
            double pct = [[line substringFromIndex:11] doubleValue];
            self.progressBar.doubleValue = pct;
            continue;
        }
        if (line.length > 0) {
            [self.logView.textStorage appendAttributedString:
                [[NSAttributedString alloc] initWithString:[line stringByAppendingString:@"\n"]
                                                attributes:@{
                                                    NSFontAttributeName: [NSFont monospacedSystemFontOfSize:11 weight:NSFontWeightRegular],
                                                    NSForegroundColorAttributeName: NSColor.textColor
                                                }]];
        }
    }
    [self.logView scrollRangeToVisible:NSMakeRange(self.logView.string.length, 0)];
}

- (void)onSourceChanged:(id)sender {
    (void)sender;
    BOOL isLocal = (self.sourceSeg.selectedSegment == 0);
    self.pathField.enabled = isLocal;
}

- (void)onBrowse:(id)sender {
    (void)sender;
    NSOpenPanel *panel = [NSOpenPanel openPanel];
    panel.canChooseDirectories = YES;
    panel.canChooseFiles = NO;
    panel.message = @"Select your Fallout 4 PC installation folder (containing Fallout4.exe and Data/)";
    if ([panel runModal] == NSModalResponseOK && panel.URL) {
        self.pathField.stringValue = panel.URL.path;
        self.sourceSeg.selectedSegment = 0;
    }
}

- (void)onInstall:(id)sender {
    (void)sender;
    NSString *payload = [[[NSBundle mainBundle] resourcePath] stringByAppendingPathComponent:@"macfo4"];
    NSString *script = [payload stringByAppendingPathComponent:@"quick-install.sh"];
    if (![[NSFileManager defaultManager] isExecutableFileAtPath:script]) {
        [self appendLog:[NSString stringWithFormat:@"error: installer payload missing at %@", script]];
        return;
    }

    NSMutableArray<NSString *> *args = [NSMutableArray arrayWithObject:script];
    if (self.sourceSeg.selectedSegment == 1) [args addObject:@"--download-steam"];
    else if (self.sourceSeg.selectedSegment == 2) [args addObject:@"--download-gog"];
    if (self.steamCloudCheck.state == NSControlStateValueOn) [args addObject:@"--steam-cloud"];
    if (self.nextGenCheck.state == NSControlStateValueOff) [args addObject:@"--no-nextgen-transcode"];
    if (self.dmgCheck.state == NSControlStateValueOn) [args addObject:@"--dmg"];
    if (self.sourceSeg.selectedSegment == 0 && self.pathField.stringValue.length > 0) {
        [args addObject:self.pathField.stringValue];
    }

    self.installBtn.enabled = NO;
    self.cancelBtn.enabled = YES;
    self.progressBar.doubleValue = 2.0;
    self.statusLabel.stringValue = @"Building native Apple Silicon Fallout 4.app...";

    __weak typeof(self) weakSelf = self;
    self.runner.onOutputChunk = ^(NSString *chunk) { [weakSelf appendLog:chunk]; };
    self.runner.onExit = ^(int code, BOOL cancelled) {
        weakSelf.installBtn.enabled = YES;
        weakSelf.cancelBtn.enabled = NO;
        if (cancelled) {
            weakSelf.statusLabel.stringValue = @"Installation cancelled.";
        } else if (code == 0) {
            weakSelf.progressBar.doubleValue = 100.0;
            weakSelf.statusLabel.stringValue = @"Installed ~/Applications/Fallout 4.app successfully!";
        } else {
            weakSelf.statusLabel.stringValue = [NSString stringWithFormat:@"Build failed (exit code %d).", code];
        }
    };

    NSError *err = nil;
    if (![self.runner launchExecutable:@"/bin/bash"
                             arguments:args
                      workingDirectory:payload
                      extraEnvironment:@{@"MACFO4_GUI": @"1"}
                                usePTY:YES
                                 error:&err]) {
        self.installBtn.enabled = YES;
        self.cancelBtn.enabled = NO;
        [self appendLog:[NSString stringWithFormat:@"Failed to start installer: %@", err.localizedDescription]];
    }
}

- (void)onCancel:(id)sender {
    (void)sender;
    [self.runner stop];
}

@end

int main(int argc, const char *argv[]) {
    (void)argc; (void)argv;
    @autoreleasepool {
        NSApplication *app = [NSApplication sharedApplication];
        [app setActivationPolicy:NSApplicationActivationPolicyRegular];
        MacFO4InstallerApp *del = [[MacFO4InstallerApp alloc] init];
        app.delegate = del;
        [app run];
    }
    return 0;
}
