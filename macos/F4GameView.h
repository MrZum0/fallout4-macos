#import <AppKit/AppKit.h>
#import <QuartzCore/CAMetalLayer.h>

@interface F4GameView : NSView
@property (nonatomic, readonly) CAMetalLayer *metalLayer;
@property (nonatomic, assign) BOOL capturePointer;
@end
