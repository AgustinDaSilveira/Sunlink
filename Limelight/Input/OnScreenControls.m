//
//  OnScreenControls.m
//  Moonlight
//
//  Created by Diego Waxemberg on 12/28/14.
//  Copyright (c) 2014 Moonlight Stream. All rights reserved.
//

#import "OnScreenControls.h"
#import "StreamView.h"
#import "SunlinkTheme.h"
#import "ControllerSupport.h"
#import "Controller.h"
#include "Limelight.h"
#include "OnScreenLayout.h"

#define UPDATE_BUTTON(x, y) (buttonFlags = \
(y) ? (buttonFlags | (x)) : (buttonFlags & ~(x)))

// Groups the user can move and resize. The D-pad, the face buttons and each stick move as one.
typedef NS_ENUM(NSInteger, OSCElement) {
    OSCElementDpad,
    OSCElementFaceButtons,
    OSCElementLeftStick,
    OSCElementRightStick,
    OSCElementL1,
    OSCElementR1,
    OSCElementL2,
    OSCElementR2,
    OSCElementStart,
    OSCElementSelect,
    OSCElementL3,
    OSCElementR3,
    OSCElementCount
};

// Keys in the saved layout. Each holds x and y as fractions of the stream view and a scale.
static NSString* const kOSCElementKeys[OSCElementCount] = {
    @"dpad", @"faceButtons", @"leftStick", @"rightStick", @"l1", @"r1",
    @"l2", @"r2", @"start", @"select", @"l3", @"r3"
};

static NSString* OSCLayoutKey(OnScreenControlsLevel level) {
    return [NSString stringWithFormat:@"OnScreenControlsLayout.%ld", (long)level];
}

static CGRect OSCCenteredFrame(CGPoint center, CGSize size, CGFloat scale) {
    CGFloat width = size.width * scale;
    CGFloat height = size.height * scale;
    return CGRectMake(center.x - width / 2, center.y - height / 2, width, height);
}

// A finger is still on the glass. A held touch that missed its end must not block anything.
static BOOL OSCTouchIsDown(UITouch* touch) {
    return touch != nil && touch.phase != UITouchPhaseEnded && touch.phase != UITouchPhaseCancelled;
}

@interface OnScreenControls ()
- (BOOL) isElementVisible:(NSInteger)element;
- (CGRect) frameOfElement:(NSInteger)element;
@end

#if !TARGET_OS_TV
static void OSCAddTouch(NSMutableSet* touches, UITouch* touch) {
    if (touch != nil) {
        [touches addObject:touch];
    }
}

@interface OnScreenControls ()
- (NSInteger) elementAtPoint:(CGPoint)point;
- (NSInteger) elementAtPoint:(CGPoint)point slop:(double)slop;
- (CGPoint) centerOfElement:(NSInteger)element;
- (CGFloat) scaleOfElement:(NSInteger)element;
- (NSString*) nameOfElement:(NSInteger)element;
- (void) moveElement:(NSInteger)element toCenter:(CGPoint)center;
- (void) setScale:(CGFloat)scale ofElement:(NSInteger)element;
- (void) resetEditedLayout;
- (void) finishEditingSaving:(BOOL)save;
@end

// Covers the stream view while the user arranges the controls, so no touch reaches the PC.
@interface OnScreenControlsEditor : UIView <UIGestureRecognizerDelegate>
- (instancetype) initWithControls:(OnScreenControls*)controls frame:(CGRect)frame;
- (void) refresh;
@end
#endif

@implementation OnScreenControls {
    CALayer* _aButton;
    CALayer* _bButton;
    CALayer* _xButton;
    CALayer* _yButton;
    CALayer* _upButton;
    CALayer* _downButton;
    CALayer* _leftButton;
    CALayer* _rightButton;
    CALayer* _leftStickBackground;
    CALayer* _leftStick;
    CALayer* _rightStickBackground;
    CALayer* _rightStick;
    CALayer* _startButton;
    CALayer* _selectButton;
    CALayer* _r1Button;
    CALayer* _r2Button;
    CALayer* _r3Button;
    CALayer* _l1Button;
    CALayer* _l2Button;
    CALayer* _l3Button;
    
    UITouch* _aTouch;
    UITouch* _bTouch;
    UITouch* _xTouch;
    UITouch* _yTouch;
    UITouch* _dpadTouch;
    UITouch* _lsTouch;
    UITouch* _rsTouch;
    UITouch* _startTouch;
    UITouch* _selectTouch;
    UITouch* _r1Touch;
    UITouch* _r2Touch;
    UITouch* _r3Touch;
    UITouch* _l1Touch;
    UITouch* _l2Touch;
    UITouch* _l3Touch;
    
    NSDate* l3TouchStart;
    NSDate* r3TouchStart;
    
    BOOL l3Set;
    BOOL r3Set;
    
    BOOL _iPad;
    CGRect _controlArea;
    UIView* _view;
    OnScreenControlsLevel _level;
    BOOL _visible;
    
    ControllerSupport *_controllerSupport;
    Controller *_controller;
    NSMutableArray* _deadTouches;
    BOOL _swapABXY;
    
    // Where each group is drawn and how large, after the saved layout is applied.
    CGPoint _center[OSCElementCount];
    CGFloat _scale[OSCElementCount];
    // Groups with a saved position or size, and whether this level has any.
    BOOL _custom[OSCElementCount];
    BOOL _customLayout;
    float _lsInnerSize;
    float _lsOuterSize;
    float _rsInnerSize;
    float _rsOuterSize;
    
#if !TARGET_OS_TV
    OnScreenControlsEditor* _editor;
    NSMutableDictionary* _editLayout;
    OnScreenControlsLevel _editLevel;
    void (^_editCompletion)(void);
#endif
}

static const float EDGE_WIDTH = .05;

//static const float BUTTON_SIZE = 50;
static const float BUTTON_DIST = 20;
static float BUTTON_CENTER_X;
static float BUTTON_CENTER_Y;

static const float D_PAD_DIST = 10;
static float D_PAD_CENTER_X;
static float D_PAD_CENTER_Y;

static const float DEAD_ZONE_PADDING = 15;

static const double STICK_CLICK_RATE = 100;
static const float STICK_DEAD_ZONE = .1;
static float LS_CENTER_X;
static float LS_CENTER_Y;
static float RS_CENTER_X;
static float RS_CENTER_Y;

static float START_X;
static float START_Y;

static float SELECT_X;
static float SELECT_Y;

static float R1_X;
static float R1_Y;
static float R2_X;
static float R2_Y;
static float R3_X;
static float R3_Y;
static float L1_X;
static float L1_Y;
static float L2_X;
static float L2_Y;
static float L3_X;
static float L3_Y;

- (id) initWithView:(UIView*)view controllerSup:(ControllerSupport*)controllerSupport streamConfig:(StreamConfiguration*)streamConfig {
    self = [self init];
    _view = view;
    _controllerSupport = controllerSupport;
    _controller = [controllerSupport getOscController];
    _deadTouches = [[NSMutableArray alloc] init];
    _swapABXY = streamConfig.swapABXYButtons;
    
    _iPad = ([UIDevice currentDevice].userInterfaceIdiom == UIUserInterfaceIdiomPad);
    _controlArea = CGRectMake(0, 0, _view.frame.size.width, _view.frame.size.height);
    if (_iPad)
    {
        // Cut down the control area on an iPad so the controls are more reachable
        _controlArea.size.height = _view.frame.size.height / 2.0;
        _controlArea.origin.y = _view.frame.size.height - _controlArea.size.height;
    }
    else
    {
        _controlArea.origin.x = _controlArea.size.width * EDGE_WIDTH;
        _controlArea.size.width -= _controlArea.origin.x * 2;
    }
    
    _aButton = [CALayer layer];
    _bButton = [CALayer layer];
    _xButton = [CALayer layer];
    _yButton = [CALayer layer];
    _upButton = [CALayer layer];
    _downButton = [CALayer layer];
    _leftButton = [CALayer layer];
    _rightButton = [CALayer layer];
    _l1Button = [CALayer layer];
    _r1Button = [CALayer layer];
    _l2Button = [CALayer layer];
    _r2Button = [CALayer layer];
    _l3Button = [CALayer layer];
    _r3Button = [CALayer layer];
    _startButton = [CALayer layer];
    _selectButton = [CALayer layer];
    _leftStickBackground = [CALayer layer];
    _rightStickBackground = [CALayer layer];
    _leftStick = [CALayer layer];
    _rightStick = [CALayer layer];
    
    // Standalone layers ease every change over a quarter of a second, so the stick knob trailed
    // the finger and the L3 and R3 outline faded in. Every change now shows on the next frame.
    NSNull* none = [NSNull null];
    NSDictionary* immediate = @{@"position": none, @"bounds": none, @"contents": none,
                                @"borderWidth": none, @"borderColor": none, @"cornerRadius": none};
    for (CALayer* layer in @[_aButton, _bButton, _xButton, _yButton,
                             _upButton, _downButton, _leftButton, _rightButton,
                             _l1Button, _r1Button, _l2Button, _r2Button, _l3Button, _r3Button,
                             _startButton, _selectButton,
                             _leftStickBackground, _rightStickBackground, _leftStick, _rightStick]) {
        layer.actions = immediate;
    }

    for (NSInteger element = 0; element < OSCElementCount; element++) {
        _scale[element] = 1;
    }
    
    return self;
}

- (void) show {
    _visible = YES;
        
    [self updateControls];
}

