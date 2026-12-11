//
//  StreamView.m
//  Moonlight
//
//  Created by Cameron Gutman on 10/19/14.
//  Copyright (c) 2014 Moonlight Stream. All rights reserved.
//

#import "StreamView.h"
#include <Limelight.h>
#import "DataManager.h"
#import "ControllerSupport.h"
#import "KeyboardSupport.h"
#import "RelativeTouchHandler.h"
#import "AbsoluteTouchHandler.h"
#import "KeyboardInputField.h"
#include "MouseGeometry.h"
#if !TARGET_OS_TV
#include "RemoteCursorCapture.h"
#endif

static const double X1_MOUSE_SPEED_DIVISOR = 2.5;

@implementation StreamView {
    OnScreenControls* onScreenControls;
    
    KeyboardInputField* keyInputField;
    BOOL isInputingText;
    NSMutableSet* keysDown;
    
    int streamWidth;
    int streamHeight;
    CALayer *videoDisplayLayer;
    
    // iOS 13.4 mouse support
    NSInteger lastMouseButtonMask;
    float lastMouseX;
    float lastMouseY;
    CGPoint lastScrollTranslation;
#if !TARGET_OS_TV
    MouseInputSettings *mouseSettings;
    BOOL mouseInputActive;
    BOOL hasPointerLocation;
    CGPoint pointerLocation;
    CGPoint pointerWindowLocation;
    BOOL hasSentPosition;
    short lastSentX;
    short lastSentY;
    double scrollRemainderX;
    double scrollRemainderY;
    NSInteger desktopButtons;
    NSInteger x1Buttons;
    UIPointerInteraction *mousePointerInteraction;
    UIHoverGestureRecognizer *mouseHoverRecognizer;
    CAShapeLayer *localCursorLayer;
    CALayer *remoteCursorLayer;
    CGSize remoteCursorSize;
    UILabel *mouseDiagnosticsLabel;
    NSMutableDictionary<NSNumber*, UIKey*> *hardwareKeysDown;
    // Letters of Sunlink shortcuts whose key-up must not reach the PC either.
    NSMutableSet<NSNumber*> *localShortcutKeys;
    CFTimeInterval diagnosticsStart;
    NSUInteger diagnosticsSamples;
    double diagnosticsHz;
#endif
    
    // Citrix X1 mouse support
    X1Mouse* x1mouse;
    double accumulatedMouseDeltaX;
    double accumulatedMouseDeltaY;
    
    UIResponder* touchHandler;
    
    id<UserInteractionDelegate> interactionDelegate;
    NSTimer* interactionTimer;
    BOOL hasUserInteracted;
    
    NSDictionary<NSString *, NSNumber *> *dictCodes;
}

- (void) setupStreamView:(ControllerSupport*)controllerSupport
     interactionDelegate:(id<UserInteractionDelegate>)interactionDelegate
                  config:(StreamConfiguration*)streamConfig {
    self->interactionDelegate = interactionDelegate;
    streamWidth = streamConfig.width;
    streamHeight = streamConfig.height;
    
    TemporarySettings* settings = [[[DataManager alloc] init] getSettings];
    
    keysDown = [[NSMutableSet alloc] init];
    keyInputField = [[KeyboardInputField alloc] initWithFrame:CGRectZero];
    [keyInputField setKeyboardType:UIKeyboardTypeDefault];
    [keyInputField setAutocorrectionType:UITextAutocorrectionTypeNo];
    [keyInputField setAutocapitalizationType:UITextAutocapitalizationTypeNone];
    [keyInputField setSpellCheckingType:UITextSpellCheckingTypeNo];
    [self addSubview:keyInputField];
    
#if TARGET_OS_TV
    // tvOS requires RelativeTouchHandler to manage Apple Remote input
    self->touchHandler = [[RelativeTouchHandler alloc] initWithView:self];
#else
    hardwareKeysDown = [NSMutableDictionary dictionary];
    localShortcutKeys = [NSMutableSet set];
    // iOS uses RelativeTouchHandler or AbsoluteTouchHandler depending on user preference
    if (settings.absoluteTouchMode) {
        self->touchHandler = [[AbsoluteTouchHandler alloc] initWithView:self];
    }
    else {
        self->touchHandler = [[RelativeTouchHandler alloc] initWithView:self];
    }
    
    onScreenControls = [[OnScreenControls alloc] initWithView:self controllerSup:controllerSupport streamConfig:streamConfig];
    OnScreenControlsLevel level = (OnScreenControlsLevel)[settings.onscreenControls integerValue];
    if (settings.absoluteTouchMode) {
        Log(LOG_I, @"On-screen controls disabled in absolute touch mode");
        [onScreenControls setLevel:OnScreenControlsLevelOff];
    }
    else if (level == OnScreenControlsLevelAuto) {
        [controllerSupport initAutoOnScreenControlMode:onScreenControls];
    }
    else {
        Log(LOG_I, @"Setting manual on-screen controls level: %d", (int)level);
        [onScreenControls setLevel:level];
    }
    
    // It would be nice to just use GCMouse on iOS 14+ and the older API on iOS 13
    // but unfortunately that isn't possible today. GCMouse doesn't recognize many
    // mice correctly, but UIKit does. We will register for both and ignore UIKit
    // events if a GCMouse is connected.
    if (@available(iOS 13.4, *)) {
        mousePointerInteraction = [[UIPointerInteraction alloc] initWithDelegate:self];
        [self addInteraction:mousePointerInteraction];

        mouseHoverRecognizer = [[UIHoverGestureRecognizer alloc] initWithTarget:self action:@selector(mouseHoverChanged:)];
        mouseHoverRecognizer.allowedTouchTypes = @[@(UITouchTypeIndirectPointer)];
        mouseHoverRecognizer.cancelsTouchesInView = NO;
        mouseHoverRecognizer.delegate = self;
        mouseHoverRecognizer.enabled = NO;
        [self addGestureRecognizer:mouseHoverRecognizer];
        
        UIPanGestureRecognizer *discreteMouseWheelRecognizer = [[UIPanGestureRecognizer alloc] initWithTarget:self action:@selector(mouseWheelMovedDiscrete:)];
        discreteMouseWheelRecognizer.maximumNumberOfTouches = 0;
        discreteMouseWheelRecognizer.allowedScrollTypesMask = UIScrollTypeMaskDiscrete;
        discreteMouseWheelRecognizer.allowedTouchTypes = @[@(UITouchTypeIndirectPointer)];
        [self addGestureRecognizer:discreteMouseWheelRecognizer];
        
        UIPanGestureRecognizer *continuousMouseWheelRecognizer = [[UIPanGestureRecognizer alloc] initWithTarget:self action:@selector(mouseWheelMovedContinuous:)];
        continuousMouseWheelRecognizer.maximumNumberOfTouches = 0;
        continuousMouseWheelRecognizer.allowedScrollTypesMask = UIScrollTypeMaskContinuous;
        continuousMouseWheelRecognizer.allowedTouchTypes = @[@(UITouchTypeIndirectPointer)];
        [self addGestureRecognizer:continuousMouseWheelRecognizer];
    }

    __weak StreamView *weakSelf = self;
    controllerSupport.mouseMotionReported = ^(short x, short y) {
        [weakSelf recordRelativeMouseX:x y:y];
    };
    
#if defined(__IPHONE_16_1) || defined(__TVOS_16_1)
    if (@available(iOS 16.1, *)) {
        UIHoverGestureRecognizer *stylusHoverRecognizer = [[UIHoverGestureRecognizer alloc] initWithTarget:self action:@selector(sendStylusHoverEvent:)];
        stylusHoverRecognizer.allowedTouchTypes = @[@(UITouchTypePencil)];
        [self addGestureRecognizer:stylusHoverRecognizer];
    }
#endif
#endif
    
    x1mouse = [[X1Mouse alloc] init];
    x1mouse.delegate = self;
    
    if (settings.btMouseSupport) {
        [x1mouse start];
    }
    
    // This is critical to ensure keyboard events are delivered to this
    // StreamView and not our parent UIView, especially on tvOS.
    [self becomeFirstResponder];
}

- (void)startInteractionTimer {
    // Restart user interaction tracking
    hasUserInteracted = NO;
    
    BOOL timerAlreadyRunning = interactionTimer != nil;
    
    // Start/restart the timer
    [interactionTimer invalidate];
    interactionTimer = [NSTimer scheduledTimerWithTimeInterval:2.0
                        target:self
                        selector:@selector(interactionTimerExpired:)
                        userInfo:nil
                        repeats:NO];
    
    // Notify the delegate if this was a new user interaction
    if (!timerAlreadyRunning) {
        [interactionDelegate userInteractionBegan];
    }
}

- (void)interactionTimerExpired:(NSTimer *)timer {
    if (!hasUserInteracted) {
        // User has finished touching the screen
        interactionTimer = nil;
        [interactionDelegate userInteractionEnded];
    }
    else {
        // User is still touching the screen. Restart the timer.
        [self startInteractionTimer];
    }
}

