#ifndef OnScreenLayout_h
#define OnScreenLayout_h

// Geometry for arranging the on-screen controls. Plain C so it can be tested on any platform.

typedef struct {
    double x, y, width, height;
} OSCRect;

#define OSC_MIN_SCALE 0.5
#define OSC_MAX_SCALE 2.5

// Size multiplier limited to the range the editor offers. Invalid values mean the default size.
static inline double OSCClampScale(double scale) {
    if (!(scale == scale)) {
        return 1;
    }
    return scale < OSC_MIN_SCALE ? OSC_MIN_SCALE : scale > OSC_MAX_SCALE ? OSC_MAX_SCALE : scale;
}

// Moves a centre along one axis so an element of the given size stays inside the bounds.
// An element larger than the bounds is centred.
static inline double OSCClampAxis(double center, double size, double origin, double extent) {
    if (size >= extent) {
        return origin + extent / 2;
    }
    double min = origin + size / 2;
    double max = origin + extent - size / 2;
    return center < min ? min : center > max ? max : center;
}

// Position as a fraction of the bounds, limited to 0...1. Empty bounds give the middle.
static inline double OSCFraction(double value, double origin, double extent) {
    if (!(extent > 0)) {
        return 0.5;
    }
    double fraction = (value - origin) / extent;
    if (!(fraction == fraction)) {
        return 0.5;
    }
    return fraction < 0 ? 0 : fraction > 1 ? 1 : fraction;
}

// Position for a saved fraction of the bounds. Fractions outside 0...1 are limited to it and
// invalid ones mean the middle.
static inline double OSCFromFraction(double fraction, double origin, double extent) {
    if (!(fraction == fraction)) {
        fraction = 0.5;
    }
    fraction = fraction < 0 ? 0 : fraction > 1 ? 1 : fraction;
    return origin + fraction * extent;
}

// Index of the rectangle under the point after growing each one by slop on every side.
// Where rectangles overlap, the one whose centre is nearest wins. Empty rectangles are
// skipped. Returns -1 when the point is outside all of them.
static inline int OSCPickRect(const OSCRect *rects, int count, double x, double y, double slop) {
    int best = -1;
    double bestDistance = 0;
    for (int i = 0; i < count; i++) {
        OSCRect rect = rects[i];
        if (rect.width <= 0 || rect.height <= 0) {
            continue;
        }
        if (x < rect.x - slop || x > rect.x + rect.width + slop ||
            y < rect.y - slop || y > rect.y + rect.height + slop) {
            continue;
        }
        double dx = x - (rect.x + rect.width / 2);
        double dy = y - (rect.y + rect.height / 2);
        double distance = dx * dx + dy * dy;
        if (best < 0 || distance < bestDistance) {
            best = i;
            bestDistance = distance;
        }
    }
    return best;
}

#endif
