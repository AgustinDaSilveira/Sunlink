#import "MouseInputSettings.h"

#include <math.h>

static NSString *const MouseSettingsKey = @"MouseInputSettings";
static NSString *const StockCursorStateKey = @"StockSunshineCursorHidden";

static double ReadValue(NSDictionary *values, NSString *key, double fallback, double min, double max) {
    NSNumber *number = values[key];
    if (![number isKindOfClass:[NSNumber class]] || !isfinite(number.doubleValue)) {
        return fallback;
    }
    return fmin(max, fmax(min, number.doubleValue));
}

@implementation MouseInputSettings

+ (instancetype)load {
    NSDictionary *values = [NSUserDefaults.standardUserDefaults dictionaryForKey:MouseSettingsKey];
    MouseInputSettings *settings = [[self alloc] init];
    MouseInputMode defaultMode = UI_USER_INTERFACE_IDIOM() == UIUserInterfaceIdiomPad ?
        MouseInputModeNativeDesktop : MouseInputModeLegacy;
    settings.mode = ReadValue(values, @"mode", defaultMode,
                              MouseInputModeLegacy, MouseInputModeRawGaming);
    settings.localCursor = ReadValue(values, @"localCursor", YES, 0, 1);
    settings.hideRemoteCursor = ReadValue(values, @"hideRemoteCursor", YES, 0, 1);
    settings.appearance = ReadValue(values, @"appearance", MouseCursorAppearanceNative,
                                    MouseCursorAppearanceNative, MouseCursorAppearanceCustom);
    settings.cursorShape = ReadValue(values, @"cursorShape", MouseCursorShapeArrow,
                                     MouseCursorShapeArrow, MouseCursorShapeDot);
    settings.cursorColor = ReadValue(values, @"cursorColor", 0, 0, 3);
    settings.cursorSize = ReadValue(values, @"cursorSize", 24, 12, 64);
    settings.sensitivity = ReadValue(values, @"sensitivity", 1, 0.1, 5);
    settings.horizontalSensitivity = ReadValue(values, @"horizontalSensitivity", 1, 0.1, 5);
    settings.verticalSensitivity = ReadValue(values, @"verticalSensitivity", 1, 0.1, 5);
    settings.acceleration = ReadValue(values, @"acceleration", 0, 0, 2);
    settings.invertScroll = ReadValue(values, @"invertScroll", NO, 0, 1);
    settings.diagnostics = ReadValue(values, @"diagnostics", NO, 0, 1);
    settings.performanceMeter = ReadValue(values, @"performanceMeter", NO, 0, 1);
    settings.meterStyle = ReadValue(values, @"meterStyle", PerformanceMeterStyleCompact,
                                    PerformanceMeterStyleCompact, PerformanceMeterStyleFull);
    // On by default since tests on an iPad (2752x2064 at 120 FPS): about 12-16 ms estimated
    // latency instead of 24 ms with display-link decode, without faults. Needs Frame Pacing off.
    settings.immediateVideo = ReadValue(values, @"immediateVideo", YES, 0, 1);
    // On by default since tests on an iPad Pro: stable, and most frames reached the panel
    // without compositing (none did in 4:2:0). Only requested when the device decodes
    // HEVC 4:4:4 in hardware.
    settings.fullChroma = ReadValue(values, @"fullChroma", YES, 0, 1);
    // 8-bit limited-range video leaves about 220 steps per channel, which shows as bands in
    // dark gradients. Sunshine encodes 10 bits without HDR unless the PC's display is in HDR.
    settings.deepColor = ReadValue(values, @"deepColor", YES, 0, 1);
    settings.telemetry = ReadValue(values, @"telemetry", YES, 0, 1);
    settings.wifiWarning = ReadValue(values, @"wifiWarning", YES, 0, 1);
    return settings;
}

+ (void)reset {
    [NSUserDefaults.standardUserDefaults removeObjectForKey:MouseSettingsKey];
}

- (void)save {
    [NSUserDefaults.standardUserDefaults setObject:@{
        @"mode": @(self.mode),
        @"localCursor": @(self.localCursor),
        @"hideRemoteCursor": @(self.hideRemoteCursor),
        @"appearance": @(self.appearance),
        @"cursorShape": @(self.cursorShape),
        @"cursorColor": @(self.cursorColor),
        @"cursorSize": @(self.cursorSize),
        @"sensitivity": @(self.sensitivity),
        @"horizontalSensitivity": @(self.horizontalSensitivity),
        @"verticalSensitivity": @(self.verticalSensitivity),
        @"acceleration": @(self.acceleration),
        @"invertScroll": @(self.invertScroll),
        @"diagnostics": @(self.diagnostics),
        @"performanceMeter": @(self.performanceMeter),
        @"meterStyle": @(self.meterStyle),
        @"immediateVideo": @(self.immediateVideo),
        @"fullChroma": @(self.fullChroma),
        @"deepColor": @(self.deepColor),
        @"telemetry": @(self.telemetry),
        @"wifiWarning": @(self.wifiWarning)
    } forKey:MouseSettingsKey];
}

+ (BOOL)stockCursorHiddenForHost:(NSString *)host {
    if (host.length == 0) {
        return NO;
    }
    NSDictionary *states = [NSUserDefaults.standardUserDefaults dictionaryForKey:StockCursorStateKey];
    NSNumber *hidden = states[host];
    return [hidden isKindOfClass:[NSNumber class]] && hidden.boolValue;
}

+ (void)setStockCursorHidden:(BOOL)hidden forHost:(NSString *)host {
    if (host.length == 0) {
        return;
    }
    NSMutableDictionary *states = [[NSUserDefaults.standardUserDefaults dictionaryForKey:StockCursorStateKey] mutableCopy] ?: [NSMutableDictionary dictionary];
    if (hidden) {
        states[host] = @YES;
    } else {
        [states removeObjectForKey:host];
    }
    [NSUserDefaults.standardUserDefaults setObject:states forKey:StockCursorStateKey];
}

+ (NSString *)nameForMode:(MouseInputMode)mode {
    switch (mode) {
        case MouseInputModeNativeDesktop: return @"Native Desktop Mode";
        case MouseInputModeRawGaming: return @"Raw Gaming Mode";
        case MouseInputModeLegacy: return @"Legacy Mode";
    }
    return @"Legacy Mode";
}

@end