- (void) showOnScreenControls {
#if !TARGET_OS_TV
    [onScreenControls show];
#endif
}

#if !TARGET_OS_TV
- (BOOL) canEditOnScreenControls {
    return [onScreenControls canEditLayout];
}

- (BOOL) editOnScreenControlsWithCompletion:(void (^)(void))completion {
    return [onScreenControls beginEditingWithCompletion:completion];
}

- (BOOL) isOnScreenControlTouch:(UITouch*)touch {
    return [onScreenControls isTouchOnControl:touch];
}

- (BOOL) isHoldingOnScreenControl {
    return [onScreenControls isHoldingControl];
}
#endif

- (OnScreenControlsLevel) getCurrentOscState {
    if (onScreenControls == nil) {
        return OnScreenControlsLevelOff;
    }
    else {
        return [onScreenControls getLevel];
    }
}

- (CGRect)videoContentRect {
    CGRect bounds = self.bounds;
    MouseVideoRect video = MouseAspectFit((MouseVideoRect){bounds.origin.x, bounds.origin.y,
                                                           bounds.size.width, bounds.size.height},
                                         streamHeight > 0 ? (double)streamWidth / streamHeight : 0);
    return CGRectMake(video.x, video.y, video.width, video.height);
}

- (CGSize)getVideoAreaSize {
    return [self videoContentRect].size;
}

- (CGSize)videoContentPixelSize {
    CGRect video = [self videoContentRect];
    // Convert through the window so scroll view zoom is included.
    CGRect visible = self.window ? [self convertRect:video toView:nil] : video;
    CGFloat scale = self.window.screen.nativeScale;
    if (scale <= 0) {
        scale = UIScreen.mainScreen.nativeScale;
    }
    return CGSizeMake(visible.size.width * scale, visible.size.height * scale);
}

- (void)installVideoDisplayLayer:(CALayer*)layer {
    layer.frame = [self videoContentRect];
    if (videoDisplayLayer) {
        [self.layer replaceSublayer:videoDisplayLayer with:layer];
    } else {
        [self.layer insertSublayer:layer atIndex:0];
    }
    videoDisplayLayer = layer;
}

- (void)setStreamVideoWidth:(int)width height:(int)height {
    if (width > 1 && height > 1 && (width != streamWidth || height != streamHeight)) {
        streamWidth = width;
        streamHeight = height;
        [self setNeedsLayout];
    }
}

- (void)layoutSubviews {
    [super layoutSubviews];
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    videoDisplayLayer.frame = [self videoContentRect];
    [CATransaction commit];
#if !TARGET_OS_TV
    [self updatePointerForVideoGeometry];
#endif
}

- (CGPoint) adjustCoordinatesForVideoArea:(CGPoint)point {
    // These are now relative to the StreamView, however we need to scale them
    // further to make them relative to the actual video portion.
    float x = point.x - self.bounds.origin.x;
    float y = point.y - self.bounds.origin.y;
    
    // For some reason, we don't seem to always get to the bounds of the window
    // so we'll subtract 1 pixel if we're to the left/below of the origin and
    // and add 1 pixel if we're to the right/above. It should be imperceptible
    // to the user but it will allow activation of gestures that require contact
    // with the edge of the screen (like Aero Snap).
    if (x < self.bounds.size.width / 2) {
        x--;
    }
    else {
        x++;
    }
    if (y < self.bounds.size.height / 2) {
        y--;
    }
    else {
        y++;
    }
    
    // This logic mimics what iOS does with AVLayerVideoGravityResizeAspect
    CGSize videoSize = [self getVideoAreaSize];
    CGPoint videoOrigin = CGPointMake(self.bounds.size.width / 2 - videoSize.width / 2,
                                      self.bounds.size.height / 2 - videoSize.height / 2);
    
    // Confine the cursor to the video region. We don't just discard events outside
    // the region because we won't always get one exactly when the mouse leaves the region.
    return CGPointMake(MIN(MAX(x, videoOrigin.x), videoOrigin.x + videoSize.width) - videoOrigin.x,
                       MIN(MAX(y, videoOrigin.y), videoOrigin.y + videoSize.height) - videoOrigin.y);
}

#if !TARGET_OS_TV
static MouseVideoRect MouseRectFromCGRect(CGRect rect) {
    return (MouseVideoRect){rect.origin.x, rect.origin.y, rect.size.width, rect.size.height};
}

static NSUInteger MouseFlagForButton(int button) API_AVAILABLE(ios(13.4)) {
    // UIKit numbers secondary as 2 and middle as 3. GameStream reverses those.
    int number = button == BUTTON_RIGHT ? 2 : button == BUTTON_MIDDLE ? 3 : button;
    return UIEventButtonMaskForButtonNumber(number);
}

- (CGRect)visibleVideoRect {
    CGRect rect = [self videoContentRect];
    for (UIView *ancestor = self.superview; ancestor; ancestor = ancestor.superview) {
        if (ancestor.clipsToBounds || ancestor == self.window) {
            rect = CGRectIntersection(rect, [self convertRect:ancestor.bounds fromView:ancestor]);
        }
    }
    return CGRectIsNull(rect) ? CGRectZero : rect;
}

- (BOOL)sendDesktopPosition:(CGPoint)point allowOutside:(BOOL)allowOutside {
    short x, y;
    BOOL valid = MouseMapPosition(MouseRectFromCGRect([self videoContentRect]),
                                  MouseRectFromCGRect([self visibleVideoRect]), point.x, point.y,
                                  streamWidth, streamHeight, allowOutside, &x, &y);
    if (!valid || LiSendMousePositionEvent(x, y, (short)streamWidth, (short)streamHeight) != 0) {
        return NO;
    }
    hasSentPosition = YES;
    lastSentX = x;
    lastSentY = y;
    return YES;
}

- (void)updatePointerForVideoGeometry {
    if (hasPointerLocation && self.window && mouseInputActive && mouseSettings.mode == MouseInputModeNativeDesktop) {
        pointerLocation = [self convertPoint:pointerWindowLocation fromView:self.window];
        [self sendDesktopPosition:pointerLocation allowOutside:desktopButtons != 0];
        if (@available(iOS 13.4, *)) {
            [mousePointerInteraction invalidate];
        }
    }
    [self updateCursorPresentation];
    [self updateMouseDiagnostics];
}

- (void)applyMouseSettings:(MouseInputSettings*)settings {
    if (mouseSettings.mode != settings.mode) {
        [self resetPointerInput];
    }
    mouseSettings = settings;
    if (@available(iOS 13.4, *)) {
        mouseHoverRecognizer.enabled = mouseInputActive && settings.mode == MouseInputModeNativeDesktop;
        [mousePointerInteraction invalidate];
    }

    if (settings.localCursor && settings.appearance != MouseCursorAppearanceNative) {
        if (!localCursorLayer) {
            localCursorLayer = [CAShapeLayer layer];
            localCursorLayer.zPosition = 100;
            [self.layer addSublayer:localCursorLayer];
        }
        BOOL windowsArrow = settings.appearance == MouseCursorAppearanceWindows;
        MouseCursorShape shape = windowsArrow ? MouseCursorShapeArrow : settings.cursorShape;
        UIBezierPath *path;
        if (shape == MouseCursorShapeDot) {
            path = [UIBezierPath bezierPathWithOvalInRect:CGRectMake(-0.22, -0.22, 0.44, 0.44)];
        } else if (shape == MouseCursorShapeCrosshair) {
            path = [UIBezierPath bezierPathWithRect:CGRectMake(-0.47, -0.045, 0.94, 0.09)];
            [path appendPath:[UIBezierPath bezierPathWithRect:CGRectMake(-0.045, -0.47, 0.09, 0.94)]];
        } else {
            path = [UIBezierPath bezierPath];
            [path moveToPoint:CGPointZero];
            [path addLineToPoint:CGPointMake(0.66, 0.64)];
            [path addLineToPoint:CGPointMake(0.40, 0.64)];
            [path addLineToPoint:CGPointMake(0.54, 0.92)];
            [path addLineToPoint:CGPointMake(0.40, 0.99)];
            [path addLineToPoint:CGPointMake(0.27, 0.71)];
            [path addLineToPoint:CGPointMake(0.09, 0.91)];
            [path closePath];
        }
        NSArray<UIColor*> *colors = @[UIColor.whiteColor, UIColor.yellowColor, UIColor.cyanColor, UIColor.magentaColor];
        [CATransaction begin];
        [CATransaction setDisableActions:YES];
        localCursorLayer.path = path.CGPath;
        localCursorLayer.fillColor = colors[windowsArrow ? 0 : settings.cursorColor].CGColor;
        localCursorLayer.strokeColor = UIColor.blackColor.CGColor;
        localCursorLayer.lineWidth = 0.05;
        localCursorLayer.lineJoin = kCALineJoinRound;
        [CATransaction commit];
    }
    [self updateCursorPresentation];
    [self updateMouseDiagnostics];
}

