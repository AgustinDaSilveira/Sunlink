#include <assert.h>
#include <stdio.h>
#include <stdlib.h>

#include "../Limelight/Input/MouseGeometry.h"

static void test_fullscreen_retina(void) {
    MouseVideoRect view = {0, 0, 1376, 1032};
    MouseVideoRect video = MouseAspectFit(view, 4.0 / 3);
    assert(video.x == 0 && video.y == 0);
    assert(video.width == 1376 && video.height == 1032);
    const int samples[][2] = {{0, 0}, {1, 1}, {300, 1200}, {1376, 1032}, {1904, 1632}, {2751, 2063}};
    for (size_t i = 0; i < sizeof(samples) / sizeof(samples[0]); i++) {
        short x, y;
        assert(MouseMapPosition(video, video, samples[i][0] / 2.0, samples[i][1] / 2.0,
                                2752, 2064, false, &x, &y));
        assert(abs(x - samples[i][0]) <= 1);
        assert(abs(y - samples[i][1]) <= 1);
    }
    puts("PASS fullscreen Retina 2752 x 2064");
}

static void test_letterbox_and_rotation(void) {
    MouseVideoRect landscape = MouseAspectFit((MouseVideoRect){16, 20, 1000, 500}, 4.0 / 3);
    short x, y;
    assert(!MouseMapPosition(landscape, landscape, 20, 100, 2752, 2064, false, &x, &y));
    assert(MouseMapPosition(landscape, landscape, 20, 100, 2752, 2064, true, &x, &y));
    assert(x == 0 && y == 330);
    assert(MouseMapPosition(landscape, landscape, 999, 660, 2752, 2064, true, &x, &y));
    assert(x == 2751 && y == 2063);

    MouseVideoRect portrait = MouseAspectFit((MouseVideoRect){0, 0, 500, 1000}, 4.0 / 3);
    assert(!MouseMapPosition(portrait, portrait, 250, 100, 2752, 2064, false, &x, &y));
    assert(MouseMapPosition(portrait, portrait, 250, 500, 2752, 2064, false, &x, &y));
    assert(x == 1376 && y == 1032);
    puts("PASS bars, drag edges, rotation and nonzero bounds origin");
}

static void test_zoomed_crop_and_invalid_bounds(void) {
    MouseVideoRect cropped = {250, 200, 500, 300};
    MouseVideoRect video = {0, 0, 1000, 750};
    short x, y;
    assert(MouseMapPosition(video, cropped, 500, 375, 2752, 2064, false, &x, &y));
    assert(x == 1376 && y == 1032);
    assert(!MouseMapPosition(video, cropped, 100, 200, 2752, 2064, false, &x, &y));
    assert(MouseMapPosition(video, cropped, 100, 200, 2752, 2064, true, &x, &y));
    assert(x == 688 && y == 550);
    assert(!MouseMapPosition(video, cropped, NAN, 200, 2752, 2064, true, &x, &y));
    assert(!MouseMapPosition(video, (MouseVideoRect){0}, 500, 375, 2752, 2064, true, &x, &y));
    assert(!MouseMapPosition(video, cropped, 500, 375, SHRT_MAX + 1, 2064, true, &x, &y));
    puts("PASS zoomed crop, panning and invalid geometry");
}

static void test_relative_input(void) {
    double remainder = 0;
    assert(MouseRawGain(30, 9, 0) == 1);
    assert(MouseRawGain(16, 0, 1) == 1.5);
    assert(MouseRawGain(320, 0, 1) == 2);
    assert(MouseTakeRelativeDelta(&remainder, 0.25) == 0);
    assert(MouseTakeRelativeDelta(&remainder, 0.25) == 0);
    assert(MouseTakeRelativeDelta(&remainder, 0.75) == 1);
    assert(remainder == 0.25);
    assert(MouseTakeRelativeDelta(&remainder, -0.75) == 0);
    assert(MouseTakeRelativeDelta(&remainder, -0.5) == -1);
    assert(remainder == 0);
    assert(MouseTakeRelativeDelta(&remainder, INFINITY) == 0);
    assert(MouseTakeRelativeDelta(&remainder, 100000) == SHRT_MAX);
    assert(MouseTakeRelativeDelta(&remainder, -100000) == SHRT_MIN);
    puts("PASS raw gain, fractional motion, reversals and limits");
}

int main(void) {
    test_fullscreen_retina();
    test_letterbox_and_rotation();
    test_zoomed_crop_and_invalid_bounds();
    test_relative_input();
    return 0;
}