- (void) setLevel:(OnScreenControlsLevel)level {
    _level = level;
    
#if !TARGET_OS_TV
    // A controller connected or disconnected while editing: the layout being edited is no
    // longer the one on screen, so drop the unsaved changes. This also redraws the controls.
    if (_editor != nil && level != _editLevel) {
        [self finishEditingSaving:NO];
        return;
    }
#endif
    
    // Only update controls if we're showing, otherwise
    // show will do it for us.
    if (_visible) {
        [self updateControls];
    }
}

- (OnScreenControlsLevel) getLevel {
    return _level;
}

- (void) updateControls {
    switch (_level) {
        case OnScreenControlsLevelOff:
            [self hideButtons];
            [self hideBumpers];
            [self hideTriggers];
            [self hideStartSelect];
            [self hideSticks];
            [self hideL3R3];
            break;
        case OnScreenControlsLevelAutoGCGamepad:
            // GCGamepad is missing triggers, both analog sticks,
            // and the select button
            [self setupGamepadControls];
            [self resolveLayout];
            
            [self hideButtons];
            [self hideBumpers];
            [self hideL3R3];
            [self drawTriggers];
            [self drawStartSelect];
            [self drawSticks];
            break;
        case OnScreenControlsLevelAutoGCExtendedGamepad:
            // GCExtendedGamepad is missing R3, L3, and select
            [self setupExtendedGamepadControls];
            [self resolveLayout];
            
            [self hideButtons];
            [self hideBumpers];
            [self hideTriggers];
            [self drawStartSelect];
            [self hideSticks];
            [self drawL3R3];
            break;
        case OnScreenControlsLevelAutoGCExtendedGamepadWithStickButtons:
            // This variant of GCExtendedGamepad has L3 and R3 but
            // is still missing Select
            [self setupExtendedGamepadControls];
            [self resolveLayout];
            
            [self hideButtons];
            [self hideBumpers];
            [self hideTriggers];
            [self hideL3R3];
            [self drawStartSelect];
            [self hideSticks];
            break;
        case OnScreenControlsLevelSimple:
            [self setupSimpleControls];
            [self resolveLayout];
            
            [self hideTriggers];
            [self hideL3R3];
            [self hideBumpers];
            [self hideSticks];
            [self drawStartSelect];
            [self drawButtons];
            break;
        case OnScreenControlsLevelFull:
            [self setupComplexControls];
            [self resolveLayout];
            
            [self drawButtons];
            [self drawStartSelect];
            [self drawBumpers];
            [self drawTriggers];
            [self drawSticks];
            [self hideL3R3]; // Full controls don't need these they have the sticks
            break;
        default:
            Log(LOG_W, @"Unknown on-screen controls level: %d", (int)_level);
            break;
    }
}

// For GCExtendedGamepad controls we move start, select, L3, and R3 to the button
- (void) setupExtendedGamepadControls {
    // Start with the default complex layout
    [self setupComplexControls];
    
    START_X = _controlArea.size.width * .95 + _controlArea.origin.x;
    START_Y = _controlArea.size.height * .9 + _controlArea.origin.y;
    SELECT_X = _controlArea.size.width * .05 + _controlArea.origin.x;
    SELECT_Y = _controlArea.size.height * .9 + _controlArea.origin.y;
    
    L3_Y = _controlArea.size.height * .85 + _controlArea.origin.y;
    R3_Y = _controlArea.size.height * .85 + _controlArea.origin.y;
    
    if (_iPad) {
        L3_X = _controlArea.size.width * .15 + _controlArea.origin.x;
        R3_X = _controlArea.size.width * .85 + _controlArea.origin.x;
    }
    else {
        L3_X = _controlArea.size.width * .25 + _controlArea.origin.x;
        R3_X = _controlArea.size.width * .75 + _controlArea.origin.x;
    }
}

// For GCGamepad controls we move triggers, start, and select
// to sit right above the analog sticks
- (void) setupGamepadControls {
    // Start with the default complex layout
    [self setupComplexControls];
    
    L2_Y = _controlArea.size.height * .75 + _controlArea.origin.y;
    L2_X = _controlArea.size.width * .05 + _controlArea.origin.x;
    
    R2_Y = _controlArea.size.height * .75 + _controlArea.origin.y;
    R2_X = _controlArea.size.width * .95 + _controlArea.origin.x;
    
    START_X = _controlArea.size.width * .95 + _controlArea.origin.x;
    START_Y = _controlArea.size.height * .95 + _controlArea.origin.y;
    SELECT_X = _controlArea.size.width * .05 + _controlArea.origin.x;
    SELECT_Y = _controlArea.size.height * .95 + _controlArea.origin.y;
    
    if (_iPad) {
        // The analog sticks are kept closer to the sides on iPad
        LS_CENTER_X = _controlArea.size.width * .15 + _controlArea.origin.x;
        RS_CENTER_X = _controlArea.size.width * .85 + _controlArea.origin.x;
    }
}

// For simple controls we move the triggers and buttons to the bottom
- (void) setupSimpleControls {
    // Start with the default complex layout
    [self setupComplexControls];
    
    START_Y = _controlArea.size.height * .9 + _controlArea.origin.y;
    SELECT_Y = _controlArea.size.height * .9 + _controlArea.origin.y;
    
    L2_Y = _controlArea.size.height * .9 + _controlArea.origin.y;
    L2_X = _controlArea.size.width * .1 + _controlArea.origin.x;

    R2_Y = _controlArea.size.height * .9 + _controlArea.origin.y;
    R2_X = _controlArea.size.width * .9 + _controlArea.origin.x;
    
    if (_iPad) {
        // Lower the D-pad and buttons on iPad
        D_PAD_CENTER_Y = _controlArea.size.height * .75 + _controlArea.origin.y;
        BUTTON_CENTER_Y = _controlArea.size.height * .75 + _controlArea.origin.y;
        
        // Move Start and Select closer to sides
        SELECT_X = _controlArea.size.width * .2 + _controlArea.origin.x;
        START_X = _controlArea.size.width * .8 + _controlArea.origin.x;
    }
    else {
        SELECT_X = _controlArea.size.width * .4 + _controlArea.origin.x;
        START_X = _controlArea.size.width * .6 + _controlArea.origin.x;
    }
}

- (void) setupComplexControls
{
    D_PAD_CENTER_X = _controlArea.size.width * .1 + _controlArea.origin.x;
    D_PAD_CENTER_Y = _controlArea.size.height * .60 + _controlArea.origin.y;
    BUTTON_CENTER_X = _controlArea.size.width * .9 + _controlArea.origin.x;
    BUTTON_CENTER_Y = _controlArea.size.height * .60 + _controlArea.origin.y;
    
    if (_iPad)
    {
        // The analog sticks are kept closer to the sides on iPad
        LS_CENTER_X = _controlArea.size.width * .22 + _controlArea.origin.x;
        LS_CENTER_Y = _controlArea.size.height * .80 + _controlArea.origin.y;
        RS_CENTER_X = _controlArea.size.width * .77 + _controlArea.origin.x;
        RS_CENTER_Y = _controlArea.size.height * .80 + _controlArea.origin.y;
    }
    else
    {
        LS_CENTER_X = _controlArea.size.width * .35 + _controlArea.origin.x;
        LS_CENTER_Y = _controlArea.size.height * .75 + _controlArea.origin.y;
        RS_CENTER_X = _controlArea.size.width * .65 + _controlArea.origin.x;
        RS_CENTER_Y = _controlArea.size.height * .75 + _controlArea.origin.y;
    }
    
    START_X = _controlArea.size.width * .9 + _controlArea.origin.x;
    START_Y = _controlArea.size.height * .9 + _controlArea.origin.y;
    SELECT_X = _controlArea.size.width * .1 + _controlArea.origin.x;
    SELECT_Y = _controlArea.size.height * .9 + _controlArea.origin.y;
    
    L1_Y = _controlArea.size.height * .27 + _controlArea.origin.y;
    L2_Y = _controlArea.size.height * .1 + _controlArea.origin.y;
    R1_Y = _controlArea.size.height * .27 + _controlArea.origin.y;
    R2_Y = _controlArea.size.height * .1 + _controlArea.origin.y;
    
    if (_iPad) {
        // Move L/R buttons closer to the side on iPad
        L1_X = _controlArea.size.width * .05 + _controlArea.origin.x;
        L2_X = _controlArea.size.width * .05 + _controlArea.origin.x;
        R1_X = _controlArea.size.width * .95 + _controlArea.origin.x;
        R2_X = _controlArea.size.width * .95 + _controlArea.origin.x;
    }
    else {
        L1_X = _controlArea.size.width * .1 + _controlArea.origin.x;
        L2_X = _controlArea.size.width * .1 + _controlArea.origin.x;
        R1_X = _controlArea.size.width * .9 + _controlArea.origin.x;
        R2_X = _controlArea.size.width * .9 + _controlArea.origin.x;
    }
}