- (void)setMouseInputActive:(BOOL)active {
    if (active == mouseInputActive) {
        return;
    }
    if (!active) {
        [self resetPointerInput];
        if (@available(iOS 13.4, *)) {
            for (UIKey *key in hardwareKeysDown.allValues) {
                [KeyboardSupport sendKeyEvent:key down:NO];
            }
            [hardwareKeysDown removeAllObjects];
            [localShortcutKeys removeAllObjects];
        }
    }
    mouseInputActive = active;
    if (@available(iOS 13.4, *)) {
        mouseHoverRecognizer.enabled = active && mouseSettings.mode == MouseInputModeNativeDesktop;
        [mousePointerInteraction invalidate];
    }
    [self updateMouseDiagnostics];
}

- (void)resetPointerInput {
    if (@available(iOS 13.4, *)) {
        for (int button = BUTTON_LEFT; button <= BUTTON_X2; button++) {
            if (desktopButtons & MouseFlagForButton(button)) {
                MLSendDesktopMouseButton(BUTTON_ACTION_RELEASE, button);
            } else if ((lastMouseButtonMask & MouseFlagForButton(button)) || (x1Buttons & (1u << button))) {
                LiSendMouseButtonEvent(BUTTON_ACTION_RELEASE, button);
            }
        }
    }
    desktopButtons = lastMouseButtonMask = x1Buttons = 0;
    lastMouseX = lastMouseY = 0;
    accumulatedMouseDeltaX = accumulatedMouseDeltaY = 0;
    lastScrollTranslation = CGPointZero;
    scrollRemainderX = scrollRemainderY = 0;
    hasPointerLocation = hasSentPosition = NO;
    diagnosticsStart = diagnosticsHz = 0;
    diagnosticsSamples = 0;
    [self updateCursorPresentation];
    [self updateMouseDiagnostics];
}

- (void)updateCursorPresentation {
    if (!localCursorLayer) {
        return;
    }
    BOOL visible = mouseInputActive && mouseSettings.mode == MouseInputModeNativeDesktop &&
                   mouseSettings.localCursor && mouseSettings.appearance != MouseCursorAppearanceNative &&
                   hasPointerLocation && CGRectContainsPoint([self visibleVideoRect], pointerLocation);
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    BOOL useRemoteShape = mouseSettings.appearance == MouseCursorAppearanceWindows && remoteCursorLayer.contents != nil;
    localCursorLayer.hidden = !visible || useRemoteShape;
    remoteCursorLayer.hidden = !visible || !useRemoteShape;
    if (visible) {
        CGFloat zoom = [self convertRect:CGRectMake(0, 0, 1, 1) toView:self.window].size.width;
        CGFloat size = mouseSettings.cursorSize / MAX(zoom, 0.01);
        localCursorLayer.contentsScale = self.window.screen.scale * zoom;
        localCursorLayer.position = pointerLocation;
        localCursorLayer.transform = CATransform3DMakeScale(size, size, 1);
        if (useRemoteShape) {
            CGFloat scale = size / MAX(remoteCursorSize.width, remoteCursorSize.height);
            remoteCursorLayer.bounds = CGRectMake(0, 0, remoteCursorSize.width * scale, remoteCursorSize.height * scale);
            remoteCursorLayer.position = pointerLocation;
        }
    }
    [CATransaction commit];
}

- (void)setRemoteCursorPixels:(NSData*)pixels width:(uint8_t)width height:(uint8_t)height
                        hotX:(uint8_t)hotX hotY:(uint8_t)hotY {
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    if (width > 0 && height > 0 && pixels.length == (NSUInteger)width * height * 4) {
        CGColorSpaceRef colors = CGColorSpaceCreateDeviceRGB();
        CGDataProviderRef provider = CGDataProviderCreateWithCFData((__bridge CFDataRef)pixels);
        CGImageRef image = colors && provider ? CGImageCreate(width, height, 8, 32, width * 4, colors,
            kCGBitmapByteOrder32Little | kCGImageAlphaPremultipliedFirst,
            provider, NULL, NO, kCGRenderingIntentDefault) : NULL;
        if (!remoteCursorLayer) {
            remoteCursorLayer = [CALayer layer];
            remoteCursorLayer.zPosition = 100;
            [self.layer addSublayer:remoteCursorLayer];
        }
        remoteCursorSize = CGSizeMake(width, height);
        remoteCursorLayer.anchorPoint = CGPointMake((CGFloat)hotX / width, (CGFloat)hotY / height);
        remoteCursorLayer.contents = (__bridge id)image;
        if (image) {
            CGImageRelease(image);
        }
        if (provider) {
            CGDataProviderRelease(provider);
        }
        if (colors) {
            CGColorSpaceRelease(colors);
        }
    } else {
        remoteCursorLayer.contents = nil;
    }
    [CATransaction commit];
    [self updateCursorPresentation];
}

- (void)recordMouseSample {
    if (!mouseSettings.diagnostics && !self.performanceMeterActive) {
        return;
    }
    CFTimeInterval now = CACurrentMediaTime();
    if (!diagnosticsStart || now - diagnosticsStart > 2.0) {
        diagnosticsStart = now;
        diagnosticsSamples = 0;
        diagnosticsHz = 0;
        [self updateMouseDiagnostics];
    } else if (now - diagnosticsStart >= 0.25) {
        diagnosticsHz = ++diagnosticsSamples / (now - diagnosticsStart);
        diagnosticsStart = now;
        diagnosticsSamples = 0;
        [self updateMouseDiagnostics];
    } else {
        diagnosticsSamples++;
    }
}

- (void)recordRelativeMouseX:(short)x y:(short)y {
    hasSentPosition = YES;
    lastSentX = x;
    lastSentY = y;
    [self recordMouseSample];
}

- (double)currentPointerHz {
    // The rate is measured in 0.25 s windows; report zero once the pointer has been idle.
    CFTimeInterval now = CACurrentMediaTime();
    return diagnosticsStart && now - diagnosticsStart < 1.0 ? diagnosticsHz : 0;
}

- (NSString *)performanceInputSummary {
    NSString *kind = mouseSettings.mode == MouseInputModeNativeDesktop ? @"absolute" : @"relative";
    return [NSString stringWithFormat:@"%@ · %@ pointer %.0f Hz · host cursor %@",
            [MouseInputSettings nameForMode:mouseSettings.mode], kind, [self currentPointerHz],
            self.remoteCursorStatus ?: @"unverified"];
}

- (NSDictionary *)performanceInputValues {
    return @{
        @"mode": [MouseInputSettings nameForMode:mouseSettings.mode] ?: @"?",
        @"absolute": @(mouseSettings.mode == MouseInputModeNativeDesktop),
        @"pointer_hz": @(lround([self currentPointerHz])),
        @"host_cursor": self.remoteCursorStatus ?: @"unverified"
    };
}

- (void)updateMouseDiagnostics {
    mouseDiagnosticsLabel.hidden = !mouseSettings.diagnostics;
    if (!mouseSettings.diagnostics || !self.window) {
        return;
    }
    if (!mouseDiagnosticsLabel) {
        mouseDiagnosticsLabel = [[UILabel alloc] init];
        mouseDiagnosticsLabel.font = [UIFont monospacedDigitSystemFontOfSize:11 weight:UIFontWeightMedium];
        mouseDiagnosticsLabel.textColor = UIColor.whiteColor;
        mouseDiagnosticsLabel.backgroundColor = [UIColor.blackColor colorWithAlphaComponent:0.72];
        mouseDiagnosticsLabel.numberOfLines = 0;
        mouseDiagnosticsLabel.layer.zPosition = 101;
        [self addSubview:mouseDiagnosticsLabel];
    }
    CGRect video = [self videoContentRect];
    CGRect visible = [self visibleVideoRect];
    UIScreen *screen = self.window.screen;
    NSString *locked = @"n/a";
    if (@available(iOS 14.0, *)) {
        if (self.window.windowScene.pointerLockState) {
            locked = self.window.windowScene.pointerLockState.locked ? @"yes" : @"no";
        }
    }
    NSString *local = hasPointerLocation ? [NSString stringWithFormat:@"%.2f, %.2f pt", pointerLocation.x, pointerLocation.y] : @"—";
    NSString *remote = hasSentPosition ? [NSString stringWithFormat:@"%d, %d", lastSentX, lastSentY] : @"—";
    NSString *kind = mouseSettings.mode == MouseInputModeNativeDesktop ? @"Absolute" : @"Relative Δ";
    mouseDiagnosticsLabel.text = [NSString stringWithFormat:
        @"%@ · Pointer locked %@\nLocal %@ · %@ %@ · last %.0f events/s\n"
         "Screen %.0f×%.0f pt / %.0f×%.0f px · Stream %d×%d px\n"
         "Video %.1f, %.1f / %.1f×%.1f pt · Visible %.1f, %.1f / %.1f×%.1f pt\n"
         "Remote cursor %@",
        [MouseInputSettings nameForMode:mouseSettings.mode], locked, local, kind, remote, diagnosticsHz,
        screen.bounds.size.width, screen.bounds.size.height, screen.nativeBounds.size.width, screen.nativeBounds.size.height,
        streamWidth, streamHeight, video.origin.x, video.origin.y, video.size.width, video.size.height,
        visible.origin.x, visible.origin.y, visible.size.width, visible.size.height,
        self.remoteCursorStatus ?: @"unverified"];
    // Keep the overlay readable and stationary in the visible stream when it is zoomed.
    CGFloat zoom = [self convertRect:CGRectMake(0, 0, 1, 1) toView:self.window].size.width;
    mouseDiagnosticsLabel.transform = CGAffineTransformIdentity;
    CGSize size = [mouseDiagnosticsLabel sizeThatFits:CGSizeMake(MAX(1, visible.size.width * zoom - 16), CGFLOAT_MAX)];
    mouseDiagnosticsLabel.bounds = CGRectMake(0, 0, size.width + 8, size.height + 4);
    zoom = MAX(zoom, 0.01);
    mouseDiagnosticsLabel.transform = CGAffineTransformMakeScale(1 / zoom, 1 / zoom);
    mouseDiagnosticsLabel.center = CGPointMake(CGRectGetMinX(visible) + (size.width / 2 + 12) / zoom,
                                               CGRectGetMinY(visible) + (size.height / 2 + 12) / zoom);
}

