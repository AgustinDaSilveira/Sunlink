#ifndef RemoteCursorCapture_h
#define RemoteCursorCapture_h

#include <Limelight.h>

// Matches Sunshine src/cursor_capture.h. Stock hosts never receive these codes.
#define ML_CURSOR_CAPTURE_FEATURE 0x10000u
#define ML_CURSOR_CAPTURE_FLAG 0x80
#define ML_CURSOR_CAPTURE_SHOW 0x7E30
#define ML_CURSOR_CAPTURE_HIDE 0x7E31
#define ML_CURSOR_SHAPE_SUBSCRIBE 0x7E32
#define ML_CURSOR_SHAPE_UNSUBSCRIBE 0x7E33
#define ML_DESKTOP_BUTTON_FEATURE 0x40000u
#define ML_DESKTOP_BUTTON_FLAG 0x80

static inline int MLSetRemoteCursorHidden(bool hidden) {
    return LiSendKeyboardEvent2(hidden ? ML_CURSOR_CAPTURE_HIDE : ML_CURSOR_CAPTURE_SHOW,
                               KEY_ACTION_DOWN, 0, ML_CURSOR_CAPTURE_FLAG);
}

static inline int MLSetRemoteCursorShapeSubscription(bool enabled) {
    return LiSendKeyboardEvent2(enabled ? ML_CURSOR_SHAPE_SUBSCRIBE : ML_CURSOR_SHAPE_UNSUBSCRIBE,
                               KEY_ACTION_DOWN, 0, ML_CURSOR_CAPTURE_FLAG);
}

static inline int MLSendDesktopMouseButton(char action, int button) {
    if (LiGetHostFeatureFlags() & ML_DESKTOP_BUTTON_FEATURE) {
        button |= ML_DESKTOP_BUTTON_FLAG;
    }
    return LiSendMouseButtonEvent(action, button);
}

// Stock Sunshine recognizes physical modifier transitions followed by the N key.
// The shortcut flips a global flag, so callers must track the state they expect.
static inline int MLToggleStockSunshineCursor(void) {
    const short keys[] = {(short)0x80A2, (short)0x80A4, (short)0x80A0, (short)0x804E};
    unsigned pressed = 0;
    int status = 0;
    for (; pressed < sizeof(keys) / sizeof(keys[0]); ++pressed) {
        status = LiSendKeyboardEvent(keys[pressed], KEY_ACTION_DOWN, 0);
        if (status != 0) {
            break;
        }
    }
    while (pressed > 0) {
        int releaseStatus = LiSendKeyboardEvent(keys[--pressed], KEY_ACTION_UP, 0);
        if (status == 0) {
            status = releaseStatus;
        }
    }
    return status;
}

#endif
