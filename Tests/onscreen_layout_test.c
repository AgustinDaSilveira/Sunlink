#include <assert.h>
#include <math.h>
#include <stdio.h>

#include "../Limelight/Input/OnScreenLayout.h"

static void test_scale(void) {
    assert(OSCClampScale(1) == 1);
    assert(OSCClampScale(1.37) == 1.37);
    assert(OSCClampScale(0.1) == OSC_MIN_SCALE);
    assert(OSCClampScale(9) == OSC_MAX_SCALE);
    assert(OSCClampScale(NAN) == 1);
    assert(OSCClampScale(INFINITY) == OSC_MAX_SCALE);
    puts("PASS scale limits");
}

static void test_clamp_axis(void) {
    // A 100 pt control on a 1376 pt wide screen.
    assert(OSCClampAxis(600, 100, 0, 1376) == 600);
    assert(OSCClampAxis(10, 100, 0, 1376) == 50);
    assert(OSCClampAxis(1370, 100, 0, 1376) == 1326);
    assert(OSCClampAxis(-500, 100, 20, 400) == 70);
    // Larger than the screen: centred.
    assert(OSCClampAxis(10, 2000, 0, 1376) == 688);
    puts("PASS clamp inside the screen");
}

static void test_fraction(void) {
    assert(OSCFraction(688, 0, 1376) == 0.5);
    assert(OSCFraction(0, 0, 1376) == 0);
    assert(OSCFraction(-40, 0, 1376) == 0);
    assert(OSCFraction(5000, 0, 1376) == 1);
    assert(OSCFraction(120, 20, 400) == 0.25);
    assert(OSCFraction(10, 0, 0) == 0.5);
    assert(OSCFraction(10, 0, NAN) == 0.5);
    assert(OSCFraction(NAN, 0, 1376) == 0.5);
    // A saved fraction maps to the same place on a screen of another size.
    double x = OSCFraction(1032, 0, 1376);
    assert(fabs(OSCFromFraction(x, 0, 1180) - 885) < 1e-9);
    assert(OSCFromFraction(0.25, 20, 400) == 120);
    assert(OSCFromFraction(-3, 20, 400) == 20);
    assert(OSCFromFraction(7, 20, 400) == 420);
    assert(OSCFromFraction(NAN, 0, 1000) == 500);
    puts("PASS fractions survive a new screen size");
}

static void test_pick(void) {
    OSCRect rects[] = {
        {100, 100, 50, 50},  // 0: small button
        {120, 120, 200, 200}, // 1: large stick overlapping the button
        {0, 0, 0, 0},         // 2: hidden control
        {600, 600, 40, 40},   // 3: lone button
    };
    int count = (int)(sizeof(rects) / sizeof(rects[0]));
    assert(OSCPickRect(rects, count, 500, 50, 0) == -1);
    assert(OSCPickRect(rects, count, 620, 620, 0) == 3);
    // Just outside the lone button: only the slop reaches it.
    assert(OSCPickRect(rects, count, 650, 620, 0) == -1);
    assert(OSCPickRect(rects, count, 650, 620, 12) == 3);
    // In the overlap the nearer centre wins.
    assert(OSCPickRect(rects, count, 130, 130, 0) == 0);
    assert(OSCPickRect(rects, count, 148, 148, 0) == 0);
    assert(OSCPickRect(rects, count, 300, 300, 0) == 1);
    // Hidden controls never match.
    assert(OSCPickRect(rects, count, 0, 0, 5) == -1);
    assert(OSCPickRect(rects, 0, 620, 620, 0) == -1);
    puts("PASS pick the control under a finger");
}

int main(void) {
    test_scale();
    test_clamp_axis();
    test_fraction();
    test_pick();
    return 0;
}
