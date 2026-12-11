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

// Whether a point dx, dy from a stick's centre lies on its ring of the given radius.
static inline int OSCPointInCircle(double dx, double dy, double radius) {
    return radius > 0 && dx * dx + dy * dy <= radius * radius;
}

// Stick for a finger dx, dy points from the centre of a ring with the given radius. The knob
// follows the finger inside the square around the ring and each axis gives -1...1, with down
// positive as on screen. As in Moonlight, an axis below deadZone gives 0, which also keeps a
// push that is almost straight on one axis.
static inline void OSCStickPosition(double dx, double dy, double radius, double deadZone,
                                    double *knobX, double *knobY, double *valueX, double *valueY) {
    if (!(radius > 0) || !(dx == dx) || !(dy == dy)) {
        *knobX = *knobY = *valueX = *valueY = 0;
        return;
    }
    dx = dx < -radius ? -radius : dx > radius ? radius : dx;
    dy = dy < -radius ? -radius : dy > radius ? radius : dy;
    *knobX = dx;
    *knobY = dy;
    double x = dx / radius;
    double y = dy / radius;
    if (x > -deadZone && x < deadZone) {
        x = 0;
    }
    if (y > -deadZone && y < deadZone) {
        y = 0;
    }
    *valueX = x;
    *valueY = y;
}

#endif