// Takes the default centres computed by the setup methods and applies the saved layout
// (or the one being edited) for the current level on top of them.
- (void) resolveLayout {
    _center[OSCElementDpad] = CGPointMake(D_PAD_CENTER_X, D_PAD_CENTER_Y);
    _center[OSCElementFaceButtons] = CGPointMake(BUTTON_CENTER_X, BUTTON_CENTER_Y);
    _center[OSCElementLeftStick] = CGPointMake(LS_CENTER_X, LS_CENTER_Y);
    _center[OSCElementRightStick] = CGPointMake(RS_CENTER_X, RS_CENTER_Y);
    _center[OSCElementL1] = CGPointMake(L1_X, L1_Y);
    _center[OSCElementR1] = CGPointMake(R1_X, R1_Y);
    _center[OSCElementL2] = CGPointMake(L2_X, L2_Y);
    _center[OSCElementR2] = CGPointMake(R2_X, R2_Y);
    _center[OSCElementStart] = CGPointMake(START_X, START_Y);
    _center[OSCElementSelect] = CGPointMake(SELECT_X, SELECT_Y);
    _center[OSCElementL3] = CGPointMake(L3_X, L3_Y);
    _center[OSCElementR3] = CGPointMake(R3_X, R3_Y);
    
    NSDictionary* layout = [self currentLayout];
    CGRect bounds = _view.bounds;
    _customLayout = NO;
    for (NSInteger element = 0; element < OSCElementCount; element++) {
        _scale[element] = 1;
        _custom[element] = NO;
        NSDictionary* entry = layout[kOSCElementKeys[element]];
        if (![entry isKindOfClass:[NSDictionary class]]) {
            continue;
        }
        NSNumber* x = entry[@"x"];
        NSNumber* y = entry[@"y"];
        NSNumber* scale = entry[@"scale"];
        if ([x isKindOfClass:[NSNumber class]] && [y isKindOfClass:[NSNumber class]]) {
            _center[element] = CGPointMake(OSCFromFraction(x.doubleValue, bounds.origin.x, bounds.size.width),
                                           OSCFromFraction(y.doubleValue, bounds.origin.y, bounds.size.height));
        }
        if ([scale isKindOfClass:[NSNumber class]]) {
            _scale[element] = OSCClampScale(scale.doubleValue);
        }
        _custom[element] = YES;
        _customLayout = YES;
    }
}

- (NSDictionary*) currentLayout {
#if !TARGET_OS_TV
    if (_editLayout != nil && _level == _editLevel) {
        return _editLayout;
    }
#endif
    return [[NSUserDefaults standardUserDefaults] dictionaryForKey:OSCLayoutKey(_level)];
}

- (void) drawButtons {
    UIImage* aButtonImage = [UIImage imageNamed:@"AButton"];
    UIImage* bButtonImage = [UIImage imageNamed:@"BButton"];
    UIImage* xButtonImage = [UIImage imageNamed:@"XButton"];
    UIImage* yButtonImage = [UIImage imageNamed:@"YButton"];
    
    CGPoint face = _center[OSCElementFaceButtons];
    CGFloat faceScale = _scale[OSCElementFaceButtons];
    CGFloat buttonDist = BUTTON_DIST * faceScale;
    CGSize aSize = CGSizeMake(aButtonImage.size.width * faceScale, aButtonImage.size.height * faceScale);
    CGSize bSize = CGSizeMake(bButtonImage.size.width * faceScale, bButtonImage.size.height * faceScale);
    CGSize xSize = CGSizeMake(xButtonImage.size.width * faceScale, xButtonImage.size.height * faceScale);
    CGSize ySize = CGSizeMake(yButtonImage.size.width * faceScale, yButtonImage.size.height * faceScale);
    
    CGRect aButtonFrame = CGRectMake(face.x - aSize.width / 2, face.y + buttonDist, aSize.width, aSize.height);
    CGRect bButtonFrame = CGRectMake(face.x + buttonDist, face.y - bSize.height / 2, bSize.width, bSize.height);
    CGRect xButtonFrame = CGRectMake(face.x - buttonDist - xSize.width, face.y - xSize.height / 2, xSize.width, xSize.height);
    CGRect yButtonFrame = CGRectMake(face.x - ySize.width / 2, face.y - buttonDist - ySize.height, ySize.width, ySize.height);
    
    // create A button
    _aButton.contents = (id) aButtonImage.CGImage;
    _aButton.frame = _swapABXY ? bButtonFrame : aButtonFrame;
    [_view.layer addSublayer:_aButton];
    
    // create B button
    _bButton.frame = _swapABXY ? aButtonFrame : bButtonFrame;
    _bButton.contents = (id) bButtonImage.CGImage;
    [_view.layer addSublayer:_bButton];
    
    // create X Button
    _xButton.frame = _swapABXY ? yButtonFrame : xButtonFrame;
    _xButton.contents = (id) xButtonImage.CGImage;
    [_view.layer addSublayer:_xButton];
    
    // create Y Button
    _yButton.frame = _swapABXY ? xButtonFrame : yButtonFrame;
    _yButton.contents = (id) yButtonImage.CGImage;
    [_view.layer addSublayer:_yButton];
    
    CGPoint dpad = _center[OSCElementDpad];
    CGFloat dpadScale = _scale[OSCElementDpad];
    CGFloat dpadDist = D_PAD_DIST * dpadScale;
    
    // create Down button
    UIImage* downButtonImage = [UIImage imageNamed:@"DownButton"];
    CGSize downSize = CGSizeMake(downButtonImage.size.width * dpadScale, downButtonImage.size.height * dpadScale);
    _downButton.frame = CGRectMake(dpad.x - downSize.width / 2, dpad.y + dpadDist, downSize.width, downSize.height);
    _downButton.contents = (id) downButtonImage.CGImage;
    [_view.layer addSublayer:_downButton];
    
    // create Right button
    UIImage* rightButtonImage = [UIImage imageNamed:@"RightButton"];
    CGSize rightSize = CGSizeMake(rightButtonImage.size.width * dpadScale, rightButtonImage.size.height * dpadScale);
    _rightButton.frame = CGRectMake(dpad.x + dpadDist, dpad.y - rightSize.height / 2, rightSize.width, rightSize.height);
    _rightButton.contents = (id) rightButtonImage.CGImage;
    [_view.layer addSublayer:_rightButton];
    
    // create Up button
    UIImage* upButtonImage = [UIImage imageNamed:@"UpButton"];
    CGSize upSize = CGSizeMake(upButtonImage.size.width * dpadScale, upButtonImage.size.height * dpadScale);
    _upButton.frame = CGRectMake(dpad.x - upSize.width / 2, dpad.y - dpadDist - upSize.height, upSize.width, upSize.height);
    _upButton.contents = (id) upButtonImage.CGImage;
    [_view.layer addSublayer:_upButton];
    
    // create Left button
    UIImage* leftButtonImage = [UIImage imageNamed:@"LeftButton"];
    CGSize leftSize = CGSizeMake(leftButtonImage.size.width * dpadScale, leftButtonImage.size.height * dpadScale);
    _leftButton.frame = CGRectMake(dpad.x - dpadDist - leftSize.width, dpad.y - leftSize.height / 2, leftSize.width, leftSize.height);
    _leftButton.contents = (id) leftButtonImage.CGImage;
    [_view.layer addSublayer:_leftButton];
}

- (void) drawStartSelect {
    // create Start button
    UIImage* startButtonImage = [UIImage imageNamed:@"StartButton"];
    _startButton.frame = OSCCenteredFrame(_center[OSCElementStart], startButtonImage.size, _scale[OSCElementStart]);
    _startButton.contents = (id) startButtonImage.CGImage;
    [_view.layer addSublayer:_startButton];
    
    // create Select button
    UIImage* selectButtonImage = [UIImage imageNamed:@"SelectButton"];
    _selectButton.frame = OSCCenteredFrame(_center[OSCElementSelect], selectButtonImage.size, _scale[OSCElementSelect]);
    _selectButton.contents = (id) selectButtonImage.CGImage;
    [_view.layer addSublayer:_selectButton];
}

- (void) drawBumpers {
    // create L1 button
    UIImage* l1ButtonImage = [UIImage imageNamed:@"L1"];
    _l1Button.frame = OSCCenteredFrame(_center[OSCElementL1], l1ButtonImage.size, _scale[OSCElementL1]);
    _l1Button.contents = (id) l1ButtonImage.CGImage;
    [_view.layer addSublayer:_l1Button];
    
    // create R1 button
    UIImage* r1ButtonImage = [UIImage imageNamed:@"R1"];
    _r1Button.frame = OSCCenteredFrame(_center[OSCElementR1], r1ButtonImage.size, _scale[OSCElementR1]);
    _r1Button.contents = (id) r1ButtonImage.CGImage;
    [_view.layer addSublayer:_r1Button];
}

- (void) drawTriggers {
    // create L2 button
    UIImage* l2ButtonImage = [UIImage imageNamed:@"L2"];
    _l2Button.frame = OSCCenteredFrame(_center[OSCElementL2], l2ButtonImage.size, _scale[OSCElementL2]);
    _l2Button.contents = (id) l2ButtonImage.CGImage;
    [_view.layer addSublayer:_l2Button];
    
    // create R2 button
    UIImage* r2ButtonImage = [UIImage imageNamed:@"R2"];
    _r2Button.frame = OSCCenteredFrame(_center[OSCElementR2], r2ButtonImage.size, _scale[OSCElementR2]);
    _r2Button.contents = (id) r2ButtonImage.CGImage;
    [_view.layer addSublayer:_r2Button];
}

