#import <AppKit/AppKit.h>
#include "f4_runtime.h"

@interface F4OptionsWindowController : NSWindowController
@property (nonatomic, copy) NSString *gameDataPath;
@property (nonatomic, copy) NSString *userDocsPath;
@property (nonatomic, copy) void (^onLaunch)(F4RuntimeConfig cfg);
- (instancetype)initWithGameDataPath:(NSString *)gameDataPath userDocsPath:(NSString *)userDocsPath;
@end
