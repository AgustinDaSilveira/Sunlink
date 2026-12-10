//
//  SunlinkTheme.h
//  Sunlink
//
//  Colours taken from the app icon: a night-blue sky and an amber sun.
//  Header only, so the iOS and tvOS targets need no extra build entry.
//

#import <UIKit/UIKit.h>

// Top of the sky; also the navigation bar, so the bar and the screen read as one surface.
static inline UIColor *SunlinkNightColor(void) {
    return [UIColor colorWithRed:14 / 255.0 green:18 / 255.0 blue:46 / 255.0 alpha:1];
}

// Bottom of the sky, the dawn purple under the horizon.
static inline UIColor *SunlinkDuskColor(void) {
    return [UIColor colorWithRed:44 / 255.0 green:26 / 255.0 blue:78 / 255.0 alpha:1];
}

// Accent for buttons, switches, sliders and selected segments.
static inline UIColor *SunlinkAccentColor(void) {
    return [UIColor colorWithRed:255 / 255.0 green:170 / 255.0 blue:76 / 255.0 alpha:1];
}

// Text drawn on top of the accent colour.
static inline UIColor *SunlinkOnAccentColor(void) {
    return SunlinkNightColor();
}

// Raised surfaces such as the PC cards.
static inline UIColor *SunlinkCardColor(void) {
    return [UIColor colorWithRed:1 green:1 blue:1 alpha:0.08];
}

// Recolours the controls of a storyboard screen with the accent, keeping their layout.
static inline void SunlinkApplyAccent(UIView *view) {
    UIColor *accent = SunlinkAccentColor();
    if ([view isKindOfClass:[UISegmentedControl class]]) {
        UISegmentedControl *segments = (UISegmentedControl *)view;
        segments.tintColor = accent;
        if (@available(iOS 13.0, tvOS 13.0, *)) {
            segments.selectedSegmentTintColor = accent;
            [segments setTitleTextAttributes:@{NSForegroundColorAttributeName: SunlinkOnAccentColor()}
                                    forState:UIControlStateSelected];
            [segments setTitleTextAttributes:@{NSForegroundColorAttributeName: [UIColor whiteColor]}
                                    forState:UIControlStateNormal];
        }
    }
#if !TARGET_OS_TV
    else if ([view isKindOfClass:[UISwitch class]]) {
        ((UISwitch *)view).onTintColor = accent;
    }
    else if ([view isKindOfClass:[UISlider class]]) {
        ((UISlider *)view).minimumTrackTintColor = accent;
    }
#endif
    else if ([view isKindOfClass:[UIButton class]]) {
        view.tintColor = accent;
    }
    for (UIView *child in view.subviews) {
        SunlinkApplyAccent(child);
    }
}