- (void) drawSticks {
    CGPoint ls = _center[OSCElementLeftStick];
    CGPoint rs = _center[OSCElementRightStick];
    CGFloat lsScale = _scale[OSCElementLeftStick];
    CGFloat rsScale = _scale[OSCElementRightStick];
    
    // create left analog stick
    UIImage* leftStickBgImage = [UIImage imageNamed:@"StickOuter"];
    _leftStickBackground.frame = OSCCenteredFrame(ls, leftStickBgImage.size, lsScale);
    _leftStickBackground.contents = (id) leftStickBgImage.CGImage;
    [_view.layer addSublayer:_leftStickBackground];
    
    UIImage* leftStickImage = [UIImage imageNamed:@"StickInner"];
    _leftStick.frame = OSCCenteredFrame(ls, leftStickImage.size, lsScale);
    _leftStick.contents = (id) leftStickImage.CGImage;
    [_view.layer addSublayer:_leftStick];
    
    // create right analog stick
    UIImage* rightStickBgImage = [UIImage imageNamed:@"StickOuter"];
    _rightStickBackground.frame = OSCCenteredFrame(rs, rightStickBgImage.size, rsScale);
    _rightStickBackground.contents = (id) rightStickBgImage.CGImage;
    [_view.layer addSublayer:_rightStickBackground];
    
    UIImage* rightStickImage = [UIImage imageNamed:@"StickInner"];
    _rightStick.frame = OSCCenteredFrame(rs, rightStickImage.size, rsScale);
    _rightStick.contents = (id) rightStickImage.CGImage;
    [_view.layer addSublayer:_rightStick];
    
    _lsInnerSize = leftStickImage.size.width * lsScale;
    _lsOuterSize = leftStickBgImage.size.width * lsScale;
    _rsInnerSize = rightStickImage.size.width * rsScale;
    _rsOuterSize = rightStickBgImage.size.width * rsScale;
}

- (void) drawL3R3 {
    UIImage* l3ButtonImage = [UIImage imageNamed:@"L3"];
    _l3Button.frame = OSCCenteredFrame(_center[OSCElementL3], l3ButtonImage.size, _scale[OSCElementL3]);
    _l3Button.contents = (id) l3ButtonImage.CGImage;
    _l3Button.cornerRadius = _l3Button.frame.size.width / 2;
    _l3Button.borderColor = [UIColor colorWithRed:15.f/255 green:160.f/255 blue:40.f/255 alpha:1.f].CGColor;
    [_view.layer addSublayer:_l3Button];
    
    UIImage* r3ButtonImage = [UIImage imageNamed:@"R3"];
    _r3Button.frame = OSCCenteredFrame(_center[OSCElementR3], r3ButtonImage.size, _scale[OSCElementR3]);
    _r3Button.contents = (id) r3ButtonImage.CGImage;
    _r3Button.cornerRadius = _r3Button.frame.size.width / 2;
    _r3Button.borderColor = [UIColor colorWithRed:15.f/255 green:160.f/255 blue:40.f/255 alpha:1.f].CGColor;
    [_view.layer addSublayer:_r3Button];
}

- (void) hideButtons {
    [_aButton removeFromSuperlayer];
    [_bButton removeFromSuperlayer];
    [_xButton removeFromSuperlayer];
    [_yButton removeFromSuperlayer];
    [_upButton removeFromSuperlayer];
    [_downButton removeFromSuperlayer];
    [_leftButton removeFromSuperlayer];
    [_rightButton removeFromSuperlayer];
}

- (void) hideStartSelect {
    [_startButton removeFromSuperlayer];
    [_selectButton removeFromSuperlayer];
}

- (void) hideBumpers {
    [_l1Button removeFromSuperlayer];
    [_r1Button removeFromSuperlayer];
}

- (void) hideTriggers {
    [_l2Button removeFromSuperlayer];
    [_r2Button removeFromSuperlayer];
}

- (void) hideSticks {
    [_leftStickBackground removeFromSuperlayer];
    [_rightStickBackground removeFromSuperlayer];
    [_leftStick removeFromSuperlayer];
    [_rightStick removeFromSuperlayer];
}

- (void) hideL3R3 {
    [_l3Button removeFromSuperlayer];
    [_r3Button removeFromSuperlayer];
}

// Puts the stick's knob under the finger and sets the stick from that position.
- (void) moveStick:(NSInteger)element toLocation:(CGPoint)location {
    BOOL left = element == OSCElementLeftStick;
    CGPoint center = _center[element];
    float innerSize = left ? _lsInnerSize : _rsInnerSize;
    double knobX, knobY, valueX, valueY;
    OSCStickPosition(location.x - center.x, location.y - center.y,
                     (left ? _lsOuterSize : _rsOuterSize) / 2, STICK_DEAD_ZONE,
                     &knobX, &knobY, &valueX, &valueY);
    
    CALayer* knob = left ? _leftStick : _rightStick;
    knob.frame = CGRectMake(center.x + knobX - innerSize / 2, center.y + knobY - innerSize / 2, innerSize, innerSize);
    
    short x = (short)(0x7FFE * valueX);
    short y = (short)(0x7FFE * -valueY);
    if (left) {
        [_controllerSupport updateLeftStick:_controller x:x y:y];
    }
    else {
        [_controllerSupport updateRightStick:_controller x:x y:y];
    }
}

// A stick can be grabbed anywhere on its ring, not only on the smaller knob.
- (BOOL) stick:(NSInteger)element containsPoint:(CGPoint)point {
    BOOL left = element == OSCElementLeftStick;
    if ((left ? _leftStickBackground : _rightStickBackground).superlayer == nil) {
        return NO;
    }
    CGPoint center = _center[element];
    return OSCPointInCircle(point.x - center.x, point.y - center.y, (left ? _lsOuterSize : _rsOuterSize) / 2) != 0;
}

- (BOOL) handleTouchMovedEvent:touches {
    BOOL updated = false;
    BOOL buttonTouch = false;
    
    for (UITouch* touch in touches) {
        CGPoint touchLocation = [touch locationInView:_view];
        if (touch == _lsTouch) {
            [self moveStick:OSCElementLeftStick toLocation:touchLocation];
            updated = true;
        } else if (touch == _rsTouch) {
            [self moveStick:OSCElementRightStick toLocation:touchLocation];
            updated = true;
        } else if (touch == _dpadTouch) {
            [_controllerSupport clearButtonFlag:_controller
                                          flags:UP_FLAG | DOWN_FLAG | LEFT_FLAG | RIGHT_FLAG];
            
            // Allow the user to slide their finger to another d-pad button
            if ([_upButton.presentationLayer hitTest:touchLocation]) {
                [_controllerSupport setButtonFlag:_controller flags:UP_FLAG];
                updated = true;
            } else if ([_downButton.presentationLayer hitTest:touchLocation]) {
                [_controllerSupport setButtonFlag:_controller flags:DOWN_FLAG];
                updated = true;
            } else if ([_leftButton.presentationLayer hitTest:touchLocation]) {
                [_controllerSupport setButtonFlag:_controller flags:LEFT_FLAG];
                updated = true;
            } else if ([_rightButton.presentationLayer hitTest:touchLocation]) {
                [_controllerSupport setButtonFlag:_controller flags:RIGHT_FLAG];
                updated = true;
            }
            
            buttonTouch = true;
        } else if (touch == _aTouch) {
            buttonTouch = true;
        } else if (touch == _bTouch) {
            buttonTouch = true;
        } else if (touch == _xTouch) {
            buttonTouch = true;
        } else if (touch == _yTouch) {
            buttonTouch = true;
        } else if (touch == _startTouch) {
            buttonTouch = true;
        } else if (touch == _selectTouch) {
            buttonTouch = true;
        } else if (touch == _l1Touch) {
            buttonTouch = true;
        } else if (touch == _r1Touch) {
            buttonTouch = true;
        } else if (touch == _l2Touch) {
            buttonTouch = true;
        } else if (touch == _r2Touch) {
            buttonTouch = true;
        } else if (touch == _l3Touch) {
            buttonTouch = true;
        } else if (touch == _r3Touch) {
            buttonTouch = true;
        }
        if ([_deadTouches containsObject:touch]) {
            updated = true;
        }
    }
    if (updated) {
        [_controllerSupport updateFinished:_controller];
    }
    return updated || buttonTouch;
}

