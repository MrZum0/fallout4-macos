/* MacFO4 Installer — Native macOS AppKit Downloader, Converter & Builder for Fallout 4
 * on Apple Silicon, rebuilt from scratch following `pedroh77/MacBeth`'s installer architecture:
 *
 *  - Native single-window AppKit UI with deterministic flipped layout & collapsible Details log
 *  - Build Toolchain card (Apple CLT, Rust cargo, Homebrew/MacPorts, steamcmd, ffmpeg) + 1-click install
 *  - 4 Segmented Source Tabs:
 *      1. Local Files      — Drag & drop (game folder, Fallout 4.app, GOG setup_*.exe) + auto-scan + DLC picker
 *      2. Download Steam   — 100% in-app SteamCMD over POSIX PTY + secure Password / Steam Guard bar
 *      3. Download GOG     — 2-step in-app GOG OAuth login URL flow (`gogdl`) + live progress
 *      4. BA2 & Mod Tools  — Lossless Next-Gen BA2 v7/v8 -> 1.10.163 v1 converter + MO2 / FOMOD tools
 *  - Full Base-Game-Only (0 DLCs) & Custom DLC subset selection across Steam, GOG, Local & MO2
 *  - Real-time `@@STEP`, `@@DL_PROGRESS`, `@@PROMPT`, `@@PROGRESS`, `@@DONE`, `@@ERROR` parser
 *  - GitHub `main` repo auto-sync + SHA-256 verified DMG Self-Updater (`Check for Updates...` + `--self-update-test`)
 */
#import <AppKit/AppKit.h>
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>
#import "F4TaskRunner.h"

#include <string.h>
#include <unistd.h>

typedef NS_ENUM(NSInteger, F4SourceTab) {
    F4SourceTabLocal = 0,
    F4SourceTabSteam = 1,
    F4SourceTabGOG = 2,
    F4SourceTabConverter = 3,
};

static NSString *const kMacFO4RepoURL = @"https://github.com/MrZum0/fallout4-macos.git";
static NSString *const kMacFO4Branch  = @"main";
static NSString *const kMacFO4UpdateManifestURL =
    @"https://github.com/MrZum0/fallout4-macos/releases/latest/download/installer-version.json";
static NSString *const kMacFO4ReleasesURL =
    @"https://github.com/MrZum0/fallout4-macos/releases/latest";
static NSString *const kMacFO4InstallerAppName = @"MacFO4 Installer.app";
static NSString *const kMacFO4InstallerBinaryRelPath = @"Contents/MacOS/MacFO4Installer";
static NSString *const kMacFO4GOGAuthURL =
    @"https://auth.gog.com/auth?client_id=46899977096215655&redirect_uri=https%3A%2F%2Fembed.gog.com%2Fon_login_success%3Forigin%3Dclient&response_type=code&layout=galaxy";

#pragma mark - FlippedView

@interface F4FlippedView : NSView
@end

@implementation F4FlippedView
- (BOOL)isFlipped { return YES; }
@end

#pragma mark - DropZoneView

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

        _titleLabel = [NSTextField labelWithString:@"Drop Fallout 4 folder, Fallout 4.app, or GOG setup_fallout_4*.exe here"];
        _titleLabel.font = [NSFont systemFontOfSize:13 weight:NSFontWeightMedium];
        _titleLabel.alignment = NSTextAlignmentCenter;
        _titleLabel.lineBreakMode = NSLineBreakByTruncatingMiddle;

        _detailLabel = [NSTextField labelWithString:@"Supports Base Game Only (0 DLCs) or any combination of official DLCs + Next-Gen BA2s"];
        _detailLabel.font = [NSFont systemFontOfSize:11];
        _detailLabel.textColor = [NSColor secondaryLabelColor];
        _detailLabel.alignment = NSTextAlignmentCenter;
        _detailLabel.lineBreakMode = NSLineBreakByTruncatingMiddle;

        [self addSubview:_titleLabel];
        [self addSubview:_detailLabel];
        [self updateAppearance];
    }
    return self;
}

- (void)layout {
    [super layout];
    CGFloat w = self.bounds.size.width;
    self.titleLabel.frame = NSMakeRect(12, 12, MAX(0, w - 24), 19);
    self.detailLabel.frame = NSMakeRect(12, 34, MAX(0, w - 24), 16);
}

- (void)viewDidChangeEffectiveAppearance {
    [super viewDidChangeEffectiveAppearance];
    [self updateAppearance];
}

- (void)updateAppearance {
    if (self.highlighted) {
        self.layer.borderColor = [NSColor controlAccentColor].CGColor;
        self.layer.backgroundColor = [[NSColor controlAccentColor] colorWithAlphaComponent:0.10].CGColor;
    } else {
        self.layer.borderColor = [[NSColor separatorColor] colorWithAlphaComponent:0.85].CGColor;
        self.layer.backgroundColor = [[NSColor controlBackgroundColor] colorWithAlphaComponent:0.55].CGColor;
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

#pragma mark - Helpers & Self-Update Utilities

static NSString *F4StripANSI(NSString *input) {
    static NSRegularExpression *re = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        re = [NSRegularExpression regularExpressionWithPattern:@"\\x1B\\[[0-9;?]*[ -/]*[@-~]|\\x1B\\][^\\x07]*\\x07"
                                                       options:0
                                                         error:nil];
    });
    if (!input.length) return @"";
    return [re stringByReplacingMatchesInString:input options:0 range:NSMakeRange(0, input.length) withTemplate:@""];
}

