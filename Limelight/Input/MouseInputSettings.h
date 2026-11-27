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

+ (instancetype)load;
+ (void)reset;
- (void)save;
+ (NSString *)nameForMode:(MouseInputMode)mode;

@end
