#import <UIKit/UIKit.h>

typedef NS_ENUM(NSInteger, MouseInputMode) {
    MouseInputModeLegacy,
    MouseInputModeNativeDesktop,
    MouseInputModeRawGaming
};

typedef NS_ENUM(NSInteger, MouseCursorAppearance) {
    MouseCursorAppearanceNative,
    MouseCursorAppearanceWindows,
    MouseCursorAppearanceCustom
};

typedef NS_ENUM(NSInteger, MouseCursorShape) {
    MouseCursorShapeArrow,
    MouseCursorShapeCrosshair,
    MouseCursorShapeDot
};

typedef NS_ENUM(NSInteger, PerformanceMeterStyle) {
    PerformanceMeterStyleCompact,
    PerformanceMeterStyleFull
};

@interface MouseInputSettings : NSObject

@property(nonatomic) MouseInputMode mode;
@property(nonatomic) BOOL localCursor;
@property(nonatomic) BOOL hideRemoteCursor;
@property(nonatomic) MouseCursorAppearance appearance;
@property(nonatomic) MouseCursorShape cursorShape;
@property(nonatomic) NSInteger cursorColor;
@property(nonatomic) double cursorSize;
@property(nonatomic) double sensitivity;
@property(nonatomic) double horizontalSensitivity;
@property(nonatomic) double verticalSensitivity;
@property(nonatomic) double acceleration;
@property(nonatomic) BOOL invertScroll;
@property(nonatomic) BOOL diagnostics;
@property(nonatomic) BOOL performanceMeter;
// Compact is one line (latency, frame rate, RTT, bitrate); Full adds the detailed rows.
@property(nonatomic) PerformanceMeterStyle meterStyle;
@property(nonatomic) BOOL immediateVideo;
// Asks the PC for full colour resolution (HEVC RExt 4:4:4, 8-bit) when this device decodes
// it in hardware. Keeps coloured text crisp; applies to the next connection.
@property(nonatomic) BOOL fullChroma;
// Asks the PC for 10-bit colour without HDR (HEVC Main 10, AV1 10-bit, or HEVC RExt 4:4:4
// 10-bit together with fullChroma when this device decodes it in hardware). Removes banding
// in smooth gradients; applies to the next connection.
@property(nonatomic) BOOL deepColor;
// Sends the meter figures to the PC once per statistics window (UDP port 48100).
@property(nonatomic) BOOL telemetry;
// Shows a short warning when the network keeps delaying frames (unstable Wi-Fi).
@property(nonatomic) BOOL wifiWarning;

+ (instancetype)load;
+ (void)reset;
- (void)save;
+ (NSString *)nameForMode:(MouseInputMode)mode;

// Stock Sunshine only exposes a global cursor toggle without reporting its state.
// Sunlink remembers the state it last set for each host so it can hide the
// Windows cursor in desktop mode and restore it afterwards.
+ (BOOL)stockCursorHiddenForHost:(NSString *)host;
+ (void)setStockCursorHidden:(BOOL)hidden forHost:(NSString *)host;

@end