static NSString *F4TrimmedString(NSString *value) {
    if (![value isKindOfClass:[NSString class]]) return @"";
    return [value stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
}

static BOOL F4IsHexString(NSString *value, NSUInteger length) {
    if (value.length != length) return NO;
    for (NSUInteger i = 0; i < value.length; i++) {
        unichar c = [value characterAtIndex:i];
        BOOL ok = (c >= '0' && c <= '9') || (c >= 'a' && c <= 'f') || (c >= 'A' && c <= 'F');
        if (!ok) return NO;
    }
    return YES;
}

static NSString *F4EnvValue(NSString *key) {
    return F4TrimmedString([NSProcessInfo processInfo].environment[key]);
}

static BOOL F4UpdateManifestOverrideEnabled(void) {
    return F4EnvValue(@"MACFO4_UPDATE_MANIFEST_URL").length > 0;
}

static BOOL F4AllowedUpdateURL(NSString *urlString) {
    NSString *trimmed = F4TrimmedString(urlString);
    if (!trimmed.length) return NO;
    NSURL *url = [NSURL URLWithString:trimmed];
    if (!url) return NO;
    NSString *scheme = url.scheme.lowercaseString ?: @"";
    NSString *host = url.host.lowercaseString ?: @"";
    if ([scheme isEqualToString:@"https"] && [host isEqualToString:@"github.com"]) {
        NSString *path = url.path ?: @"";
        return [path hasPrefix:@"/MrZum0/fallout4-macos/releases/"];
    }
    if (F4UpdateManifestOverrideEnabled() && [scheme isEqualToString:@"http"] &&
        ([host isEqualToString:@"127.0.0.1"] || [host isEqualToString:@"localhost"])) {
        return YES;
    }
    return NO;
}

static NSString *F4UpdateManifestURLString(void) {
    NSString *override = F4EnvValue(@"MACFO4_UPDATE_MANIFEST_URL");
    NSString *candidate = override.length ? override : kMacFO4UpdateManifestURL;
    return F4AllowedUpdateURL(candidate) ? candidate : nil;
}

static NSString *F4LocalCommitSHA(void) {
    NSDictionary<NSString *, id> *info = [[NSBundle mainBundle] infoDictionary];
    NSString *full = F4TrimmedString(info[@"MacFO4CommitSHA"]);
    if (!full.length) full = F4TrimmedString(info[@"CFBundleVersion"]);
    return full;
}

static NSString *F4LocalShortSHA(void) {
    NSDictionary<NSString *, id> *info = [[NSBundle mainBundle] infoDictionary];
    return F4TrimmedString(info[@"CFBundleVersion"]);
}

static NSString *F4ManifestRemoteShortSHA(NSDictionary *manifest) {
    NSString *remoteShort = F4TrimmedString(manifest[@"short_sha"]).lowercaseString;
    if (!remoteShort.length) {
        NSString *remoteFull = F4TrimmedString(manifest[@"commit"]).lowercaseString;
        if (F4IsHexString(remoteFull, 40)) remoteShort = [remoteFull substringToIndex:7];
    }
    return remoteShort;
}

static BOOL F4ManifestIndicatesUpdate(NSDictionary *manifest, NSString *localFull, NSString *localShort) {
    if (![manifest isKindOfClass:[NSDictionary class]]) return NO;
    NSString *remoteFull = F4TrimmedString(manifest[@"commit"]).lowercaseString;
    NSString *remoteShort = F4ManifestRemoteShortSHA(manifest);
    NSString *localFullLower = F4TrimmedString(localFull).lowercaseString;
    NSString *localShortLower = F4TrimmedString(localShort).lowercaseString;
    if (F4IsHexString(localFullLower, 40) && F4IsHexString(remoteFull, 40)) {
        return ![remoteFull isEqualToString:localFullLower];
    }
    if (!remoteShort.length || !localShortLower.length) return NO;
    return ![remoteShort isEqualToString:localShortLower];
}

static NSString *F4ShellSingleQuoted(NSString *value) {
    if (!value.length) return @"''";
    return [NSString stringWithFormat:@"'%@'",
            [value stringByReplacingOccurrencesOfString:@"'" withString:@"'\\''"]];
}

static NSString *F4AppleScriptQuoted(NSString *value) {
    NSMutableString *out = [NSMutableString stringWithString:@"\""];
    for (NSUInteger i = 0; i < value.length; i++) {
        unichar c = [value characterAtIndex:i];
        if (c == '"' || c == '\\') [out appendString:@"\\"];
        [out appendFormat:@"%C", c];
    }
    [out appendString:@"\""];
    return out;
}

static BOOL F4RunTool(NSString *executable, NSArray<NSString *> *args, NSString **output) {
    if (![[NSFileManager defaultManager] isExecutableFileAtPath:executable]) {
        if (output) *output = [NSString stringWithFormat:@"missing executable: %@", executable];
        return NO;
    }
    NSTask *task = [[NSTask alloc] init];
    task.executableURL = [NSURL fileURLWithPath:executable];
    task.arguments = args ?: @[];
    NSPipe *pipe = [NSPipe pipe];
    task.standardOutput = pipe;
    task.standardError = pipe;
    NSError *launchError = nil;
    if (![task launchAndReturnError:&launchError]) {
        if (output) *output = launchError.localizedDescription ?: @"failed to launch";
        return NO;
    }
    NSData *data = [[pipe fileHandleForReading] readDataToEndOfFile];
    [task waitUntilExit];
    NSString *text = [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding] ?: @"";
    if (output) *output = text;
    return task.terminationStatus == 0;
}

static BOOL F4VerifySHA256(NSString *filePath, NSString *expectedLowerHex, NSString **errorMsg) {
    NSString *expected = F4TrimmedString(expectedLowerHex).lowercaseString;
    if (!expected.length) return YES;
    if (!F4IsHexString(expected, 64)) {
        if (errorMsg) *errorMsg = @"invalid SHA-256 checksum in update manifest (expected 64 hex chars).";
        return NO;
    }
    NSString *output = nil;
    if (!F4RunTool(@"/usr/bin/shasum", @[@"-a", @"256", filePath], &output)) {
        if (errorMsg) *errorMsg = [NSString stringWithFormat:@"shasum failed: %@", F4TrimmedString(output)];
        return NO;
    }
    NSString *actual = F4TrimmedString([output componentsSeparatedByString:@" "].firstObject).lowercaseString;
    if (![actual isEqualToString:expected]) {
        if (errorMsg) *errorMsg = [NSString stringWithFormat:@"SHA-256 mismatch (expected %@, got %@).",
                                   expected, actual.length ? actual : @"(none)"];
        return NO;
    }
    return YES;
}

static NSString *F4UpdateTargetAppPath(void) {
    NSString *bundlePath = [[NSBundle mainBundle] bundlePath];
    if (!bundlePath.length) return @"/Applications/MacFO4 Installer.app";
    if ([bundlePath hasPrefix:@"/Volumes/"] || [bundlePath containsString:@"/AppTranslocation/"]) {
        return [@"/Applications" stringByAppendingPathComponent:kMacFO4InstallerAppName];
    }
    return bundlePath;
}

static BOOL F4ReplaceAppBundle(NSString *stagedApp, NSString *targetAppPath, NSString **errorMsg) {
    NSFileManager *fm = [NSFileManager defaultManager];
    NSString *parent = [targetAppPath stringByDeletingLastPathComponent];
    BOOL targetExists = [fm fileExistsAtPath:targetAppPath];
    BOOL writable = (access(parent.fileSystemRepresentation, W_OK) == 0) &&
                    (!targetExists || access(targetAppPath.fileSystemRepresentation, W_OK) == 0);

    if (writable) {
        NSString *token = NSUUID.UUID.UUIDString;
        NSString *siblingNew = [parent stringByAppendingPathComponent:
            [NSString stringWithFormat:@".MacFO4-Installer-%@.new", token]];
        NSString *siblingBackup = [parent stringByAppendingPathComponent:
            [NSString stringWithFormat:@".MacFO4-Installer-%@.bak", token]];
        NSString *output = nil;
        if (!F4RunTool(@"/usr/bin/ditto", @[stagedApp, siblingNew], &output)) {
            [fm removeItemAtPath:siblingNew error:nil];
            if (errorMsg) *errorMsg = [NSString stringWithFormat:@"could not stage update: %@", F4TrimmedString(output)];
            return NO;
        }
        NSError *moveError = nil;
        if (targetExists && ![fm moveItemAtPath:targetAppPath toPath:siblingBackup error:&moveError]) {
            [fm removeItemAtPath:siblingNew error:nil];
            if (errorMsg) *errorMsg = [NSString stringWithFormat:@"could not back up current app: %@", moveError.localizedDescription];
            return NO;
        }
        if (![fm moveItemAtPath:siblingNew toPath:targetAppPath error:&moveError]) {
            if (targetExists) [fm moveItemAtPath:siblingBackup toPath:targetAppPath error:nil];
            [fm removeItemAtPath:siblingNew error:nil];
            if (errorMsg) *errorMsg = [NSString stringWithFormat:@"could not swap updated app: %@", moveError.localizedDescription];
            return NO;
        }
        if (targetExists) [fm removeItemAtPath:siblingBackup error:nil];
        return YES;
    }

    NSString *target = F4ShellSingleQuoted(targetAppPath);
    NSString *staged = F4ShellSingleQuoted(stagedApp);
    NSString *token = NSUUID.UUID.UUIDString;
    NSString *siblingNew = F4ShellSingleQuoted([parent stringByAppendingPathComponent:
        [NSString stringWithFormat:@".MacFO4-Installer-%@.new", token]]);
    NSString *siblingBak = F4ShellSingleQuoted([parent stringByAppendingPathComponent:
        [NSString stringWithFormat:@".MacFO4-Installer-%@.bak", token]]);
    NSString *command = [NSString stringWithFormat:
        @"set -e; /usr/bin/ditto %@ %@; /usr/bin/xattr -cr %@ || true; "
        @"if [ -e %@ ]; then /bin/mv %@ %@; fi; "
        @"if ! /bin/mv %@ %@; then if [ -e %@ ]; then /bin/mv %@ %@; fi; /bin/rm -rf %@; exit 1; fi; "
        @"/bin/rm -rf %@",
        staged, siblingNew, siblingNew, target, target, siblingBak,
        siblingNew, target, siblingBak, siblingBak, target, siblingNew, siblingBak];
    NSString *script = [NSString stringWithFormat:@"do shell script %@ with administrator privileges",
                        F4AppleScriptQuoted(command)];
    NSString *output = nil;
    if (!F4RunTool(@"/usr/bin/osascript", @[@"-e", script], &output)) {
        if (errorMsg) *errorMsg = [NSString stringWithFormat:@"administrator install failed: %@", F4TrimmedString(output)];
        return NO;
    }
    return YES;
}

static BOOL F4InstallUpdatedAppFromDMG(NSString *dmgPath, NSString *expectedSHA256,
                                       NSString *targetAppPath, NSString **errorMsg) {
    NSFileManager *fm = [NSFileManager defaultManager];
    if (![fm fileExistsAtPath:dmgPath]) {
        if (errorMsg) *errorMsg = [NSString stringWithFormat:@"update DMG not found: %@", dmgPath];
        return NO;
    }
    if (!F4VerifySHA256(dmgPath, expectedSHA256, errorMsg)) return NO;

    NSString *target = F4TrimmedString(targetAppPath).length ? targetAppPath : F4UpdateTargetAppPath();
    NSString *workDir = [NSTemporaryDirectory() stringByAppendingPathComponent:
        [NSString stringWithFormat:@"macfo4-self-update-%@", NSUUID.UUID.UUIDString]];
    NSString *mountPoint = [workDir stringByAppendingPathComponent:@"mnt"];
    NSString *stageDir = [workDir stringByAppendingPathComponent:@"stage"];
    NSError *dirError = nil;
    if (![fm createDirectoryAtPath:mountPoint withIntermediateDirectories:YES attributes:nil error:&dirError] ||
        ![fm createDirectoryAtPath:stageDir withIntermediateDirectories:YES attributes:nil error:&dirError]) {
        if (errorMsg) *errorMsg = dirError.localizedDescription ?: @"could not create update workspace";
        [fm removeItemAtPath:workDir error:nil];
        return NO;
    }

    BOOL attached = NO, installed = NO;
    NSString *failure = nil, *output = nil;
    if (!F4RunTool(@"/usr/bin/hdiutil",
                   @[@"attach", @"-nobrowse", @"-readonly", @"-noverify", @"-mountpoint", mountPoint, dmgPath],
                   &output)) {
        failure = [NSString stringWithFormat:@"could not mount update DMG: %@", F4TrimmedString(output)];
    } else {
        attached = YES;
    }

    if (attached) {
        NSString *sourceApp = [mountPoint stringByAppendingPathComponent:kMacFO4InstallerAppName];
        NSString *sourceBin = [sourceApp stringByAppendingPathComponent:kMacFO4InstallerBinaryRelPath];
        if (![fm isExecutableFileAtPath:sourceBin]) {
            failure = @"update DMG does not contain an executable MacFO4 Installer.app.";
        } else {
            NSString *stagedApp = [stageDir stringByAppendingPathComponent:kMacFO4InstallerAppName];
            if (!F4RunTool(@"/usr/bin/ditto", @[sourceApp, stagedApp], &output)) {
                failure = [NSString stringWithFormat:@"could not copy updated app: %@", F4TrimmedString(output)];
            } else {
                (void)F4RunTool(@"/usr/bin/xattr", @[@"-cr", stagedApp], NULL);
                NSString *replaceError = nil;
                if (F4ReplaceAppBundle(stagedApp, target, &replaceError)) {
                    installed = YES;
                } else {
                    failure = replaceError ?: @"could not replace installed app.";
                }
            }
        }
        (void)F4RunTool(@"/usr/bin/hdiutil", @[@"detach", mountPoint, @"-force"], NULL);
    }
    [fm removeItemAtPath:workDir error:nil];
    if (!installed && errorMsg) *errorMsg = failure.length ? failure : @"update install failed.";
    return installed;
}

static NSDictionary *F4FetchManifestSync(NSString *urlString, NSString **errorMsg) {
    NSURL *url = [NSURL URLWithString:F4TrimmedString(urlString)];
    if (!url) { if (errorMsg) *errorMsg = @"invalid manifest URL."; return nil; }
    NSURLSessionConfiguration *config = [NSURLSessionConfiguration ephemeralSessionConfiguration];
    config.requestCachePolicy = NSURLRequestReloadIgnoringLocalCacheData;
    config.timeoutIntervalForRequest = 10.0;
    NSURLSession *session = [NSURLSession sessionWithConfiguration:config];
    NSMutableURLRequest *req = [NSMutableURLRequest requestWithURL:url cachePolicy:NSURLRequestReloadIgnoringLocalCacheData timeoutInterval:10.0];
    __block NSDictionary *manifest = nil;
    __block NSString *failure = nil;
    dispatch_semaphore_t sem = dispatch_semaphore_create(0);
    [[session dataTaskWithRequest:req completionHandler:^(NSData *data, NSURLResponse *resp, NSError *err) {
        NSInteger status = [resp isKindOfClass:[NSHTTPURLResponse class]] ? [(NSHTTPURLResponse *)resp statusCode] : 0;
        if (err) failure = err.localizedDescription ?: @"network error";
        else if (status < 200 || status > 299) failure = [NSString stringWithFormat:@"HTTP %ld", (long)status];
        else if (!data.length) failure = @"empty manifest response";
        else {
            NSError *je = nil;
            id parsed = [NSJSONSerialization JSONObjectWithData:data options:0 error:&je];
            if ([parsed isKindOfClass:[NSDictionary class]]) manifest = parsed;
            else failure = je.localizedDescription ?: @"invalid JSON manifest";
        }
        dispatch_semaphore_signal(sem);
    }] resume];
    dispatch_semaphore_wait(sem, dispatch_time(DISPATCH_TIME_NOW, (int64_t)15 * NSEC_PER_SEC));
    [session finishTasksAndInvalidate];
    if (!manifest && errorMsg) *errorMsg = failure ?: @"manifest request timed out.";
    return manifest;
}

static BOOL F4DownloadFileSync(NSString *urlString, NSString *destPath, NSString **errorMsg) {
    NSURL *url = [NSURL URLWithString:F4TrimmedString(urlString)];
    if (!url || !destPath.length) { if (errorMsg) *errorMsg = @"invalid URL or destination."; return NO; }
    NSURLSessionConfiguration *config = [NSURLSessionConfiguration ephemeralSessionConfiguration];
    config.requestCachePolicy = NSURLRequestReloadIgnoringLocalCacheData;
    config.timeoutIntervalForRequest = 60.0;
    NSURLSession *session = [NSURLSession sessionWithConfiguration:config];
    NSMutableURLRequest *req = [NSMutableURLRequest requestWithURL:url cachePolicy:NSURLRequestReloadIgnoringLocalCacheData timeoutInterval:60.0];
    __block BOOL saved = NO;
    __block NSString *failure = nil;
    dispatch_semaphore_t sem = dispatch_semaphore_create(0);
    NSString *destCopy = [destPath copy];
    [[session downloadTaskWithRequest:req completionHandler:^(NSURL *loc, NSURLResponse *resp, NSError *err) {
        NSInteger status = [resp isKindOfClass:[NSHTTPURLResponse class]] ? [(NSHTTPURLResponse *)resp statusCode] : 0;
        if (err) failure = err.localizedDescription ?: @"download error";
        else if (status < 200 || status > 299) failure = [NSString stringWithFormat:@"HTTP %ld", (long)status];
        else if (!loc) failure = @"download produced no file";
        else {
            NSFileManager *fm = [NSFileManager defaultManager];
            [fm removeItemAtPath:destCopy error:nil];
            NSError *me = nil;
            if ([fm moveItemAtURL:loc toURL:[NSURL fileURLWithPath:destCopy] error:&me]) saved = YES;
            else failure = me.localizedDescription ?: @"could not save downloaded DMG";
        }
        dispatch_semaphore_signal(sem);
    }] resume];
    dispatch_semaphore_wait(sem, dispatch_time(DISPATCH_TIME_NOW, (int64_t)1800 * NSEC_PER_SEC));
    [session finishTasksAndInvalidate];
    if (!saved && errorMsg) *errorMsg = failure ?: @"download failed.";
    return saved;
}

static void F4SpawnRelaunchHelper(NSString *targetAppPath) {
    static NSTask *relaunchTask = nil;
    NSString *script = [NSString stringWithFormat:
        @"i=0; while kill -0 %d 2>/dev/null && [ $i -lt 50 ]; do sleep 0.2; i=$((i+1)); done; exec /usr/bin/open -n %@",
        (int)getpid(), F4ShellSingleQuoted(targetAppPath)];
    NSTask *task = [[NSTask alloc] init];
    task.executableURL = [NSURL fileURLWithPath:@"/bin/sh"];
    task.arguments = @[@"-c", script];
    NSFileHandle *devNull = [NSFileHandle fileHandleWithNullDevice];
    task.standardInput = devNull;
    task.standardOutput = devNull;
    task.standardError = devNull;
    if ([task launchAndReturnError:nil]) relaunchTask = task;
    (void)relaunchTask;
}

static NSString *F4LanguageDisplayName(NSString *code) {
    NSDictionary<NSString *, NSString *> *names = @{
        @"en": @"English (en)", @"fr": @"French (fr)", @"de": @"German (de)",
        @"es": @"Spanish (es)", @"it": @"Italian (it)", @"pl": @"Polish (pl)",
        @"ru": @"Russian (ru)", @"ja": @"Japanese (ja)", @"zh": @"Chinese (zh)",
    };
    return names[code] ?: code;
}

static NSString *F4DetectFallout4SummaryAtPath(NSString *rawPath, NSInteger *outDlcCount) {
    if (outDlcCount) *outDlcCount = -1;
    if (!rawPath.length) return @"";
    NSFileManager *fm = [NSFileManager defaultManager];
    BOOL isDir = NO;
    if (![fm fileExistsAtPath:rawPath isDirectory:&isDir]) return @"";

    if (!isDir) {
        NSString *lower = rawPath.lastPathComponent.lowercaseString;
        if ([lower hasSuffix:@".exe"] && ([lower containsString:@"fallout_4"] || [lower containsString:@"fallout4"])) {
            return @"GOG Installer (.exe)";
        }
        if ([lower hasSuffix:@".ba2"]) return @"BA2 Archive";
        return @"";
    }

    NSArray<NSString *> *dlcFiles = @[
        @"DLCRobot.esm", @"DLCworkshop01.esm", @"DLCCoast.esm",
        @"DLCworkshop02.esm", @"DLCworkshop03.esm", @"DLCNukaWorld.esm",
    ];
    for (NSString *sub in @[@"", @"app", @"Contents/Resources/GameData"]) {
        NSString *dir = sub.length ? [rawPath stringByAppendingPathComponent:sub] : rawPath;
        NSString *dataDir = [dir stringByAppendingPathComponent:@"Data"];
        BOOL hasExe = [fm fileExistsAtPath:[dir stringByAppendingPathComponent:@"Fallout4.exe"]];
        BOOL hasBase = [fm fileExistsAtPath:[dataDir stringByAppendingPathComponent:@"Fallout4.esm"]];
        if (hasExe || hasBase) {
            NSInteger cnt = 0;
            for (NSString *d in dlcFiles) {
                if ([fm fileExistsAtPath:[dataDir stringByAppendingPathComponent:d]]) cnt++;
            }
            if (outDlcCount) *outDlcCount = cnt;
            return (cnt == 0) ? @"Fallout 4 (Base Game Only — 0 DLCs)"
                              : [NSString stringWithFormat:@"Fallout 4 (Base + %ld/6 DLCs)", (long)cnt];
        }
    }
    return @"";
}

static NSString *F4FormatBytes(int64_t bytes) {
    double b = (double)MAX(0LL, bytes);
    const char *units[] = { "B", "KB", "MB", "GB" };
    int u = 0;
    while (b >= 1024.0 && u < 3) { b /= 1024.0; u++; }
    if (u == 0) return [NSString stringWithFormat:@"%.0f B", b];
    return [NSString stringWithFormat:@"%.1f %s", b, units[u]];
}

static NSString *F4FormatElapsed(NSTimeInterval secs) {
    NSInteger s = (NSInteger)MAX(0.0, secs);
    NSInteger h = s / 3600;
    NSInteger m = (s % 3600) / 60;
    NSInteger sec = s % 60;
    if (h > 0) return [NSString stringWithFormat:@"%ld:%02ld:%02ld", (long)h, (long)m, (long)sec];
    return [NSString stringWithFormat:@"%02ld:%02ld", (long)m, (long)sec];
}

#pragma mark - Async Update Downloader

@interface F4UpdateDownloader : NSObject <NSURLSessionDownloadDelegate>
@property (nonatomic, copy) void (^progressBlock)(double fraction, int64_t bytesWritten, int64_t totalBytes);
@property (nonatomic, copy) void (^completionBlock)(NSString *downloadedPath, NSString *errorMessage);
@property (nonatomic, strong) NSURLSession *session;
@property (nonatomic, strong) NSURLSessionDownloadTask *task;
@property (nonatomic, copy) NSString *destinationPath;
@property (nonatomic, copy) NSString *downloadedPath;
@property (nonatomic, copy) NSString *downloadError;
- (BOOL)startWithURL:(NSURL *)url destinationPath:(NSString *)destinationPath error:(NSString **)errorMsg;
- (void)cancel;
@end

@implementation F4UpdateDownloader

- (BOOL)startWithURL:(NSURL *)url destinationPath:(NSString *)destinationPath error:(NSString **)errorMsg {
    if (!url || !destinationPath.length) {
        if (errorMsg) *errorMsg = @"invalid update download URL.";
        return NO;
    }
    NSURLSessionConfiguration *config = [NSURLSessionConfiguration ephemeralSessionConfiguration];
    config.requestCachePolicy = NSURLRequestReloadIgnoringLocalCacheData;
    config.timeoutIntervalForRequest = 60.0;
    self.session = [NSURLSession sessionWithConfiguration:config delegate:self delegateQueue:nil];
    self.destinationPath = destinationPath;
    NSMutableURLRequest *req = [NSMutableURLRequest requestWithURL:url cachePolicy:NSURLRequestReloadIgnoringLocalCacheData timeoutInterval:60.0];
    self.task = [self.session downloadTaskWithRequest:req];
    [self.task resume];
    return YES;
}

- (void)cancel {
    [self.task cancel];
    [self.session invalidateAndCancel];
}

- (void)URLSession:(NSURLSession *)session downloadTask:(NSURLSessionDownloadTask *)downloadTask
      didWriteData:(int64_t)bytesWritten totalBytesWritten:(int64_t)totalBytesWritten
totalBytesExpectedToWrite:(int64_t)totalBytesExpectedToWrite {
    (void)session; (void)downloadTask; (void)bytesWritten;
    double frac = totalBytesExpectedToWrite > 0 ? (double)totalBytesWritten / (double)totalBytesExpectedToWrite : -1.0;
    void (^pb)(double, int64_t, int64_t) = self.progressBlock;
    if (pb) pb(frac, totalBytesWritten, totalBytesExpectedToWrite);
}

- (void)URLSession:(NSURLSession *)session downloadTask:(NSURLSessionDownloadTask *)downloadTask
didFinishDownloadingToURL:(NSURL *)location {
    (void)session;
    if ([downloadTask.response isKindOfClass:[NSHTTPURLResponse class]]) {
        NSInteger st = [(NSHTTPURLResponse *)downloadTask.response statusCode];
        if (st < 200 || st > 299) {
            self.downloadError = [NSString stringWithFormat:@"download returned HTTP %ld.", (long)st];
            return;
        }
    }
    NSFileManager *fm = [NSFileManager defaultManager];
    [fm removeItemAtPath:self.destinationPath error:nil];
    NSError *me = nil;
    if ([fm moveItemAtURL:location toURL:[NSURL fileURLWithPath:self.destinationPath] error:&me]) {
        self.downloadedPath = self.destinationPath;
    } else {
        self.downloadError = me.localizedDescription ?: @"could not save downloaded DMG.";
    }
}

- (void)URLSession:(NSURLSession *)session task:(NSURLSessionTask *)task didCompleteWithError:(NSError *)error {
    (void)task;
    [session finishTasksAndInvalidate];
    void (^cb)(NSString *, NSString *) = self.completionBlock;
    self.completionBlock = nil;
    self.progressBlock = nil;
    self.session = nil;
    self.task = nil;
    if (!cb) return;
    if (error) cb(nil, error.localizedDescription ?: @"download failed.");
    else if (self.downloadedPath.length) cb(self.downloadedPath, nil);
    else cb(nil, self.downloadError ?: @"download failed.");
}

@end

#pragma mark - Main Installer Application

@interface F4InstallerApp : NSObject <NSApplicationDelegate, NSWindowDelegate, NSTextFieldDelegate>

@property (nonatomic, strong) NSWindow *window;
@property (nonatomic, strong) F4FlippedView *rootView;
@property (nonatomic, strong) NSString *repoRoot;
@property (nonatomic, strong) F4TaskRunner *runner;

// Header
@property (nonatomic, strong) NSImageView *iconView;
@property (nonatomic, strong) NSTextField *headerTitleLabel;
@property (nonatomic, strong) NSTextField *headerSubLabel;

// Toolchain box
@property (nonatomic, strong) NSBox *toolsBox;
@property (nonatomic, strong) NSTextField *toolsStatusLabel;
@property (nonatomic, strong) NSButton *toolsActionButton;
@property (nonatomic, strong) NSButton *toolsRefreshButton;
@property (nonatomic, assign) BOOL hasCLT;
@property (nonatomic, assign) BOOL hasCargo;
@property (nonatomic, assign) BOOL hasBrew;
@property (nonatomic, assign) BOOL hasMacPorts;
@property (nonatomic, strong) NSArray<NSString *> *missingBrewTools;

// Source tabs & container
@property (nonatomic, strong) NSSegmentedControl *sourceTabs;
@property (nonatomic, strong) NSBox *sourceBox;
@property (nonatomic, strong) F4FlippedView *localPane;
@property (nonatomic, strong) F4FlippedView *steamPane;
@property (nonatomic, strong) F4FlippedView *gogPane;
@property (nonatomic, strong) F4FlippedView *converterPane;

// Local pane
@property (nonatomic, strong) F4DropZoneView *dropZone;
@property (nonatomic, strong) NSTextField *localDetectedLabel;
@property (nonatomic, strong) NSPopUpButton *detectedCopiesPopup;
@property (nonatomic, strong) NSButton *browseButton;
@property (nonatomic, strong) NSButton *rescanButton;
@property (nonatomic, strong) NSTextField *localDlcLabel;
@property (nonatomic, strong) NSPopUpButton *localDlcModePopup;
@property (nonatomic, strong) NSButton *localCustomDlcBtn;
@property (nonatomic, strong) NSString *selectedLocalPath;
@property (nonatomic, strong) NSArray<NSDictionary<NSString *, NSString *> *> *detectedCopies;

// Steam pane
@property (nonatomic, strong) NSTextField *steamDlcLabel;
@property (nonatomic, strong) NSPopUpButton *steamDlcModePopup;
@property (nonatomic, strong) NSButton *steamCustomDlcBtn;
@property (nonatomic, strong) NSTextField *steamLangLabel;
@property (nonatomic, strong) NSPopUpButton *steamLangPopup;
@property (nonatomic, strong) NSTextField *steamUserLabel;
@property (nonatomic, strong) NSTextField *steamUserField;
@property (nonatomic, strong) NSTextField *steamNoteLabel;

// GOG pane
@property (nonatomic, strong) NSTextField *gogEditionLabel;
@property (nonatomic, strong) NSPopUpButton *gogEditionPopup;
@property (nonatomic, strong) NSTextField *gogDlcLabel;
@property (nonatomic, strong) NSPopUpButton *gogDlcModePopup;
@property (nonatomic, strong) NSButton *gogCustomDlcBtn;
@property (nonatomic, strong) NSTextField *gogLangLabel;
@property (nonatomic, strong) NSPopUpButton *gogLangPopup;
@property (nonatomic, strong) NSTextField *gogStep1Label;
@property (nonatomic, strong) NSButton *gogOpenBrowserButton;
@property (nonatomic, strong) NSTextField *gogStep1Hint;
@property (nonatomic, strong) NSTextField *gogStep2Label;
@property (nonatomic, strong) NSTextField *gogAuthURLField;

// BA2 & Mod Converter pane
@property (nonatomic, strong) F4DropZoneView *ba2DropZone;
@property (nonatomic, strong) NSTextField *convStatusLabel;
@property (nonatomic, strong) NSButton *convBrowseBa2Btn;
@property (nonatomic, strong) NSButton *convImportMo2Btn;
@property (nonatomic, strong) NSButton *convInspectFomodBtn;
@property (nonatomic, strong) NSString *selectedBa2Path;

// Shared custom DLC selections (all 6 DLCs + High-Res + Creation Club)
@property (nonatomic, strong) NSMutableDictionary<NSString *, NSNumber *> *customDlcFlags;
@property (nonatomic, assign) BOOL includeCreationClub;

// Destination row
@property (nonatomic, strong) NSTextField *destLabel;
@property (nonatomic, strong) NSTextField *destPathField;
@property (nonatomic, strong) NSButton *destChooseButton;
@property (nonatomic, strong) NSString *destDir;

// Options box (2-column grid matching MacBeth)
@property (nonatomic, strong) NSBox *optionsBox;
@property (nonatomic, strong) NSButton *optMetal3;
@property (nonatomic, strong) NSButton *optMetalFX;
@property (nonatomic, strong) NSButton *optNextGenBA2;
@property (nonatomic, strong) NSButton *optSteamIntegration;
@property (nonatomic, strong) NSButton *optSteamCloud;
@property (nonatomic, strong) NSButton *optDMG;
@property (nonatomic, strong) NSButton *optFullDecomp;
@property (nonatomic, strong) NSButton *optDecompAll27k;
@property (nonatomic, strong) NSButton *optKeepCache;
@property (nonatomic, assign) BOOL userToggledSteam;

// Progress & interactive PTY input
@property (nonatomic, strong) NSProgressIndicator *activitySpinner;
@property (nonatomic, strong) NSTextField *statusLabel;
@property (nonatomic, strong) NSTextField *progressPctLabel;
@property (nonatomic, strong) NSProgressIndicator *progressBar;
@property (nonatomic, strong) NSTextField *downloadDetailLabel;
@property (nonatomic, strong) NSTimer *elapsedTimer;
@property (nonatomic, strong) NSDate *runStartDate;
@property (nonatomic, copy) NSString *currentDetailText;
@property (nonatomic, strong) NSBox *ptyBox;
@property (nonatomic, assign) BOOL ptyVisible;
@property (nonatomic, strong) NSTextField *ptyPromptLabel;
@property (nonatomic, strong) NSSecureTextField *ptySecureField;
@property (nonatomic, strong) NSTextField *ptyPlainField;
@property (nonatomic, strong) NSButton *ptyShowToggle;
@property (nonatomic, strong) NSButton *ptySendButton;

// Collapsible Details Log
@property (nonatomic, strong) NSScrollView *logScrollView;
@property (nonatomic, strong) NSTextView *logTextView;
@property (nonatomic, assign) BOOL logVisible;

// Bottom Action Bar
@property (nonatomic, strong) NSButton *detailsToggleButton;
@property (nonatomic, strong) NSButton *revealButton;
@property (nonatomic, strong) NSButton *openGameButton;
@property (nonatomic, strong) NSButton *stopButton;
@property (nonatomic, strong) NSButton *installButton;

// Run state
@property (nonatomic, strong) NSMutableString *lineBuffer;
@property (nonatomic, assign) BOOL isRunning;
@property (nonatomic, assign) BOOL activeTaskIsToolInstall;
@property (nonatomic, assign) NSInteger currentStep;
@property (nonatomic, assign) NSInteger totalSteps;
@property (nonatomic, strong) NSString *completedOutputPath;
@property (nonatomic, strong) NSString *lastErrorMessage;
@property (nonatomic, assign) BOOL inDownloadPhase;
@property (atomic, strong) NSTask *activeSyncTask;
@property (atomic, assign) BOOL syncCancelled;

// Self-update state
@property (nonatomic, assign) BOOL isUpdatingSelf;
@property (nonatomic, strong) F4UpdateDownloader *updateDownloader;
@property (nonatomic, copy) NSString *selfUpdateTargetPath;

@end

@implementation F4InstallerApp

- (void)applicationDidFinishLaunching:(NSNotification *)notification {
    (void)notification;
    self.destDir = [NSHomeDirectory() stringByAppendingPathComponent:@"Applications"];
    self.repoRoot = [self resolveRepoRoot];
    self.runner = [[F4TaskRunner alloc] init];
    self.lineBuffer = [NSMutableString string];
    self.missingBrewTools = @[];
    self.detectedCopies = @[];
    self.includeCreationClub = YES;
    self.customDlcFlags = [@{
        @"automatron": @YES,
        @"wasteland_workshop": @YES,
        @"far_harbor": @YES,
        @"contraptions": @YES,
        @"vault_tec": @YES,
        @"nuka_world": @YES,
        @"high_res": @NO,
    } mutableCopy];

    __weak typeof(self) weakSelf = self;
    self.runner.onOutputChunk = ^(NSString *chunk) { [weakSelf handleOutputChunk:chunk]; };
    self.runner.onExit = ^(int exitCode, BOOL cancelled) { [weakSelf finishProcessWithStatus:exitCode cancelled:cancelled]; };

    [self buildMainMenu];
    [self buildWindow];
    [self switchToSourceTab:F4SourceTabLocal];
    [self checkToolchainAsync];
    [self scanLocalCopiesAsync];

    [self.window center];
    [self.window makeKeyAndOrderFront:nil];
    [NSApp activateIgnoringOtherApps:YES];
    [self checkForInstallerUpdateUserInitiated:NO];
}

- (BOOL)applicationShouldTerminateAfterLastWindowClosed:(NSApplication *)sender { (void)sender; return YES; }

- (NSApplicationTerminateReply)applicationShouldTerminate:(NSApplication *)sender {
    (void)sender;
    if (!self.isRunning) return NSTerminateNow;
    NSAlert *alert = [[NSAlert alloc] init];
    alert.messageText = self.isUpdatingSelf ? @"Update in Progress" : @"Installation in Progress";
    alert.informativeText = self.isUpdatingSelf
        ? @"MacFO4 Installer is currently downloading or installing an update. Cancel and quit?"
        : @"Stopping now will terminate the active download/build process. Do you want to quit?";
    [alert addButtonWithTitle:@"Quit & Stop"];
    [alert addButtonWithTitle:@"Continue Running"];
    if ([alert runModal] == NSAlertFirstButtonReturn) {
        [self.updateDownloader cancel];
        self.syncCancelled = YES;
        [self.activeSyncTask terminate];
        [self.runner stop];
        return NSTerminateNow;
    }
    return NSTerminateCancel;
}

- (void)windowDidResize:(NSNotification *)notification {
    (void)notification;
    [self layoutControlsForContentSize:self.rootView.bounds.size];
}

- (NSString *)resolveRepoRoot {
    NSFileManager *fm = [NSFileManager defaultManager];
    NSString *resPath = [[NSBundle mainBundle] resourcePath];
    if (resPath.length) {
        NSString *bundled = [resPath stringByAppendingPathComponent:@"macfo4"];
        if ([fm isExecutableFileAtPath:[bundled stringByAppendingPathComponent:@"quick-install.sh"]]) {
            return bundled;
        }
    }
    NSString *cur = [[[NSBundle mainBundle] bundlePath] stringByDeletingLastPathComponent];
    for (int i = 0; i < 5 && cur.length > 1; i++) {
        if ([fm isExecutableFileAtPath:[cur stringByAppendingPathComponent:@"quick-install.sh"]]) {
            return cur;
        }
        cur = [cur stringByDeletingLastPathComponent];
    }
    return [fm currentDirectoryPath];
}

- (NSString *)cachedRepoPath {
    return [NSHomeDirectory() stringByAppendingPathComponent:@"Library/Caches/MacFO4/repo"];
}

- (BOOL)shouldAutoUpdateRepo {
    return ![F4EnvValue(@"MACFO4_SKIP_UPDATE") isEqualToString:@"1"];
}

- (BOOL)runSyncCommand:(NSString *)exe args:(NSArray<NSString *> *)args output:(NSString **)outStr {
    if (self.syncCancelled) return NO;
    NSTask *task = [[NSTask alloc] init];
    task.executableURL = [NSURL fileURLWithPath:exe];
    task.arguments = args;
    NSMutableDictionary<NSString *, NSString *> *env = [[NSProcessInfo processInfo].environment mutableCopy];
    env[@"GIT_TERMINAL_PROMPT"] = @"0";
    env[@"LC_ALL"] = @"C";
    task.environment = env;
    NSPipe *pipe = [NSPipe pipe];
    task.standardOutput = pipe;
    task.standardError = pipe;
    self.activeSyncTask = task;
    NSError *err = nil;
    if (![task launchAndReturnError:&err]) {
        self.activeSyncTask = nil;
        if (outStr) *outStr = err.localizedDescription ?: @"launch failed";
        return NO;
    }
    NSData *data = [[pipe fileHandleForReading] readDataToEndOfFile];
    [task waitUntilExit];
    self.activeSyncTask = nil;
    if (outStr) *outStr = [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding] ?: @"";
    return (task.terminationStatus == 0 && !self.syncCancelled);
}

- (NSString *)syncLatestRepoToCacheWithLog:(void (^)(NSString *line))logBlock commitOut:(NSString **)commitOut {
    NSFileManager *fm = [NSFileManager defaultManager];
    NSString *cacheRepo = [self cachedRepoPath];
    NSString *cachedScript = [cacheRepo stringByAppendingPathComponent:@"quick-install.sh"];

    BOOL hasGit = [self runQuickCheck:@"/usr/bin/xcode-select" args:@[@"-p"]] &&
                  [fm isExecutableFileAtPath:@"/usr/bin/git"];
    if (hasGit) {
        [fm createDirectoryAtPath:[cacheRepo stringByDeletingLastPathComponent]
      withIntermediateDirectories:YES attributes:nil error:nil];
        BOOL isGitRepo = [fm fileExistsAtPath:[cacheRepo stringByAppendingPathComponent:@".git"]];
        BOOL synced = NO;
        NSString *cmdOut = nil;
        if (isGitRepo) {
            if (logBlock) logBlock(@"==> Fetching latest MacFO4 (main) from GitHub...");
            if ([self runSyncCommand:@"/usr/bin/git" args:@[@"-C", cacheRepo, @"fetch", @"--depth", @"1", @"origin", @"+refs/heads/main:refs/remotes/origin/main"] output:&cmdOut] &&
                [self runSyncCommand:@"/usr/bin/git" args:@[@"-C", cacheRepo, @"reset", @"--hard", @"FETCH_HEAD"] output:&cmdOut]) {
                [self runSyncCommand:@"/usr/bin/git" args:@[@"-C", cacheRepo, @"clean", @"-fd"] output:nil];
                synced = YES;
            }
        } else {
            if (logBlock) logBlock(@"==> Cloning latest MacFO4 (main) from GitHub...");
            [fm removeItemAtPath:cacheRepo error:nil];
            synced = [self runSyncCommand:@"/usr/bin/git"
                                     args:@[@"clone", @"--depth", @"1", @"--branch", kMacFO4Branch, kMacFO4RepoURL, cacheRepo]
                                   output:&cmdOut];
        }
        if (self.syncCancelled) return nil;
        if (synced && [fm fileExistsAtPath:cachedScript]) {
            [fm setAttributes:@{NSFilePosixPermissions: @0755} ofItemAtPath:cachedScript error:nil];
            NSString *shaOut = nil;
            if ([self runSyncCommand:@"/usr/bin/git" args:@[@"-C", cacheRepo, @"rev-parse", @"--short=7", @"HEAD"] output:&shaOut]) {
                if (commitOut) *commitOut = F4TrimmedString(shaOut);
            }
            return cacheRepo;
        }
    }
    if ([fm isExecutableFileAtPath:cachedScript]) {
        if (logBlock) logBlock(@"==> Offline/fallback: using cached MacFO4 repository.");
        return cacheRepo;
    }
    if (logBlock) logBlock(@"==> Using bundled MacFO4 payload.");
    return self.repoRoot;
}

#pragma mark - Menu

- (void)buildMainMenu {
    NSMenu *mainMenu = [[NSMenu alloc] init];
    NSMenuItem *appItem = [[NSMenuItem alloc] init];
    [mainMenu addItem:appItem];
    NSMenu *appMenu = [[NSMenu alloc] init];
    [appMenu addItemWithTitle:@"About MacFO4 Installer" action:@selector(orderFrontStandardAboutPanel:) keyEquivalent:@""];
    NSMenuItem *updItem = [appMenu addItemWithTitle:@"Check for Updates…" action:@selector(onCheckForUpdates:) keyEquivalent:@""];
    updItem.target = self;
    [appMenu addItem:[NSMenuItem separatorItem]];
    [appMenu addItemWithTitle:@"Quit MacFO4 Installer" action:@selector(terminate:) keyEquivalent:@"q"];
    appItem.submenu = appMenu;

    NSMenuItem *editItem = [[NSMenuItem alloc] init];
    [mainMenu addItem:editItem];
    NSMenu *editMenu = [[NSMenu alloc] initWithTitle:@"Edit"];
    [editMenu addItemWithTitle:@"Cut" action:@selector(cut:) keyEquivalent:@"x"];
    [editMenu addItemWithTitle:@"Copy" action:@selector(copy:) keyEquivalent:@"c"];
    [editMenu addItemWithTitle:@"Paste" action:@selector(paste:) keyEquivalent:@"v"];
    [editMenu addItemWithTitle:@"Select All" action:@selector(selectAll:) keyEquivalent:@"a"];
    editItem.submenu = editMenu;

    [NSApp setMainMenu:mainMenu];
}

#pragma mark - UI Construction

- (NSTextField *)makeFormLabel:(NSString *)text {
    NSTextField *lbl = [NSTextField labelWithString:text];
    lbl.font = [NSFont systemFontOfSize:12 weight:NSFontWeightMedium];
    lbl.alignment = NSTextAlignmentRight;
    return lbl;
}

- (NSButton *)makeCheckbox:(NSString *)title checked:(BOOL)checked tooltip:(NSString *)tip action:(SEL)sel {
    NSButton *btn = [NSButton checkboxWithTitle:title target:self action:sel];
    btn.state = checked ? NSControlStateValueOn : NSControlStateValueOff;
    btn.toolTip = tip;
    btn.font = [NSFont systemFontOfSize:12];
    return btn;
}

- (NSBox *)makeCardBoxWithTitle:(NSString *)title {
    NSBox *box = [[NSBox alloc] initWithFrame:NSZeroRect];
    box.boxType = NSBoxPrimary;
    box.title = title;
    box.titleFont = [NSFont systemFontOfSize:12 weight:NSFontWeightSemibold];
    box.contentViewMargins = NSMakeSize(0, 0);
    box.contentView = [[F4FlippedView alloc] initWithFrame:NSZeroRect];
    return box;
}

- (void)populateLanguagePopup:(NSPopUpButton *)popup {
    [popup removeAllItems];
    for (NSString *code in @[@"en", @"fr", @"de", @"es", @"it", @"pl", @"ru", @"ja", @"zh"]) {
        [popup addItemWithTitle:F4LanguageDisplayName(code)];
        popup.lastItem.representedObject = code;
    }
    [popup selectItemAtIndex:0];
}

- (void)populateDlcModePopup:(NSPopUpButton *)popup {
    [popup removeAllItems];
    [popup addItemWithTitle:@"All Owned / Detected DLCs (0–6)"];
    popup.lastItem.representedObject = @"all";
    [popup addItemWithTitle:@"Base Game Only (Zero DLCs)"];
    popup.lastItem.representedObject = @"none";
    [popup addItemWithTitle:@"Custom DLC Selection…"];
    popup.lastItem.representedObject = @"custom";
    [popup selectItemAtIndex:0];
}

- (void)buildWindow {
    self.window = [[NSWindow alloc]
        initWithContentRect:NSMakeRect(0, 0, 710, 620)
                  styleMask:(NSWindowStyleMaskTitled | NSWindowStyleMaskClosable |
                             NSWindowStyleMaskMiniaturizable | NSWindowStyleMaskResizable)
                    backing:NSBackingStoreBuffered
                      defer:NO];
    self.window.title = @"MacFO4 Installer";
    self.window.minSize = NSMakeSize(670, 480);
    self.window.delegate = self;

    self.rootView = [[F4FlippedView alloc] initWithFrame:NSMakeRect(0, 0, 710, 620)];
    self.window.contentView = self.rootView;

    // 1. Header
    self.iconView = [[NSImageView alloc] initWithFrame:NSZeroRect];
    self.iconView.image = [NSApp applicationIconImage];
    self.iconView.imageScaling = NSImageScaleProportionallyUpOrDown;
    self.headerTitleLabel = [NSTextField labelWithString:@"MacFO4 Installer"];
    self.headerTitleLabel.font = [NSFont systemFontOfSize:17 weight:NSFontWeightBold];
    self.headerSubLabel = [NSTextField labelWithString:@"Fallout 4 (Base Game + Optional DLCs) · Metal 3 + Rust Core + F4SE — Native Apple Silicon"];
    self.headerSubLabel.font = [NSFont systemFontOfSize:11.5];
    self.headerSubLabel.textColor = [NSColor secondaryLabelColor];
    [self.rootView addSubview:self.iconView];
    [self.rootView addSubview:self.headerTitleLabel];
    [self.rootView addSubview:self.headerSubLabel];

    // 2. Toolchain Box
    self.toolsBox = [self makeCardBoxWithTitle:@"Build Toolchain"];
    self.toolsStatusLabel = [NSTextField labelWithString:@"Checking Apple Command Line Tools, Rust cargo & Homebrew..."];
    self.toolsStatusLabel.font = [NSFont systemFontOfSize:12];
    self.toolsStatusLabel.lineBreakMode = NSLineBreakByTruncatingTail;
    self.toolsActionButton = [NSButton buttonWithTitle:@"Install Missing Tools" target:self action:@selector(onToolsAction:)];
    self.toolsActionButton.bezelStyle = NSBezelStyleRounded;
    self.toolsActionButton.controlSize = NSControlSizeSmall;
    self.toolsActionButton.hidden = YES;
    self.toolsRefreshButton = [NSButton buttonWithTitle:@"Refresh" target:self action:@selector(onRefreshTools:)];
    self.toolsRefreshButton.bezelStyle = NSBezelStyleRounded;
    self.toolsRefreshButton.controlSize = NSControlSizeSmall;
    [self.toolsBox.contentView addSubview:self.toolsStatusLabel];
    [self.toolsBox.contentView addSubview:self.toolsActionButton];
    [self.toolsBox.contentView addSubview:self.toolsRefreshButton];
    [self.rootView addSubview:self.toolsBox];

    // 3. Source Tabs & Box
    self.sourceTabs = [NSSegmentedControl segmentedControlWithLabels:@[
        @"Local Files",
        @"Download from Steam",
        @"Download from GOG",
        @"BA2 & Mod Tools",
    ]
                                                        trackingMode:NSSegmentSwitchTrackingSelectOne
                                                              target:self
                                                              action:@selector(onSourceTabChanged:)];
    self.sourceTabs.selectedSegment = 0;
    self.sourceTabs.segmentStyle = NSSegmentStyleAutomatic;
    self.sourceTabs.segmentDistribution = NSSegmentDistributionFillEqually;
    [self.rootView addSubview:self.sourceTabs];

    self.sourceBox = [self makeCardBoxWithTitle:@"Game Source"];
    [self.rootView addSubview:self.sourceBox];

    [self buildLocalPane];
    [self buildSteamPane];
    [self buildGOGPane];
    [self buildConverterPane];
    for (NSView *p in @[self.localPane, self.steamPane, self.gogPane, self.converterPane]) {
        [self.sourceBox.contentView addSubview:p];
    }

    // 4. Destination Row
    self.destLabel = [self makeFormLabel:@"Install To:"];
    self.destPathField = [NSTextField textFieldWithString:self.destDir];
    self.destPathField.editable = NO;
    self.destPathField.selectable = YES;
    self.destPathField.font = [NSFont systemFontOfSize:12];
    self.destPathField.lineBreakMode = NSLineBreakByTruncatingMiddle;
    self.destChooseButton = [NSButton buttonWithTitle:@"Choose..." target:self action:@selector(onChooseDest:)];
    self.destChooseButton.bezelStyle = NSBezelStyleRounded;
    [self.rootView addSubview:self.destLabel];
    [self.rootView addSubview:self.destPathField];
    [self.rootView addSubview:self.destChooseButton];

    // 5. Options Box (2-column grid matching MacBeth)
    self.optionsBox = [self makeCardBoxWithTitle:@"Options (defaults pre-selected)"];
    self.optMetal3 = [self makeCheckbox:@"Native Metal 3 + Rust f4-dxbc renderer"
                                checked:YES
                                tooltip:@"Default Metal 3 D3D11 deferred renderer + 50+ opcode Rust DXBC->MSL 3.0 compiler."
                                 action:@selector(onOptionChanged:)];
    self.optMetalFX = [self makeCheckbox:@"Apple MetalFX Spatial Upscaling"
                                 checked:YES
                                 tooltip:@"Enables hardware MTLFXSpatialScaler upscaling on Apple Silicon GPUs."
                                  action:@selector(onOptionChanged:)];
    self.optNextGenBA2 = [self makeCheckbox:@"Auto-transcode Next-Gen BA2 v7/v8 → v1"
                                    checked:YES
                                    tooltip:@"Losslessly converts Next-Gen Steam/Creation Club BA2 v7/v8 archives for 1.10.163 compatibility."
                                     action:@selector(onOptionChanged:)];
    self.optSteamIntegration = [self makeCheckbox:@"Steam integration (Overlay & Achievements)"
                                          checked:YES
                                          tooltip:@"Bundles Fallout4SteamLauncher + ARM64 libsteam_api.dylib bridge. Disabled for GOG."
                                           action:@selector(onSteamIntegrationToggled:)];
    self.optSteamCloud = [self makeCheckbox:@"Steam Cloud via Steam Play (macfo4_proton)"
                                    checked:NO
                                    tooltip:@"Registers macfo4_proton in Steam compatibilitytools.d & symlinks Saves/ for Steam Auto-Cloud."
                                     action:@selector(onSteamCloudToggled:)];
    self.optDMG = [self makeCheckbox:@"Package as disk image (.dmg)"
                             checked:NO
                             tooltip:@"Passes --dmg to wrap Fallout 4.app in a compressed .dmg image."
                              action:@selector(onOptionChanged:)];
    self.optFullDecomp = [self makeCheckbox:@"Compile f4_decomp ARM64 game code (cached)"
                                    checked:YES
                                    tooltip:@"Compiles momusdigital/f4_decomp WinMain boot closure (~13,300+ native ARM64 functions in ~35s, cached in ~/Library/Caches/MacFO4/decomp_cache). Uncheck for runtime-only shell."
                                     action:@selector(onOptionChanged:)];
    self.optDecompAll27k = [self makeCheckbox:@"Full 27,045-unit ARM64 build (--decomp-full)"
                                      checked:NO
                                      tooltip:@"Compiles all 27,045 momusdigital/f4_decomp units (~259k native ARM64 functions, 157k+ vtables; ~15-20m first run, cached thereafter) for full WinMain -> Havok -> Metal 3 SwapChain bring-up."
                                       action:@selector(onOptionChanged:)];
    self.optKeepCache = [self makeCheckbox:@"Keep build cache"
                                   checked:YES
                                   tooltip:@"Keeps ~/Library/Caches/MacFO4 between runs for fast incremental rebuilds."
                                    action:@selector(onOptionChanged:)];

    for (NSButton *cb in @[self.optMetal3, self.optMetalFX, self.optNextGenBA2, self.optSteamIntegration,
                           self.optSteamCloud, self.optDMG, self.optFullDecomp, self.optDecompAll27k, self.optKeepCache]) {
        [self.optionsBox.contentView addSubview:cb];
    }
    [self.rootView addSubview:self.optionsBox];

    // 6. Progress Bar, Activity Spinner & Live Transfer Telemetry
    self.activitySpinner = [[NSProgressIndicator alloc] initWithFrame:NSZeroRect];
    self.activitySpinner.style = NSProgressIndicatorStyleSpinning;
    self.activitySpinner.controlSize = NSControlSizeSmall;
    self.activitySpinner.displayedWhenStopped = NO;

    self.statusLabel = [NSTextField labelWithString:@"Ready."];
    self.statusLabel.font = [NSFont systemFontOfSize:12 weight:NSFontWeightMedium];
    self.statusLabel.lineBreakMode = NSLineBreakByTruncatingTail;

    self.progressPctLabel = [NSTextField labelWithString:@""];
    self.progressPctLabel.font = [NSFont monospacedDigitSystemFontOfSize:11.5 weight:NSFontWeightSemibold];
    self.progressPctLabel.textColor = [NSColor secondaryLabelColor];
    self.progressPctLabel.alignment = NSTextAlignmentRight;

    self.progressBar = [[NSProgressIndicator alloc] initWithFrame:NSZeroRect];
    self.progressBar.style = NSProgressIndicatorStyleBar;
    self.progressBar.indeterminate = NO;
    self.progressBar.minValue = 0.0;
    self.progressBar.maxValue = 100.0;

    self.downloadDetailLabel = [NSTextField labelWithString:@""];
    self.downloadDetailLabel.font = [NSFont monospacedDigitSystemFontOfSize:11 weight:NSFontWeightRegular];
    self.downloadDetailLabel.textColor = [NSColor secondaryLabelColor];
    self.downloadDetailLabel.lineBreakMode = NSLineBreakByTruncatingMiddle;

    [self.rootView addSubview:self.activitySpinner];
    [self.rootView addSubview:self.statusLabel];
    [self.rootView addSubview:self.progressPctLabel];
    [self.rootView addSubview:self.progressBar];
    [self.rootView addSubview:self.downloadDetailLabel];

    // 7. Interactive SteamCMD PTY Input Box (never logged)
    self.ptyBox = [self makeCardBoxWithTitle:@"SteamCMD Interactive Prompt"];
    self.ptyPromptLabel = [NSTextField labelWithString:@"Enter Steam password or Steam Guard code when SteamCMD prompts (never logged):"];
    self.ptyPromptLabel.font = [NSFont systemFontOfSize:11.5];
    self.ptyPromptLabel.textColor = [NSColor secondaryLabelColor];
    self.ptySecureField = [[NSSecureTextField alloc] initWithFrame:NSZeroRect];
    self.ptySecureField.placeholderString = @"Password or Steam Guard code";
    self.ptySecureField.delegate = self;
    self.ptySecureField.target = self;
    self.ptySecureField.action = @selector(onSendPTYInput:);
    self.ptyPlainField = [[NSTextField alloc] initWithFrame:NSZeroRect];
    self.ptyPlainField.placeholderString = @"Password or Steam Guard code";
    self.ptyPlainField.delegate = self;
    self.ptyPlainField.target = self;
    self.ptyPlainField.action = @selector(onSendPTYInput:);
    self.ptyPlainField.hidden = YES;
    self.ptyShowToggle = [NSButton checkboxWithTitle:@"Show" target:self action:@selector(onTogglePTYShow:)];
    self.ptyShowToggle.controlSize = NSControlSizeSmall;
    self.ptySendButton = [NSButton buttonWithTitle:@"Send" target:self action:@selector(onSendPTYInput:)];
    self.ptySendButton.bezelStyle = NSBezelStyleRounded;
    for (NSView *v in @[self.ptyPromptLabel, self.ptySecureField, self.ptyPlainField, self.ptyShowToggle, self.ptySendButton]) {
        [self.ptyBox.contentView addSubview:v];
    }
    self.ptyBox.hidden = YES;
    self.ptyVisible = NO;
    [self.rootView addSubview:self.ptyBox];

    // 8. Collapsible Monospaced Details Log
    self.logScrollView = [[NSScrollView alloc] initWithFrame:NSMakeRect(0, 0, 674, 180)];
    self.logScrollView.hasVerticalScroller = YES;
    self.logScrollView.autohidesScrollers = NO;
    self.logScrollView.borderType = NSBezelBorder;

    self.logTextView = [[NSTextView alloc] initWithFrame:NSMakeRect(0, 0, 658, 180)];
    self.logTextView.editable = NO;
    self.logTextView.selectable = YES;
    self.logTextView.font = [NSFont monospacedSystemFontOfSize:11 weight:NSFontWeightRegular];
    self.logTextView.minSize = NSMakeSize(0, 160);
    self.logTextView.maxSize = NSMakeSize(FLT_MAX, FLT_MAX);
    self.logTextView.verticallyResizable = YES;
    self.logTextView.horizontallyResizable = NO;
    self.logTextView.autoresizingMask = NSViewWidthSizable;
    self.logTextView.textContainer.containerSize = NSMakeSize(658, FLT_MAX);
    self.logTextView.textContainer.widthTracksTextView = YES;
    self.logScrollView.documentView = self.logTextView;
    self.logScrollView.hidden = YES;
    self.logVisible = NO;
    [self.rootView addSubview:self.logScrollView];

    // 9. Bottom Action Bar
    self.detailsToggleButton = [NSButton buttonWithTitle:@"Show Details" target:self action:@selector(onToggleDetails:)];
    self.detailsToggleButton.bezelStyle = NSBezelStyleRounded;
    self.revealButton = [NSButton buttonWithTitle:@"Reveal in Finder" target:self action:@selector(onRevealOutput:)];
    self.revealButton.bezelStyle = NSBezelStyleRounded;
    self.revealButton.hidden = YES;
    self.openGameButton = [NSButton buttonWithTitle:@"Open Game" target:self action:@selector(onOpenOutput:)];
    self.openGameButton.bezelStyle = NSBezelStyleRounded;
    self.openGameButton.hidden = YES;
    self.stopButton = [NSButton buttonWithTitle:@"Stop" target:self action:@selector(onStopClicked:)];
    self.stopButton.bezelStyle = NSBezelStyleRounded;
    self.stopButton.enabled = NO;
    self.installButton = [NSButton buttonWithTitle:@"Install Game" target:self action:@selector(onInstallClicked:)];
    self.installButton.bezelStyle = NSBezelStyleRounded;
    self.installButton.keyEquivalent = @"\r";

    for (NSView *v in @[self.detailsToggleButton, self.revealButton, self.openGameButton, self.stopButton, self.installButton]) {
        [self.rootView addSubview:v];
    }
}

- (void)buildLocalPane {
    self.localPane = [[F4FlippedView alloc] initWithFrame:NSZeroRect];
    self.dropZone = [[F4DropZoneView alloc] initWithFrame:NSZeroRect];
    __weak typeof(self) weakSelf = self;
    self.dropZone.onPathDropped = ^(NSString *path) { [weakSelf setLocalGamePath:path]; };

    self.localDetectedLabel = [self makeFormLabel:@"Detected Copy:"];
    self.detectedCopiesPopup = [[NSPopUpButton alloc] initWithFrame:NSZeroRect pullsDown:NO];
    self.detectedCopiesPopup.target = self;
    self.detectedCopiesPopup.action = @selector(onDetectedCopyPicked:);
    [self.detectedCopiesPopup addItemWithTitle:@"Scanning standard folders..."];
    self.detectedCopiesPopup.enabled = NO;

    self.browseButton = [NSButton buttonWithTitle:@"Browse..." target:self action:@selector(onBrowseLocal:)];
    self.browseButton.bezelStyle = NSBezelStyleRounded;
    self.rescanButton = [NSButton buttonWithTitle:@"Re-Scan" target:self action:@selector(onRescanLocal:)];
    self.rescanButton.bezelStyle = NSBezelStyleRounded;

    self.localDlcLabel = [self makeFormLabel:@"DLC Selection:"];
    self.localDlcModePopup = [[NSPopUpButton alloc] initWithFrame:NSZeroRect pullsDown:NO];
    [self populateDlcModePopup:self.localDlcModePopup];
    self.localDlcModePopup.target = self;
    self.localDlcModePopup.action = @selector(onDlcModePopupChanged:);

    self.localCustomDlcBtn = [NSButton buttonWithTitle:@"Choose DLCs…" target:self action:@selector(onOpenCustomDlcSheet:)];
    self.localCustomDlcBtn.bezelStyle = NSBezelStyleRounded;

    for (NSView *v in @[self.dropZone, self.localDetectedLabel, self.detectedCopiesPopup,
                        self.browseButton, self.rescanButton, self.localDlcLabel,
                        self.localDlcModePopup, self.localCustomDlcBtn]) {
        [self.localPane addSubview:v];
    }
}

- (void)buildSteamPane {
    self.steamPane = [[F4FlippedView alloc] initWithFrame:NSZeroRect];
    self.steamDlcLabel = [self makeFormLabel:@"Steam Depots:"];
    self.steamDlcModePopup = [[NSPopUpButton alloc] initWithFrame:NSZeroRect pullsDown:NO];
    [self populateDlcModePopup:self.steamDlcModePopup];
    self.steamDlcModePopup.target = self;
    self.steamDlcModePopup.action = @selector(onDlcModePopupChanged:);

    self.steamCustomDlcBtn = [NSButton buttonWithTitle:@"Choose DLCs…" target:self action:@selector(onOpenCustomDlcSheet:)];
    self.steamCustomDlcBtn.bezelStyle = NSBezelStyleRounded;

    self.steamLangLabel = [self makeFormLabel:@"Language:"];
    self.steamLangPopup = [[NSPopUpButton alloc] initWithFrame:NSZeroRect pullsDown:NO];
    [self populateLanguagePopup:self.steamLangPopup];

    self.steamUserLabel = [self makeFormLabel:@"Steam Username:"];
    self.steamUserField = [[NSTextField alloc] initWithFrame:NSZeroRect];
    self.steamUserField.placeholderString = @"Steam login name (not display name)";

    self.steamNoteLabel = [NSTextField labelWithString:@"Downloads Fallout 4 PC 1.10.163 in-app over PTY. Password & Steam Guard are prompted securely below (never logged)."];
    self.steamNoteLabel.font = [NSFont systemFontOfSize:11];
    self.steamNoteLabel.textColor = [NSColor secondaryLabelColor];

    for (NSView *v in @[self.steamDlcLabel, self.steamDlcModePopup, self.steamCustomDlcBtn,
                        self.steamLangLabel, self.steamLangPopup, self.steamUserLabel,
                        self.steamUserField, self.steamNoteLabel]) {
        [self.steamPane addSubview:v];
    }
}

- (void)buildGOGPane {
    self.gogPane = [[F4FlippedView alloc] initWithFrame:NSZeroRect];
    self.gogEditionLabel = [self makeFormLabel:@"GOG Edition:"];
    self.gogEditionPopup = [[NSPopUpButton alloc] initWithFrame:NSZeroRect pullsDown:NO];
    [self.gogEditionPopup addItemWithTitle:@"Fallout 4: Game of the Year Edition (GOG ID 1998527297)"];
    self.gogEditionPopup.enabled = NO;

    self.gogDlcLabel = [self makeFormLabel:@"DLC Selection:"];
    self.gogDlcModePopup = [[NSPopUpButton alloc] initWithFrame:NSZeroRect pullsDown:NO];
    [self populateDlcModePopup:self.gogDlcModePopup];
    self.gogDlcModePopup.target = self;
    self.gogDlcModePopup.action = @selector(onDlcModePopupChanged:);

    self.gogCustomDlcBtn = [NSButton buttonWithTitle:@"Choose DLCs…" target:self action:@selector(onOpenCustomDlcSheet:)];
    self.gogCustomDlcBtn.bezelStyle = NSBezelStyleRounded;

    self.gogLangLabel = [self makeFormLabel:@"Language:"];
    self.gogLangPopup = [[NSPopUpButton alloc] initWithFrame:NSZeroRect pullsDown:NO];
    [self populateLanguagePopup:self.gogLangPopup];

    self.gogStep1Label = [self makeFormLabel:@"1. Sign In:"];
    self.gogOpenBrowserButton = [NSButton buttonWithTitle:@"Open GOG Login in Browser" target:self action:@selector(onOpenGOGLogin:)];
    self.gogOpenBrowserButton.bezelStyle = NSBezelStyleRounded;
    self.gogStep1Hint = [NSTextField labelWithString:@"Sign in, then paste the blank on_login_success URL below:"];
    self.gogStep1Hint.font = [NSFont systemFontOfSize:11];
    self.gogStep1Hint.textColor = [NSColor secondaryLabelColor];

    self.gogStep2Label = [self makeFormLabel:@"2. Login URL:"];
    self.gogAuthURLField = [[NSTextField alloc] initWithFrame:NSZeroRect];
    self.gogAuthURLField.placeholderString = @"https://embed.gog.com/on_login_success?origin=client&code=...";

    for (NSView *v in @[self.gogEditionLabel, self.gogEditionPopup, self.gogDlcLabel, self.gogDlcModePopup,
                        self.gogCustomDlcBtn, self.gogLangLabel, self.gogLangPopup, self.gogStep1Label,
                        self.gogOpenBrowserButton, self.gogStep1Hint, self.gogStep2Label, self.gogAuthURLField]) {
        [self.gogPane addSubview:v];
    }
}

- (void)buildConverterPane {
    self.converterPane = [[F4FlippedView alloc] initWithFrame:NSZeroRect];
    self.ba2DropZone = [[F4DropZoneView alloc] initWithFrame:NSZeroRect];
    self.ba2DropZone.titleLabel.stringValue = @"Drop a Next-Gen .ba2 archive or Fallout 4 Data/ folder to convert to 1.10.163 v1";
    self.ba2DropZone.detailLabel.stringValue = @"Losslessly converts BA2 v7/v8 (GNRL/DX10) headers to v1 via Rust f4-ba2 / dlc_manager";
    __weak typeof(self) weakSelf = self;
    self.ba2DropZone.onPathDropped = ^(NSString *path) { [weakSelf setBa2ConvertTarget:path]; };

    self.convBrowseBa2Btn = [NSButton buttonWithTitle:@"Choose .ba2 / Data/…" target:self action:@selector(onBrowseBa2:)];
    self.convBrowseBa2Btn.bezelStyle = NSBezelStyleRounded;
    self.convImportMo2Btn = [NSButton buttonWithTitle:@"Import MO2 Profile…" target:self action:@selector(onImportMO2:)];
    self.convImportMo2Btn.bezelStyle = NSBezelStyleRounded;
    self.convInspectFomodBtn = [NSButton buttonWithTitle:@"Inspect FOMOD…" target:self action:@selector(onInspectFOMOD:)];
    self.convInspectFomodBtn.bezelStyle = NSBezelStyleRounded;

    self.convStatusLabel = [NSTextField labelWithString:@"Ready — Supports standalone Next-Gen BA2 v7/v8→v1 conversion, MO2 profiles & FOMOD inspection."];
    self.convStatusLabel.font = [NSFont systemFontOfSize:11.5];
    self.convStatusLabel.textColor = [NSColor secondaryLabelColor];
    self.convStatusLabel.lineBreakMode = NSLineBreakByTruncatingTail;

    for (NSView *v in @[self.ba2DropZone, self.convBrowseBa2Btn, self.convImportMo2Btn,
                        self.convInspectFomodBtn, self.convStatusLabel]) {
        [self.converterPane addSubview:v];
    }
}

#pragma mark - Deterministic Frame Layout (MacBeth-Style)

- (CGFloat)sourceBoxHeightForTab:(F4SourceTab)tab {
    switch (tab) {
        case F4SourceTabLocal:     return 172.0;
        case F4SourceTabSteam:     return 162.0;
        case F4SourceTabGOG:       return 202.0;
        case F4SourceTabConverter: return 156.0;
    }
    return 172.0;
}

- (CGFloat)baseContentHeight {
    F4SourceTab tab = [self activeTab];
    BOOL isConv = (tab == F4SourceTabConverter);
    CGFloat y = 16.0;
    y += 46.0 + 12.0;                         // Header
    y += 56.0 + 10.0;                         // Toolchain box
    y += 26.0 + 10.0;                         // Source tabs
    y += [self sourceBoxHeightForTab:tab] + 10.0;
    if (!isConv) {
        y += 26.0 + 10.0;                     // Destination row
        y += 156.0 + 12.0;                    // Options box
    }
    y += 58.0 + 10.0;                         // Progress + live download stats
    if (self.ptyVisible) y += 82.0 + 10.0;    // PTY box
    y += 28.0 + 16.0;                         // Bottom action bar
    return y;
}

- (void)relayoutAndResizeWindow:(BOOL)resizeWindow {
    NSScreen *screen = self.window.screen ?: [NSScreen mainScreen];
    NSRect visibleFrame = screen ? screen.visibleFrame : NSMakeRect(0, 0, 1280, 760);
    NSRect curFrame = self.window.frame;
    NSRect curContent = [self.window contentRectForFrameRect:curFrame];
    CGFloat titlebarH = curFrame.size.height - curContent.size.height;
    CGFloat maxContentH = MAX(480.0, visibleFrame.size.height - titlebarH);

    CGFloat baseH = [self baseContentHeight];
    CGFloat minH = baseH + (self.logVisible ? (100.0 + 12.0) : 0.0);
    CGFloat clampedMinH = MIN(minH, maxContentH);
    self.window.contentMinSize = NSMakeSize(670.0, clampedMinH);

    CGFloat w = MAX(curContent.size.width, 690.0);
    CGFloat h = curContent.size.height;

    if (resizeWindow) {
        CGFloat preferredH = baseH + (self.logVisible ? (180.0 + 12.0) : 0.0);
        CGFloat targetH = self.logVisible ? MAX(preferredH, curContent.size.height) : baseH;
        targetH = MIN(MAX(targetH, clampedMinH), maxContentH);

        CGFloat newFrameH = targetH + titlebarH;
        CGFloat newOriginY = NSMaxY(curFrame) - newFrameH;
        if (newOriginY < visibleFrame.origin.y) newOriginY = visibleFrame.origin.y;
        if (newOriginY + newFrameH > NSMaxY(visibleFrame)) newOriginY = NSMaxY(visibleFrame) - newFrameH;
        CGFloat newOriginX = MIN(MAX(curFrame.origin.x, visibleFrame.origin.x), NSMaxX(visibleFrame) - w);
        NSRect newFrame = NSMakeRect(newOriginX, newOriginY, w, newFrameH);
        if (fabs(newFrame.size.height - curFrame.size.height) > 1.0 || fabs(newFrame.origin.y - curFrame.origin.y) > 1.0) {
            [self.window setFrame:newFrame display:YES animate:NO];
        }
        NSRect finalContent = [self.window contentRectForFrameRect:self.window.frame];
        w = finalContent.size.width;
        h = finalContent.size.height;
    } else if (h < clampedMinH) {
        h = clampedMinH;
    }
    [self layoutControlsForContentSize:NSMakeSize(w, h)];
}

- (void)layoutControlsForContentSize:(NSSize)size {
    CGFloat padX = 18.0;
    CGFloat w = MAX(630.0, size.width - padX * 2.0);
    CGFloat h = size.height;
    CGFloat y = 16.0;

    // 1. Header
    self.iconView.frame = NSMakeRect(padX, y, 44, 44);
    self.headerTitleLabel.frame = NSMakeRect(padX + 56, y + 2, w - 56, 22);
    self.headerSubLabel.frame = NSMakeRect(padX + 56, y + 26, w - 56, 16);
    y += 46.0 + 12.0;

    // 2. Toolchain Box
    self.toolsBox.frame = NSMakeRect(padX, y, w, 56.0);
    [self.toolsBox layoutSubtreeIfNeeded];
    CGFloat tcw = self.toolsBox.contentView.bounds.size.width;
    CGFloat refreshW = 68.0;
    CGFloat actionW = self.toolsActionButton.hidden ? 0.0 : 152.0;
    CGFloat rightUsed = refreshW + (actionW > 0 ? actionW + 8.0 : 0.0) + 12.0;
    self.toolsStatusLabel.frame = NSMakeRect(12, 8, MAX(120, tcw - rightUsed - 20), 18);
    self.toolsRefreshButton.frame = NSMakeRect(tcw - 12 - refreshW, 6, refreshW, 22);
    if (!self.toolsActionButton.hidden) {
        self.toolsActionButton.frame = NSMakeRect(tcw - 12 - refreshW - 8 - actionW, 6, actionW, 22);
    }
    y += 56.0 + 10.0;

    // 3. Source Tabs + Box
    self.sourceTabs.frame = NSMakeRect(padX, y, w, 26.0);
    y += 26.0 + 10.0;

    F4SourceTab tab = [self activeTab];
    CGFloat srcH = [self sourceBoxHeightForTab:tab];
    self.sourceBox.frame = NSMakeRect(padX, y, w, srcH);
    [self.sourceBox layoutSubtreeIfNeeded];
    NSRect scb = self.sourceBox.contentView.bounds;
    CGFloat scw = scb.size.width, sch = scb.size.height;
    for (NSView *p in @[self.localPane, self.steamPane, self.gogPane, self.converterPane]) {
        p.frame = NSMakeRect(0, 0, scw, sch);
    }

    CGFloat lblW = 114.0;
    CGFloat fieldX = 12.0 + lblW + 8.0;
    CGFloat fieldW = MAX(180.0, scw - fieldX - 12.0);

    // Local pane
    self.dropZone.frame = NSMakeRect(12, 8, scw - 24, 60);
    self.localDetectedLabel.frame = NSMakeRect(12, 80, lblW, 18);
    self.rescanButton.frame = NSMakeRect(scw - 12 - 78, 76, 78, 24);
    self.browseButton.frame = NSMakeRect(scw - 12 - 78 - 8 - 84, 76, 84, 24);
    self.detectedCopiesPopup.frame = NSMakeRect(fieldX, 76, MAX(120, scw - fieldX - 12 - 78 - 8 - 84 - 8), 24);
    self.localDlcLabel.frame = NSMakeRect(12, 112, lblW, 18);
    self.localCustomDlcBtn.frame = NSMakeRect(scw - 12 - 122, 108, 122, 24);
    self.localDlcModePopup.frame = NSMakeRect(fieldX, 108, MAX(140, scw - fieldX - 12 - 122 - 8), 24);

    // Steam pane
    self.steamDlcLabel.frame = NSMakeRect(12, 12, lblW, 18);
    self.steamCustomDlcBtn.frame = NSMakeRect(scw - 12 - 122, 8, 122, 24);
    self.steamDlcModePopup.frame = NSMakeRect(fieldX, 8, MAX(140, scw - fieldX - 12 - 122 - 8), 24);
    self.steamLangLabel.frame = NSMakeRect(12, 44, lblW, 18);
    self.steamLangPopup.frame = NSMakeRect(fieldX, 40, 220, 24);
    self.steamUserLabel.frame = NSMakeRect(12, 76, lblW, 18);
    self.steamUserField.frame = NSMakeRect(fieldX, 73, fieldW, 22);
    self.steamNoteLabel.frame = NSMakeRect(12, 104, scw - 24, 28);

    // GOG pane
    self.gogEditionLabel.frame = NSMakeRect(12, 10, lblW, 18);
    self.gogEditionPopup.frame = NSMakeRect(fieldX, 6, fieldW, 24);
    self.gogDlcLabel.frame = NSMakeRect(12, 40, lblW, 18);
    self.gogCustomDlcBtn.frame = NSMakeRect(scw - 12 - 122, 36, 122, 24);
    self.gogDlcModePopup.frame = NSMakeRect(fieldX, 36, MAX(140, scw - fieldX - 12 - 122 - 8), 24);
    self.gogLangLabel.frame = NSMakeRect(12, 70, lblW, 18);
    self.gogLangPopup.frame = NSMakeRect(fieldX, 66, 220, 24);
    self.gogStep1Label.frame = NSMakeRect(12, 102, lblW, 18);
    self.gogOpenBrowserButton.frame = NSMakeRect(fieldX, 98, 186, 24);
    self.gogStep1Hint.frame = NSMakeRect(fieldX + 194, 102, MAX(80, scw - (fieldX + 194) - 12), 16);
    self.gogStep2Label.frame = NSMakeRect(12, 134, lblW, 18);
    self.gogAuthURLField.frame = NSMakeRect(fieldX, 131, fieldW, 22);

    // BA2 & Mod Converter pane
    self.ba2DropZone.frame = NSMakeRect(12, 8, scw - 24, 60);
    self.convBrowseBa2Btn.frame = NSMakeRect(12, 78, 174, 24);
    self.convImportMo2Btn.frame = NSMakeRect(194, 78, 158, 24);
    self.convInspectFomodBtn.frame = NSMakeRect(360, 78, 146, 24);
    self.convStatusLabel.frame = NSMakeRect(12, 108, scw - 24, 18);

    y += srcH + 10.0;

    // 4 & 5. Destination + Options (hidden on Converter tab)
    BOOL isConv = (tab == F4SourceTabConverter);
    self.destLabel.hidden = isConv;
    self.destPathField.hidden = isConv;
    self.destChooseButton.hidden = isConv;
    self.optionsBox.hidden = isConv;

    if (!isConv) {
        self.destLabel.frame = NSMakeRect(padX, y + 4, 78, 18);
        self.destChooseButton.frame = NSMakeRect(padX + w - 90, y, 90, 24);
        self.destPathField.frame = NSMakeRect(padX + 84, y + 1, w - 84 - 98, 22);
        y += 26.0 + 10.0;

        self.optionsBox.frame = NSMakeRect(padX, y, w, 156.0);
        [self.optionsBox layoutSubtreeIfNeeded];
        CGFloat ocw = self.optionsBox.contentView.bounds.size.width;
        CGFloat colW = floor((ocw - 36.0) / 2.0);
        NSArray<NSButton *> *leftOpts = @[self.optMetal3, self.optMetalFX, self.optNextGenBA2, self.optSteamIntegration, self.optFullDecomp];
        NSArray<NSButton *> *rightOpts = @[self.optSteamCloud, self.optDMG, self.optKeepCache, self.optDecompAll27k];
        for (NSUInteger i = 0; i < leftOpts.count; i++) {
            CGFloat ry = 8.0 + (CGFloat)i * 24.0;
            leftOpts[i].frame = NSMakeRect(12, ry, colW, 20);
        }
        for (NSUInteger i = 0; i < rightOpts.count; i++) {
            CGFloat ry = 8.0 + (CGFloat)i * 24.0;
            rightOpts[i].frame = NSMakeRect(24 + colW, ry, colW, 20);
        }
        // Align Full 27k checkbox right across from Compile f4_decomp on row 5
        self.optDecompAll27k.frame = NSMakeRect(24 + colW, 8.0 + 4.0 * 24.0, colW, 20);
        self.optKeepCache.frame = NSMakeRect(24 + colW, 8.0 + 2.0 * 24.0, colW, 20);
        y += 156.0 + 12.0;
    }

    // 6. Progress + Activity Spinner + Live Download Stats
    CGFloat spinOff = self.isRunning ? 22.0 : 0.0;
    self.activitySpinner.frame = NSMakeRect(padX, y + 1, 16, 16);
    self.progressPctLabel.frame = NSMakeRect(padX + w - 58, y, 58, 18);
    self.statusLabel.frame = NSMakeRect(padX + spinOff, y, MAX(120, w - spinOff - 64), 18);
    self.progressBar.frame = NSMakeRect(padX, y + 22, w, 16);
    self.downloadDetailLabel.frame = NSMakeRect(padX, y + 41, w, 16);
    y += 58.0 + 10.0;

    // 7. Interactive SteamCMD PTY Input Box
    self.ptyBox.hidden = !self.ptyVisible;
    if (self.ptyVisible) {
        self.ptyBox.frame = NSMakeRect(padX, y, w, 82.0);
        [self.ptyBox layoutSubtreeIfNeeded];
        CGFloat pcw = self.ptyBox.contentView.bounds.size.width;
        self.ptyPromptLabel.frame = NSMakeRect(12, 6, pcw - 24, 16);
        self.ptySendButton.frame = NSMakeRect(pcw - 12 - 64, 26, 64, 24);
        self.ptyShowToggle.frame = NSMakeRect(pcw - 12 - 64 - 8 - 56, 28, 56, 20);
        NSRect inputRect = NSMakeRect(12, 27, MAX(120, pcw - 12 - 64 - 8 - 56 - 20), 22);
        self.ptySecureField.frame = inputRect;
        self.ptyPlainField.frame = inputRect;
        y += 82.0 + 10.0;
    }

    // 9. Bottom Action Bar
    CGFloat bottomY = h - 16.0 - 28.0;

    // 8. Collapsible Log ScrollView
    CGFloat availLogH = MAX(0.0, bottomY - 12.0 - y);
    self.logScrollView.hidden = (!self.logVisible || availLogH < 24.0);
    if (!self.logScrollView.hidden) {
        self.logScrollView.frame = NSMakeRect(padX, y, w, availLogH);
    }

    CGFloat leftX = padX;
    self.detailsToggleButton.frame = NSMakeRect(leftX, bottomY, 108, 28);
    leftX += 116;
    if (!self.revealButton.hidden) {
        self.revealButton.frame = NSMakeRect(leftX, bottomY, 126, 28);
        leftX += 134;
    }
    if (!self.openGameButton.hidden) {
        self.openGameButton.frame = NSMakeRect(leftX, bottomY, 100, 28);
    }

    CGFloat installW = 148.0;
    CGFloat stopW = 72.0;
    self.installButton.frame = NSMakeRect(padX + w - installW, bottomY, installW, 28);
    self.stopButton.frame = NSMakeRect(padX + w - installW - 8 - stopW, bottomY, stopW, 28);
}

#pragma mark - Tabs, DLC Selection & Options

- (F4SourceTab)activeTab { return (F4SourceTab)self.sourceTabs.selectedSegment; }

- (NSPopUpButton *)activeDlcPopup {
    switch ([self activeTab]) {
        case F4SourceTabSteam: return self.steamDlcModePopup;
        case F4SourceTabGOG:   return self.gogDlcModePopup;
        default:               return self.localDlcModePopup;
    }
}

- (NSString *)effectiveDlcSpec {
    NSString *mode = [self activeDlcPopup].selectedItem.representedObject ?: @"all";
    if ([mode isEqualToString:@"none"]) return @"none";
    if ([mode isEqualToString:@"all"]) return @"all";
    NSMutableArray<NSString *> *slugs = [NSMutableArray array];
    for (NSString *slug in @[@"automatron", @"wasteland_workshop", @"far_harbor",
                             @"contraptions", @"vault_tec", @"nuka_world", @"high_res"]) {
        if (self.customDlcFlags[slug].boolValue) [slugs addObject:slug];
    }
    return slugs.count > 0 ? [slugs componentsJoinedByString:@","] : @"none";
}

- (void)syncAllDlcPopupsToIndex:(NSInteger)idx {
    [self.localDlcModePopup selectItemAtIndex:idx];
    [self.steamDlcModePopup selectItemAtIndex:idx];
    [self.gogDlcModePopup selectItemAtIndex:idx];
}

- (void)onDlcModePopupChanged:(NSPopUpButton *)sender {
    NSInteger idx = sender.indexOfSelectedItem;
    [self syncAllDlcPopupsToIndex:idx];
    if (idx == 2) [self onOpenCustomDlcSheet:sender];
}

- (void)onOpenCustomDlcSheet:(id)sender {
    (void)sender;
    NSAlert *alert = [[NSAlert alloc] init];
    alert.messageText = @"Custom Optional DLC Selection";
    alert.informativeText = @"Base Game (Fallout4.esm) is always included. Choose any combination of optional DLCs below (zero DLCs required):";

    F4FlippedView *acc = [[F4FlippedView alloc] initWithFrame:NSMakeRect(0, 0, 360, 206)];
    NSArray<NSArray<NSString *> *> *specs = @[
        @[@"automatron", @"Automatron (DLCRobot.esm · AppID 435870)"],
        @[@"wasteland_workshop", @"Wasteland Workshop (DLCworkshop01.esm · 435880)"],
        @[@"far_harbor", @"Far Harbor (DLCCoast.esm · AppID 435881)"],
        @[@"contraptions", @"Contraptions Workshop (DLCworkshop02.esm · 480630)"],
        @[@"vault_tec", @"Vault-Tec Workshop (DLCworkshop03.esm · 480631)"],
        @[@"nuka_world", @"Nuka-World (DLCNukaWorld.esm · AppID 490650)"],
        @[@"high_res", @"High Resolution Texture Pack (540810 — Optional)"],
    ];
    NSMutableArray<NSButton *> *cbs = [NSMutableArray array];
    for (NSUInteger i = 0; i < specs.count; i++) {
        NSButton *cb = [NSButton checkboxWithTitle:specs[i][1] target:nil action:nil];
        cb.frame = NSMakeRect(0, (CGFloat)i * 25.0, 360, 20);
        cb.state = self.customDlcFlags[specs[i][0]].boolValue ? NSControlStateValueOn : NSControlStateValueOff;
        [acc addSubview:cb];
        [cbs addObject:cb];
    }
    NSButton *ccBox = [NSButton checkboxWithTitle:@"Auto-enable compatible Creation Club (cc*.esl)" target:nil action:nil];
    ccBox.frame = NSMakeRect(0, 182, 360, 20);
    ccBox.state = self.includeCreationClub ? NSControlStateValueOn : NSControlStateValueOff;
    [acc addSubview:ccBox];

    alert.accessoryView = acc;
    [alert addButtonWithTitle:@"Apply Selection"];
    [alert addButtonWithTitle:@"Base Game Only (None)"];
    [alert addButtonWithTitle:@"Cancel"];

    NSModalResponse resp = [alert runModal];
    if (resp == NSAlertFirstButtonReturn) {
        NSInteger onCount = 0;
        for (NSUInteger i = 0; i < specs.count; i++) {
            BOOL on = (cbs[i].state == NSControlStateValueOn);
            self.customDlcFlags[specs[i][0]] = @(on);
            if (on) onCount++;
        }
        self.includeCreationClub = (ccBox.state == NSControlStateValueOn);
        [self syncAllDlcPopupsToIndex:(onCount == 0 ? 1 : 2)];
    } else if (resp == NSAlertSecondButtonReturn) {
        for (NSArray<NSString *> *sp in specs) self.customDlcFlags[sp[0]] = @NO;
        [self syncAllDlcPopupsToIndex:1];
    }
}

- (void)switchToSourceTab:(F4SourceTab)tab {
    self.localPane.hidden = (tab != F4SourceTabLocal);
    self.steamPane.hidden = (tab != F4SourceTabSteam);
    self.gogPane.hidden = (tab != F4SourceTabGOG);
    self.converterPane.hidden = (tab != F4SourceTabConverter);

    if (tab == F4SourceTabLocal) self.installButton.title = @"Install Game";
    else if (tab == F4SourceTabConverter) self.installButton.title = @"Convert BA2 to v1";
    else self.installButton.title = @"Download & Install";

    [self updateOptionStates];
    [self relayoutAndResizeWindow:YES];
}

- (void)onSourceTabChanged:(id)sender { (void)sender; [self switchToSourceTab:[self activeTab]]; }

- (void)updateOptionStates {
    BOOL isGOG = ([self activeTab] == F4SourceTabGOG);
    if (isGOG) {
        self.optSteamIntegration.state = NSControlStateValueOff;
        self.optSteamIntegration.enabled = NO;
        self.optSteamCloud.state = NSControlStateValueOff;
        self.optSteamCloud.enabled = NO;
    } else {
        self.optSteamIntegration.enabled = !self.isRunning;
        if (!self.userToggledSteam) self.optSteamIntegration.state = NSControlStateValueOn;
        self.optSteamCloud.enabled = !self.isRunning;
    }
    BOOL decompOn = (self.optFullDecomp.state == NSControlStateValueOn);
    self.optDecompAll27k.enabled = (!self.isRunning && decompOn);
    if (!decompOn) self.optDecompAll27k.state = NSControlStateValueOff;
}

- (void)onOptionChanged:(id)sender { (void)sender; [self updateOptionStates]; }

- (void)onSteamIntegrationToggled:(id)sender {
    (void)sender;
    self.userToggledSteam = YES;
    if (self.optSteamIntegration.state == NSControlStateValueOff) {
        self.optSteamCloud.state = NSControlStateValueOff;
    }
}

- (void)onSteamCloudToggled:(id)sender {
    (void)sender;
    if (self.optSteamCloud.state == NSControlStateValueOn) {
        self.optSteamIntegration.state = NSControlStateValueOn;
        self.userToggledSteam = YES;
    }
}

- (void)onOpenGOGLogin:(id)sender {
    (void)sender;
    [[NSWorkspace sharedWorkspace] openURL:[NSURL URLWithString:kMacFO4GOGAuthURL]];
}

#pragma mark - Local Auto-Detect & Converter Actions

- (void)setLocalGamePath:(NSString *)path {
    self.selectedLocalPath = path;
    if (!path.length) return;
    NSInteger dlcCnt = -1;
    NSString *summary = F4DetectFallout4SummaryAtPath(path, &dlcCnt);
    self.dropZone.titleLabel.stringValue = summary.length
        ? [NSString stringWithFormat:@"%@ — %@", summary, path.lastPathComponent]
        : path.lastPathComponent;
    self.dropZone.detailLabel.stringValue = [path stringByAbbreviatingWithTildeInPath];
    if (dlcCnt == 0) {
        [self syncAllDlcPopupsToIndex:1]; // Auto-select Base Game Only when 0 DLCs present!
    }
}

- (void)onBrowseLocal:(id)sender {
    (void)sender;
    NSOpenPanel *panel = [NSOpenPanel openPanel];
    panel.canChooseFiles = YES;
    panel.canChooseDirectories = YES;
    panel.treatsFilePackagesAsDirectories = NO;
    panel.prompt = @"Select";
    panel.message = @"Choose a Fallout 4 folder, existing Fallout 4.app bundle, or GOG setup_fallout_4*.exe.";
    [panel beginSheetModalForWindow:self.window completionHandler:^(NSModalResponse r) {
        if (r == NSModalResponseOK && panel.URL) [self setLocalGamePath:panel.URL.path];
    }];
}

- (void)onRescanLocal:(id)sender { (void)sender; [self scanLocalCopiesAsync]; }

- (void)onDetectedCopyPicked:(id)sender {
    (void)sender;
    NSInteger idx = self.detectedCopiesPopup.indexOfSelectedItem;
    if (idx >= 0 && idx < (NSInteger)self.detectedCopies.count) {
        [self setLocalGamePath:self.detectedCopies[idx][@"path"]];
    }
}

- (void)scanLocalCopiesAsync {
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
        NSFileManager *fm = [NSFileManager defaultManager];
        NSString *home = NSHomeDirectory();
        NSMutableArray<NSString *> *candidates = [NSMutableArray arrayWithArray:@[
            @"/Applications/Fallout 4.app",
            [home stringByAppendingPathComponent:@"Applications/Fallout 4.app"],
            [home stringByAppendingPathComponent:@"Library/Application Support/Steam/steamapps/common/Fallout 4"],
            [home stringByAppendingPathComponent:@"Games/Fallout4_Steam"],
            [home stringByAppendingPathComponent:@"Games/Fallout4_GOG"],
            [home stringByAppendingPathComponent:@"Games/Fallout 4"],
            [home stringByAppendingPathComponent:@"Downloads/Fallout 4"],
            [home stringByAppendingPathComponent:@"Library/Application Support/CrossOver/Bottles/Steam/drive_c/Program Files (x86)/Steam/steamapps/common/Fallout 4"],
        ]];
        for (NSString *sub in @[@"Downloads", @"Games", @"Desktop"]) {
            NSString *dir = [home stringByAppendingPathComponent:sub];
            for (NSString *name in [fm contentsOfDirectoryAtPath:dir error:nil]) {
                NSString *lc = name.lowercaseString;
                if ([lc hasPrefix:@"setup_"] && [lc hasSuffix:@".exe"] &&
                    ([lc containsString:@"fallout_4"] || [lc containsString:@"fallout4"])) {
                    [candidates addObject:[dir stringByAppendingPathComponent:name]];
                }
            }
        }
        NSMutableArray<NSDictionary<NSString *, NSString *> *> *found = [NSMutableArray array];
        NSMutableSet<NSString *> *seen = [NSMutableSet set];
        for (NSString *cand in candidates) {
            NSString *res = cand.stringByResolvingSymlinksInPath;
            if ([seen containsObject:res]) continue;
            NSString *sum = F4DetectFallout4SummaryAtPath(res, NULL);
            if (sum.length) {
                [seen addObject:res];
                [found addObject:@{
                    @"path": res,
                    @"label": [NSString stringWithFormat:@"%@ — %@", sum, [res stringByAbbreviatingWithTildeInPath]],
                }];
            }
        }
        dispatch_async(dispatch_get_main_queue(), ^{
            self.detectedCopies = found;
            [self.detectedCopiesPopup removeAllItems];
            if (found.count == 0) {
                [self.detectedCopiesPopup addItemWithTitle:@"No local Fallout 4 copy detected (drop or browse above)"];
                self.detectedCopiesPopup.enabled = NO;
            } else {
                for (NSDictionary<NSString *, NSString *> *e in found) [self.detectedCopiesPopup addItemWithTitle:e[@"label"]];
                self.detectedCopiesPopup.enabled = !self.isRunning;
                if (!self.selectedLocalPath.length) [self setLocalGamePath:found.firstObject[@"path"]];
            }
        });
    });
}