- (void)mouseHoverChanged:(UIHoverGestureRecognizer*)gesture API_AVAILABLE(ios(13.4)) {
    if (!mouseInputActive || mouseSettings.mode != MouseInputModeNativeDesktop) {
        return;
    }
    if (desktopButtons) {
        // UIKit touch delivery owns the drag until the final button is released.
        return;
    }
    hasPointerLocation = gesture.state == UIGestureRecognizerStateBegan ||
                         gesture.state == UIGestureRecognizerStateChanged;
    if (hasPointerLocation) {
        pointerLocation = [gesture locationInView:self];
        pointerWindowLocation = [self convertPoint:pointerLocation toView:self.window];
        [self sendDesktopPosition:pointerLocation allowOutside:NO];
        [self recordMouseSample];
    }
    [self updateCursorPresentation];
}

- (void)handleDesktopPointerTouch:(UITouch*)touch withEvent:(UIEvent*)event API_AVAILABLE(ios(13.4)) {
    if (!mouseInputActive) {
        return;
    }
    if (touch.phase == UITouchPhaseCancelled) {
        [self resetPointerInput];
        return;
    }
    pointerLocation = [touch locationInView:self];
    pointerWindowLocation = [self convertPoint:pointerLocation toView:self.window];
    hasPointerLocation = YES;
    if (touch.phase == UITouchPhaseMoved) {
        [self sendDesktopPosition:pointerLocation allowOutside:desktopButtons != 0];
    } else if (touch.phase == UITouchPhaseBegan || touch.phase == UITouchPhaseEnded) {
        BOOL down = touch.phase == UITouchPhaseBegan;
        // On iPadOS 14 and later the ending event identifies the released button.
        NSUInteger mask = event.buttonMask;
        NSUInteger changed = down ? (mask & ~desktopButtons) :
            (desktopButtons & (mask ? mask : NSUIntegerMax));
        if (changed && (down ? [self sendDesktopPosition:pointerLocation allowOutside:NO] : YES)) {
            if (!down) {
                [self sendDesktopPosition:pointerLocation allowOutside:YES];
            }
            for (int button = BUTTON_LEFT; button <= BUTTON_X2; button++) {
                NSUInteger flag = MouseFlagForButton(button);
                if ((changed & flag) && MLSendDesktopMouseButton(down ? BUTTON_ACTION_PRESS : BUTTON_ACTION_RELEASE, button) == 0) {
                    desktopButtons ^= flag;
                }
            }
        }
    }
    [self updateCursorPresentation];
    [self recordMouseSample];
}

- (NSSet*)touchesWithoutDesktopPointer:(NSSet*)touches event:(UIEvent*)event {
    if (mouseSettings.mode != MouseInputModeNativeDesktop) {
        return touches;
    }
    if (@available(iOS 13.4, *)) {
        NSMutableSet *directTouches = nil;
        for (UITouch *touch in touches) {
            if (touch.type == UITouchTypeIndirectPointer) {
                [self handleDesktopPointerTouch:touch withEvent:event];
                if (!directTouches) {
                    directTouches = [touches mutableCopy];
                }
                [directTouches removeObject:touch];
            }
        }
        return directTouches ?: touches;
    }
    return touches;
}

- (uint16_t)getRotationFromAzimuthAngle:(float)azimuthAngle {
    // iOS reports azimuth of 0 when the stylus is pointing west, but Moonlight expects
    // rotation of 0 to mean the stylus is pointing north. Rotate the azimuth angle
    // clockwise by 90 degrees to convert from iOS to Moonlight rotation conventions.
    int32_t rotationAngle = (azimuthAngle - M_PI_2) * (180.f / M_PI);
    if (rotationAngle < 0) {
        rotationAngle += 360;
    }
    return (uint16_t)rotationAngle;
}

- (uint8_t)getTiltFromAltitudeAngle:(float)altitudeAngle {
    // iOS reports an altitude of 0 when the stylus is parallel to the touch surface,
    // while Moonlight expects a tilt of 0 when the stylus is perpendicular to the surface.
    // Subtract the tilt angle from 90 to convert from iOS to Moonlight tilt conventions.
    uint8_t altitudeDegs = abs((int16_t)(altitudeAngle * (180.f / M_PI)));
    return 90 - MIN(90, altitudeDegs);
}

- (BOOL)sendStylusEvent:(UITouch*)event {
    uint8_t type;
    
    // Don't touch stylus events if the host doesn't support them. We want to pass
    // them as normal touches for legacy hosts that don't understand pen events.
    if (!(LiGetHostFeatureFlags() & LI_FF_PEN_TOUCH_EVENTS)) {
        return NO;
    }
    
    switch (event.phase) {
        case UITouchPhaseBegan:
            type = LI_TOUCH_EVENT_DOWN;
            break;
        case UITouchPhaseMoved:
            type = LI_TOUCH_EVENT_MOVE;
            break;
        case UITouchPhaseEnded:
            type = LI_TOUCH_EVENT_UP;
            break;
        case UITouchPhaseCancelled:
            type = LI_TOUCH_EVENT_CANCEL;
            break;
        default:
            return YES;
    }

    CGPoint location = [self adjustCoordinatesForVideoArea:[event locationInView:self]];
    CGSize videoSize = [self getVideoAreaSize];
    
    return LiSendPenEvent(type, LI_TOOL_TYPE_PEN, 0, location.x / videoSize.width, location.y / videoSize.height,
                          (event.force / event.maximumPossibleForce) / sin(event.altitudeAngle),
                          0.0f, 0.0f,
                          [self getRotationFromAzimuthAngle:[event azimuthAngleInView:self]],
                          [self getTiltFromAltitudeAngle:event.altitudeAngle]) != LI_ERR_UNSUPPORTED;
}

- (void)sendStylusHoverEvent:(UIHoverGestureRecognizer*)gesture API_AVAILABLE(ios(13.0)) {
    if ([onScreenControls isEditing]) {
        // The Pencil is arranging the on-screen controls, not pointing at the PC.
        return;
    }
    uint8_t type;

    switch (gesture.state) {
        case UIGestureRecognizerStateBegan:
        case UIGestureRecognizerStateChanged:
            type = LI_TOUCH_EVENT_HOVER;
            break;

        case UIGestureRecognizerStateEnded:
            type = LI_TOUCH_EVENT_HOVER_LEAVE;
            break;

        default:
            return;
    }

    CGPoint location = [self adjustCoordinatesForVideoArea:[gesture locationInView:self]];
    CGSize videoSize = [self getVideoAreaSize];
    
    float distance = 0.0f;
#if defined(__IPHONE_16_1) || defined(__TVOS_16_1)
    if (@available(iOS 16.1, *)) {
        distance = gesture.zOffset;
    }
#endif
    
    uint16_t rotationAngle = LI_ROT_UNKNOWN;
    uint8_t tiltAngle = LI_TILT_UNKNOWN;
#if defined(__IPHONE_16_4) || defined(__TVOS_16_4)
    if (@available(iOS 16.4, *)) {
        rotationAngle = [self getRotationFromAzimuthAngle:[gesture azimuthAngleInView:self]];
        tiltAngle = [self getTiltFromAltitudeAngle:gesture.altitudeAngle];
    }
#endif
    
    LiSendPenEvent(type, LI_TOOL_TYPE_PEN, 0, location.x / videoSize.width, location.y / videoSize.height,
                   distance, 0.0f, 0.0f, rotationAngle, tiltAngle);
}