- (BOOL)handleTouchDownEvent:touches {
    BOOL updated = false;
    BOOL stickTouch = false;
    for (UITouch* touch in touches) {
        CGPoint touchLocation = [touch locationInView:_view];
        
        if (_aButton.superlayer != nil && [_aButton.presentationLayer hitTest:touchLocation]) {
            [_controllerSupport setButtonFlag:_controller flags:A_FLAG];
            _aTouch = touch;
            updated = true;
        } else if (_bButton.superlayer != nil && [_bButton.presentationLayer hitTest:touchLocation]) {
            [_controllerSupport setButtonFlag:_controller flags:B_FLAG];
            _bTouch = touch;
            updated = true;
        } else if (_xButton.superlayer != nil && [_xButton.presentationLayer hitTest:touchLocation]) {
            [_controllerSupport setButtonFlag:_controller flags:X_FLAG];
            _xTouch = touch;
            updated = true;
        } else if (_yButton.superlayer != nil && [_yButton.presentationLayer hitTest:touchLocation]) {
            [_controllerSupport setButtonFlag:_controller flags:Y_FLAG];
            _yTouch = touch;
            updated = true;
        } else if (_upButton.superlayer != nil && [_upButton.presentationLayer hitTest:touchLocation]) {
            [_controllerSupport setButtonFlag:_controller flags:UP_FLAG];
            _dpadTouch = touch;
            updated = true;
        } else if (_downButton.superlayer != nil && [_downButton.presentationLayer hitTest:touchLocation]) {
            [_controllerSupport setButtonFlag:_controller flags:DOWN_FLAG];
            _dpadTouch = touch;
            updated = true;
        } else if (_leftButton.superlayer != nil && [_leftButton.presentationLayer hitTest:touchLocation]) {
            [_controllerSupport setButtonFlag:_controller flags:LEFT_FLAG];
            _dpadTouch = touch;
            updated = true;
        } else if (_rightButton.superlayer != nil && [_rightButton.presentationLayer hitTest:touchLocation]) {
            [_controllerSupport setButtonFlag:_controller flags:RIGHT_FLAG];
            _dpadTouch = touch;
            updated = true;
        } else if (_startButton.superlayer != nil && [_startButton.presentationLayer hitTest:touchLocation]) {
            [_controllerSupport setButtonFlag:_controller flags:PLAY_FLAG];
            _startTouch = touch;
            updated = true;
        } else if (_selectButton.superlayer != nil && [_selectButton.presentationLayer hitTest:touchLocation]) {
            [_controllerSupport setButtonFlag:_controller flags:BACK_FLAG];
            _selectTouch = touch;
            updated = true;
        } else if (_l1Button.superlayer != nil && [_l1Button.presentationLayer hitTest:touchLocation]) {
            [_controllerSupport setButtonFlag:_controller flags:LB_FLAG];
            _l1Touch = touch;
            updated = true;
        } else if (_r1Button.superlayer != nil && [_r1Button.presentationLayer hitTest:touchLocation]) {
            [_controllerSupport setButtonFlag:_controller flags:RB_FLAG];
            _r1Touch = touch;
            updated = true;
        } else if (_l2Button.superlayer != nil && [_l2Button.presentationLayer hitTest:touchLocation]) {
            [_controllerSupport updateLeftTrigger:_controller left:0xFF];
            _l2Touch = touch;
            updated = true;
        } else if (_r2Button.superlayer != nil && [_r2Button.presentationLayer hitTest:touchLocation]) {
            [_controllerSupport updateRightTrigger:_controller right:0xFF];
            _r2Touch = touch;
            updated = true;
        } else if (_l3Button.superlayer != nil && [_l3Button.presentationLayer hitTest:touchLocation]) {
            if (l3Set) {
                [_controllerSupport clearButtonFlag:_controller flags:LS_CLK_FLAG];
                _l3Button.borderWidth = 0.0f;
            } else {
                [_controllerSupport setButtonFlag:_controller flags:LS_CLK_FLAG];
                _l3Button.borderWidth = 2.0f;
            }
            l3Set = !l3Set;
            _l3Touch = touch;
            updated = true;
        } else if (_r3Button.superlayer != nil && [_r3Button.presentationLayer hitTest:touchLocation]) {
            if (r3Set) {
                [_controllerSupport clearButtonFlag:_controller flags:RS_CLK_FLAG];
                _r3Button.borderWidth = 0.0f;
            } else {
                [_controllerSupport setButtonFlag:_controller flags:RS_CLK_FLAG];
                _r3Button.borderWidth = 2.0f;
            }
            r3Set = !r3Set;
            _r3Touch = touch;
            updated = true;
        } else if ([self stick:OSCElementLeftStick containsPoint:touchLocation]) {
            if (OSCTouchIsDown(_lsTouch)) {
                // Another finger already holds the stick; this one must not take it over.
                [_deadTouches addObject:touch];
                updated = true;
            }
            else {
                // The quick second tap that clicks L3 counts on the knob only, so a thumb that
                // leaves the ring and lands again during a fast swipe does not click.
                BOOL click = NO;
                CGPoint ls = _center[OSCElementLeftStick];
                if (l3TouchStart != nil && OSCPointInCircle(touchLocation.x - ls.x, touchLocation.y - ls.y, _lsInnerSize / 2)) {
                    // Find elapsed time and convert to milliseconds
                    // Use (-) modifier to conversion since receiver is earlier than now
                    double l3TouchTime = [l3TouchStart timeIntervalSinceNow] * -1000.0;
                    if (l3TouchTime < STICK_CLICK_RATE) {
                        [_controllerSupport setButtonFlag:_controller flags:LS_CLK_FLAG];
                        click = YES;
                    }
                }
                _lsTouch = touch;
                if (!click) {
                    // Use where the finger lands right away instead of waiting for it to move.
                    [self moveStick:OSCElementLeftStick toLocation:touchLocation];
                }
                stickTouch = true;
                updated = true;
            }
        } else if ([self stick:OSCElementRightStick containsPoint:touchLocation]) {
            if (OSCTouchIsDown(_rsTouch)) {
                [_deadTouches addObject:touch];
                updated = true;
            }
            else {
                BOOL click = NO;
                CGPoint rs = _center[OSCElementRightStick];
                if (r3TouchStart != nil && OSCPointInCircle(touchLocation.x - rs.x, touchLocation.y - rs.y, _rsInnerSize / 2)) {
                    // Find elapsed time and convert to milliseconds
                    // Use (-) modifier to conversion since receiver is earlier than now
                    double r3TouchTime = [r3TouchStart timeIntervalSinceNow] * -1000.0;
                    if (r3TouchTime < STICK_CLICK_RATE) {
                        [_controllerSupport setButtonFlag:_controller flags:RS_CLK_FLAG];
                        click = YES;
                    }
                }
                _rsTouch = touch;
                if (!click) {
                    [self moveStick:OSCElementRightStick toLocation:touchLocation];
                }
                stickTouch = true;
                updated = true;
            }
        }
        if (!updated && !stickTouch && [self isInDeadZone:touch]) {
            [_deadTouches addObject:touch];
            updated = true;
        }
    }
    if (updated) {
        [_controllerSupport updateFinished:_controller];
    }
    return updated || stickTouch;
}

- (BOOL)handleTouchUpEvent:touches {
    BOOL updated = false;
    BOOL touched = false;
    for (UITouch* touch in touches) {
        if (touch == _aTouch) {
            [_controllerSupport clearButtonFlag:_controller flags:A_FLAG];
            _aTouch = nil;
            updated = true;
        } else if (touch == _bTouch) {
            [_controllerSupport clearButtonFlag:_controller flags:B_FLAG];
            _bTouch = nil;
            updated = true;
        } else if (touch == _xTouch) {
            [_controllerSupport clearButtonFlag:_controller flags:X_FLAG];
            _xTouch = nil;
            updated = true;
        } else if (touch == _yTouch) {
            [_controllerSupport clearButtonFlag:_controller flags:Y_FLAG];
            _yTouch = nil;
            updated = true;
        } else if (touch == _dpadTouch) {
            [_controllerSupport clearButtonFlag:_controller
                                          flags:UP_FLAG | DOWN_FLAG | LEFT_FLAG | RIGHT_FLAG];
            _dpadTouch = nil;
            updated = true;
        } else if (touch == _startTouch) {
            [_controllerSupport clearButtonFlag:_controller flags:PLAY_FLAG];
            _startTouch = nil;
            updated = true;
        } else if (touch == _selectTouch) {
            [_controllerSupport clearButtonFlag:_controller flags:BACK_FLAG];
            _selectTouch = nil;
            updated = true;
        } else if (touch == _l1Touch) {
            [_controllerSupport clearButtonFlag:_controller flags:LB_FLAG];
            _l1Touch = nil;
            updated = true;
        } else if (touch == _r1Touch) {
            [_controllerSupport clearButtonFlag:_controller flags:RB_FLAG];
            _r1Touch = nil;
            updated = true;
        } else if (touch == _l2Touch) {
            [_controllerSupport updateLeftTrigger:_controller left:0];
            _l2Touch = nil;
            updated = true;
        } else if (touch == _r2Touch) {
            [_controllerSupport updateRightTrigger:_controller right:0];
            _r2Touch = nil;
            updated = true;
        } else if (touch == _lsTouch) {
            CGPoint ls = _center[OSCElementLeftStick];
            _leftStick.frame = CGRectMake(ls.x - _lsInnerSize / 2, ls.y - _lsInnerSize / 2, _lsInnerSize, _lsInnerSize);
            [_controllerSupport updateLeftStick:_controller x:0 y:0];
            [_controllerSupport clearButtonFlag:_controller flags:LS_CLK_FLAG];
            l3TouchStart = [NSDate date];
            _lsTouch = nil;
            updated = true;
        } else if (touch == _rsTouch) {
            CGPoint rs = _center[OSCElementRightStick];
            _rightStick.frame = CGRectMake(rs.x - _rsInnerSize / 2, rs.y - _rsInnerSize / 2, _rsInnerSize, _rsInnerSize);
            [_controllerSupport updateRightStick:_controller x:0 y:0];
            [_controllerSupport clearButtonFlag:_controller flags:RS_CLK_FLAG];
            r3TouchStart = [NSDate date];
            _rsTouch = nil;
            updated = true;
        }
        else if (touch == _l3Touch) {
            _l3Touch = nil;
            touched = true;
        }
        else if (touch == _r3Touch) {
            _r3Touch = nil;
            touched = true;
        }
        if ([_deadTouches containsObject:touch]) {
            [_deadTouches removeObject:touch];
            updated = true;
        }
    }
    if (updated) {
        [_controllerSupport updateFinished:_controller];
    }
    
    return updated || touched;
}

