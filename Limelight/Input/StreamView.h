//
//  StreamView.h
//  Moonlight
//
//  Created by Cameron Gutman on 10/19/14.
//  Copyright (c) 2014 Moonlight Stream. All rights reserved.
//

#import "ControllerSupport.h"
#import "OnScreenControls.h"
#import "Moonlight-Swift.h"
#import "StreamConfiguration.h"

@protocol UserInteractionDelegate <NSObject>

- (void) userInteractionBegan;
- (void) userInteractionEnded;

@end

#if TARGET_OS_TV
@interface StreamView : UIView <X1KitMouseDelegate, UITextFieldDelegate>
#else
@interface StreamView : UIView <X1KitMouseDelegate, UITextFieldDelegate, UIPointerInteractionDelegate, UIGestureRecognizerDelegate>
#endif

- (void) setupStreamView:(ControllerSupport*)controllerSupport
     interactionDelegate:(id<UserInteractionDelegate>)interactionDelegate
                  config:(StreamConfiguration*)streamConfig;
- (void) showOnScreenControls;
- (OnScreenControlsLevel) getCurrentOscState;
- (void) installVideoDisplayLayer:(CALayer*)layer;
- (void) setStreamVideoWidth:(int)width height:(int)height;
// Size of the area that shows the video, in device pixels at the current zoom.
- (CGSize) videoContentPixelSize;

#if !TARGET_OS_TV
// Opens the editor that moves and resizes the on-screen controls. Returns NO when no
// controls are showing. The completion runs when the user taps Done or Cancel.
- (BOOL) canEditOnScreenControls;
- (BOOL) editOnScreenControlsWithCompletion:(void (^)(void))completion;
// Whether a touch lands on an on-screen control, so edge swipes can leave it alone.
- (BOOL) isOnScreenControlTouch:(UITouch*)touch;
// Whether a finger is holding an on-screen control right now.
- (BOOL) isHoldingOnScreenControl;
- (void) updateCursorLocation:(CGPoint)location isMouse:(BOOL)isMouse;
- (void) applyMouseSettings:(MouseInputSettings*)settings;
- (void) setMouseInputActive:(BOOL)active;
- (void) resetPointerInput;
- (void) updateMouseDiagnostics;
- (void) updatePointerForVideoGeometry;
@property(nonatomic, copy) NSString *remoteCursorStatus;
// Receives Sunlink's own keyboard shortcuts, Command-Shift-M and Command-Shift-P, which are
// not sent to the PC. The argument is the letter's UIKeyboardHIDUsage value.
@property(nonatomic, copy) void (^localShortcutHandler)(NSInteger keyCode);
// Counts pointer events for the performance meter even when Input Diagnostics is off.
@property(nonatomic) BOOL performanceMeterActive;
- (NSString*) performanceInputSummary;
// The same figures for telemetry: mode, absolute, pointer_hz and host_cursor.
- (NSDictionary*) performanceInputValues;
- (void)setRemoteCursorPixels:(NSData*)pixels width:(uint8_t)width height:(uint8_t)height
                        hotX:(uint8_t)hotX hotY:(uint8_t)hotY;
#endif

@end