#endif

- (void)touchesBegan:(NSSet *)touches withEvent:(UIEvent *)event {
#if !TARGET_OS_TV
    touches = [self touchesWithoutDesktopPointer:touches event:event];
    if (touches.count == 0) {
        return;
    }
#endif
    if ([self handleMouseButtonEvent:BUTTON_ACTION_PRESS
                          forTouches:touches
                           withEvent:event]) {
        // If it's a mouse event, we're done
        return;
    }
    
    Log(LOG_D, @"Touch down");
    
    // Notify of user interaction and start expiration timer
    [self startInteractionTimer];
    
#if !TARGET_OS_TV
    if (@available(iOS 13.4, *)) {
        for (UITouch* touch in touches) {
            if (touch.type == UITouchTypePencil) {
                if ([self sendStylusEvent:touch]) {
                    return;
                }
            }
        }
    }
#endif
    
    if (![onScreenControls handleTouchDownEvent:touches]) {
        // We still inform the touch handler even if we're going trigger the
        // keyboard activation gesture. This is important to ensure the touch
        // handler has a consistent view of touch events to correctly suppress
        // activation of one or two finger gestures when a three finger gesture
        // is triggered.
        [touchHandler touchesBegan:touches withEvent:event];
        
        if ([[event allTouches] count] == 3) {
            if (isInputingText) {
                Log(LOG_D, @"Closing the keyboard");
                [keyInputField resignFirstResponder];
                isInputingText = false;
            } else {
                Log(LOG_D, @"Opening the keyboard");
                // Prepare the textbox used to capture keyboard events.
                keyInputField.delegate = self;
                keyInputField.text = @"0";
#if !TARGET_OS_TV
                // Prepare the toolbar above the keyboard for more options
                UIToolbar *customToolbarView = [[UIToolbar alloc] initWithFrame:CGRectMake(0, 0, self.bounds.size.width, 44)];
                
                UIBarButtonItem *doneBarButton = [self createButtonWithImageNamed:@"DoneIcon.png" backgroundColor:[UIColor clearColor] target:self action:@selector(toolbarButtonClicked:) keyCode:0x00 isToggleable:NO];
                UIBarButtonItem *windowsBarButton = [self createButtonWithImageNamed:@"WindowsIcon.png" backgroundColor:[UIColor blackColor] target:self action:@selector(toolbarButtonClicked:) keyCode:0x5B isToggleable:YES];
                UIBarButtonItem *tabBarButton = [self createButtonWithImageNamed:@"TabIcon.png" backgroundColor:[UIColor blackColor] target:self action:@selector(toolbarButtonClicked:) keyCode:0x09 isToggleable:NO];
                UIBarButtonItem *shiftBarButton = [self createButtonWithImageNamed:@"ShiftIcon.png" backgroundColor:[UIColor blackColor] target:self action:@selector(toolbarButtonClicked:) keyCode:0xA0 isToggleable:YES];
                UIBarButtonItem *escapeBarButton = [self createButtonWithImageNamed:@"EscapeIcon.png" backgroundColor:[UIColor blackColor] target:self action:@selector(toolbarButtonClicked:) keyCode:0x1B isToggleable:NO];
                UIBarButtonItem *controlBarButton = [self createButtonWithImageNamed:@"ControlIcon.png" backgroundColor:[UIColor blackColor] target:self action:@selector(toolbarButtonClicked:) keyCode:0xA2 isToggleable:YES];
                UIBarButtonItem *altBarButton = [self createButtonWithImageNamed:@"AltIcon.png" backgroundColor:[UIColor blackColor] target:self action:@selector(toolbarButtonClicked:) keyCode:0xA4 isToggleable:YES];
                UIBarButtonItem *deleteBarButton = [self createButtonWithImageNamed:@"DeleteIcon.png" backgroundColor:[UIColor blackColor] target:self action:@selector(toolbarButtonClicked:) keyCode:0x2E isToggleable:NO];
                UIBarButtonItem *flexibleSpace = [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemFlexibleSpace target:nil action:nil];
                
                [customToolbarView setItems:[NSArray arrayWithObjects:doneBarButton, windowsBarButton, escapeBarButton, tabBarButton, shiftBarButton, controlBarButton, altBarButton, deleteBarButton, flexibleSpace, nil]];
                keyInputField.inputAccessoryView = customToolbarView;
#endif
                [keyInputField becomeFirstResponder];
                [keyInputField addTarget:self action:@selector(onKeyboardPressed:) forControlEvents:UIControlEventEditingChanged];
                
                // Undo causes issues for our state management, so turn it off
                [keyInputField.undoManager disableUndoRegistration];
                
                isInputingText = true;
            }
        }
    }
}

