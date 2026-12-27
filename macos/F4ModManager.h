#import <AppKit/AppKit.h>

@interface F4ModManagerWindowController : NSWindowController <NSTableViewDataSource, NSTableViewDelegate>
@property (nonatomic, copy) NSString *gameDataPath;
@property (nonatomic, copy) NSString *userDocsPath;
- (instancetype)initWithGameDataPath:(NSString *)gameDataPath userDocsPath:(NSString *)userDocsPath;
@end