- (BOOL) isInDeadZone:(UITouch*) touch {
    if (_customLayout) {
        // A rearranged layout keeps a margin around every control. The default zones below,
        // which reach from a control to the screen edges, stay only for controls (and the
        // neighbours their zone is measured from) that are still where they were.
        CGPoint location = [touch locationInView:_view];
        for (NSInteger element = 0; element < OSCElementCount; element++) {
            CGRect frame = [self frameOfElement:element];
            if (CGRectIsNull(frame)) {
                continue;
            }
            CGFloat padding = DEAD_ZONE_PADDING * MAX(1, _scale[element]);
            if (CGRectContainsPoint(CGRectInset(frame, -padding, -padding), location)) {
                return true;
            }
        }
    }
    
    // Dynamically evaluate deadzones based on the controls
    // on screen at the time
    if (_leftButton.superlayer != nil && !_custom[OSCElementDpad] && [self isDpadDeadZone:touch]) {
        return true;
    }
    else if (_aButton.superlayer != nil && !_custom[OSCElementFaceButtons] && [self isAbxyDeadZone:touch]) {
        return true;
    }
    else if (_l2Button.superlayer != nil && [self isTriggerDeadZone:touch]) {
        return true;
    }
    else if (_l1Button.superlayer != nil && [self isBumperDeadZone:touch]) {
        return true;
    }
    else if (_startButton.superlayer != nil && [self isStartSelectDeadZone:touch]) {
        return true;
    }
    else if (_l3Button.superlayer != nil && [self isL3R3DeadZone:touch]) {
        return true;
    }
    else if (_leftStickBackground.superlayer != nil && [self isStickDeadZone:touch]) {
        return true;
    }
    
    return false;
}

- (BOOL) isDpadDeadZone:(UITouch*) touch {
    return [self isDeadZone:touch
                     startX:_view.frame.origin.x
                     startY:_upButton.frame.origin.y
                       endX:_rightButton.frame.origin.x + _rightButton.frame.size.width
                       endY:_view.frame.origin.y + _view.frame.size.height];
}

- (BOOL) isAbxyDeadZone:(UITouch*) touch {
    return [self isDeadZone:touch
                     startX:_xButton.frame.origin.x
                     startY:_yButton.frame.origin.y
                       endX:_view.frame.origin.x + _view.frame.size.width
                       endY:_view.frame.origin.y + _view.frame.size.height];
}

- (BOOL) isBumperDeadZone:(UITouch*) touch {
    return (!_custom[OSCElementL1] && !_custom[OSCElementL2] && !_custom[OSCElementDpad] &&
            [self isDeadZone:touch
                     startX:_view.frame.origin.x
                     startY:_l2Button.frame.origin.y + _l2Button.frame.size.height
                       endX:_l1Button.frame.origin.x + _l1Button.frame.size.width
                       endY:_upButton.frame.origin.y])
    || (!_custom[OSCElementR1] && !_custom[OSCElementR2] && !_custom[OSCElementFaceButtons] &&
        [self isDeadZone:touch
                 startX:_r2Button.frame.origin.x
                 startY:_r2Button.frame.origin.y + _r2Button.frame.size.height
                   endX:_view.frame.origin.x + _view.frame.size.width
                   endY:_yButton.frame.origin.y]);
}

- (BOOL) isTriggerDeadZone:(UITouch*) touch {
    return (!_custom[OSCElementL2] &&
            [self isDeadZone:touch
                     startX:_view.frame.origin.x
                     startY:_l2Button.frame.origin.y
                       endX:_l2Button.frame.origin.x + _l2Button.frame.size.width
                       endY:_view.frame.origin.y + _view.frame.size.height])
    || (!_custom[OSCElementR2] &&
        [self isDeadZone:touch
                 startX:_r2Button.frame.origin.x
                 startY:_r2Button.frame.origin.y
                   endX:_view.frame.origin.x + _view.frame.size.width
                   endY:_view.frame.origin.y + _view.frame.size.height]);
}

- (BOOL) isL3R3DeadZone:(UITouch*) touch {
    return (!_custom[OSCElementL3] &&
            [self isDeadZone:touch
                     startX:_view.frame.origin.x
                     startY:_l3Button.frame.origin.y
                       endX:_view.frame.origin.x
                       endY:_view.frame.origin.y + _view.frame.size.height])
    || (!_custom[OSCElementR3] &&
        [self isDeadZone:touch
                 startX:_r3Button.frame.origin.x
                 startY:_r3Button.frame.origin.y
                   endX:_view.frame.origin.x + _view.frame.size.width
                   endY:_view.frame.origin.y + _view.frame.size.height]);
}

- (BOOL) isStartSelectDeadZone:(UITouch*) touch {
    return (!_custom[OSCElementStart] &&
            [self isDeadZone:touch
                     startX:_startButton.frame.origin.x
                     startY:_startButton.frame.origin.y
                       endX:_view.frame.origin.x + _view.frame.size.width
                       endY:_view.frame.origin.y + _view.frame.size.height])
    || (!_custom[OSCElementSelect] &&
        [self isDeadZone:touch
                 startX:_view.frame.origin.x
                 startY:_selectButton.frame.origin.y
                   endX:_selectButton.frame.origin.x + _selectButton.frame.size.width
                   endY:_view.frame.origin.y + _view.frame.size.height]);
}

- (BOOL) isStickDeadZone:(UITouch*) touch {
    return (!_custom[OSCElementLeftStick] &&
            [self isDeadZone:touch
                     startX:_leftStickBackground.frame.origin.x - 15
                     startY:_leftStickBackground.frame.origin.y - 15
                       endX:_leftStickBackground.frame.origin.x + _leftStickBackground.frame.size.width + 15
                       endY:_view.frame.origin.y + _view.frame.size.height])
    || (!_custom[OSCElementRightStick] &&
        [self isDeadZone:touch
                 startX:_rightStickBackground.frame.origin.x - 15
                 startY:_rightStickBackground.frame.origin.y - 15
                   endX:_rightStickBackground.frame.origin.x + _rightStickBackground.frame.size.width + 15
                   endY:_view.frame.origin.y + _view.frame.size.height]);
}

- (BOOL) isDeadZone:(UITouch*) touch startX:(float)deadZoneStartX startY:(float)deadZoneStartY endX:(float)deadZoneEndX endY:(float)deadZoneEndY {
    deadZoneStartX -= DEAD_ZONE_PADDING;
    deadZoneStartY -= DEAD_ZONE_PADDING;
    deadZoneEndX += DEAD_ZONE_PADDING;
    deadZoneEndY += DEAD_ZONE_PADDING;
    
    CGPoint touchLocation = [touch locationInView:_view];
    return (touchLocation.x > deadZoneStartX && touchLocation.x < deadZoneEndX
            && touchLocation.y > deadZoneStartY && touchLocation.y < deadZoneEndY);
    
}

// The layer that is on screen whenever the group is.
- (CALayer*) anchorLayerForElement:(NSInteger)element {
    switch (element) {
        case OSCElementDpad: return _upButton;
        case OSCElementFaceButtons: return _aButton;
        case OSCElementLeftStick: return _leftStickBackground;
        case OSCElementRightStick: return _rightStickBackground;
        case OSCElementL1: return _l1Button;
        case OSCElementR1: return _r1Button;
        case OSCElementL2: return _l2Button;
        case OSCElementR2: return _r2Button;
        case OSCElementStart: return _startButton;
        case OSCElementSelect: return _selectButton;
        case OSCElementL3: return _l3Button;
        case OSCElementR3: return _r3Button;
        default: return nil;
    }
}

- (BOOL) isElementVisible:(NSInteger)element {
    return [self anchorLayerForElement:element].superlayer != nil;
}

// Area the group covers in the stream view, or CGRectNull when it is hidden.
- (CGRect) frameOfElement:(NSInteger)element {
    if (![self isElementVisible:element]) {
        return CGRectNull;
    }
    switch (element) {
        case OSCElementDpad:
            return CGRectUnion(CGRectUnion(_upButton.frame, _downButton.frame),
                               CGRectUnion(_leftButton.frame, _rightButton.frame));
        case OSCElementFaceButtons:
            return CGRectUnion(CGRectUnion(_aButton.frame, _bButton.frame),
                               CGRectUnion(_xButton.frame, _yButton.frame));
        default:
            return [self anchorLayerForElement:element].frame;
    }
}

#if !TARGET_OS_TV
- (BOOL) canEditLayout {
    if (!_visible || _level == OnScreenControlsLevelOff) {
        return NO;
    }
    for (NSInteger element = 0; element < OSCElementCount; element++) {
        if ([self isElementVisible:element]) {
            return YES;
        }
    }
    return NO;
}

- (BOOL) isEditing {
    return _editor != nil;
}

- (BOOL) isTouchOnControl:(UITouch*)touch {
    if (!_visible || _level == OnScreenControlsLevelOff) {
        return NO;
    }
    // No slop: a spot near a control that does nothing must still allow the swipe.
    return [self elementAtPoint:[touch locationInView:_view] slop:0] >= 0;
}

- (BOOL) isHoldingControl {
    UITouch* held[] = {_aTouch, _bTouch, _xTouch, _yTouch, _dpadTouch, _lsTouch, _rsTouch,
                       _startTouch, _selectTouch, _l1Touch, _r1Touch, _l2Touch, _r2Touch,
                       _l3Touch, _r3Touch};
    for (size_t i = 0; i < sizeof(held) / sizeof(held[0]); i++) {
        if (OSCTouchIsDown(held[i])) {
            return YES;
        }
    }
    // Touches in the dead zone around the controls do not count: the edge swipe's own finger
    // usually lands there, since the zones reach the screen edges, and would block itself.
    return NO;
}