- (UIBarButtonItem *)createButtonWithImageNamed:(NSString *)imageName backgroundColor:(UIColor *)backgroundColor target:(id)target action:(SEL)action keyCode:(NSInteger)keyCode isToggleable:(BOOL)isToggleable {
    UIImage *image = [UIImage imageNamed:imageName];
    UIButton *button = [UIButton buttonWithType:UIButtonTypeCustom];
    [button setImage:image forState:UIControlStateNormal];
    button.frame = CGRectMake(0, 0, 30, 30);
    button.imageView.contentMode = UIViewContentModeScaleAspectFit;
    button.imageView.backgroundColor = backgroundColor;
    button.imageView.layer.cornerRadius = 10.0;
    button.imageEdgeInsets = UIEdgeInsetsMake(6, 6, 6, 6);
    [button addTarget:target action:action forControlEvents:UIControlEventTouchUpInside];
    objc_setAssociatedObject(button, "keyCode", @(keyCode), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    objc_setAssociatedObject(button, "isToggleable", @(isToggleable), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    objc_setAssociatedObject(button, "isOn", @(NO), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    UIBarButtonItem *barButton = [[UIBarButtonItem alloc] initWithCustomView:button];
    return barButton;
}

- (void)toolbarButtonClicked:(UIButton *)sender {
    BOOL isToggleable = [objc_getAssociatedObject(sender, "isToggleable") boolValue];
    BOOL isOn = [objc_getAssociatedObject(sender, "isOn") boolValue];
    if (isToggleable){
        isOn = !isOn;
        // Update the button's appearance based on its new state
        if (isOn) {
            sender.imageView.backgroundColor = [UIColor lightGrayColor];
        } else {
            sender.imageView.backgroundColor = [UIColor blackColor];
        }
    }
    // Update the new on/off state of the button
    objc_setAssociatedObject(sender, "isOn", @(isOn), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    // Get the keyCode parameter and convert to short for key press event
    short keyCode = [objc_getAssociatedObject(sender, "keyCode") shortValue];
    // Close keyboard if done button clicked
    if (!keyCode) {
        [keyInputField resignFirstResponder];
        isInputingText = false;
    }
    else {
        // Send key press event using keyCode parameter, toggle if necessary
        if (isToggleable){
            if (isOn){
                LiSendKeyboardEvent(keyCode, KEY_ACTION_DOWN, 0);
                [keysDown addObject:@(keyCode)];
            } else {
                LiSendKeyboardEvent(keyCode, KEY_ACTION_UP, 0);
                [keysDown removeObject:@(keyCode)];
            }
        }
        else {
            LiSendKeyboardEvent(keyCode, KEY_ACTION_DOWN, 0);
            usleep(50 * 1000);
            LiSendKeyboardEvent(keyCode, KEY_ACTION_UP, 0);
        }
    }
}

- (BOOL)handleMouseButtonEvent:(int)buttonAction forTouches:(NSSet *)touches withEvent:(UIEvent *)event {
#if !TARGET_OS_TV
    if (@available(iOS 13.4, *)) {
        UITouch* touch = [touches anyObject];
        if (touch.type == UITouchTypeIndirectPointer) {
            if (!mouseInputActive || mouseSettings.mode == MouseInputModeRawGaming) {
                return YES;
            }
            if (@available(iOS 14.0, *)) {
                if ([GCMouse current] != nil) {
                    // We'll handle this with GCMouse. Do nothing here.
                    return YES;
                }
            }
            
            UIEventButtonMask normalizedButtonMask;
            
            // iOS 14 includes the released button in the buttonMask for the release
            // event, while iOS 13 does not. Normalize that behavior here.
            if (@available(iOS 14.0, *)) {
                if (buttonAction == BUTTON_ACTION_RELEASE) {
                    normalizedButtonMask = lastMouseButtonMask & ~event.buttonMask;
                }
                else {
                    normalizedButtonMask = event.buttonMask;
                }
            }
            else {
                normalizedButtonMask = event.buttonMask;
            }
            
            UIEventButtonMask changedButtons = lastMouseButtonMask ^ normalizedButtonMask;
                        
            for (int i = BUTTON_LEFT; i <= BUTTON_X2; i++) {
                UIEventButtonMask buttonFlag = MouseFlagForButton(i);
                if (changedButtons & buttonFlag) {
                    LiSendMouseButtonEvent(buttonAction, i);
                }
            }
            
            lastMouseButtonMask = normalizedButtonMask;
            return YES;
        }
    }
#endif
    
    return NO;
}

- (void)touchesMoved:(NSSet *)touches withEvent:(UIEvent *)event {
#if !TARGET_OS_TV
    touches = [self touchesWithoutDesktopPointer:touches event:event];
    if (touches.count == 0) {
        return;
    }
    if (@available(iOS 13.4, *)) {
        for (UITouch* touch in touches) {
            if (touch.type == UITouchTypePencil) {
                if ([self sendStylusEvent:touch]) {
                    return;
                }
            }
        }
        
        UITouch *touch = [touches anyObject];
        if (touch.type == UITouchTypeIndirectPointer) {
            if (!mouseInputActive || mouseSettings.mode == MouseInputModeRawGaming) {
                return;
            }
            if (@available(iOS 14.0, *)) {
                if ([GCMouse current] != nil) {
                    // We'll handle this with GCMouse. Do nothing here.
                    return;
                }
            }
            
            // We must handle this event to properly support
            // drags while the middle, X1, or X2 mouse buttons are
            // held down. For some reason, left and right buttons
            // don't require this, but we do it anyway for them too.
            // Cursor movement without a button held down is handled
            // in pointerInteraction:regionForRequest:defaultRegion.
            [self updateCursorLocation:[touch locationInView:self] isMouse:YES];
            return;
        }
    }
#endif
    
    hasUserInteracted = YES;
    
    if (![onScreenControls handleTouchMovedEvent:touches]) {
        [touchHandler touchesMoved:touches withEvent:event];
    }
}

#if !TARGET_OS_TV
// Key commands only run for presses this view leaves unhandled, and every key goes to the PC,
// so Sunlink's shortcuts are picked out here. Command-Shift-M would otherwise reach Windows as
// Windows-Shift-M.
- (BOOL)handleLocalShortcut:(NSSet<UIPress *> *)presses API_AVAILABLE(ios(13.4)) {
    if (!self.localShortcutHandler) {
        return NO;
    }
    UIKeyModifierFlags relevant = UIKeyModifierCommand | UIKeyModifierShift | UIKeyModifierControl | UIKeyModifierAlternate;
    for (UIPress *press in presses) {
        UIKey *key = press.key;
        if (!key || (key.modifierFlags & relevant) != (UIKeyModifierCommand | UIKeyModifierShift) ||
            (key.keyCode != UIKeyboardHIDUsageKeyboardM && key.keyCode != UIKeyboardHIDUsageKeyboardP)) {
            continue;
        }
        // Command and Shift already reached the PC as the Windows and Shift keys. Tap Control
        // so that releasing the Windows key later does not open the Start menu.
        for (UIKey *held in hardwareKeysDown.allValues) {
            if (held.keyCode == UIKeyboardHIDUsageKeyboardLeftGUI || held.keyCode == UIKeyboardHIDUsageKeyboardRightGUI) {
                LiSendKeyboardEvent((short)0x80A2, KEY_ACTION_DOWN, 0);
                LiSendKeyboardEvent((short)0x80A2, KEY_ACTION_UP, 0);
                break;
            }
        }
        [localShortcutKeys addObject:@(key.keyCode)];
        self.localShortcutHandler(key.keyCode);
        return YES;
    }
    return NO;
}
#endif

- (void)pressesBegan:(NSSet<UIPress *> *)presses withEvent:(UIPressesEvent *)event {
    BOOL handled = NO;
    
#if !TARGET_OS_TV
    if (@available(iOS 13.4, *)) {
        if ([self handleLocalShortcut:presses]) {
            return;
        }
    }
#endif
    
    if (@available(iOS 13.4, tvOS 13.4, *)) {
        for (UIPress* press in presses) {
#if !TARGET_OS_TV
            // A new press of a shortcut letter goes to the PC, so its release must too, even
            // if the release of the shortcut itself went to the settings sheet instead.
            if (press.key) {
                [localShortcutKeys removeObject:@(press.key.keyCode)];
            }
#endif
            // For now, we'll treated it as handled if we handle at least one of the
            // UIPress events inside the set.
            if ([KeyboardSupport sendKeyEventForPress:press down:YES]) {
                // This will prevent the legacy UITextField from receiving the event
                handled = YES;
#if !TARGET_OS_TV
                if (press.key) {
                    hardwareKeysDown[@(press.key.keyCode)] = press.key;
                }
#endif
            }
        }
    }
    
    if (!handled) {
        [super pressesBegan:presses withEvent:event];
    }
}

- (void)pressesEnded:(NSSet<UIPress *> *)presses withEvent:(UIPressesEvent *)event {
    BOOL handled = NO;
    
    if (@available(iOS 13.4, tvOS 13.4, *)) {
        for (UIPress* press in presses) {
#if !TARGET_OS_TV
            // The letter of a Sunlink shortcut never went down on the PC.
            if (press.key && [localShortcutKeys containsObject:@(press.key.keyCode)]) {
                [localShortcutKeys removeObject:@(press.key.keyCode)];
                handled = YES;
                continue;
            }
#endif
            // For now, we'll treated it as handled if we handle at least one of the
            // UIPress events inside the set.
            if ([KeyboardSupport sendKeyEventForPress:press down:NO]) {
                // This will prevent the legacy UITextField from receiving the event
                handled = YES;
#if !TARGET_OS_TV
                if (press.key) {
                    [hardwareKeysDown removeObjectForKey:@(press.key.keyCode)];
                }
#endif
            }
        }
    }
    
    if (!handled) {
        [super pressesEnded:presses withEvent:event];
    }
}

- (void)pressesCancelled:(NSSet<UIPress *> *)presses withEvent:(UIPressesEvent *)event {
#if !TARGET_OS_TV
    if (@available(iOS 13.4, *)) {
        for (UIPress *press in presses) {
            if (press.key) {
                [localShortcutKeys removeObject:@(press.key.keyCode)];
            }
            if (press.key && hardwareKeysDown[@(press.key.keyCode)]) {
                [KeyboardSupport sendKeyEvent:press.key down:NO];
                [hardwareKeysDown removeObjectForKey:@(press.key.keyCode)];
            }
        }
    }
#endif
    [super pressesCancelled:presses withEvent:event];
}

- (void)touchesEnded:(NSSet *)touches withEvent:(UIEvent *)event {
#if !TARGET_OS_TV
    touches = [self touchesWithoutDesktopPointer:touches event:event];
    if (touches.count == 0) {
        return;
    }
#endif
    if ([self handleMouseButtonEvent:BUTTON_ACTION_RELEASE
                          forTouches:touches
                           withEvent:event]) {
        // If it's a mouse event, we're done
        return;
    }
    
    Log(LOG_D, @"Touch up");
    
    hasUserInteracted = YES;
    
#if !TARGET_OS_TV
    if (@available(iOS 13.4, *)) {
        for (UITouch* touch in touches) {
            if (touch.type == UITouchTypePencil) {
                if ([self sendStylusEvent:touch]) {
                    return;
                }
            }
        }
    }
#endif
    
    if (![onScreenControls handleTouchUpEvent:touches]) {
        [touchHandler touchesEnded:touches withEvent:event];
    }
}

- (void)touchesCancelled:(NSSet *)touches withEvent:(UIEvent *)event {
#if !TARGET_OS_TV
    touches = [self touchesWithoutDesktopPointer:touches event:event];
    if (touches.count == 0 || [self handleMouseButtonEvent:BUTTON_ACTION_RELEASE forTouches:touches withEvent:event]) {
        return;
    }
#endif
    // A cancelled touch never ends, so release any on-screen button or stick it was holding.
    [onScreenControls handleTouchUpEvent:touches];
    [touchHandler touchesCancelled:touches withEvent:event];
#if !TARGET_OS_TV
    if (@available(iOS 13.4, *)) {
        for (UITouch* touch in touches) {
            if (touch.type == UITouchTypePencil) {
                [self sendStylusEvent:touch];
            }
        }
    }
#endif
}

#if !TARGET_OS_TV
- (BOOL)gestureRecognizer:(UIGestureRecognizer*)gesture
    shouldRecognizeSimultaneouslyWithGestureRecognizer:(UIGestureRecognizer*)otherGesture {
    // Continuous hover must not prevent trackpad scrolling or zoom gestures.
    return gesture == mouseHoverRecognizer || otherGesture == mouseHoverRecognizer;
}

- (void) updateCursorLocation:(CGPoint)location isMouse:(BOOL)isMouse {
    CGPoint normalizedLocation = [self adjustCoordinatesForVideoArea:location];
    CGSize videoSize = [self getVideoAreaSize];
    
    // Send the mouse position relative to the video region if it has changed
    // if we're receiving coordinates from a real mouse.
    //
    // NB: It is important for functionality (not just optimization) to only
    // send it if the value has changed. We will receive one of these events
    // any time the user presses a modifier key, which can result in errant
    // mouse motion when using a Citrix X1 mouse.
    if (normalizedLocation.x != lastMouseX || normalizedLocation.y != lastMouseY || !isMouse) {
        if (lastMouseX != 0 || lastMouseY != 0 || !isMouse) {
            LiSendMousePositionEvent(normalizedLocation.x, normalizedLocation.y, videoSize.width, videoSize.height);
        }
        
        if (isMouse) {
            lastMouseX = normalizedLocation.x;
            lastMouseY = normalizedLocation.y;
        }
    }
}

- (UIPointerRegion *)pointerInteraction:(UIPointerInteraction *)interaction
                       regionForRequest:(UIPointerRegionRequest *)request
                          defaultRegion:(UIPointerRegion *)defaultRegion API_AVAILABLE(ios(13.4)) {
    if (!mouseInputActive) {
        return nil;
    }
    if (mouseSettings.mode == MouseInputModeNativeDesktop) {
        CGRect visible = [self visibleVideoRect];
        if (CGRectIsEmpty(visible) || !CGRectContainsPoint(visible, request.location) ||
            (mouseSettings.localCursor && mouseSettings.appearance == MouseCursorAppearanceNative)) {
            return nil;
        }
        return [UIPointerRegion regionWithRect:visible identifier:nil];
    }
    if (mouseSettings.mode == MouseInputModeRawGaming) {
        return nil; // UIKit hides the pointer when the system grants pointer lock.
    }
    if (@available(iOS 14.0, *)) {
        if ([GCMouse current] != nil) {
            // We'll handle this with GCMouse. Do nothing here.
            return nil;
        }
    }
    
    // Move the cursor on the host if no buttons are pressed.
    // Motion with buttons pressed in handled in touchesMoved:
    if (lastMouseButtonMask == 0) {
        [self updateCursorLocation:request.location isMouse:YES];
    }
    
    // The pointer interaction should cover the video region only
    return [UIPointerRegion regionWithRect:[self videoContentRect] identifier:nil];
}

- (UIPointerStyle *)pointerInteraction:(UIPointerInteraction *)interaction styleForRegion:(UIPointerRegion *)region  API_AVAILABLE(ios(13.4)) {
    // UIKit only receives a region for Legacy or a desktop cursor override.
    return [UIPointerStyle hiddenPointerStyle];
}

- (void)mouseWheelMovedContinuous:(UIPanGestureRecognizer *)gesture {
    if (!mouseInputActive) {
        return;
    }
    if (mouseSettings.mode != MouseInputModeLegacy) {
        [self handleConfiguredScroll:gesture continuous:YES];
        return;
    }
    switch (gesture.state) {
        case UIGestureRecognizerStateBegan:
        case UIGestureRecognizerStateChanged:
            break;
        
        case UIGestureRecognizerStateEnded:
        default:
            // Ignore recognition failure and other states
            lastScrollTranslation = CGPointMake(0, 0);
            return;
    }
    
    CGPoint currentScrollTranslation = [gesture translationInView:self];
    const short translationMultiplier = 120 * 20; // WHEEL_DELTA * 20
    
    {
        short translationDeltaY = ((currentScrollTranslation.y - lastScrollTranslation.y) / self.bounds.size.height) * translationMultiplier;
        if (translationDeltaY != 0) {
            LiSendHighResScrollEvent(translationDeltaY);
            lastScrollTranslation = currentScrollTranslation;
        }
    }

    {
        short translationDeltaX = ((currentScrollTranslation.x - lastScrollTranslation.x) / self.bounds.size.width) * translationMultiplier;
        if (translationDeltaX != 0) {
            // Direction is reversed from vertical scrolling
            LiSendHighResHScrollEvent(-translationDeltaX);
            lastScrollTranslation = currentScrollTranslation;
        }
    }
}

- (void)mouseWheelMovedDiscrete:(UIPanGestureRecognizer *)gesture {
    if (!mouseInputActive) {
        return;
    }
    if (mouseSettings.mode != MouseInputModeLegacy) {
        [self handleConfiguredScroll:gesture continuous:NO];
        return;
    }
    switch (gesture.state) {
        case UIGestureRecognizerStateBegan:
        case UIGestureRecognizerStateChanged:
            break;
        
        case UIGestureRecognizerStateEnded:
        default:
            // Ignore recognition failure and other states
            lastScrollTranslation = CGPointMake(0, 0);
            return;
    }
    
    // Using velocityInView is 0 for discrete scroll events
    // when scrolling very slowly, but translationInView does work.
    CGPoint currentScrollTranslation = [gesture translationInView:self];
    
    {
        short translationDeltaY = currentScrollTranslation.y - lastScrollTranslation.y;
        if (translationDeltaY != 0) {
            LiSendScrollEvent(translationDeltaY > 0 ? 1 : -1);
        }
    }

    {
        short translationDeltaX = currentScrollTranslation.x - lastScrollTranslation.x;
        if (translationDeltaX != 0) {
            // Direction is reversed from vertical scrolling
            LiSendHScrollEvent(translationDeltaX < 0 ? 1 : -1);
        }
    }
    
    lastScrollTranslation = currentScrollTranslation;
}

- (void)handleConfiguredScroll:(UIPanGestureRecognizer*)gesture continuous:(BOOL)continuous {
    if (gesture.state != UIGestureRecognizerStateBegan && gesture.state != UIGestureRecognizerStateChanged) {
        if (continuous) {
            scrollRemainderX = scrollRemainderY = 0;
        }
        return;
    }
    CGPoint delta = [gesture translationInView:self];
    [gesture setTranslation:CGPointZero inView:self];
    if (mouseSettings.mode == MouseInputModeNativeDesktop &&
        (!hasPointerLocation || ![self sendDesktopPosition:pointerLocation allowOutside:NO])) {
        return;
    }

    double direction = mouseSettings.invertScroll ? -1 : 1;
    if (continuous && self.bounds.size.width > 0 && self.bounds.size.height > 0) {
        short y = MouseTakeRelativeDelta(&scrollRemainderY, direction * delta.y * 2400 / self.bounds.size.height);
        short x = MouseTakeRelativeDelta(&scrollRemainderX, -direction * delta.x * 2400 / self.bounds.size.width);
        if (y) {
            LiSendHighResScrollEvent(y);
        }
        if (x) {
            LiSendHighResHScrollEvent(x);
        }
    } else if (!continuous) {
        if (delta.y) {
            LiSendScrollEvent((delta.y > 0 ? 1 : -1) * direction);
        }
        if (delta.x) {
            LiSendHScrollEvent((delta.x < 0 ? 1 : -1) * direction);
        }
    }
}

#endif

- (BOOL)gestureRecognizerShouldBegin:(UIGestureRecognizer *)gestureRecognizer {
    if (@available(iOS 13.0, *)) {
        // Disable the 3 finger tap gestures that trigger the copy/paste/undo toolbar on iOS 13+
        return gestureRecognizer.name == nil || ![gestureRecognizer.name hasPrefix:@"kbProductivity."];
    }
    else {
        return YES;
    }
}

- (BOOL)textFieldShouldReturn:(UITextField *)textField {
    // This method is called when the "Return" key is pressed.
    LiSendKeyboardEvent(0x0d, KEY_ACTION_DOWN, 0);
    usleep(50 * 1000);
    LiSendKeyboardEvent(0x0d, KEY_ACTION_UP, 0);
    return NO;
}

- (void)textFieldDidEndEditing:(UITextField *)textField {
    for (NSNumber* keyCode in keysDown) {
        LiSendKeyboardEvent([keyCode shortValue], KEY_ACTION_UP, 0);
    }
    [keysDown removeAllObjects];
}

- (void)onKeyboardPressed:(UITextField *)textField {
    NSString* inputText = textField.text;
    dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_HIGH, 0), ^{
        // If the text became empty, we know the user pressed the backspace key.
        if ([inputText isEqual:@""]) {
            LiSendKeyboardEvent(0x08, KEY_ACTION_DOWN, 0);
            usleep(50 * 1000);
            LiSendKeyboardEvent(0x08, KEY_ACTION_UP, 0);
        } else {
            // Character 0 will be our known sentinel value
            
            // Check if any characters exist which can't be represented in a basic key event
            for (int i = 1; i < [inputText length]; i++) {
                struct KeyEvent event = [KeyboardSupport translateKeyEvent:[inputText characterAtIndex:i] withModifierFlags:0];
                if (event.keycode == 0) {
                    // We found an unknown key, so send the entire string as UTF-8
                    const char* utf8String = [inputText UTF8String];
                    
                    // Skip the first character which is our sentinel
                    LiSendUtf8TextEvent(utf8String + 1, (int)strlen(utf8String) - 1);
                    return;
                }
            }
            
            // We didn't find any unknown characters, so send them all as basic key events
            for (int i = 1; i < [inputText length]; i++) {
                struct KeyEvent event = [KeyboardSupport translateKeyEvent:[inputText characterAtIndex:i] withModifierFlags:0];
                assert(event.keycode != 0);
                [self sendLowLevelEvent:event];
            }
        }
    });
    
    // Reset text field back to known state
    textField.text = @"0";
    
    // Move the insertion point back to the end of the text box
    UITextRange *textRange = [textField textRangeFromPosition:textField.endOfDocument toPosition:textField.endOfDocument];
    [textField setSelectedTextRange:textRange];
}

- (void)specialCharPressed:(UIKeyCommand *)cmd {
    struct KeyEvent event = [KeyboardSupport translateKeyEvent:0x20 withModifierFlags:[cmd modifierFlags]];
    event.keycode = [[dictCodes valueForKey:[cmd input]] intValue];
    [self sendLowLevelEvent:event];
}

- (void)keyPressed:(UIKeyCommand *)cmd {
    struct KeyEvent event = [KeyboardSupport translateKeyEvent:[[cmd input] characterAtIndex:0] withModifierFlags:[cmd modifierFlags]];
    [self sendLowLevelEvent:event];
}

- (void)sendLowLevelEvent:(struct KeyEvent)event {
    dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_HIGH, 0), ^{
        // When we want to send a modified key (like uppercase letters) we need to send the
        // modifier ("shift") seperately from the key itself.
        if (event.modifier != 0) {
            LiSendKeyboardEvent(event.modifierKeycode, KEY_ACTION_DOWN, event.modifier);
        }
        // Let the host know these are not (necessarily) normalized to US English scancodes
        LiSendKeyboardEvent2(event.keycode, KEY_ACTION_DOWN, event.modifier, SS_KBE_FLAG_NON_NORMALIZED);
        usleep(50 * 1000);
        LiSendKeyboardEvent2(event.keycode, KEY_ACTION_UP, event.modifier, SS_KBE_FLAG_NON_NORMALIZED);
        if (event.modifier != 0) {
            LiSendKeyboardEvent(event.modifierKeycode, KEY_ACTION_UP, event.modifier);
        }
    });
}