- (void)setBa2ConvertTarget:(NSString *)path {
    self.selectedBa2Path = path;
    self.ba2DropZone.titleLabel.stringValue = [NSString stringWithFormat:@"Selected: %@", path.lastPathComponent];
    self.ba2DropZone.detailLabel.stringValue = [path stringByAbbreviatingWithTildeInPath];
    self.convStatusLabel.stringValue = @"Click 'Convert BA2 to v1' below to losslessly transcode v7/v8 archives to 1.10.163 v1.";
}

- (void)onBrowseBa2:(id)sender {
    (void)sender;
    NSOpenPanel *panel = [NSOpenPanel openPanel];
    panel.canChooseFiles = YES;
    panel.canChooseDirectories = YES;
    panel.prompt = @"Select";
    panel.message = @"Select a Next-Gen .ba2 archive or a Fallout 4 Data/ directory to batch-convert.";
    [panel beginSheetModalForWindow:self.window completionHandler:^(NSModalResponse r) {
        if (r == NSModalResponseOK && panel.URL) [self setBa2ConvertTarget:panel.URL.path];
    }];
}

- (void)onImportMO2:(id)sender {
    (void)sender;
    NSOpenPanel *panel = [NSOpenPanel openPanel];
    panel.canChooseFiles = NO;
    panel.canChooseDirectories = YES;
    panel.prompt = @"Import Profile";
    panel.message = @"Select a Mod Organizer 2 profile folder containing modlist.txt / plugins.txt.";
    [panel beginSheetModalForWindow:self.window completionHandler:^(NSModalResponse r) {
        if (r != NSModalResponseOK || !panel.URL) return;
        NSString *tool = [self.repoRoot stringByAppendingPathComponent:@"tools/mod_manager.py"];
        NSString *docs = [NSHomeDirectory() stringByAppendingPathComponent:@"Library/Application Support/Fallout4/UserDocuments/My Games/Fallout4"];
        NSString *game = self.selectedLocalPath.length ? self.selectedLocalPath : [NSHomeDirectory() stringByAppendingPathComponent:@"Games/Fallout4_Steam"];
        NSString *out = nil;
        BOOL ok = F4RunTool(@"/usr/bin/python3", @[tool, @"mo2-import", panel.URL.path, @"--game-root", game, @"--user-docs", docs, @"--dlcs", [self effectiveDlcSpec]], &out);
        [self appendLogLine:[NSString stringWithFormat:@"==> MO2 Import (%@):\n%@", panel.URL.lastPathComponent, out ?: @""]];
        self.convStatusLabel.stringValue = ok
            ? [NSString stringWithFormat:@"Imported MO2 profile '%@' (DLC filter: %@) ✓", panel.URL.lastPathComponent, [self effectiveDlcSpec]]
            : @"MO2 import failed — click Show Details for logs.";
        self.convStatusLabel.textColor = ok ? [NSColor systemGreenColor] : [NSColor systemRedColor];
        if (!ok) [self setLogVisible:YES];
    }];
}

