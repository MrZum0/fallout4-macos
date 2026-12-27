/* Native Apple Silicon GameController (DualSense / Xbox / MFi -> XInput) + Keyboard/Mouse input bridge. */
#import <Foundation/Foundation.h>
#import <GameController/GameController.h>
#include "f4_runtime.h"
#include <stdatomic.h>
#include <string.h>

static uint8_t g_key_state[256];
static float g_mouse_dx = 0.0f;
static float g_mouse_dy = 0.0f;
static int g_input_init = 0;

void f4_input_init(void) {
    if (g_input_init) return;
    memset(g_key_state, 0, sizeof(g_key_state));
    g_input_init = 1;
    @autoreleasepool {
        [GCController startWirelessControllerDiscoveryWithCompletionHandler:^{}];
    }
}

void f4_input_shutdown(void) {
    if (!g_input_init) return;
    g_input_init = 0;
    @autoreleasepool {
        [GCController stopWirelessControllerDiscovery];
    }
}

void f4_input_post_key(uint32_t vk, int down) {
    if (vk < 256) g_key_state[vk] = down ? 0x80u : 0u;
}

void f4_input_post_mouse_delta(float dx, float dy) {
    g_mouse_dx += dx;
    g_mouse_dy += dy;
}

typedef struct F4XInputGamepad {
    uint16_t buttons;
    uint8_t left_trigger, right_trigger;
    int16_t lx, ly, rx, ry;
} F4XInputGamepad;

typedef struct F4XInputState {
    uint32_t packet;
    F4XInputGamepad pad;
} F4XInputState;

uint32_t f4_shim_XInputGetState(uint32_t index, F4XInputState *out) {
    if (!out) return 87u;
    memset(out, 0, sizeof(*out));
    @autoreleasepool {
        NSArray<GCController *> *pads = [GCController controllers];
        if (index >= pads.count) return 1167u; /* ERROR_DEVICE_NOT_CONNECTED */
        GCExtendedGamepad *gp = pads[index].extendedGamepad;
        if (!gp) return 1167u;
        uint16_t b = 0;
        if (gp.dpad.up.pressed) b |= 0x0001;
        if (gp.dpad.down.pressed) b |= 0x0002;
        if (gp.dpad.left.pressed) b |= 0x0004;
        if (gp.dpad.right.pressed) b |= 0x0008;
        if (gp.buttonMenu.pressed) b |= 0x0010;
        if (gp.buttonOptions.pressed) b |= 0x0020;
        if (gp.leftThumbstickButton.pressed) b |= 0x0040;
        if (gp.rightThumbstickButton.pressed) b |= 0x0080;
        if (gp.leftShoulder.pressed) b |= 0x0100;
        if (gp.rightShoulder.pressed) b |= 0x0200;
        if (gp.buttonA.pressed) b |= 0x1000;
        if (gp.buttonB.pressed) b |= 0x2000;
        if (gp.buttonX.pressed) b |= 0x4000;
        if (gp.buttonY.pressed) b |= 0x8000;
        out->pad.buttons = b;
        out->pad.left_trigger = (uint8_t)(gp.leftTrigger.value * 255.0f);
        out->pad.right_trigger = (uint8_t)(gp.rightTrigger.value * 255.0f);
        out->pad.lx = (int16_t)(gp.leftThumbstick.xAxis.value * 32767.0f);
        out->pad.ly = (int16_t)(gp.leftThumbstick.yAxis.value * 32767.0f);
        out->pad.rx = (int16_t)(gp.rightThumbstick.xAxis.value * 32767.0f);
        out->pad.ry = (int16_t)(gp.rightThumbstick.yAxis.value * 32767.0f);
        return 0u;
    }
}