- (BOOL)canBecomeFirstResponder {
    return YES;
}

- (NSArray<UIKeyCommand *> *)keyCommands
{
    NSString *charset = @"qwertyuiopasdfghjklzxcvbnm1234567890\t§[]\\'\"/.,`<>-´ç+`¡'º;ñ= ";
    
    NSMutableArray<UIKeyCommand *> * commands = [NSMutableArray<UIKeyCommand *> array];
    dictCodes = [[NSDictionary alloc] initWithObjectsAndKeys: [NSNumber numberWithInt: 0x0d], @"\r", [NSNumber numberWithInt: 0x08], @"\b", [NSNumber numberWithInt: 0x1b], UIKeyInputEscape, [NSNumber numberWithInt: 0x28], UIKeyInputDownArrow, [NSNumber numberWithInt: 0x26], UIKeyInputUpArrow, [NSNumber numberWithInt: 0x25], UIKeyInputLeftArrow, [NSNumber numberWithInt: 0x27], UIKeyInputRightArrow, nil];
    
    [charset enumerateSubstringsInRange:NSMakeRange(0, charset.length)
                                options:NSStringEnumerationByComposedCharacterSequences
                             usingBlock:^(NSString *substring, NSRange substringRange, NSRange enclosingRange, BOOL *stop) {
                                 [commands addObject:[UIKeyCommand keyCommandWithInput:substring modifierFlags:0 action:@selector(keyPressed:)]];
                                 [commands addObject:[UIKeyCommand keyCommandWithInput:substring modifierFlags:UIKeyModifierShift action:@selector(keyPressed:)]];
                                 [commands addObject:[UIKeyCommand keyCommandWithInput:substring modifierFlags:UIKeyModifierControl action:@selector(keyPressed:)]];
                                 [commands addObject:[UIKeyCommand keyCommandWithInput:substring modifierFlags:UIKeyModifierAlternate action:@selector(keyPressed:)]];
                             }];
    
    for (NSString *c in [dictCodes keyEnumerator]) {
        [commands addObject:[UIKeyCommand keyCommandWithInput:c
                                                modifierFlags:0
                                                       action:@selector(specialCharPressed:)]];
        [commands addObject:[UIKeyCommand keyCommandWithInput:c
                                                modifierFlags:UIKeyModifierShift
                                                       action:@selector(specialCharPressed:)]];
        [commands addObject:[UIKeyCommand keyCommandWithInput:c
                                                modifierFlags:UIKeyModifierShift | UIKeyModifierAlternate
                                                       action:@selector(specialCharPressed:)]];
        [commands addObject:[UIKeyCommand keyCommandWithInput:c
                                                modifierFlags:UIKeyModifierShift | UIKeyModifierControl
                                                       action:@selector(specialCharPressed:)]];
        [commands addObject:[UIKeyCommand keyCommandWithInput:c
                                                modifierFlags:UIKeyModifierControl
                                                       action:@selector(specialCharPressed:)]];
        [commands addObject:[UIKeyCommand keyCommandWithInput:c
                                                modifierFlags:UIKeyModifierControl | UIKeyModifierAlternate
                                                       action:@selector(specialCharPressed:)]];
        [commands addObject:[UIKeyCommand keyCommandWithInput:c
                                                modifierFlags:UIKeyModifierAlternate
                                                       action:@selector(specialCharPressed:)]];
    }
    
    return commands;
}

