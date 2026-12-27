#import "F4ModManager.h"
#include "f4_rust_core.h"

@interface F4PluginRow : NSObject
@property (nonatomic, copy) NSString *filename;
@property (nonatomic, copy) NSString *displayName;
@property (nonatomic, assign) BOOL present;
@property (nonatomic, assign) BOOL enabled;
@property (nonatomic, assign) uint32_t steamAppId;
@property (nonatomic, assign) uint32_t recordCount;
@end

@implementation F4PluginRow
@end

@interface F4ModManagerWindowController ()
@property (nonatomic, strong) NSMutableArray<F4PluginRow *> *plugins;
@property (nonatomic, strong) NSTableView *tableView;
@property (nonatomic, strong) NSTextField *summaryLabel;
@end

@implementation F4ModManagerWindowController

- (instancetype)initWithGameDataPath:(NSString *)gameDataPath userDocsPath:(NSString *)userDocsPath {
    NSWindow *win = [[NSWindow alloc]
        initWithContentRect:NSMakeRect(0, 0, 620, 440)
                  styleMask:(NSWindowStyleMaskTitled | NSWindowStyleMaskClosable | NSWindowStyleMaskResizable)
                    backing:NSBackingStoreBuffered
                      defer:NO];
    win.title = @"Fallout 4 — DLCs & Mod Load Order";
    [win center];
    self = [super initWithWindow:win];
    if (self) {
        _gameDataPath = [gameDataPath copy];
        _userDocsPath = [userDocsPath copy];
        _plugins = [NSMutableArray array];
        [self loadPlugins];
        [self buildUI];
    }
    return self;
}

- (NSString *)pluginsTxtPath {
    return [self.userDocsPath stringByAppendingPathComponent:@"Plugins.txt"];
}

- (NSString *)dlcListTxtPath {
    return [self.userDocsPath stringByAppendingPathComponent:@"DLCList.txt"];
}

- (void)loadPlugins {
    [self.plugins removeAllObjects];
    F4DlcStatus buf[128];
    int count = f4_plugins_scan_dlcs(self.gameDataPath.UTF8String ?: "", buf, 128);
    if (count < 0) count = 0;
    for (int i = 0; i < count; ++i) {
        F4PluginRow *r = [[F4PluginRow alloc] init];
        r.filename = [NSString stringWithUTF8String:buf[i].filename];
        r.displayName = [NSString stringWithUTF8String:buf[i].display_name];
        r.present = buf[i].present != 0;
        r.enabled = buf[i].enabled != 0;
        r.steamAppId = buf[i].steam_appid;
        r.recordCount = buf[i].record_count;
        [self.plugins addObject:r];
    }
}

- (void)buildUI {
    NSView *root = self.window.contentView;
    NSScrollView *scroll = [[NSScrollView alloc] initWithFrame:NSMakeRect(16, 62, 588, 336)];
    scroll.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
    scroll.hasVerticalScroller = YES;
    scroll.borderType = NSBezelBorder;

    self.tableView = [[NSTableView alloc] initWithFrame:scroll.bounds];
    self.tableView.dataSource = self;
    self.tableView.delegate = self;

    NSTableColumn *colOn = [[NSTableColumn alloc] initWithIdentifier:@"enabled"];
    colOn.title = @"Load";
    colOn.width = 48;
    [self.tableView addTableColumn:colOn];

    NSTableColumn *colName = [[NSTableColumn alloc] initWithIdentifier:@"name"];
    colName.title = @"Plugin / Official DLC";
    colName.width = 300;
    [self.tableView addTableColumn:colName];

    NSTableColumn *colStatus = [[NSTableColumn alloc] initWithIdentifier:@"status"];
    colStatus.title = @"Status";
    colStatus.width = 210;
    [self.tableView addTableColumn:colStatus];

    scroll.documentView = self.tableView;
    [root addSubview:scroll];

    NSInteger dlcFound = 0;
    for (F4PluginRow *r in self.plugins) {
        if (r.steamAppId != 0 && r.steamAppId != 377160 && r.steamAppId != 540810 && r.present) dlcFound++;
    }
    self.summaryLabel = [NSTextField labelWithString:
        [NSString stringWithFormat:@"Detected %ld / 6 Official DLCs • Powered by Rust f4-plugins", (long)dlcFound]];
    self.summaryLabel.frame = NSMakeRect(16, 406, 588, 20);
    self.summaryLabel.font = [NSFont systemFontOfSize:12 weight:NSFontWeightMedium];
    self.summaryLabel.autoresizingMask = NSViewWidthSizable | NSViewMinYMargin;
    [root addSubview:self.summaryLabel];

    NSButton *saveBtn = [NSButton buttonWithTitle:@"Save Load Order" target:self action:@selector(onSave:)];
    saveBtn.bezelStyle = NSBezelStyleRounded;
    saveBtn.frame = NSMakeRect(464, 16, 140, 32);
    saveBtn.autoresizingMask = NSViewMinXMargin | NSViewMaxYMargin;
    [root addSubview:saveBtn];
}

- (NSInteger)numberOfRowsInTableView:(NSTableView *)tableView {
    (void)tableView;
    return (NSInteger)self.plugins.count;
}

- (NSView *)tableView:(NSTableView *)tableView viewForTableColumn:(NSTableColumn *)col row:(NSInteger)row {
    (void)tableView;
    F4PluginRow *item = self.plugins[(NSUInteger)row];
    if ([col.identifier isEqualToString:@"enabled"]) {
        NSButton *cb = [NSButton checkboxWithTitle:@"" target:self action:@selector(onToggle:)];
        cb.tag = row;
        cb.state = item.enabled ? NSControlStateValueOn : NSControlStateValueOff;
        cb.enabled = item.present && ![item.filename.lowercaseString isEqualToString:@"fallout4.esm"];
        return cb;
    }
    NSString *text = [col.identifier isEqualToString:@"name"]
        ? [NSString stringWithFormat:@"%@ (%@)", item.displayName, item.filename]
        : (item.present ? [NSString stringWithFormat:@"Installed (%u records)", item.recordCount] : @"Not installed");
    NSTextField *lbl = [NSTextField labelWithString:text];
    lbl.lineBreakMode = NSLineBreakByTruncatingTail;
    lbl.textColor = item.present ? NSColor.labelColor : NSColor.secondaryLabelColor;
    return lbl;
}

- (void)onToggle:(NSButton *)sender {
    NSInteger idx = sender.tag;
    if (idx >= 0 && (NSUInteger)idx < self.plugins.count) {
        self.plugins[(NSUInteger)idx].enabled = (sender.state == NSControlStateValueOn);
    }
}

- (void)onSave:(id)sender {
    (void)sender;
    [[NSFileManager defaultManager] createDirectoryAtPath:self.userDocsPath
                              withIntermediateDirectories:YES
                                               attributes:nil
                                                    error:nil];
    f4_plugins_write_load_order(
        self.gameDataPath.UTF8String ?: "",
        self.pluginsTxtPath.UTF8String ?: "",
        self.dlcListTxtPath.UTF8String ?: ""
    );
    [self.window close];
}

@end
