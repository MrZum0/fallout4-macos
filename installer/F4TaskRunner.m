#import "F4TaskRunner.h"
#import <signal.h>
#import <sys/ioctl.h>
#import <unistd.h>
#import <util.h>

@interface F4TaskRunner ()
@property (nonatomic, strong) NSTask *task;
@property (nonatomic, strong) NSFileHandle *readHandle;
@property (nonatomic, strong) NSFileHandle *ptyWriteHandle;
@property (nonatomic, assign) BOOL cancelled;
@property (nonatomic, strong) id<NSObject> sleepAssertion;
@end

@implementation F4TaskRunner

- (BOOL)isRunning {
    return self.task != nil && self.task.isRunning;
}

- (BOOL)launchExecutable:(NSString *)exePath
               arguments:(NSArray<NSString *> *)arguments
        workingDirectory:(NSString *)cwd
        extraEnvironment:(NSDictionary<NSString *, NSString *> *)extraEnv
                  usePTY:(BOOL)usePTY
                   error:(NSError **)error {
    if (self.isRunning) return NO;
    self.cancelled = NO;

    NSMutableDictionary<NSString *, NSString *> *env = [[[NSProcessInfo processInfo] environment] mutableCopy];
    NSString *curPath = env[@"PATH"] ?: @"/usr/bin:/bin:/usr/sbin:/sbin";
    NSString *cargoBin = [NSHomeDirectory() stringByAppendingPathComponent:@".cargo/bin"];
    curPath = [NSString stringWithFormat:@"/opt/homebrew/bin:%@:%@", cargoBin, curPath];
    env[@"PATH"] = curPath;
    env[@"TERM"] = usePTY ? @"xterm-256color" : @"dumb";
    env[@"PYTHONUNBUFFERED"] = @"1";
    env[@"MACFO4_GUI"] = @"1";
    if (extraEnv.count > 0) [env addEntriesFromDictionary:extraEnv];

    NSTask *task = [[NSTask alloc] init];
    task.executableURL = [NSURL fileURLWithPath:exePath];
    task.arguments = arguments ?: @[];
    if (cwd.length > 0) task.currentDirectoryURL = [NSURL fileURLWithPath:cwd];
    task.environment = env;

    NSFileHandle *slaveHandle = nil;
    if (usePTY) {
        int masterFD = -1, slaveFD = -1;
        struct winsize ws = { .ws_row = 32, .ws_col = 120, .ws_xpixel = 0, .ws_ypixel = 0 };
        if (openpty(&masterFD, &slaveFD, NULL, NULL, &ws) != 0) {
            if (error) *error = [NSError errorWithDomain:NSPOSIXErrorDomain code:errno userInfo:nil];
            return NO;
        }
        NSFileHandle *masterHandle = [[NSFileHandle alloc] initWithFileDescriptor:masterFD closeOnDealloc:YES];
        slaveHandle = [[NSFileHandle alloc] initWithFileDescriptor:slaveFD closeOnDealloc:YES];
        task.standardInput = slaveHandle;
        task.standardOutput = slaveHandle;
        task.standardError = slaveHandle;
        self.readHandle = masterHandle;
        self.ptyWriteHandle = masterHandle;
    } else {
        NSPipe *pipe = [NSPipe pipe];
        task.standardInput = [NSFileHandle fileHandleWithNullDevice];
        task.standardOutput = pipe;
        task.standardError = pipe;
        self.readHandle = pipe.fileHandleForReading;
        self.ptyWriteHandle = nil;
    }

    __weak typeof(self) weakSelf = self;
    self.readHandle.readabilityHandler = ^(NSFileHandle *handle) {
        NSData *data = handle.availableData;
        if (data.length == 0) {
            handle.readabilityHandler = nil;
            return;
        }
        NSString *chunk = [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding]
            ?: [[NSString alloc] initWithData:data encoding:NSISOLatin1StringEncoding];
        if (chunk.length > 0 && weakSelf.onOutputChunk) {
            dispatch_async(dispatch_get_main_queue(), ^{
                if (weakSelf.onOutputChunk) weakSelf.onOutputChunk(chunk);
            });
        }
    };

    task.terminationHandler = ^(NSTask *finished) {
        int status = finished.terminationStatus;
        dispatch_async(dispatch_get_main_queue(), ^{
            weakSelf.readHandle.readabilityHandler = nil;
            weakSelf.readHandle = nil;
            weakSelf.ptyWriteHandle = nil;
            weakSelf.task = nil;
            if (weakSelf.sleepAssertion) {
                [[NSProcessInfo processInfo] endActivity:weakSelf.sleepAssertion];
                weakSelf.sleepAssertion = nil;
            }
            if (weakSelf.onExit) weakSelf.onExit(status, weakSelf.cancelled);
        });
    };

    self.sleepAssertion = [[NSProcessInfo processInfo]
        beginActivityWithOptions:(NSActivityIdleSystemSleepDisabled | NSActivityUserInitiated)
                          reason:@"Building native Apple Silicon Fallout 4.app"];

    NSError *launchErr = nil;
    if (![task launchAndReturnError:&launchErr]) {
        if (self.sleepAssertion) {
            [[NSProcessInfo processInfo] endActivity:self.sleepAssertion];
            self.sleepAssertion = nil;
        }
        if (error) *error = launchErr;
        return NO;
    }
    self.task = task;
    if (slaveHandle) [slaveHandle closeFile];
    return YES;
}

- (void)sendInputLine:(NSString *)line {
    if (!self.ptyWriteHandle || !self.isRunning) return;
    NSString *full = [line stringByAppendingString:@"\n"];
    NSData *d = [full dataUsingEncoding:NSUTF8StringEncoding];
    @try { [self.ptyWriteHandle writeData:d]; } @catch (NSException *ex) { (void)ex; }
}

- (void)stop {
    if (!self.isRunning) return;
    self.cancelled = YES;
    pid_t pid = self.task.processIdentifier;
    if (pid > 0) kill(-pid, SIGTERM);
    [self.task terminate];
}

@end