- (void)onInspectFOMOD:(id)sender {
    (void)sender;
    NSOpenPanel *panel = [NSOpenPanel openPanel];
    panel.canChooseFiles = NO;
    panel.canChooseDirectories = YES;
    panel.prompt = @"Inspect FOMOD";
    panel.message = @"Select a mod folder containing fomod/ModuleConfig.xml.";
    [panel beginSheetModalForWindow:self.window completionHandler:^(NSModalResponse r) {
        if (r != NSModalResponseOK || !panel.URL) return;
        NSString *tool = [self.repoRoot stringByAppendingPathComponent:@"tools/mod_manager.py"];
        NSString *out = nil;
        BOOL ok = F4RunTool(@"/usr/bin/python3", @[tool, @"fomod-inspect", panel.URL.path], &out);
        [self appendLogLine:[NSString stringWithFormat:@"==> FOMOD Inspect (%@):\n%@", panel.URL.lastPathComponent, out ?: @""]];
        BOOL valid = ok && [out containsString:@"\"valid\": true"];
        self.convStatusLabel.stringValue = valid
            ? [NSString stringWithFormat:@"Valid FOMOD installer in '%@' ✓ (see Show Details)", panel.URL.lastPathComponent]
            : @"No valid fomod/ModuleConfig.xml found in selected folder.";
        self.convStatusLabel.textColor = valid ? [NSColor systemGreenColor] : [NSColor systemOrangeColor];
        [self setLogVisible:YES];
    }];
}

