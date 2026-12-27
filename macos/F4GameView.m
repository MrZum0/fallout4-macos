#import "F4GameView.h"
#include "f4_runtime.h"

@implementation F4GameView

+ (Class)layerClass {
    return [CAMetalLayer class];
}

- (CALayer *)makeBackingLayer {
    CAMetalLayer *layer = [CAMetalLayer layer];
    layer.pixelFormat = MTLPixelFormatBGRA8Unorm;
    layer.framebufferOnly = YES;
    return layer;
}

- (instancetype)initWithFrame:(NSRect)frameRect {
    self = [super initWithFrame:frameRect];
    if (self) {
        self.wantsLayer = YES;
        self.layerContentsRedrawPolicy = NSViewLayerContentsRedrawDuringViewResize;
    }
    return self;
}

- (CAMetalLayer *)metalLayer {
    return (CAMetalLayer *)self.layer;
}

- (BOOL)acceptsFirstResponder {
    return YES;
}

- (void)viewDidChangeBackingProperties {
    [super viewDidChangeBackingProperties];
    CGFloat scale = self.window ? self.window.backingScaleFactor : 2.0;
    self.metalLayer.contentsScale = scale;
    CGSize sz = CGSizeMake(self.bounds.size.width * scale, self.bounds.size.height * scale);
    self.metalLayer.drawableSize = sz;
    f4_d3d11_bind_window_layer((__bridge void *)self.metalLayer, (uint32_t)sz.width, (uint32_t)sz.height);
}

- (void)setFrameSize:(NSSize)newSize {
    [super setFrameSize:newSize];
    CGFloat scale = self.window ? self.window.backingScaleFactor : 2.0;
    CGSize sz = CGSizeMake(newSize.width * scale, newSize.height * scale);
    self.metalLayer.drawableSize = sz;
    f4_d3d11_bind_window_layer((__bridge void *)self.metalLayer, (uint32_t)sz.width, (uint32_t)sz.height);
}

- (void)keyDown:(NSEvent *)event {
    f4_input_post_key((uint32_t)event.keyCode, 1);
}

- (void)keyUp:(NSEvent *)event {
    f4_input_post_key((uint32_t)event.keyCode, 0);
}

- (void)mouseMoved:(NSEvent *)event {
    f4_input_post_mouse_delta((float)event.deltaX, (float)event.deltaY);
}

@end
