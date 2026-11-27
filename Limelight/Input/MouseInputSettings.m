#import "MouseInputSettings.h"

#include <math.h>

static NSString *const MouseSettingsKey = @"MouseInputSettings";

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
        @"diagnostics": @(self.diagnostics)
    } forKey:MouseSettingsKey];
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