- (void)onChooseDest:(id)sender {
    (void)sender;
    NSOpenPanel *panel = [NSOpenPanel openPanel];
    panel.canChooseFiles = NO;
    panel.canChooseDirectories = YES;
    panel.canCreateDirectories = YES;
    panel.directoryURL = [NSURL fileURLWithPath:self.destDir];
    panel.prompt = @"Choose Folder";
    [panel beginSheetModalForWindow:self.window completionHandler:^(NSModalResponse r) {
        if (r == NSModalResponseOK && panel.URL) {
            self.destDir = panel.URL.path;
            self.destPathField.stringValue = self.destDir;
        }
    }];
}

#pragma mark - Toolchain Check & One-Click Install

- (NSString *)brewExecutablePath {
    NSFileManager *fm = [NSFileManager defaultManager];
    if ([fm isExecutableFileAtPath:@"/opt/homebrew/bin/brew"]) return @"/opt/homebrew/bin/brew";
    if ([fm isExecutableFileAtPath:@"/usr/local/bin/brew"]) return @"/usr/local/bin/brew";
    return nil;
}

- (BOOL)hasCargoInstalled {
    NSFileManager *fm = [NSFileManager defaultManager];
    NSString *homeCargo = [NSHomeDirectory() stringByAppendingPathComponent:@".cargo/bin/cargo"];
    return [fm isExecutableFileAtPath:homeCargo] ||
           [fm isExecutableFileAtPath:@"/opt/homebrew/bin/cargo"] ||
           [fm isExecutableFileAtPath:@"/usr/local/bin/cargo"];
}