- (void)connectedStateDidChangeWithIdentifier:(NSUUID * _Nonnull)identifier isConnected:(BOOL)isConnected {
    NSLog(@"Citrix X1 mouse state change: %@ -> %s",
          identifier, isConnected ? "connected" : "disconnected");
#if !TARGET_OS_TV
    if (!isConnected) {
        dispatch_async(dispatch_get_main_queue(), ^{
            [self resetPointerInput];
        });
    }
#endif
}

- (void)mouseDidMoveWithIdentifier:(NSUUID * _Nonnull)identifier deltaX:(int16_t)deltaX deltaY:(int16_t)deltaY {
#if !TARGET_OS_TV
    if (!mouseInputActive || mouseSettings.mode != MouseInputModeLegacy) {
        return;
    }
#endif
    accumulatedMouseDeltaX += deltaX / X1_MOUSE_SPEED_DIVISOR;
    accumulatedMouseDeltaY += deltaY / X1_MOUSE_SPEED_DIVISOR;
    
    short shortX = (short)accumulatedMouseDeltaX;
    short shortY = (short)accumulatedMouseDeltaY;
    
    if (shortX == 0 && shortY == 0) {
        return;
    }
    
    LiSendMouseMoveEvent(shortX, shortY);
    
    accumulatedMouseDeltaX -= shortX;
    accumulatedMouseDeltaY -= shortY;
}

- (int) buttonFromX1ButtonCode:(enum X1MouseButton)button {
    switch (button) {
        case X1MouseButtonLeft:
            return BUTTON_LEFT;
        case X1MouseButtonRight:
            return BUTTON_RIGHT;
        case X1MouseButtonMiddle:
            return BUTTON_MIDDLE;
        default:
            return -1;
    }
}

- (void)mouseDownWithIdentifier:(NSUUID * _Nonnull)identifier button:(enum X1MouseButton)button {
    int code = [self buttonFromX1ButtonCode:button];
    if (code < 0) {
        return;
    }
#if !TARGET_OS_TV
    if (!mouseInputActive || mouseSettings.mode != MouseInputModeLegacy) {
        return;
    }
    x1Buttons |= 1u << code;
#endif
    LiSendMouseButtonEvent(BUTTON_ACTION_PRESS, code);
}

- (void)mouseUpWithIdentifier:(NSUUID * _Nonnull)identifier button:(enum X1MouseButton)button {
    int code = [self buttonFromX1ButtonCode:button];
    if (code < 0) {
        return;
    }
#if !TARGET_OS_TV
    if (!(x1Buttons & (1u << code))) {
        return;
    }
    x1Buttons &= ~(1u << code);
#endif
    LiSendMouseButtonEvent(BUTTON_ACTION_RELEASE, code);
}

- (void)wheelDidScrollWithIdentifier:(NSUUID * _Nonnull)identifier deltaZ:(int8_t)deltaZ {
#if !TARGET_OS_TV
    if (!mouseInputActive || mouseSettings.mode != MouseInputModeLegacy) {
        return;
    }
#endif
    LiSendScrollEvent(deltaZ);
}

#if !TARGET_OS_TV
- (BOOL)isMultipleTouchEnabled {
    return YES;
}
#endif

@end
