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

#if !TARGET_OS_TV
- (void) updateCursorLocation:(CGPoint)location isMouse:(BOOL)isMouse;
- (void) applyMouseSettings:(MouseInputSettings*)settings;
- (void) setMouseInputActive:(BOOL)active;
- (void) resetPointerInput;
- (void) updateMouseDiagnostics;
- (void) updatePointerForVideoGeometry;
@property(nonatomic, copy) NSString *remoteCursorStatus;
- (void)setRemoteCursorPixels:(NSData*)pixels width:(uint8_t)width height:(uint8_t)height
                        hotX:(uint8_t)hotX hotY:(uint8_t)hotY;
#endif

@end