- (BOOL)hasExecutableNamed:(NSString *)name {
    NSFileManager *fm = [NSFileManager defaultManager];
    for (NSString *dir in @[@"/opt/homebrew/bin", @"/opt/local/bin", @"/usr/local/bin", @"/usr/bin"]) {
        if ([fm isExecutableFileAtPath:[dir stringByAppendingPathComponent:name]]) return YES;
    }
    return NO;
}

- (BOOL)runQuickCheck:(NSString *)launchPath args:(NSArray<NSString *> *)args {
    NSTask *task = [[NSTask alloc] init];
    task.executableURL = [NSURL fileURLWithPath:launchPath];
    task.arguments = args;
    task.standardOutput = [NSPipe pipe];
    task.standardError = [NSPipe pipe];
    if (![task launchAndReturnError:nil]) return NO;
    [task waitUntilExit];
    return task.terminationStatus == 0;
}

- (void)checkToolchainAsync {
    self.toolsStatusLabel.stringValue = @"Checking Apple Command Line Tools, Rust cargo & Homebrew...";
    self.toolsStatusLabel.textColor = [NSColor secondaryLabelColor];
    self.toolsActionButton.hidden = YES;
    [self layoutControlsForContentSize:self.rootView.bounds.size];

    dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
        BOOL clt = [self runQuickCheck:@"/usr/bin/xcode-select" args:@[@"-p"]] &&
                   [self runQuickCheck:@"/usr/bin/xcrun" args:@[@"--find", @"clang"]];
        BOOL cargo = [self hasCargoInstalled];
        NSString *brew = [self brewExecutablePath];
        BOOL hasBrew = (brew != nil);
        BOOL hasMP = [[NSFileManager defaultManager] isExecutableFileAtPath:@"/opt/local/bin/port"];
        BOOL hasSteamCmd = [self hasExecutableNamed:@"steamcmd"];
        BOOL hasFfmpeg = [self hasExecutableNamed:@"ffmpeg"];

        NSMutableArray<NSString *> *missing = [NSMutableArray array];
        if (!cargo) [missing addObject:@"rust"];
        if (!hasFfmpeg) [missing addObject:@"ffmpeg"];

        dispatch_async(dispatch_get_main_queue(), ^{
            self.hasCLT = clt;
            self.hasCargo = cargo;
            self.hasBrew = hasBrew;
            self.hasMacPorts = hasMP;
            self.missingBrewTools = missing;

            if (!clt) {
                self.toolsStatusLabel.stringValue = @"Missing: Apple Command Line Tools (required for Clang & Python)";
                self.toolsStatusLabel.textColor = [NSColor systemOrangeColor];
                self.toolsActionButton.title = @"Install CLT";
                self.toolsActionButton.hidden = NO;
            } else if (!cargo) {
                self.toolsStatusLabel.stringValue = @"Missing: Rust toolchain (cargo — required for libf4_rust_core)";
                self.toolsStatusLabel.textColor = [NSColor systemOrangeColor];
                self.toolsActionButton.title = hasBrew ? @"Install Rust + Tools" : @"Open rustup.rs…";
                self.toolsActionButton.hidden = NO;
            } else {
                NSString *opt = [NSString stringWithFormat:@"steamcmd %@ · ffmpeg %@",
                                 hasSteamCmd ? @"✓" : @"optional",
                                 hasFfmpeg ? @"✓" : @"optional"];
                self.toolsStatusLabel.stringValue = [NSString stringWithFormat:
                    @"Core toolchain ready (Apple CLT · Rust cargo · Python 3 · %@)", opt];
                self.toolsStatusLabel.textColor = [NSColor systemGreenColor];
                if (!hasSteamCmd && hasBrew) {
                    self.toolsActionButton.title = @"Install steamcmd";
                    self.toolsActionButton.hidden = NO;
                } else {
                    self.toolsActionButton.hidden = YES;
                }
            }
            [self layoutControlsForContentSize:self.rootView.bounds.size];
        });
    });
}

- (void)onRefreshTools:(id)sender { (void)sender; [self checkToolchainAsync]; }

- (void)onToolsAction:(id)sender {
    (void)sender;
    if (self.isRunning) return;
    if (!self.hasCLT) {
        [self runQuickCheck:@"/usr/bin/xcode-select" args:@[@"--install"]];
        NSAlert *a = [[NSAlert alloc] init];
        a.messageText = @"Apple Command Line Tools";
        a.informativeText = @"macOS launched the Command Line Tools installer. Complete it, then click Refresh.";
        [a runModal];
        return;
    }
    NSString *brew = [self brewExecutablePath];
    if (!self.hasCargo && !brew) {
        [[NSWorkspace sharedWorkspace] openURL:[NSURL URLWithString:@"https://rustup.rs"]];
        return;
    }
    if (brew) {
        [self setLogVisible:YES];
        [self clearLog];
        NSArray<NSString *> *args = !self.hasCargo
            ? @[@"install", @"rust", @"ffmpeg"]
            : @[@"install", @"--cask", @"steamcmd"];
        self.statusLabel.stringValue = [NSString stringWithFormat:@"Running Homebrew: brew %@...", [args componentsJoinedByString:@" "]];
        self.progressBar.indeterminate = YES;
        [self.progressBar startAnimation:nil];
        [self startRunnerWithExe:brew args:args workingDirectory:self.repoRoot extraEnv:@{} usePTY:NO isToolInstall:YES];
    }
}

#pragma mark - Executing Conversion / Download / Build Pipeline