- (BOOL) beginEditingWithCompletion:(void (^)(void))completion {
    if (_editor != nil || ![self canEditLayout]) {
        return NO;
    }

    // Let go of anything held, since touches go to the editor from now on.
    NSMutableSet* held = [NSMutableSet setWithArray:_deadTouches];
    OSCAddTouch(held, _aTouch);
    OSCAddTouch(held, _bTouch);
    OSCAddTouch(held, _xTouch);
    OSCAddTouch(held, _yTouch);
    OSCAddTouch(held, _dpadTouch);
    OSCAddTouch(held, _lsTouch);
    OSCAddTouch(held, _rsTouch);
    OSCAddTouch(held, _startTouch);
    OSCAddTouch(held, _selectTouch);
    OSCAddTouch(held, _r1Touch);
    OSCAddTouch(held, _r2Touch);
    OSCAddTouch(held, _r3Touch);
    OSCAddTouch(held, _l1Touch);
    OSCAddTouch(held, _l2Touch);
    OSCAddTouch(held, _l3Touch);
    if (held.count > 0) {
        [self handleTouchUpEvent:held];
    }

    _editLevel = _level;
    NSDictionary* saved = [[NSUserDefaults standardUserDefaults] dictionaryForKey:OSCLayoutKey(_level)];
    _editLayout = saved != nil ? [saved mutableCopy] : [NSMutableDictionary dictionary];
    _editCompletion = [completion copy];
    _editor = [[OnScreenControlsEditor alloc] initWithControls:self frame:_view.bounds];
    [_view addSubview:_editor];
    [self redrawForEditing];
    return YES;
}

- (void) redrawForEditing {
    // Controls are standalone layers, which would otherwise animate every move.
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    [self updateControls];
    [CATransaction commit];
    [_editor refresh];
}

- (void) finishEditingSaving:(BOOL)save {
    if (_editor == nil) {
        return;
    }
    if (save) {
        NSUserDefaults* defaults = [NSUserDefaults standardUserDefaults];
        if (_editLayout.count > 0) {
            [defaults setObject:[_editLayout copy] forKey:OSCLayoutKey(_editLevel)];
        }
        else {
            [defaults removeObjectForKey:OSCLayoutKey(_editLevel)];
        }
    }
    OnScreenControlsEditor* editor = _editor;
    void (^completion)(void) = _editCompletion;
    _editor = nil;
    _editLayout = nil;
    _editCompletion = nil;
    [editor removeFromSuperview];
    if (_visible) {
        [self redrawForEditing];
    }
    if (completion) {
        completion();
    }
}

- (NSInteger) elementAtPoint:(CGPoint)point {
    // A little slop so small buttons are easy to grab.
    return [self elementAtPoint:point slop:12];
}

- (NSInteger) elementAtPoint:(CGPoint)point slop:(double)slop {
    OSCRect rects[OSCElementCount];
    for (NSInteger element = 0; element < OSCElementCount; element++) {
        CGRect frame = [self frameOfElement:element];
        rects[element] = CGRectIsNull(frame) ? (OSCRect){0, 0, 0, 0}
                                             : (OSCRect){frame.origin.x, frame.origin.y, frame.size.width, frame.size.height};
    }
    return OSCPickRect(rects, (int)OSCElementCount, point.x, point.y, slop);
}

- (CGPoint) centerOfElement:(NSInteger)element {
    return _center[element];
}

- (CGFloat) scaleOfElement:(NSInteger)element {
    return _scale[element];
}

- (NSString*) nameOfElement:(NSInteger)element {
    switch (element) {
        case OSCElementDpad: return @"Cruceta";
        case OSCElementFaceButtons: return @"A B X Y";
        case OSCElementLeftStick: return @"Stick izquierdo";
        case OSCElementRightStick: return @"Stick derecho";
        case OSCElementL1: return @"L1";
        case OSCElementR1: return @"R1";
        case OSCElementL2: return @"L2";
        case OSCElementR2: return @"R2";
        case OSCElementStart: return @"Start";
        case OSCElementSelect: return @"Select";
        case OSCElementL3: return @"L3";
        case OSCElementR3: return @"R3";
        default: return @"";
    }
}

// Stores a position and size for the group, keeping it entirely on screen, and redraws.
- (void) placeElement:(NSInteger)element center:(CGPoint)center scale:(CGFloat)scale {
    if (_editLayout == nil || element < 0 || element >= OSCElementCount) {
        return;
    }
    scale = OSCClampScale(scale);
    CGRect bounds = _view.bounds;
    CGRect frame = [self frameOfElement:element];
    if (!CGRectIsNull(frame) && _scale[element] > 0) {
        // The drawn area grows around the centre in proportion to the scale.
        CGFloat ratio = scale / _scale[element];
        CGFloat offsetX = (CGRectGetMidX(frame) - _center[element].x) * ratio;
        CGFloat offsetY = (CGRectGetMidY(frame) - _center[element].y) * ratio;
        center.x = OSCClampAxis(center.x + offsetX, frame.size.width * ratio, bounds.origin.x, bounds.size.width) - offsetX;
        center.y = OSCClampAxis(center.y + offsetY, frame.size.height * ratio, bounds.origin.y, bounds.size.height) - offsetY;
    }
    _editLayout[kOSCElementKeys[element]] = @{
        @"x": @(OSCFraction(center.x, bounds.origin.x, bounds.size.width)),
        @"y": @(OSCFraction(center.y, bounds.origin.y, bounds.size.height)),
        @"scale": @(scale),
    };
    [self redrawForEditing];
}

- (void) moveElement:(NSInteger)element toCenter:(CGPoint)center {
    [self placeElement:element center:center scale:_scale[element]];
}

- (void) setScale:(CGFloat)scale ofElement:(NSInteger)element {
    [self placeElement:element center:_center[element] scale:scale];
}

- (void) resetEditedLayout {
    [_editLayout removeAllObjects];
    [self redrawForEditing];
}
#endif

@end

#if !TARGET_OS_TV
@implementation OnScreenControlsEditor {
    __weak OnScreenControls* _controls;
    NSInteger _selected;
    UITouch* _dragTouch;
    CGPoint _dragStart;
    BOOL _dragging;
    UITouch* _deselectTouch;
    CGPoint _grabOffset;
    CGFloat _pinchStartScale;
    NSMutableArray<CAShapeLayer*>* _outlines;
    UIVisualEffectView* _toolbar;
    NSLayoutConstraint* _toolbarX;
    NSLayoutConstraint* _toolbarY;
    CGPoint _toolbarPanStart;
    UILabel* _hint;
    UISlider* _sizeSlider;
    UILabel* _sizeLabel;
}

- (instancetype) initWithControls:(OnScreenControls*)controls frame:(CGRect)frame {
    self = [super initWithFrame:frame];
    if (self) {
        _controls = controls;
        _selected = -1;
        _outlines = [NSMutableArray array];
        self.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
        self.multipleTouchEnabled = YES;
        // The controls are sibling layers that get re-added on every redraw. Keep the
        // outlines and the toolbar above them.
        self.layer.zPosition = 1000;

        UIPinchGestureRecognizer* pinch = [[UIPinchGestureRecognizer alloc] initWithTarget:self action:@selector(pinched:)];
        pinch.delegate = self;
        [self addGestureRecognizer:pinch];
        [self buildToolbar];
    }
    return self;
}

- (UIButton*) toolbarButton:(NSString*)title action:(SEL)action bold:(BOOL)bold {
    UIButton* button = [UIButton buttonWithType:UIButtonTypeSystem];
    [button setTitle:title forState:UIControlStateNormal];
    button.titleLabel.font = bold ? [UIFont boldSystemFontOfSize:17] : [UIFont systemFontOfSize:17];
    button.tintColor = UIColor.whiteColor;
    [button addTarget:self action:action forControlEvents:UIControlEventTouchUpInside];
    [button.heightAnchor constraintGreaterThanOrEqualToConstant:44].active = YES;
    return button;
}

