#ifndef MouseGeometry_h
#define MouseGeometry_h

#include <limits.h>
#include <math.h>
#include <stdbool.h>

typedef struct {
    double x, y, width, height;
} MouseVideoRect;

static inline MouseVideoRect MouseAspectFit(MouseVideoRect bounds, double aspectRatio) {
    if (bounds.width <= 0 || bounds.height <= 0 || aspectRatio <= 0) {
        return (MouseVideoRect){0};
    }
    double width = fmin(bounds.width, bounds.height * aspectRatio);
    double height = width / aspectRatio;
    return (MouseVideoRect){bounds.x + (bounds.width - width) / 2,
                            bounds.y + (bounds.height - height) / 2, width, height};
}

static inline bool MousePointInVideo(MouseVideoRect visible, double x, double y) {
    return x >= visible.x && y >= visible.y &&
           x < visible.x + visible.width && y < visible.y + visible.height;
}

static inline bool MouseMapPosition(MouseVideoRect video, MouseVideoRect visible,
                                    double x, double y, int width, int height,
                                    bool clampToVisible, short *remoteX, short *remoteY) {
    if (!isfinite(x) || !isfinite(y) || video.width <= 0 || video.height <= 0 ||
        visible.width <= 0 || visible.height <= 0 ||
        width < 2 || width > SHRT_MAX || height < 2 || height > SHRT_MAX) {
        return false;
    }
    if (!MousePointInVideo(visible, x, y) && !clampToVisible) {
        return false;
    }
    x = fmax(visible.x, fmin(x, visible.x + visible.width));
    y = fmax(visible.y, fmin(y, visible.y + visible.height));
    *remoteX = (short)fmax(0, fmin(width - 1, round((x - video.x) * (width - 1) / video.width)));
    *remoteY = (short)fmax(0, fmin(height - 1, round((y - video.y) * (height - 1) / video.height)));
    return true;
}

static inline double MouseRawGain(double x, double y, double acceleration) {
    return 1.0 + acceleration * fmin(hypot(x, y) / 32.0, 1.0);
}

static inline short MouseTakeRelativeDelta(double *remainder, double delta) {
    if (!isfinite(delta)) {
        return 0;
    }
    double movement = fmax(SHRT_MIN, fmin(SHRT_MAX, *remainder + delta));
    short integral = (short)movement;
    *remainder = movement - integral;
    return integral;
}

#endif