- (void)onInstallClicked:(id)sender {
    (void)sender;
    if (self.isRunning) return;

    F4SourceTab tab = [self activeTab];

    if (tab == F4SourceTabConverter) {
        [self runBA2ConverterAction];
        return;
    }

    NSMutableArray<NSString *> *args = [NSMutableArray array];
    NSMutableDictionary<NSString *, NSString *> *env = [NSMutableDictionary dictionary];
    env[@"MACFO4_GUI"] = @"1";
    env[@"MACFO4_DEST_DIR"] = self.destDir;
    env[@"MACFO4_APPS_DIR"] = self.destDir;

    BOOL usePTY = NO;
    NSString *dlcSpec = [self effectiveDlcSpec];
    if ([dlcSpec isEqualToString:@"none"]) {
        [args addObject:@"--base-only"];
    } else {
        [args addObjectsFromArray:@[@"--dlcs", dlcSpec]];
    }
    if (!self.includeCreationClub) [args addObject:@"--no-creation-club"];

    if (tab == F4SourceTabLocal) {
        if (!self.selectedLocalPath.length) {
            NSAlert *a = [[NSAlert alloc] init];
            a.messageText = @"Select Fallout 4 Files";
            a.informativeText = @"Drop a Fallout 4 folder, existing Fallout 4.app, or GOG setup_fallout_4*.exe above (or click Browse).";
            [a runModal];
            return;
        }
    } else if (tab == F4SourceTabSteam) {
        NSString *user = F4TrimmedString(self.steamUserField.stringValue);
        if (!user.length || [user rangeOfCharacterFromSet:[NSCharacterSet whitespaceCharacterSet]].location != NSNotFound) {
            NSAlert *a = [[NSAlert alloc] init];
            a.messageText = @"Enter Steam Username";
            a.informativeText = @"Enter your Steam account login name (without spaces) before starting the download.";
            [a runModal];
            return;
        }
        NSString *lang = self.steamLangPopup.selectedItem.representedObject ?: @"en";
        [args addObjectsFromArray:@[@"--download-steam", @"--lang", lang]];
        env[@"MACFO4_STEAM_USER"] = user;
        usePTY = YES;
    } else if (tab == F4SourceTabGOG) {
        NSString *authURL = F4TrimmedString(self.gogAuthURLField.stringValue);
        if (!authURL.length) {
            NSAlert *a = [[NSAlert alloc] init];
            a.messageText = @"Paste GOG Login URL";
            a.informativeText = @"Click 'Open GOG Login in Browser', sign in to GOG, and paste the resulting on_login_success URL.";
            [a runModal];
            return;
        }
        NSString *lang = self.gogLangPopup.selectedItem.representedObject ?: @"en";
        [args addObjectsFromArray:@[@"--download-gog", @"--lang", lang]];
        env[@"MACFO4_GOG_AUTH_URL"] = authURL;
    }

    if (self.optNextGenBA2.state == NSControlStateValueOff) [args addObject:@"--no-nextgen-transcode"];
    if (self.optFullDecomp.state == NSControlStateValueOff) [args addObject:@"--skip-decomp"];
    else if (self.optDecompAll27k.state == NSControlStateValueOn) [args addObject:@"--decomp-full"];
    if (self.optDMG.state == NSControlStateValueOn) [args addObject:@"--dmg"];
    if (self.optKeepCache.state == NSControlStateValueOn) [args addObject:@"--keep-cache"];
    if (self.optMetalFX.state == NSControlStateValueOff) env[@"MACFO4_DISABLE_METALFX"] = @"1";

    if (tab != F4SourceTabGOG) {
        if (self.optSteamIntegration.state == NSControlStateValueOff) [args addObject:@"--no-steam"];
        else if (self.optSteamCloud.enabled && self.optSteamCloud.state == NSControlStateValueOn) [args addObject:@"--steam-cloud"];
    } else {
        [args addObject:@"--no-steam"];
    }
    if (tab == F4SourceTabLocal && self.selectedLocalPath.length) {
        [args addObject:self.selectedLocalPath];
    }

    [self clearLog];
    self.completedOutputPath = nil;
    self.lastErrorMessage = nil;
    self.inDownloadPhase = NO;
    self.currentStep = 0;
    self.totalSteps = 7;
    self.revealButton.hidden = YES;
    self.openGameButton.hidden = YES;
    self.syncCancelled = NO;
    self.activeTaskIsToolInstall = NO;
    [self.lineBuffer setString:@""];
    [self setControlsRunning:YES usePTY:usePTY];

    if (![self shouldAutoUpdateRepo]) {
        NSString *scriptPath = [self.repoRoot stringByAppendingPathComponent:@"quick-install.sh"];
        NSMutableArray<NSString *> *fullArgs = [NSMutableArray arrayWithObject:scriptPath];
        [fullArgs addObjectsFromArray:args];
        self.progressBar.indeterminate = NO;
        self.progressBar.doubleValue = 2.0;
        self.statusLabel.stringValue = @"Starting MacFO4 installer...";
        [self startRunnerWithExe:@"/bin/bash" args:fullArgs workingDirectory:self.repoRoot extraEnv:env usePTY:usePTY isToolInstall:NO];
        return;
    }

    self.progressBar.indeterminate = YES;
    [self.progressBar startAnimation:nil];
    self.statusLabel.stringValue = @"Checking for latest MacFO4 on GitHub...";

    NSArray<NSString *> *flagArgs = [args copy];
    NSDictionary<NSString *, NSString *> *runEnv = [env copy];
    __weak typeof(self) weakSelf = self;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        NSString *commitSHA = nil;
        NSString *effectiveRoot = [weakSelf syncLatestRepoToCacheWithLog:^(NSString *line) {
            dispatch_async(dispatch_get_main_queue(), ^{ [weakSelf appendLogLine:line]; });
        } commitOut:&commitSHA];

        dispatch_async(dispatch_get_main_queue(), ^{
            __strong typeof(weakSelf) s = weakSelf;
            if (!s) return;
            if (s.syncCancelled || !effectiveRoot.length) { [s finishProcessWithStatus:0 cancelled:YES]; return; }
            NSString *scriptPath = [effectiveRoot stringByAppendingPathComponent:@"quick-install.sh"];
            if (![[NSFileManager defaultManager] isExecutableFileAtPath:scriptPath]) {
                [s appendLogLine:[NSString stringWithFormat:@"Missing quick-install.sh at %@", scriptPath]];
                [s finishProcessWithStatus:1 cancelled:NO];
                return;
            }
            if (commitSHA.length) [s appendLogLine:[NSString stringWithFormat:@"==> Using MacFO4 main @ %@", commitSHA]];
            NSMutableArray<NSString *> *fullArgs = [NSMutableArray arrayWithObject:scriptPath];
            [fullArgs addObjectsFromArray:flagArgs];
            [s.progressBar stopAnimation:nil];
            s.progressBar.indeterminate = NO;
            s.progressBar.doubleValue = 2.0;
            s.statusLabel.stringValue = commitSHA.length
                ? [NSString stringWithFormat:@"Starting MacFO4 (%@)...", commitSHA]
                : @"Starting MacFO4 installer...";
            [s startRunnerWithExe:@"/bin/bash" args:fullArgs workingDirectory:effectiveRoot extraEnv:runEnv usePTY:usePTY isToolInstall:NO];
        });
    });
}

- (void)runBA2ConverterAction {
    if (!self.selectedBa2Path.length) {
        NSAlert *a = [[NSAlert alloc] init];
        a.messageText = @"Select a .ba2 Archive or Data/ Folder";
        a.informativeText = @"Drop a Next-Gen BA2 v7/v8 file or Fallout 4 Data/ directory into the box above first.";
        [a runModal];
        return;
    }
    BOOL isDir = NO;
    [[NSFileManager defaultManager] fileExistsAtPath:self.selectedBa2Path isDirectory:&isDir];

    NSString *dstPath = nil;
    if (isDir) {
        NSOpenPanel *op = [NSOpenPanel openPanel];
        op.canChooseFiles = NO;
        op.canChooseDirectories = YES;
        op.canCreateDirectories = YES;
        op.prompt = @"Choose Output Folder";
        if ([op runModal] != NSModalResponseOK || !op.URL) return;
        dstPath = op.URL.path;
    } else {
        NSSavePanel *sp = [NSSavePanel savePanel];
        sp.title = @"Save Fallout 4 1.10.163 Compatible BA2 (v1)";
        sp.nameFieldStringValue = [[[self.selectedBa2Path lastPathComponent] stringByDeletingPathExtension] stringByAppendingString:@"_v1.ba2"];
        if ([sp runModal] != NSModalResponseOK || !sp.URL) return;
        dstPath = sp.URL.path;
    }

    NSString *toolsDir = [self.repoRoot stringByAppendingPathComponent:@"tools"];
    NSString *pyCode = isDir
        ? @"import sys; sys.path.insert(0, sys.argv[1]); from pathlib import Path; import dlc_manager; "
           "src=Path(sys.argv[2]); dst=Path(sys.argv[3]); dst.mkdir(parents=True, exist_ok=True); "
           "files=sorted(src.glob('*.ba2')); n=0; "
           "for i,p in enumerate(files,1): "
           "  ok=dlc_manager.transcode_ba2_v7_to_v1(p, dst/p.name); "
           "  n+=1 if ok else 0; "
           "  print(f'@@DL_PROGRESS {int(i*100/max(1,len(files)))} Checked {p.name} ({n} converted)', flush=True)\n"
           "print(f'@@DONE {dst}', flush=True)"
        : @"import sys; sys.path.insert(0, sys.argv[1]); from pathlib import Path; import dlc_manager; "
           "ok=dlc_manager.transcode_ba2_v7_to_v1(Path(sys.argv[2]), Path(sys.argv[3])); "
           "print('@@DL_PROGRESS 100 Converted to BA2 v1' if ok else '@@ERROR Archive is already BA2 v1 or invalid', flush=True); "
           "print(f'@@DONE {sys.argv[3]}' if ok else '', flush=True); sys.exit(0 if ok else 1)";

    [self clearLog];
    self.completedOutputPath = nil;
    self.lastErrorMessage = nil;
    self.currentStep = 1;
    self.totalSteps = 1;
    self.statusLabel.stringValue = @"Converting Next-Gen BA2 v7/v8 → 1.10.163 v1...";
    [self startRunnerWithExe:@"/usr/bin/python3"
                        args:@[@"-c", pyCode, toolsDir, self.selectedBa2Path, dstPath]
            workingDirectory:self.repoRoot
                    extraEnv:@{@"MACFO4_GUI": @"1"}
                      usePTY:NO
               isToolInstall:NO];
}

- (void)startRunnerWithExe:(NSString *)exe args:(NSArray<NSString *> *)args
          workingDirectory:(NSString *)cwd extraEnv:(NSDictionary<NSString *, NSString *> *)env
                    usePTY:(BOOL)usePTY isToolInstall:(BOOL)isToolInstall {
    self.activeTaskIsToolInstall = isToolInstall;
    [self.lineBuffer setString:@""];
    [self setControlsRunning:YES usePTY:usePTY];
    NSError *err = nil;
    if (![self.runner launchExecutable:exe arguments:args workingDirectory:cwd extraEnvironment:env usePTY:usePTY error:&err]) {
        [self appendLogLine:[NSString stringWithFormat:@"Failed to launch process: %@", err.localizedDescription]];
        [self finishProcessWithStatus:1 cancelled:NO];
    }
}

- (void)setControlsRunning:(BOOL)running usePTY:(BOOL)usePTY {
    self.isRunning = running;
    self.installButton.enabled = !running && !self.isUpdatingSelf;
    self.stopButton.enabled = running;
    self.sourceTabs.enabled = !running;
    self.browseButton.enabled = !running;
    self.rescanButton.enabled = !running;
    self.detectedCopiesPopup.enabled = (!running && self.detectedCopies.count > 0);
    self.localDlcModePopup.enabled = !running;
    self.localCustomDlcBtn.enabled = !running;
    self.steamDlcModePopup.enabled = !running;
    self.steamCustomDlcBtn.enabled = !running;
    self.steamLangPopup.enabled = !running;
    self.steamUserField.enabled = !running;
    self.gogDlcModePopup.enabled = !running;
    self.gogCustomDlcBtn.enabled = !running;
    self.gogLangPopup.enabled = !running;
    self.gogOpenBrowserButton.enabled = !running;
    self.gogAuthURLField.enabled = !running;
    self.convBrowseBa2Btn.enabled = !running;
    self.convImportMo2Btn.enabled = !running;
    self.convInspectFomodBtn.enabled = !running;
    self.destChooseButton.enabled = !running;
    self.toolsActionButton.enabled = !running;
    self.toolsRefreshButton.enabled = !running;
    self.optMetal3.enabled = !running;
    self.optMetalFX.enabled = !running;
    self.optNextGenBA2.enabled = !running;
    self.optDMG.enabled = !running;
    self.optFullDecomp.enabled = !running;
    self.optDecompAll27k.enabled = !running;
    self.optKeepCache.enabled = !running;
    if (!running) [self updateOptionStates];
    else { self.optSteamIntegration.enabled = NO; self.optSteamCloud.enabled = NO; }

    self.ptyVisible = (running && usePTY);
    if (running) {
        self.runStartDate = [NSDate date];
        self.currentDetailText = @"";
        self.progressPctLabel.stringValue = @"";
        [self.activitySpinner startAnimation:nil];
        [self startElapsedTimer];
        [self refreshDownloadDetailLabel];
    } else {
        [self stopElapsedTimer];
        [self.activitySpinner stopAnimation:nil];
    }
    if (self.ptyVisible) {
        self.ptyPromptLabel.stringValue = @"Enter Steam password or Steam Guard code when SteamCMD prompts (never logged):";
        self.ptySecureField.stringValue = @"";
        self.ptyPlainField.stringValue = @"";
    }
    [self relayoutAndResizeWindow:YES];
}

- (void)startElapsedTimer {
    [self stopElapsedTimer];
    __weak typeof(self) weakSelf = self;
    self.elapsedTimer = [NSTimer scheduledTimerWithTimeInterval:1.0 repeats:YES block:^(NSTimer * _Nonnull t) {
        (void)t;
        __strong typeof(weakSelf) s = weakSelf;
        if (!s || !s.isRunning) return;
        [s refreshDownloadDetailLabel];
    }];
}

- (void)stopElapsedTimer {
    [self.elapsedTimer invalidate];
    self.elapsedTimer = nil;
}

- (void)refreshDownloadDetailLabel {
    if (!self.isRunning) return;
    NSTimeInterval elapsed = self.runStartDate ? [[NSDate date] timeIntervalSinceDate:self.runStartDate] : 0.0;
    NSString *elStr = [NSString stringWithFormat:@"Elapsed %@", F4FormatElapsed(elapsed)];
    if (self.currentDetailText.length > 0) {
        self.downloadDetailLabel.stringValue = [NSString stringWithFormat:@"%@  •  %@", self.currentDetailText, elStr];
    } else {
        self.downloadDetailLabel.stringValue = [NSString stringWithFormat:@"Working…  •  %@", elStr];
    }
}

#pragma mark - MacBeth-Style Output Telemetry Parser

- (void)handleOutputChunk:(NSString *)rawChunk {
    NSString *clean = F4StripANSI(rawChunk);
    clean = [clean stringByReplacingOccurrencesOfString:@"\r\n" withString:@"\n"];
    clean = [clean stringByReplacingOccurrencesOfString:@"\r" withString:@"\n"];
    [self.lineBuffer appendString:clean];

    if (self.runner.hasInteractiveInput) {
        NSString *lowerBuf = self.lineBuffer.lowercaseString;
        if ([lowerBuf containsString:@"password:"]) {
            self.ptyPromptLabel.stringValue = @"SteamCMD is asking for your Steam password (or approve in Steam Mobile App):";
            [self focusPTYField];
        } else if ([lowerBuf containsString:@"steam guard"] || [lowerBuf containsString:@"two-factor"] ||
                   [lowerBuf containsString:@"auth code"]) {
            self.ptyPromptLabel.stringValue = @"SteamCMD is asking for your Steam Guard / 2FA code:";
            [self focusPTYField];
        }
    }

    NSRange nl = [self.lineBuffer rangeOfString:@"\n"];
    while (nl.location != NSNotFound) {
        NSString *line = [self.lineBuffer substringToIndex:nl.location];
        [self.lineBuffer deleteCharactersInRange:NSMakeRange(0, nl.location + 1)];
        [self processLine:line];
        nl = [self.lineBuffer rangeOfString:@"\n"];
    }
}

- (void)processLine:(NSString *)line {
    if ([line hasPrefix:@"@@STEP "]) {
        NSString *rest = [line substringFromIndex:7];
        NSRange sp = [rest rangeOfString:@" "];
        if (sp.location != NSNotFound) {
            NSArray<NSString *> *parts = [[rest substringToIndex:sp.location] componentsSeparatedByString:@"/"];
            NSString *msg = [rest substringFromIndex:sp.location + 1];
            if (parts.count == 2) {
                self.currentStep = parts[0].integerValue;
                self.totalSteps = MAX(1, parts[1].integerValue);
                double basePct = ((double)(self.currentStep - 1) / (double)self.totalSteps) * 100.0;
                [self.progressBar stopAnimation:nil];
                self.progressBar.indeterminate = NO;
                if (self.inDownloadPhase) {
                    self.inDownloadPhase = NO;
                    self.progressBar.doubleValue = basePct;
                    if (self.ptyVisible) {
                        self.ptyVisible = NO;
                        self.ptySecureField.stringValue = @"";
                        self.ptyPlainField.stringValue = @"";
                        [self relayoutAndResizeWindow:YES];
                    }
                } else {
                    self.progressBar.doubleValue = MAX(self.progressBar.doubleValue, basePct);
                }
                self.currentDetailText = msg;
                self.progressPctLabel.stringValue = [NSString stringWithFormat:@"%.0f%%", self.progressBar.doubleValue];
                self.statusLabel.stringValue = [NSString stringWithFormat:@"Step %ld/%ld — %@",
                                                (long)self.currentStep, (long)self.totalSteps, msg];
                [self refreshDownloadDetailLabel];
            }
        }
        return;
    }
    if ([line hasPrefix:@"@@DL_DETAIL "]) {
        self.currentDetailText = [line substringFromIndex:12];
        [self refreshDownloadDetailLabel];
        return;
    }
    if ([line hasPrefix:@"@@DL_PROGRESS "]) {
        NSString *rest = [line substringFromIndex:14];
        NSRange sp = [rest rangeOfString:@" "];
        double pct = -1.0;
        NSString *msg = rest;
        if (sp.location != NSNotFound) {
            pct = [[rest substringToIndex:sp.location] doubleValue];
            msg = [rest substringFromIndex:sp.location + 1];
        }
        self.inDownloadPhase = YES;
        if (pct < 0.0) {
            self.progressBar.indeterminate = YES;
            [self.progressBar startAnimation:nil];
            self.progressPctLabel.stringValue = @"…";
            self.statusLabel.stringValue = (self.currentStep > 0)
                ? [NSString stringWithFormat:@"Step %ld/%ld — %@", (long)self.currentStep, (long)self.totalSteps, msg] : msg;
        } else {
            if (self.ptyVisible) {
                self.ptyVisible = NO;
                self.ptySecureField.stringValue = @"";
                self.ptyPlainField.stringValue = @"";
                [self relayoutAndResizeWindow:YES];
            }
            [self.progressBar stopAnimation:nil];
            self.progressBar.indeterminate = NO;
            double clamped = MIN(100.0, MAX(0.0, pct));
            self.progressBar.doubleValue = clamped;
            self.progressPctLabel.stringValue = (clamped > 0.0 && clamped < 100.0)
                ? [NSString stringWithFormat:@"%.1f%%", clamped]
                : [NSString stringWithFormat:@"%.0f%%", clamped];
            self.statusLabel.stringValue = (self.currentStep > 0)
                ? [NSString stringWithFormat:@"Step %ld/%ld — %@", (long)self.currentStep, (long)self.totalSteps, msg]
                : msg;
        }
        [self refreshDownloadDetailLabel];
        return;
    }
    if ([line hasPrefix:@"@@PROMPT "]) {
        NSString *rest = [line substringFromIndex:9];
        NSRange sp = [rest rangeOfString:@" "];
        if (sp.location != NSNotFound) {
            NSString *kind = [rest substringToIndex:sp.location];
            NSString *msg = [rest substringFromIndex:sp.location + 1];
            if (!self.ptyVisible) { self.ptyVisible = YES; [self relayoutAndResizeWindow:YES]; }
            self.ptyPromptLabel.stringValue = msg;
            if ([kind isEqualToString:@"password"] || [kind isEqualToString:@"steamguard"]) [self focusPTYField];
        }
        return;
    }
    if ([line hasPrefix:@"@@PROGRESS "]) {
        double subPct = [[line substringFromIndex:11] doubleValue];
        if (self.currentStep > 0 && self.totalSteps > 0) {
            double stepStart = ((double)(self.currentStep - 1) / (double)self.totalSteps) * 100.0;
            double stepSpan = (1.0 / (double)self.totalSteps) * 100.0;
            self.progressBar.indeterminate = NO;
            self.progressBar.doubleValue = stepStart + (subPct / 100.0) * stepSpan;
            self.progressPctLabel.stringValue = [NSString stringWithFormat:@"%.0f%%", self.progressBar.doubleValue];
            self.statusLabel.stringValue = [NSString stringWithFormat:@"Step %ld/%ld — Compiling native ARM64 engine & game code",
                                            (long)self.currentStep, (long)self.totalSteps];
            self.currentDetailText = [NSString stringWithFormat:@"f4_decomp compilation %.0f%% complete", subPct];
            [self refreshDownloadDetailLabel];
        }
        return;
    }
    if ([line hasPrefix:@"@@ERROR "]) { self.lastErrorMessage = [line substringFromIndex:8]; return; }
    if ([line hasPrefix:@"@@DONE "])  { self.completedOutputPath = [line substringFromIndex:7]; return; }
    [self appendLogLine:line];
}