- (void) buildToolbar {
    _toolbar = [[UIVisualEffectView alloc] initWithEffect:[UIBlurEffect effectWithStyle:UIBlurEffectStyleSystemMaterialDark]];
    _toolbar.translatesAutoresizingMaskIntoConstraints = NO;
    _toolbar.layer.cornerRadius = 14;
    _toolbar.clipsToBounds = YES;
    [self addSubview:_toolbar];

    _hint = [[UILabel alloc] init];
    _hint.font = [UIFont preferredFontForTextStyle:UIFontTextStyleFootnote];
    _hint.textColor = UIColor.whiteColor;
    _hint.textAlignment = NSTextAlignmentCenter;
    _hint.numberOfLines = 0;

    UILabel* sizeTitle = [[UILabel alloc] init];
    sizeTitle.text = @"Tamaño";
    sizeTitle.textColor = UIColor.whiteColor;
    sizeTitle.font = [UIFont preferredFontForTextStyle:UIFontTextStyleSubheadline];

    _sizeSlider = [[UISlider alloc] init];
    _sizeSlider.minimumValue = OSC_MIN_SCALE;
    _sizeSlider.maximumValue = OSC_MAX_SCALE;
    _sizeSlider.accessibilityLabel = @"Tamaño del control";
    [_sizeSlider addTarget:self action:@selector(sizeChanged:) forControlEvents:UIControlEventValueChanged];
    [_sizeSlider.widthAnchor constraintEqualToConstant:180].active = YES;

    _sizeLabel = [[UILabel alloc] init];
    _sizeLabel.textColor = UIColor.whiteColor;
    _sizeLabel.font = [UIFont monospacedDigitSystemFontOfSize:15 weight:UIFontWeightRegular];
    [_sizeLabel.widthAnchor constraintEqualToConstant:48].active = YES;

    UIStackView* row = [[UIStackView alloc] initWithArrangedSubviews:@[
        sizeTitle, _sizeSlider, _sizeLabel,
        [self toolbarButton:@"Restablecer" action:@selector(resetTapped) bold:NO],
        [self toolbarButton:@"Cancelar" action:@selector(cancelTapped) bold:NO],
        [self toolbarButton:@"Listo" action:@selector(doneTapped) bold:YES]
    ]];
    row.axis = UILayoutConstraintAxisHorizontal;
    row.alignment = UIStackViewAlignmentCenter;
    row.spacing = 14;

    UIStackView* content = [[UIStackView alloc] initWithArrangedSubviews:@[_hint, row]];
    content.axis = UILayoutConstraintAxisVertical;
    content.alignment = UIStackViewAlignmentCenter;
    content.spacing = 6;
    content.translatesAutoresizingMaskIntoConstraints = NO;
    [_toolbar.contentView addSubview:content];

    _toolbarX = [_toolbar.centerXAnchor constraintEqualToAnchor:self.centerXAnchor];
    _toolbarY = [_toolbar.topAnchor constraintEqualToAnchor:self.safeAreaLayoutGuide.topAnchor constant:12];
    [NSLayoutConstraint activateConstraints:@[
        _toolbarX,
        _toolbarY,
        [_toolbar.widthAnchor constraintLessThanOrEqualToAnchor:self.widthAnchor constant:-24],
        [content.leadingAnchor constraintEqualToAnchor:_toolbar.contentView.leadingAnchor constant:16],
        [content.trailingAnchor constraintEqualToAnchor:_toolbar.contentView.trailingAnchor constant:-16],
        [content.topAnchor constraintEqualToAnchor:_toolbar.contentView.topAnchor constant:10],
        [content.bottomAnchor constraintEqualToAnchor:_toolbar.contentView.bottomAnchor constant:-6]
    ]];

    // The toolbar can be dragged out of the way of a control underneath it.
    UIPanGestureRecognizer* pan = [[UIPanGestureRecognizer alloc] initWithTarget:self action:@selector(toolbarDragged:)];
    pan.delegate = self;
    [_toolbar addGestureRecognizer:pan];
}

- (void) refresh {
    OnScreenControls* controls = _controls;
    if (_selected >= 0 && ![controls isElementVisible:_selected]) {
        _selected = -1;
    }

    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    for (CAShapeLayer* outline in _outlines) {
        [outline removeFromSuperlayer];
    }
    [_outlines removeAllObjects];
    for (NSInteger element = 0; element < OSCElementCount; element++) {
        CGRect frame = [controls frameOfElement:element];
        if (CGRectIsNull(frame)) {
            continue;
        }
        frame = CGRectInset([self convertRect:frame fromView:self.superview], -6, -6);
        BOOL selected = element == _selected;
        CAShapeLayer* outline = [CAShapeLayer layer];
        outline.path = [UIBezierPath bezierPathWithRoundedRect:frame cornerRadius:10].CGPath;
        outline.fillColor = (selected ? [SunlinkAccentColor() colorWithAlphaComponent:0.18]
                                      : [UIColor colorWithWhite:1 alpha:0.08]).CGColor;
        outline.strokeColor = (selected ? SunlinkAccentColor() : [UIColor colorWithWhite:1 alpha:0.75]).CGColor;
        outline.lineWidth = selected ? 3 : 1.5;
        outline.lineDashPattern = selected ? nil : @[@6, @4];
        // Below the toolbar.
        [self.layer insertSublayer:outline atIndex:0];
        [_outlines addObject:outline];
    }
    [CATransaction commit];

    CGFloat scale = _selected >= 0 ? [controls scaleOfElement:_selected] : 1;
    _sizeSlider.enabled = _selected >= 0;
    _sizeSlider.value = scale;
    _sizeLabel.text = [NSString stringWithFormat:@"%.0f%%", scale * 100];
    _hint.text = _selected >= 0
        ? [NSString stringWithFormat:@"%@: arrastralo para moverlo; pellizcá o usá la barra para cambiar su tamaño.", [controls nameOfElement:_selected]]
        : @"Arrastrá un control para moverlo. Tocá uno y pellizcá o usá la barra para cambiar su tamaño.";
}

- (void) selectElement:(NSInteger)element {
    _selected = element;
    [self refresh];
}

- (void) touchesBegan:(NSSet<UITouch*>*)touches withEvent:(UIEvent*)event {
    OnScreenControls* controls = _controls;
    if (_dragTouch != nil || controls == nil) {
        return;
    }
    UITouch* touch = touches.anyObject;
    // Touches on the toolbar background reach here through the responder chain. They
    // belong to the toolbar, not to a control underneath it.
    if ([touch.view isDescendantOfView:_toolbar]) {
        return;
    }
    CGPoint point = [touch locationInView:self.superview];
    NSInteger element = [controls elementAtPoint:point];
    if (element < 0) {
        // Deselect when this touch ends as a tap. A pinch beside the selected control also
        // starts with a finger on empty space, and cancels this touch when it is recognized.
        if (_deselectTouch == nil) {
            _deselectTouch = touch;
        }
        return;
    }
    [self selectElement:element];
    CGPoint center = [controls centerOfElement:element];
    _grabOffset = CGPointMake(center.x - point.x, center.y - point.y);
    _dragStart = point;
    _dragging = NO;
    _dragTouch = touch;
}

- (void) touchesMoved:(NSSet<UITouch*>*)touches withEvent:(UIEvent*)event {
    if (_dragTouch == nil || ![touches containsObject:_dragTouch] || _selected < 0) {
        return;
    }
    CGPoint point = [_dragTouch locationInView:self.superview];
    if (!_dragging) {
        // A tap that wobbles a little only selects. Moving would save a position for the control.
        CGFloat dx = point.x - _dragStart.x;
        CGFloat dy = point.y - _dragStart.y;
        if (dx * dx + dy * dy < 25) {
            return;
        }
        _dragging = YES;
    }
    [_controls moveElement:_selected toCenter:CGPointMake(point.x + _grabOffset.x, point.y + _grabOffset.y)];
}

- (void) touchesEnded:(NSSet<UITouch*>*)touches withEvent:(UIEvent*)event {
    if (_deselectTouch != nil && [touches containsObject:_deselectTouch]) {
        _deselectTouch = nil;
        [self selectElement:-1];
    }
    if (_dragTouch != nil && [touches containsObject:_dragTouch]) {
        _dragTouch = nil;
    }
}

- (void) touchesCancelled:(NSSet<UITouch*>*)touches withEvent:(UIEvent*)event {
    if (_deselectTouch != nil && [touches containsObject:_deselectTouch]) {
        _deselectTouch = nil;
    }
    if (_dragTouch != nil && [touches containsObject:_dragTouch]) {
        _dragTouch = nil;
    }
}

- (void) pinched:(UIPinchGestureRecognizer*)pinch {
    OnScreenControls* controls = _controls;
    if (pinch.state == UIGestureRecognizerStateBegan) {
        _dragTouch = nil;
        _deselectTouch = nil;
        // Pinching over a control picks it; elsewhere the pinch resizes the selected one.
        NSInteger element = [controls elementAtPoint:[pinch locationInView:self.superview]];
        if (element >= 0) {
            [self selectElement:element];
        }
        _pinchStartScale = _selected >= 0 ? [controls scaleOfElement:_selected] : 1;
    }
    if (_selected >= 0 && (pinch.state == UIGestureRecognizerStateBegan ||
                           pinch.state == UIGestureRecognizerStateChanged)) {
        [controls setScale:_pinchStartScale * pinch.scale ofElement:_selected];
    }
}

- (void) sizeChanged:(UISlider*)slider {
    if (_selected >= 0) {
        [_controls setScale:slider.value ofElement:_selected];
    }
}

- (void) toolbarDragged:(UIPanGestureRecognizer*)pan {
    if (pan.state == UIGestureRecognizerStateBegan) {
        _toolbarPanStart = CGPointMake(_toolbarX.constant, _toolbarY.constant);
    }
    CGPoint translation = [pan translationInView:self];
    CGSize size = _toolbar.bounds.size;
    UIEdgeInsets safe = self.safeAreaInsets;
    CGFloat maxX = MAX(0, (self.bounds.size.width - size.width) / 2);
    CGFloat maxY = MAX(0, self.bounds.size.height - safe.top - safe.bottom - size.height);
    _toolbarX.constant = MIN(MAX(_toolbarPanStart.x + translation.x, -maxX), maxX);
    _toolbarY.constant = MIN(MAX(_toolbarPanStart.y + translation.y, 0), maxY);
}

- (BOOL) gestureRecognizer:(UIGestureRecognizer*)gesture shouldReceiveTouch:(UITouch*)touch {
    if ([gesture isKindOfClass:[UIPinchGestureRecognizer class]]) {
        return ![touch.view isDescendantOfView:_toolbar];
    }
    // Dragging the toolbar must not start on its buttons or slider.
    for (UIView* view = touch.view; view != nil && view != _toolbar; view = view.superview) {
        if ([view isKindOfClass:[UIControl class]]) {
            return NO;
        }
    }
    return YES;
}

- (void) resetTapped {
    _selected = -1;
    [_controls resetEditedLayout];
}

- (void) cancelTapped {
    [_controls finishEditingSaving:NO];
}

- (void) doneTapped {
    [_controls finishEditingSaving:YES];
}

@end
#endif