- (void)finishProcessWithStatus:(int)exitCode cancelled:(BOOL)cancelled {
    if (self.lineBuffer.length > 0) {
        [self processLine:[self.lineBuffer copy]];
        [self.lineBuffer setString:@""];
    }
    [self.progressBar stopAnimation:nil];
    self.progressBar.indeterminate = NO;
    [self setControlsRunning:NO usePTY:NO];

    if (self.activeTaskIsToolInstall) {
        self.progressBar.doubleValue = (exitCode == 0) ? 100.0 : 0.0;
        self.progressPctLabel.stringValue = (exitCode == 0) ? @"100%" : @"";
        self.downloadDetailLabel.stringValue = (exitCode == 0) ? @"Toolchain ready." : (cancelled ? @"Cancelled." : @"Tool install failed.");
        self.statusLabel.stringValue = (exitCode == 0) ? @"Homebrew tools installed successfully."
            : (cancelled ? @"Tool installation cancelled." : [NSString stringWithFormat:@"Tool install failed (exit %d).", exitCode]);
        [self checkToolchainAsync];
        return;
    }
    if (cancelled) {
        self.statusLabel.stringValue = @"Installation stopped by user.";
        self.progressPctLabel.stringValue = @"";
        self.downloadDetailLabel.stringValue = @"Cancelled.";
        self.progressBar.doubleValue = 0.0;
        return;
    }
    if (exitCode == 0) {
        self.progressBar.doubleValue = 100.0;
        self.progressPctLabel.stringValue = @"100%";
        NSTimeInterval totalSecs = self.runStartDate ? [[NSDate date] timeIntervalSinceDate:self.runStartDate] : 0.0;
        self.downloadDetailLabel.stringValue = [NSString stringWithFormat:@"Finished in %@", F4FormatElapsed(totalSecs)];
        if (self.completedOutputPath.length) {
            self.statusLabel.stringValue = [NSString stringWithFormat:@"Done! %@ is ready.", self.completedOutputPath.lastPathComponent];
            self.revealButton.hidden = NO;
            self.openGameButton.hidden = ![self.completedOutputPath hasSuffix:@".app"];
            [self layoutControlsForContentSize:self.rootView.bounds.size];
        } else {
            self.statusLabel.stringValue = @"Done!";
        }
        [self checkToolchainAsync];
    } else {
        NSString *msg = self.lastErrorMessage.length ? self.lastErrorMessage
            : [NSString stringWithFormat:@"Installer failed with exit code %d. Click Show Details for logs.", exitCode];
        self.statusLabel.stringValue = [NSString stringWithFormat:@"Error: %@", msg];
        self.progressPctLabel.stringValue = @"";
        self.downloadDetailLabel.stringValue = @"Failed — check Details log below.";
        [self setLogVisible:YES];
    }
}

#pragma mark - PTY Input & Stop

- (void)focusPTYField {
    NSView *field = (self.ptyShowToggle.state == NSControlStateValueOn) ? self.ptyPlainField : self.ptySecureField;
    [self.window makeFirstResponder:field];
}

- (void)onTogglePTYShow:(id)sender {
    (void)sender;
    BOOL show = (self.ptyShowToggle.state == NSControlStateValueOn);
    if (show) { self.ptyPlainField.stringValue = self.ptySecureField.stringValue; self.ptySecureField.hidden = YES; self.ptyPlainField.hidden = NO; }
    else      { self.ptySecureField.stringValue = self.ptyPlainField.stringValue; self.ptyPlainField.hidden = YES; self.ptySecureField.hidden = NO; }
    [self focusPTYField];
}

- (void)onSendPTYInput:(id)sender {
    (void)sender;
    if (!self.runner.hasInteractiveInput) return;
    BOOL show = (self.ptyShowToggle.state == NSControlStateValueOn);
    NSString *text = show ? self.ptyPlainField.stringValue : self.ptySecureField.stringValue;
    self.ptySecureField.stringValue = @"";
    self.ptyPlainField.stringValue = @"";
    [self.runner sendInputLine:text];
}

- (void)onStopClicked:(id)sender {
    (void)sender;
    [self appendLogLine:@"\n==> Stopping active process..."];
    self.syncCancelled = YES;
    [self.activeSyncTask terminate];
    [self.runner stop];
}

#pragma mark - Self-Update (SHA-256 Verified DMG Swap)

- (void)onCheckForUpdates:(id)sender { (void)sender; [self checkForInstallerUpdateUserInitiated:YES]; }

- (void)checkForInstallerUpdateUserInitiated:(BOOL)userInitiated {
    if (self.isUpdatingSelf) return;
    NSString *localFull = F4LocalCommitSHA();
    NSString *localShort = F4LocalShortSHA();
    if (!localShort.length) localShort = localFull.length ? localFull : @"dev";
    BOOL skip = [F4EnvValue(@"MACFO4_NO_SELF_UPDATE") isEqualToString:@"1"];
    if (!userInitiated && (skip || !localFull.length || [localFull isEqualToString:@"dev"])) return;

    NSString *manifestString = F4UpdateManifestURLString();
    if (!manifestString.length) {
        if (userInitiated) [self showUpdateError:@"Untrusted update manifest URL." allowReleases:NO];
        return;
    }
    if (userInitiated) self.statusLabel.stringValue = @"Checking for MacFO4 Installer updates...";

    __weak typeof(self) weakSelf = self;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
        NSString *err = nil;
        NSDictionary *manifest = F4FetchManifestSync(manifestString, &err);
        dispatch_async(dispatch_get_main_queue(), ^{
            __strong typeof(weakSelf) s = weakSelf;
            if (!s) return;
            [s handleUpdateManifest:manifest error:err userInitiated:userInitiated localFull:localFull localShort:localShort];
        });
    });
}

- (void)handleUpdateManifest:(NSDictionary *)manifest error:(NSString *)failure
               userInitiated:(BOOL)userInitiated localFull:(NSString *)localFull localShort:(NSString *)localShort {
    if (!userInitiated && (self.isRunning || self.isUpdatingSelf)) return;
    if (!manifest) {
        if (userInitiated) {
            self.statusLabel.stringValue = @"Ready.";
            [self showUpdateError:[NSString stringWithFormat:@"Could not check for updates.\n\n%@", failure ?: @"Unknown error."] allowReleases:YES];
        }
        return;
    }
    if (!F4ManifestIndicatesUpdate(manifest, localFull, localShort)) {
        if (userInitiated) {
            self.statusLabel.stringValue = @"Ready.";
            NSAlert *a = [[NSAlert alloc] init];
            a.messageText = @"You're Up to Date";
            a.informativeText = [NSString stringWithFormat:@"MacFO4 Installer %@ is the latest version.", localShort];
            [a runModal];
        }
        return;
    }
    NSString *remoteShort = F4ManifestRemoteShortSHA(manifest);
    NSString *dmgURL = F4TrimmedString(manifest[@"dmg_url"]);
    NSString *dmgSHA = F4TrimmedString(manifest[@"dmg_sha256"]).lowercaseString;
    self.statusLabel.stringValue = @"Ready.";
    if (!F4AllowedUpdateURL(dmgURL) || !F4IsHexString(dmgSHA, 64)) {
        [self showUpdateError:@"Update manifest failed URL/SHA-256 trust validation." allowReleases:YES];
        return;
    }
    NSAlert *a = [[NSAlert alloc] init];
    a.messageText = @"MacFO4 Installer Update Available";
    a.informativeText = [NSString stringWithFormat:@"Installed build: %@\nAvailable build: %@\n\nDownload and install now?", localShort, remoteShort];
    [a addButtonWithTitle:@"Update & Relaunch"];
    [a addButtonWithTitle:@"Later"];
    if ([a runModal] != NSAlertFirstButtonReturn) return;

    self.isUpdatingSelf = YES;
    self.selfUpdateTargetPath = F4UpdateTargetAppPath();
    [self setControlsRunning:YES usePTY:NO];
    self.stopButton.enabled = NO;
    [self setLogVisible:YES];
    self.statusLabel.stringValue = @"Downloading MacFO4 Installer update...";
    NSString *dmgPath = [NSTemporaryDirectory() stringByAppendingPathComponent:
        [NSString stringWithFormat:@"MacFO4-Installer-%@.dmg", NSUUID.UUID.UUIDString]];
    F4UpdateDownloader *dl = [[F4UpdateDownloader alloc] init];
    self.updateDownloader = dl;
    __weak typeof(self) weakSelf = self;
    dl.progressBlock = ^(double f, int64_t written, int64_t total) {
        dispatch_async(dispatch_get_main_queue(), ^{
            __strong typeof(weakSelf) s = weakSelf;
            if (!s || !s.isUpdatingSelf) return;
            s.progressBar.indeterminate = (f < 0);
            if (f >= 0) {
                double pct = MIN(100.0, f * 100.0);
                s.progressBar.doubleValue = pct;
                s.progressPctLabel.stringValue = [NSString stringWithFormat:@"%.1f%%", pct];
            }
            NSTimeInterval el = s.runStartDate ? MAX(0.25, [[NSDate date] timeIntervalSinceDate:s.runStartDate]) : 1.0;
            int64_t bps = (int64_t)((double)written / el);
            if (total > 0) {
                s.currentDetailText = [NSString stringWithFormat:@"%@ / %@  •  %@/s",
                                       F4FormatBytes(written), F4FormatBytes(total), F4FormatBytes(bps)];
            } else {
                s.currentDetailText = [NSString stringWithFormat:@"%@ downloaded  •  %@/s",
                                       F4FormatBytes(written), F4FormatBytes(bps)];
            }
            [s refreshDownloadDetailLabel];
        });
    };
    dl.completionBlock = ^(NSString *path, NSString *errMsg) {
        dispatch_async(dispatch_get_main_queue(), ^{
            __strong typeof(weakSelf) s = weakSelf;
            if (!s) return;
            s.updateDownloader = nil;
            if (errMsg.length || !path.length) { [s failSelfUpdate:errMsg ?: @"Download failed" dmgPath:nil]; return; }
            dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
                NSString *instErr = nil;
                BOOL ok = F4InstallUpdatedAppFromDMG(path, dmgSHA, s.selfUpdateTargetPath, &instErr);
                [[NSFileManager defaultManager] removeItemAtPath:path error:nil];
                dispatch_async(dispatch_get_main_queue(), ^{
                    if (!ok) { [s failSelfUpdate:instErr ?: @"Install failed" dmgPath:path]; return; }
                    s.isRunning = NO; s.isUpdatingSelf = NO;
                    F4SpawnRelaunchHelper(s.selfUpdateTargetPath);
                    [NSApp terminate:nil];
                });
            });
        });
    };
    NSString *se = nil;
    if (![dl startWithURL:[NSURL URLWithString:dmgURL] destinationPath:dmgPath error:&se]) {
        self.updateDownloader = nil;
        [self failSelfUpdate:se ?: @"Could not start download." dmgPath:nil];
    }
}

- (void)failSelfUpdate:(NSString *)msg dmgPath:(NSString *)dmgPath {
    if (dmgPath.length) [[NSFileManager defaultManager] removeItemAtPath:dmgPath error:nil];
    self.isUpdatingSelf = NO;
    self.statusLabel.stringValue = @"Ready.";
    [self setControlsRunning:NO usePTY:NO];
    [self appendLogLine:[NSString stringWithFormat:@"warning: self-update failed: %@", msg]];
    [self showUpdateError:msg allowReleases:YES];
}

- (void)showUpdateError:(NSString *)msg allowReleases:(BOOL)allowReleases {
    NSAlert *a = [[NSAlert alloc] init];
    a.messageText = @"Update Check";
    a.informativeText = msg;
    [a addButtonWithTitle:@"OK"];
    if (allowReleases) {
        [a addButtonWithTitle:@"Open Releases Page"];
        if ([a runModal] == NSAlertSecondButtonReturn) {
            [[NSWorkspace sharedWorkspace] openURL:[NSURL URLWithString:kMacFO4ReleasesURL]];
        }
    } else {
        [a runModal];
    }
}

#pragma mark - Log & Post-Install Actions

- (void)clearLog { self.logTextView.string = @""; }

- (void)appendLogLine:(NSString *)line {
    NSDictionary *attrs = @{
        NSFontAttributeName: [NSFont monospacedSystemFontOfSize:11 weight:NSFontWeightRegular],
        NSForegroundColorAttributeName: [NSColor labelColor],
    };
    NSAttributedString *as = [[NSAttributedString alloc] initWithString:[line stringByAppendingString:@"\n"] attributes:attrs];
    [self.logTextView.textStorage appendAttributedString:as];
    [self.logTextView scrollRangeToVisible:NSMakeRange(self.logTextView.string.length, 0)];
}

- (void)setLogVisible:(BOOL)visible {
    if (_logVisible == visible) return;
    _logVisible = visible;
    self.detailsToggleButton.title = visible ? @"Hide Details" : @"Show Details";
    [self relayoutAndResizeWindow:YES];
}

- (void)onToggleDetails:(id)sender { (void)sender; [self setLogVisible:!self.logVisible]; }

- (void)onRevealOutput:(id)sender {
    (void)sender;
    if (!self.completedOutputPath.length) return;
    [[NSWorkspace sharedWorkspace] activateFileViewerSelectingURLs:@[[NSURL fileURLWithPath:self.completedOutputPath]]];
}

- (void)onOpenOutput:(id)sender {
    (void)sender;
    if (!self.completedOutputPath.length) return;
    [[NSWorkspace sharedWorkspace] openApplicationAtURL:[NSURL fileURLWithPath:self.completedOutputPath]
                                          configuration:[NSWorkspaceOpenConfiguration configuration]
                                      completionHandler:nil];
}

@end

#pragma mark - Headless Self-Update Self Test (identical to MacBeth)

static int F4RunSelfUpdateSelfTest(void) {
    @autoreleasepool {
        NSString *targetPath = F4EnvValue(@"MACFO4_UPDATE_TEST_TARGET");
        if (!targetPath.length) {
            fprintf(stderr, "error: MACFO4_UPDATE_TEST_TARGET is required\n");
            return 1;
        }
        NSString *manifestString = F4UpdateManifestURLString();
        if (!manifestString.length) {
            fprintf(stderr, "error: untrusted or invalid update manifest URL\n");
            return 1;
        }
        NSString *envLocal = F4EnvValue(@"MACFO4_UPDATE_TEST_LOCAL_COMMIT");
        NSString *localCommit = envLocal.length ? envLocal : F4LocalCommitSHA();
        NSString *localShort = envLocal.length
            ? (envLocal.length >= 7 ? [envLocal substringToIndex:7] : envLocal)
            : F4LocalShortSHA();
        if (!localShort.length) localShort = localCommit.length ? localCommit : @"dev";

        printf("manifest: %s\nlocal_commit: %s\ntarget: %s\n",
               manifestString.UTF8String, localCommit.UTF8String, targetPath.UTF8String);

        NSString *fetchErr = nil;
        NSDictionary *manifest = F4FetchManifestSync(manifestString, &fetchErr);
        if (!manifest) {
            fprintf(stderr, "error: manifest fetch failed: %s\n", (fetchErr ?: @"unknown").UTF8String);
            return 1;
        }
        if (!F4ManifestIndicatesUpdate(manifest, localCommit, localShort)) {
            printf("status: up-to-date\n");
            return 2;
        }
        NSString *dmgURL = F4TrimmedString(manifest[@"dmg_url"]);
        NSString *dmgSHA = F4TrimmedString(manifest[@"dmg_sha256"]).lowercaseString;
        if (!F4AllowedUpdateURL(dmgURL) || !F4IsHexString(dmgSHA, 64)) {
            fprintf(stderr, "error: manifest dmg_url or dmg_sha256 failed validation\n");
            return 1;
        }
        NSString *dmgPath = [NSTemporaryDirectory() stringByAppendingPathComponent:
            [NSString stringWithFormat:@"macfo4-self-update-test-%@.dmg", NSUUID.UUID.UUIDString]];
        NSString *dlErr = nil;
        if (!F4DownloadFileSync(dmgURL, dmgPath, &dlErr)) {
            fprintf(stderr, "error: download failed: %s\n", (dlErr ?: @"unknown").UTF8String);
            return 1;
        }
        NSString *instErr = nil;
        BOOL ok = F4InstallUpdatedAppFromDMG(dmgPath, dmgSHA, targetPath, &instErr);
        [[NSFileManager defaultManager] removeItemAtPath:dmgPath error:nil];
        if (!ok) {
            fprintf(stderr, "error: install failed: %s\n", (instErr ?: @"unknown").UTF8String);
            return 1;
        }
        printf("status: updated\ninstalled_to: %s\n", targetPath.UTF8String);
        return 0;
    }
}

int main(int argc, const char *argv[]) {
    for (int i = 1; i < argc; i++) {
        if (strcmp(argv[i], "--self-update-test") == 0) {
            return F4RunSelfUpdateSelfTest();
        }
    }
    @autoreleasepool {
        NSApplication *app = [NSApplication sharedApplication];
        [app setActivationPolicy:NSApplicationActivationPolicyRegular];
        F4InstallerApp *delegate = [[F4InstallerApp alloc] init];
        app.delegate = delegate;
        [app run];
    }
    return 0;
}
