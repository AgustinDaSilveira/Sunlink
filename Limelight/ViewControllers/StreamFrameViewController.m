//
//  StreamFrameViewController.m
//  Moonlight
//
//  Created by Diego Waxemberg on 1/18/14.
//  Copyright (c) 2015 Moonlight Stream. All rights reserved.
//

#import "StreamFrameViewController.h"
#import "MainFrameViewController.h"
#import "VideoDecoderRenderer.h"
#import "StreamManager.h"
#import "ControllerSupport.h"
#import "DataManager.h"
#if !TARGET_OS_TV
#import "MouseSettingsViewController.h"
#include "RemoteCursorCapture.h"
#endif

#include <sys/socket.h>
#include <netinet/in.h>
#include <arpa/inet.h>
#include <Limelight.h>

#if TARGET_OS_TV
#import <AVFoundation/AVDisplayCriteria.h>
#import <AVKit/AVDisplayManager.h>
#import <AVKit/UIWindow.h>
#endif

@interface AVDisplayCriteria()
@property(readonly) int videoDynamicRange;
@property(readonly, nonatomic) float refreshRate;
- (id)initWithRefreshRate:(float)arg1 videoDynamicRange:(int)arg2;
@end

@interface StreamFrameViewController () <UIGestureRecognizerDelegate>
@end

@implementation StreamFrameViewController {
    ControllerSupport *_controllerSupport;
    StreamManager *_streamMan;
    TemporarySettings *_settings;
    NSTimer *_inactivityTimer;
    NSTimer *_statsUpdateTimer;
    NSTimer *_telemetryTimer;
    NSTimer *_networkHealthTimer;
    UIView *_wifiWarningView;
    CFTimeInterval _wifiWarningShownAt;
    NSUInteger _wifiWarningGeneration;
    UITapGestureRecognizer *_menuTapGestureRecognizer;
    UITapGestureRecognizer *_menuDoubleTapGestureRecognizer;
    UITapGestureRecognizer *_playPauseTapGestureRecognizer;
    UITextView *_overlayView;
    UILabel *_stageLabel;
    UILabel *_tipLabel;
    UIActivityIndicatorView *_spinner;
    StreamView *_streamView;
    UIScrollView *_scrollView;
    BOOL _userIsInteracting;
    CGSize _keyboardSize;
    CGSize _streamViewportSize;
    
#if !TARGET_OS_TV
    UIScreenEdgePanGestureRecognizer *_exitSwipeRecognizer;
    UIScreenEdgePanGestureRecognizer *_mouseSettingsSwipeRecognizer;
    MouseInputSettings *_mouseSettings;
    BOOL _mouseStreamConnected;
    BOOL _mouseSettingsOpen;
    BOOL _mouseInputAvailable;
    BOOL _supportsRemoteCursorCapture;
    BOOL _remoteCursorSuppressionSent;
    BOOL _remoteCursorShapeSubscribed;
    BOOL _stockSunshineHost;
    BOOL _stockCursorLinkLost;
    BOOL _editingOnScreenControls;
#endif
    UIView *_meterContainer;
    UILabel *_meterLabel;
    BOOL _streamConnected;
    BOOL _meterDismissed;
}

- (void)viewDidAppear:(BOOL)animated
{
    [super viewDidAppear:animated];
    
#if !TARGET_OS_TV
    [[self revealViewController] setPrimaryViewController:self];
    [self updateMouseInputAvailability];
#endif
}

#if TARGET_OS_TV
- (void)controllerPauseButtonPressed:(id)sender { }
- (void)controllerPauseButtonDoublePressed:(id)sender {
    Log(LOG_I, @"Menu double-pressed -- backing out of stream");
    [self returnToMainFrame];
}
- (void)controllerPlayPauseButtonPressed:(id)sender {
    Log(LOG_I, @"Play/Pause button pressed -- backing out of stream");
    [self returnToMainFrame];
}
#endif


- (void)viewDidLoad
{
    [super viewDidLoad];
    
    [self.navigationController setNavigationBarHidden:YES animated:YES];
    
    [UIApplication sharedApplication].idleTimerDisabled = YES;
    
    _settings = [[[DataManager alloc] init] getSettings];
    
    _stageLabel = [[UILabel alloc] init];
    [_stageLabel setUserInteractionEnabled:NO];
    [_stageLabel setText:[NSString stringWithFormat:@"Abriendo %@…", self.streamConfig.appName]];
    [_stageLabel sizeToFit];
    _stageLabel.textAlignment = NSTextAlignmentCenter;
    _stageLabel.textColor = [UIColor whiteColor];
    _stageLabel.center = CGPointMake(self.view.frame.size.width / 2, self.view.frame.size.height / 2);
    
    _spinner = [[UIActivityIndicatorView alloc] init];
    [_spinner setUserInteractionEnabled:NO];
#if TARGET_OS_TV
    [_spinner setActivityIndicatorViewStyle:UIActivityIndicatorViewStyleWhiteLarge];
#else
    [_spinner setActivityIndicatorViewStyle:UIActivityIndicatorViewStyleWhite];
#endif
    [_spinner sizeToFit];
    [_spinner startAnimating];
    _spinner.center = CGPointMake(self.view.frame.size.width / 2, self.view.frame.size.height / 2 - _stageLabel.frame.size.height - _spinner.frame.size.height);
    
    _controllerSupport = [[ControllerSupport alloc] initWithConfig:self.streamConfig delegate:self];
    _inactivityTimer = nil;
    
    _streamView = [[StreamView alloc] initWithFrame:self.view.bounds];
    [_streamView setupStreamView:_controllerSupport interactionDelegate:self config:self.streamConfig];
    
#if TARGET_OS_TV
    if (!_menuTapGestureRecognizer || !_menuDoubleTapGestureRecognizer || !_playPauseTapGestureRecognizer) {
        _menuTapGestureRecognizer = [[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(controllerPauseButtonPressed:)];
        _menuTapGestureRecognizer.allowedPressTypes = @[@(UIPressTypeMenu)];

        _playPauseTapGestureRecognizer = [[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(controllerPlayPauseButtonPressed:)];
        _playPauseTapGestureRecognizer.allowedPressTypes = @[@(UIPressTypePlayPause)];
        
        _menuDoubleTapGestureRecognizer = [[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(controllerPauseButtonDoublePressed:)];
        _menuDoubleTapGestureRecognizer.numberOfTapsRequired = 2;
        [_menuTapGestureRecognizer requireGestureRecognizerToFail:_menuDoubleTapGestureRecognizer];
        _menuDoubleTapGestureRecognizer.allowedPressTypes = @[@(UIPressTypeMenu)];
    }
    
    [self.view addGestureRecognizer:_menuTapGestureRecognizer];
    [self.view addGestureRecognizer:_menuDoubleTapGestureRecognizer];
    [self.view addGestureRecognizer:_playPauseTapGestureRecognizer];

#else
    _exitSwipeRecognizer = [[UIScreenEdgePanGestureRecognizer alloc] initWithTarget:self action:@selector(edgeSwiped)];
    _exitSwipeRecognizer.edges = UIRectEdgeLeft;
    _exitSwipeRecognizer.delaysTouchesBegan = NO;
    _exitSwipeRecognizer.delaysTouchesEnded = NO;
    _exitSwipeRecognizer.allowedTouchTypes = @[@(UITouchTypeDirect)];
    _exitSwipeRecognizer.delegate = self;
    
    [self.view addGestureRecognizer:_exitSwipeRecognizer];
    if (@available(iOS 14.0, *)) {
        _mouseSettingsSwipeRecognizer = [[UIScreenEdgePanGestureRecognizer alloc] initWithTarget:self action:@selector(mouseSettingsEdgeSwiped:)];
        _mouseSettingsSwipeRecognizer.edges = UIRectEdgeRight;
        _mouseSettingsSwipeRecognizer.allowedTouchTypes = @[@(UITouchTypeDirect)];
        _mouseSettingsSwipeRecognizer.delaysTouchesBegan = YES;
        _mouseSettingsSwipeRecognizer.delegate = self;
        [self.view addGestureRecognizer:_mouseSettingsSwipeRecognizer];
        // The stream view sends every key to the PC, so it hands over Sunlink's shortcuts itself.
        __weak StreamFrameViewController *weakSelf = self;
        _streamView.localShortcutHandler = ^(NSInteger keyCode) {
            if (keyCode == UIKeyboardHIDUsageKeyboardM) {
                [weakSelf openMouseInputSettings];
            }
            else if (keyCode == UIKeyboardHIDUsageKeyboardP) {
                [weakSelf togglePerformanceMeter];
            }
        };
        [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(pointerLockChanged:)
                                                     name:UIPointerLockStateDidChangeNotification object:nil];
        [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(mouseSceneFocusChanged:)
                                                     name:UISceneWillDeactivateNotification object:nil];
        [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(mouseSceneFocusChanged:)
                                                     name:UISceneDidActivateNotification object:nil];
    }
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(mouseWindowFocusChanged:)
                                                 name:UIWindowDidResignKeyNotification object:nil];
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(mouseWindowFocusChanged:)
                                                 name:UIWindowDidBecomeKeyNotification object:nil];
    [self applyMouseSettings];
#endif
    
    _tipLabel = [[UILabel alloc] init];
    [_tipLabel setUserInteractionEnabled:NO];
    
#if TARGET_OS_TV
    [_tipLabel setText:@"Consejo: tocá Play/Pausa en el control del Apple TV para desconectarte de la PC"];
#else
    if (@available(iOS 14.0, *)) {
        _tipLabel.text = @"Deslizá desde el borde izquierdo para salir o desde el derecho para los ajustes";
    } else {
        _tipLabel.text = @"Consejo: deslizá desde el borde izquierdo para desconectarte de la PC";
    }
#endif
    
    [_tipLabel sizeToFit];
    _tipLabel.textColor = [UIColor whiteColor];
    _tipLabel.textAlignment = NSTextAlignmentCenter;
    _tipLabel.center = CGPointMake(self.view.frame.size.width / 2, self.view.frame.size.height * 0.9);
    
    _streamMan = [[StreamManager alloc] initWithConfig:self.streamConfig
                                            renderView:_streamView
                                   connectionCallbacks:self];
    NSOperationQueue* opQueue = [[NSOperationQueue alloc] init];
    [opQueue addOperation:_streamMan];
    
    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(applicationWillResignActive:)
                                                 name:UIApplicationWillResignActiveNotification
                                               object:nil];
    
    [[NSNotificationCenter defaultCenter] addObserver: self
                                             selector: @selector(applicationDidBecomeActive:)
                                                 name: UIApplicationDidBecomeActiveNotification
                                               object: nil];
    
    [[NSNotificationCenter defaultCenter] addObserver: self
                                             selector: @selector(applicationDidEnterBackground:)
                                                 name: UIApplicationDidEnterBackgroundNotification
                                               object: nil];

#if 0
    // FIXME: This doesn't work reliably on iPad for some reason. Showing and hiding the keyboard
    // several times in a row will not correctly restore the state of the UIScrollView.
    [[NSNotificationCenter defaultCenter] addObserver: self
                                             selector: @selector(keyboardWillShow:)
                                                 name: UIKeyboardWillShowNotification
                                               object: nil];
    
    [[NSNotificationCenter defaultCenter] addObserver: self
                                             selector: @selector(keyboardWillHide:)
                                                 name: UIKeyboardWillHideNotification
                                               object: nil];
#endif
    
    // Only enable scroll and zoom in absolute touch mode
    if (_settings.absoluteTouchMode) {
        _scrollView = [[UIScrollView alloc] initWithFrame:self.view.bounds];
#if !TARGET_OS_TV
        [_scrollView.panGestureRecognizer setMinimumNumberOfTouches:2];
        _scrollView.panGestureRecognizer.allowedTouchTypes = @[@(UITouchTypeDirect)];
#endif
        [_scrollView setShowsHorizontalScrollIndicator:NO];
        [_scrollView setShowsVerticalScrollIndicator:NO];
        [_scrollView setDelegate:self];
        [_scrollView setMaximumZoomScale:10.0f];
        // The stream covers the whole screen, so safe areas must not inset it. With the
        // automatic adjustment the home indicator inset let the unzoomed stream scroll up,
        // which cut off the top of the PC's desktop and left a black band at the bottom.
        _scrollView.contentInsetAdjustmentBehavior = UIScrollViewContentInsetAdjustmentNever;
#if !TARGET_OS_TV
        // Only fingers pan and zoom the stream. Mouse wheels, trackpad scrolling and trackpad
        // pinches belong to the PC; by default a scroll view also consumes them.
        if (@available(iOS 13.4, *)) {
            _scrollView.panGestureRecognizer.allowedScrollTypesMask = 0;
        }
        _scrollView.pinchGestureRecognizer.allowedTouchTypes = @[@(UITouchTypeDirect)];
#endif
        _scrollView.contentSize = _streamView.bounds.size;
        
        // Add StreamView inside a UIScrollView for absolute mode
        [_scrollView addSubview:_streamView];
        [self.view addSubview:_scrollView];
    }
    else {
        // Add StreamView directly in relative mode
        [self.view addSubview:_streamView];
    }
    
    [self.view addSubview:_stageLabel];
    [self.view addSubview:_spinner];
    [self.view addSubview:_tipLabel];
}

- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];
    CGRect viewport = self.view.bounds;
    if (CGSizeEqualToSize(viewport.size, _streamViewportSize)) {
        return;
    }
    _streamViewportSize = viewport.size;
    if (_scrollView) {
        // Resizing changes the aspect-fit rectangle. Return to the full image.
        [_scrollView setZoomScale:1 animated:NO];
        _scrollView.frame = viewport;
        _streamView.frame = (CGRect){CGPointZero, viewport.size};
        _scrollView.contentSize = viewport.size;
        _scrollView.contentOffset = CGPointZero;
    } else {
        _streamView.frame = viewport;
    }
    _stageLabel.center = CGPointMake(CGRectGetMidX(viewport), CGRectGetMidY(viewport));
    _spinner.center = CGPointMake(CGRectGetMidX(viewport), CGRectGetMidY(viewport) - _stageLabel.frame.size.height);
    _tipLabel.center = CGPointMake(CGRectGetMidX(viewport), CGRectGetMinY(viewport) + viewport.size.height * 0.9);
}

- (UIView *)viewForZoomingInScrollView:(UIScrollView *)scrollView {
    return _streamView;
}

#if !TARGET_OS_TV
- (void)scrollViewDidScroll:(UIScrollView*)scrollView {
    // Unzoomed, the stream must stay where it is; any offset hides part of the desktop.
    if (scrollView.zoomScale <= scrollView.minimumZoomScale && !scrollView.isDragging &&
        !scrollView.isDecelerating && !scrollView.isZooming && !scrollView.isZoomBouncing &&
        !CGPointEqualToPoint(scrollView.contentOffset, CGPointZero)) {
        scrollView.contentOffset = CGPointZero;
    }
    [_streamView updatePointerForVideoGeometry];
}

- (void)scrollViewDidZoom:(UIScrollView*)scrollView {
    [_streamView updatePointerForVideoGeometry];
}
#endif

- (void)willMoveToParentViewController:(UIViewController *)parent {
    // Only cleanup when we're being destroyed
    if (parent == nil) {
#if !TARGET_OS_TV
        [self finishMouseSession];
#endif
        [_controllerSupport cleanup];
        [UIApplication sharedApplication].idleTimerDisabled = NO;
        [_streamMan stopStream];
        if (_inactivityTimer != nil) {
            [_inactivityTimer invalidate];
            _inactivityTimer = nil;
        }
        // Timers retain this controller, so stop them even if returnToMainFrame did not run.
        [_telemetryTimer invalidate];
        _telemetryTimer = nil;
        [_networkHealthTimer invalidate];
        _networkHealthTimer = nil;
        [_statsUpdateTimer invalidate];
        _statsUpdateTimer = nil;
        [[NSNotificationCenter defaultCenter] removeObserver:self];
    }
}

#if 0
- (void)keyboardWillShow:(NSNotification *)notification {
    _keyboardSize = [[[notification userInfo] objectForKey:UIKeyboardFrameBeginUserInfoKey] CGRectValue].size;

    [UIView animateWithDuration:0.3 animations:^{
        CGRect frame = self->_scrollView.frame;
        frame.size.height -= self->_keyboardSize.height;
        self->_scrollView.frame = frame;
    }];
}

-(void)keyboardWillHide:(NSNotification *)notification {
    // NOTE: UIKeyboardFrameEndUserInfoKey returns a different keyboard size
    // than UIKeyboardFrameBeginUserInfoKey, so it's unsuitable for use here
    // to undo the changes made by keyboardWillShow.
    
    [UIView animateWithDuration:0.3 animations:^{
        CGRect frame = self->_scrollView.frame;
        frame.size.height += self->_keyboardSize.height;
        self->_scrollView.frame = frame;
    }];
}
#endif

- (BOOL)performanceMeterEnabled {
#if !TARGET_OS_TV
    if (_mouseSettings.performanceMeter) {
        return YES;
    }
#endif
    return _settings.statsOverlay && !_meterDismissed;
}

// Starts or stops the live meter. The timer also keeps connection warnings
// from covering the meter, as the original statistics overlay did.
- (void)updatePerformanceMeter {
    BOOL enabled = _streamConnected && [self performanceMeterEnabled];
#if !TARGET_OS_TV
    BOOL telemetry = _streamConnected && _mouseSettings.telemetry;
    _streamView.performanceMeterActive = enabled || telemetry;
    // Statistics windows close about once per second; polling twice as often sends each
    // one promptly. This timer is separate so connection warnings still appear.
    if (telemetry && _telemetryTimer == nil) {
        _telemetryTimer = [NSTimer scheduledTimerWithTimeInterval:0.5
                                                           target:self
                                                         selector:@selector(sendTelemetry)
                                                         userInfo:nil
                                                          repeats:YES];
    }
    else if (!telemetry && _telemetryTimer != nil) {
        [_telemetryTimer invalidate];
        _telemetryTimer = nil;
    }

    BOOL health = _streamConnected && _mouseSettings.wifiWarning;
    if (health && _networkHealthTimer == nil) {
        _networkHealthTimer = [NSTimer scheduledTimerWithTimeInterval:1.0
                                                               target:self
                                                             selector:@selector(checkNetworkHealth)
                                                             userInfo:nil
                                                              repeats:YES];
    }
    else if (!health && _networkHealthTimer != nil) {
        [_networkHealthTimer invalidate];
        _networkHealthTimer = nil;
        _wifiWarningView.hidden = YES;
    }
#endif
    if (enabled && _statsUpdateTimer == nil) {
        _statsUpdateTimer = [NSTimer scheduledTimerWithTimeInterval:0.5
                                                             target:self
                                                           selector:@selector(updateStatsOverlay)
                                                           userInfo:nil
                                                            repeats:YES];
        // connectionStatusUpdate ignores updates while the timer runs, so a warning
        // shown before the meter was turned on would never be cleared.
        _overlayView.hidden = YES;
        [self updateStatsOverlay];
    }
    else if (!enabled && _statsUpdateTimer != nil) {
        [_statsUpdateTimer invalidate];
        _statsUpdateTimer = nil;
        _meterContainer.hidden = YES;
    }
}

#if !TARGET_OS_TV
// Frames that the network delayed by more than 40 ms several times within ten seconds
// mean the iPad's Wi-Fi link is pausing (weak signal or scanning), not the PC. Say so
// briefly, at most every two minutes.
- (void)checkNetworkHealth {
    int late = [_streamMan recentLateFrames];
    CFTimeInterval now = CACurrentMediaTime();
    if (late >= 5 && (_wifiWarningShownAt == 0 || now - _wifiWarningShownAt > 120)) {
        _wifiWarningShownAt = now;
        [self showWifiWarningWithLateFrames:late];
    }
}

- (void)showWifiWarningWithLateFrames:(int)late {
    if (_wifiWarningView == nil) {
        _wifiWarningView = [[UIView alloc] init];
        _wifiWarningView.userInteractionEnabled = NO;
        _wifiWarningView.backgroundColor = [UIColor colorWithWhite:0 alpha:0.75];
        _wifiWarningView.layer.cornerRadius = 10;
        _wifiWarningView.layer.zPosition = 210;
        UILabel *label = [[UILabel alloc] init];
        label.numberOfLines = 0;
        label.textAlignment = NSTextAlignmentCenter;
        label.textColor = [UIColor colorWithWhite:0.95 alpha:1];
        label.font = [UIFont systemFontOfSize:14 weight:UIFontWeightMedium];
        label.tag = 1;
        [_wifiWarningView addSubview:label];
        [self.view addSubview:_wifiWarningView];
    }
    UILabel *label = (UILabel *)[_wifiWarningView viewWithTag:1];
    label.text = [NSString stringWithFormat:@"⚠︎ Wi-Fi inestable en este iPad: la red demoró %d cuadros en 10 s.\n"
                                            @"Acercate al router o usá un adaptador Ethernet USB-C.", late];

    const CGFloat padding = 12, margin = 24;
    UIEdgeInsets safe = self.view.safeAreaInsets;
    CGFloat maxWidth = MIN(560, self.view.bounds.size.width - safe.left - safe.right - 2 * margin);
    CGSize size = [label sizeThatFits:CGSizeMake(maxWidth - 2 * padding, CGFLOAT_MAX)];
    size.width = ceil(MIN(size.width, maxWidth - 2 * padding));
    size.height = ceil(size.height);
    label.frame = CGRectMake(padding, padding, size.width, size.height);
    CGFloat width = size.width + 2 * padding, height = size.height + 2 * padding;
    _wifiWarningView.frame = CGRectMake(floor((self.view.bounds.size.width - width) / 2),
                                        self.view.bounds.size.height - safe.bottom - margin - height,
                                        width, height);
    _wifiWarningView.hidden = NO;
    [self.view bringSubviewToFront:_wifiWarningView];

    NSUInteger generation = ++_wifiWarningGeneration;
    __weak StreamFrameViewController *weakSelf = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 8 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{
        StreamFrameViewController *controller = weakSelf;
        if (controller && controller->_wifiWarningGeneration == generation) {
            controller->_wifiWarningView.hidden = YES;
        }
    });
}
#endif

// Sends the closing record once; errorCode is 0 when the user ended the session.
- (void)stopTelemetryWithError:(int)errorCode {
    if (_telemetryTimer != nil) {
        [_telemetryTimer invalidate];
        _telemetryTimer = nil;
        [_streamMan finishTelemetryWithError:errorCode];
    }
    [_networkHealthTimer invalidate];
    _networkHealthTimer = nil;
    _wifiWarningView.hidden = YES;
}

#if !TARGET_OS_TV
- (void)sendTelemetry {
    _streamMan.performanceMeterVisible = _meterContainer != nil && !_meterContainer.hidden;
    _streamMan.performanceMeterCompact = _mouseSettings.meterStyle == PerformanceMeterStyleCompact;
    [_streamMan sendTelemetryWithDisplayPixels:[_streamView videoContentPixelSize]
                                         input:[_streamView performanceInputValues]];
}
#endif

- (void)updateStatsOverlay {
    NSString *inputSummary = nil;
    BOOL compact = NO;
#if !TARGET_OS_TV
    inputSummary = [_streamView performanceInputSummary];
    compact = _mouseSettings.meterStyle == PerformanceMeterStyleCompact;
#endif
    NSAttributedString *text = [_streamMan performanceMeterTextWithDisplayPixels:[_streamView videoContentPixelSize]
                                                                           input:inputSummary
                                                                         compact:compact];
    [self showPerformanceMeterText:text];
}

- (void)showPerformanceMeterText:(NSAttributedString *)text {
    if (text == nil || _statsUpdateTimer == nil) {
        _meterContainer.hidden = YES;
        return;
    }
    if (_meterContainer == nil) {
        _meterContainer = [[UIView alloc] init];
        _meterContainer.userInteractionEnabled = NO;
        _meterContainer.backgroundColor = [UIColor colorWithWhite:0 alpha:0.66];
        _meterContainer.layer.cornerRadius = 8;
        _meterContainer.layer.zPosition = 200;
        _meterLabel = [[UILabel alloc] init];
        _meterLabel.numberOfLines = 0;
        [_meterContainer addSubview:_meterLabel];
        [self.view addSubview:_meterContainer];
    }
    _meterLabel.attributedText = text;

    const CGFloat margin = 12, padding = 8;
    UIEdgeInsets safe = self.view.safeAreaInsets;
    CGFloat maxWidth = self.view.bounds.size.width - safe.left - safe.right - 2 * margin;
    CGSize size = [_meterLabel sizeThatFits:CGSizeMake(MAX(1, maxWidth - 2 * padding), CGFLOAT_MAX)];
    size.width = MIN(ceil(size.width), maxWidth - 2 * padding);
    size.height = ceil(size.height);
    _meterLabel.frame = CGRectMake(padding, padding, size.width, size.height);
    // Top right keeps the meter clear of the input diagnostics in the top left corner.
    _meterContainer.frame = CGRectMake(self.view.bounds.size.width - safe.right - margin - size.width - 2 * padding,
                                       safe.top + margin,
                                       size.width + 2 * padding,
                                       size.height + 2 * padding);
    _meterContainer.hidden = NO;
    [self.view bringSubviewToFront:_meterContainer];
}

- (void)updateOverlayText:(NSString*)text {
    if (_overlayView == nil) {
        _overlayView = [[UITextView alloc] init];
#if !TARGET_OS_TV
        [_overlayView setEditable:NO];
#endif
        [_overlayView setUserInteractionEnabled:NO];
        [_overlayView setSelectable:NO];
        [_overlayView setScrollEnabled:NO];
        
        // HACK: If not using stats overlay, center the text
        if (_statsUpdateTimer == nil) {
            [_overlayView setTextAlignment:NSTextAlignmentCenter];
        }
        
        [_overlayView setTextColor:[UIColor lightGrayColor]];
        [_overlayView setBackgroundColor:[UIColor blackColor]];
#if TARGET_OS_TV
        [_overlayView setFont:[UIFont systemFontOfSize:24]];
#else
        [_overlayView setFont:[UIFont systemFontOfSize:12]];
#endif
        [_overlayView setAlpha:0.5];
        [self.view addSubview:_overlayView];
    }
    
    if (text != nil) {
        // We set our bounds to the maximum width in order to work around a bug where
        // sizeToFit interacts badly with the UITextView's line breaks, causing the
        // width to get smaller and smaller each time as more line breaks are inserted.
        [_overlayView setBounds:CGRectMake(self.view.frame.origin.x,
                                           _overlayView.frame.origin.y,
                                           self.view.frame.size.width,
                                           _overlayView.frame.size.height)];
        [_overlayView setText:text];
        [_overlayView sizeToFit];
        [_overlayView setCenter:CGPointMake(self.view.frame.size.width / 2, _overlayView.frame.size.height / 2)];
        [_overlayView setHidden:NO];
    }
    else {
        [_overlayView setHidden:YES];
    }
}

- (void) returnToMainFrame {
#if !TARGET_OS_TV
    [self finishMouseSession];
    if (_mouseSettingsOpen) {
        [self dismissViewControllerAnimated:NO completion:nil];
        _mouseSettingsOpen = NO;
    }
#endif
    // Reset display mode back to default
    [self updatePreferredDisplayMode:NO];
    
    _streamConnected = NO;
    [_statsUpdateTimer invalidate];
    _statsUpdateTimer = nil;
    _meterContainer.hidden = YES;
    [self stopTelemetryWithError:0];

    [self.navigationController popToRootViewControllerAnimated:YES];
}

// This will fire if the user opens control center or gets a low battery message
- (void)applicationWillResignActive:(NSNotification *)notification {
    if (_inactivityTimer != nil) {
        [_inactivityTimer invalidate];
    }
    
#if !TARGET_OS_TV
    [self setMouseInputAvailable:NO];
    // Terminate the stream if the app is inactive for 60 seconds
    Log(LOG_I, @"Starting inactivity termination timer");
    _inactivityTimer = [NSTimer scheduledTimerWithTimeInterval:60
                                                      target:self
                                                    selector:@selector(inactiveTimerExpired:)
                                                    userInfo:nil
                                                     repeats:NO];
#endif
}

- (void)inactiveTimerExpired:(NSTimer*)timer {
    Log(LOG_I, @"Terminating stream after inactivity");

    [self returnToMainFrame];
    
    _inactivityTimer = nil;
}

- (void)applicationDidBecomeActive:(NSNotification *)notification {
#if !TARGET_OS_TV
    [self updateMouseInputAvailability];
#endif
    // Stop the background timer, since we're foregrounded again
    if (_inactivityTimer != nil) {
        Log(LOG_I, @"Stopping inactivity timer after becoming active again");
        [_inactivityTimer invalidate];
        _inactivityTimer = nil;
    }
}

// This fires when the home button is pressed
- (void)applicationDidEnterBackground:(UIApplication *)application {
    Log(LOG_I, @"Terminating stream immediately for backgrounding");

    if (_inactivityTimer != nil) {
        [_inactivityTimer invalidate];
        _inactivityTimer = nil;
    }
    
    [self returnToMainFrame];
}

- (void)edgeSwiped {
    Log(LOG_I, @"User swiped to end stream");
    
    [self returnToMainFrame];
}

#if !TARGET_OS_TV
// A finger that lands on an on-screen control is playing, not swiping. Otherwise a stick or
// button placed at the edge could end the stream or open the mouse sheet when dragged inwards,
// and the sheet's swipe, which holds back touches until it fails, could delay the first touch.
- (BOOL)gestureRecognizer:(UIGestureRecognizer *)gestureRecognizer shouldReceiveTouch:(UITouch *)touch {
    if (gestureRecognizer == _exitSwipeRecognizer || gestureRecognizer == _mouseSettingsSwipeRecognizer) {
        return ![_streamView isOnScreenControlTouch:touch];
    }
    return YES;
}

// While a finger holds a control, a swipe from the edge is a hand brushing it mid-game. The
// control's own touch no longer reaches these recognizers, so this keeps them from starting.
- (BOOL)gestureRecognizerShouldBegin:(UIGestureRecognizer *)gestureRecognizer {
    if (gestureRecognizer == _exitSwipeRecognizer || gestureRecognizer == _mouseSettingsSwipeRecognizer) {
        return ![_streamView isHoldingOnScreenControl];
    }
    return YES;
}
#endif

- (void) connectionStarted {
    Log(LOG_I, @"Connection started");
    dispatch_async(dispatch_get_main_queue(), ^{
        // Leave the spinner spinning until it's obscured by
        // the first frame of video.
        self->_stageLabel.hidden = YES;
        self->_tipLabel.hidden = YES;
        
        [self->_streamView showOnScreenControls];
        
        [self->_controllerSupport connectionEstablished];
#if !TARGET_OS_TV
        if (self.parentViewController) {
            self->_mouseStreamConnected = YES;
            self->_supportsRemoteCursorCapture = (LiGetHostFeatureFlags() & ML_CURSOR_CAPTURE_FEATURE) != 0;
            self->_stockSunshineHost = [self hostIsStockSunshine];
            [self forgetStaleStockCursorState];
            [self updateRemoteCursorCapture];
            [self updateMouseInputAvailability];
        }
#endif
        
        self->_streamConnected = YES;
        [self updatePerformanceMeter];
    });
}

- (void)connectionTerminated:(int)errorCode {
    Log(LOG_I, @"Connection terminated: %d", errorCode);
#if !TARGET_OS_TV
    // Input can no longer reach the host, so keep the remembered cursor state.
    _stockCursorLinkLost = YES;
#endif
    
    unsigned int portFlags = LiGetPortFlagsFromTerminationErrorCode(errorCode);
    unsigned int portTestResults = LiTestClientConnectivity(CONN_TEST_SERVER, 443, portFlags);
    
    dispatch_async(dispatch_get_main_queue(), ^{
#if !TARGET_OS_TV
        [self finishMouseSession];
#endif
        // Stop before the error dialog so its wait is not recorded as a video stall.
        self->_streamConnected = NO;
        [self stopTelemetryWithError:errorCode];
        // Allow the display to go to sleep now
        [UIApplication sharedApplication].idleTimerDisabled = NO;
        
        NSString* title;
        NSString* message;
        
        if (portTestResults != ML_TEST_RESULT_INCONCLUSIVE && portTestResults != 0) {
            title = @"Error de conexión";
            message = @"La red de este dispositivo bloquea Sunlink, así que la transmisión puede fallar mientras estés conectado a ella.";
        }
        else {
            switch (errorCode) {
                case ML_ERROR_GRACEFUL_TERMINATION:
                    [self returnToMainFrame];
                    return;
                    
                case ML_ERROR_NO_VIDEO_TRAFFIC:
                    title = @"Error de conexión";
                    message = @"No llegó video de la PC.";
                    if (portFlags != 0) {
                        char failingPorts[256];
                        LiStringifyPortFlags(portFlags, "\n", failingPorts, sizeof(failingPorts));
                        message = [message stringByAppendingString:[NSString stringWithFormat:@"\n\nRevisá el firewall y el reenvío de estos puertos:\n%s", failingPorts]];
                    }
                    break;
                    
                case ML_ERROR_NO_VIDEO_FRAME:
                    title = @"Error de conexión";
                    message = @"La conexión de red no rinde lo suficiente. Bajá la tasa de bits del video o probá con una conexión más rápida.";
                    break;
                    
                case ML_ERROR_UNEXPECTED_EARLY_TERMINATION:
                case ML_ERROR_PROTECTED_CONTENT:
                    title = @"Error de conexión";
                    message = @"Algo falló en la PC al iniciar la transmisión.\n\nRevisá que no haya contenido protegido con DRM abierto en la PC. También podés reiniciarla.\n\nSi sigue pasando, reinstalá los controladores de la GPU.";
                    break;
                    
                case ML_ERROR_FRAME_CONVERSION:
                    title = @"Error de conexión";
                    message = @"La PC informó un error grave al codificar el video.\n\nProbá desactivar HDR o cambiar la resolución de la transmisión o la de la pantalla de la PC.";
                    break;
                    
                default:
                {
                    NSString* errorString;
                    if (abs(errorCode) > 1000) {
                        // We'll assume large errors are hex values
                        errorString = [NSString stringWithFormat:@"%08X", (uint32_t)errorCode];
                    }
                    else {
                        // Smaller values will just be printed as decimal (probably errno.h values)
                        errorString = [NSString stringWithFormat:@"%d", errorCode];
                    }
                    
                    title = @"Conexión terminada";
                    message = [NSString stringWithFormat: @"Se cortó la conexión.\n\nCódigo de error: %@", errorString];
                    break;
                }
            }
        }
        
        UIAlertController* conTermAlert = [UIAlertController alertControllerWithTitle:title
                                                                              message:message
                                                                       preferredStyle:UIAlertControllerStyleAlert];
        [Utils addHelpOptionToDialog:conTermAlert];
        [conTermAlert addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleDefault handler:^(UIAlertAction* action){
            [self returnToMainFrame];
        }]];
        if (self.presentedViewController) {
            [self dismissViewControllerAnimated:NO completion:^{
                [self presentViewController:conTermAlert animated:YES completion:nil];
            }];
        } else {
            [self presentViewController:conTermAlert animated:YES completion:nil];
        }
    });

    [_streamMan stopStream];
}

- (void) stageStarting:(const char*)stageName {
    Log(LOG_I, @"Starting %s", stageName);
    dispatch_async(dispatch_get_main_queue(), ^{
        NSString* lowerCase = [NSString stringWithFormat:@"%s in progress...", stageName];
        NSString* titleCase = [[[lowerCase substringToIndex:1] uppercaseString] stringByAppendingString:[lowerCase substringFromIndex:1]];
        [self->_stageLabel setText:titleCase];
        [self->_stageLabel sizeToFit];
        self->_stageLabel.center = CGPointMake(self.view.frame.size.width / 2, self->_stageLabel.center.y);
    });
}

- (void) stageComplete:(const char*)stageName {
}

- (void) stageFailed:(const char*)stageName withError:(int)errorCode portTestFlags:(int)portTestFlags {
    Log(LOG_I, @"Stage %s failed: %d", stageName, errorCode);
    
    unsigned int portTestResults = LiTestClientConnectivity(CONN_TEST_SERVER, 443, portTestFlags);

    dispatch_async(dispatch_get_main_queue(), ^{
        // Allow the display to go to sleep now
        [UIApplication sharedApplication].idleTimerDisabled = NO;
        
        NSString* message = [NSString stringWithFormat:@"%s falló con el error %d", stageName, errorCode];
        if (portTestFlags != 0) {
            char failingPorts[256];
            LiStringifyPortFlags(portTestFlags, "\n", failingPorts, sizeof(failingPorts));
            message = [message stringByAppendingString:[NSString stringWithFormat:@"\n\nRevisá el firewall y el reenvío de estos puertos:\n%s", failingPorts]];
        }
        if (portTestResults != ML_TEST_RESULT_INCONCLUSIVE && portTestResults != 0) {
            message = [message stringByAppendingString:@"\n\nLa red de este dispositivo bloquea Sunlink, así que la transmisión puede fallar mientras estés conectado a ella."];
        }
        
        UIAlertController* alert = [UIAlertController alertControllerWithTitle:@"No se pudo conectar"
                                                                       message:message
                                                                preferredStyle:UIAlertControllerStyleAlert];
        [Utils addHelpOptionToDialog:alert];
        [alert addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleDefault handler:^(UIAlertAction* action){
            [self returnToMainFrame];
        }]];
        [self presentViewController:alert animated:YES completion:nil];
    });
    
    [_streamMan stopStream];
}

- (void) launchFailed:(NSString*)message {
    Log(LOG_I, @"Launch failed: %@", message);
    
    dispatch_async(dispatch_get_main_queue(), ^{
        // Allow the display to go to sleep now
        [UIApplication sharedApplication].idleTimerDisabled = NO;
        
        UIAlertController* alert = [UIAlertController alertControllerWithTitle:@"Error de conexión"
                                                                       message:message
                                                                preferredStyle:UIAlertControllerStyleAlert];
        [Utils addHelpOptionToDialog:alert];
        [alert addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleDefault handler:^(UIAlertAction* action){
            [self returnToMainFrame];
        }]];
        [self presentViewController:alert animated:YES completion:nil];
    });
}

- (void)rumble:(unsigned short)controllerNumber lowFreqMotor:(unsigned short)lowFreqMotor highFreqMotor:(unsigned short)highFreqMotor {
    Log(LOG_I, @"Rumble on gamepad %d: %04x %04x", controllerNumber, lowFreqMotor, highFreqMotor);
    
    [_controllerSupport rumble:controllerNumber lowFreqMotor:lowFreqMotor highFreqMotor:highFreqMotor];
}

- (void) rumbleTriggers:(uint16_t)controllerNumber leftTrigger:(uint16_t)leftTrigger rightTrigger:(uint16_t)rightTrigger {
    Log(LOG_I, @"Trigger rumble on gamepad %d: %04x %04x", controllerNumber, leftTrigger, rightTrigger);
    
    [_controllerSupport rumbleTriggers:controllerNumber leftTrigger:leftTrigger rightTrigger:rightTrigger];
}

- (void) setMotionEventState:(uint16_t)controllerNumber motionType:(uint8_t)motionType reportRateHz:(uint16_t)reportRateHz {
    Log(LOG_I, @"Set motion state on gamepad %d: %02x %u Hz", controllerNumber, motionType, reportRateHz);
    
    [_controllerSupport setMotionEventState:controllerNumber motionType:motionType reportRateHz:reportRateHz];
}

- (void) setControllerLed:(uint16_t)controllerNumber r:(uint8_t)r g:(uint8_t)g b:(uint8_t)b {
    Log(LOG_I, @"Set controller LED on gamepad %d: l%02x%02x%02x", controllerNumber, r, g, b);
    
    [_controllerSupport setControllerLed:controllerNumber r:r g:g b:b];
}

- (void)connectionStatusUpdate:(int)status {
    Log(LOG_W, @"Connection status update: %d", status);

    // The stats overlay takes precedence over these warnings
    if (_statsUpdateTimer != nil) {
        return;
    }
    
    dispatch_async(dispatch_get_main_queue(), ^{
        switch (status) {
            case CONN_STATUS_OKAY:
                [self updateOverlayText:nil];
                break;
                
            case CONN_STATUS_POOR:
                if (self->_streamConfig.bitRate > 5000) {
                    [self updateOverlayText:@"Conexión lenta con la PC\nBajá la tasa de bits"];
                }
                else {
                    [self updateOverlayText:@"Conexión débil con la PC"];
                }
                break;
        }
    });
}

- (void) updatePreferredDisplayMode:(BOOL)streamActive {
#if TARGET_OS_TV
    if (@available(tvOS 11.2, *)) {
        UIWindow* window = [[[UIApplication sharedApplication] delegate] window];
        AVDisplayManager* displayManager = [window avDisplayManager];
        
        // This logic comes from Kodi and MrMC
        if (streamActive) {
            int dynamicRange;
            
            if (LiGetCurrentHostDisplayHdrMode()) {
                dynamicRange = 2; // HDR10
            }
            else {
                dynamicRange = 0; // SDR
            }
            
            AVDisplayCriteria* displayCriteria = [[AVDisplayCriteria alloc] initWithRefreshRate:[_settings.framerate floatValue]
                                                                              videoDynamicRange:dynamicRange];
            displayManager.preferredDisplayCriteria = displayCriteria;
        }
        else {
            // Switch back to the default display mode
            displayManager.preferredDisplayCriteria = nil;
        }
    }
#endif
}

- (void) setHdrMode:(bool)enabled {
    Log(LOG_I, @"HDR is now: %s", enabled ? "active" : "inactive");
    dispatch_async(dispatch_get_main_queue(), ^{
        [self updatePreferredDisplayMode:YES];
    });
}

- (void) videoContentShown {
    [_spinner stopAnimating];
    [self.view setBackgroundColor:[UIColor blackColor]];
}

- (void)didReceiveMemoryWarning
{
    [super didReceiveMemoryWarning];
    // Dispose of any resources that can be recreated.
}

- (void)gamepadPresenceChanged {
#if !TARGET_OS_TV
    if (@available(iOS 11.0, *)) {
        [self setNeedsUpdateOfHomeIndicatorAutoHidden];
    }
#endif
}

- (void)mousePresenceChanged {
#if !TARGET_OS_TV
    [_streamView resetPointerInput];
    if (@available(iOS 14.0, *)) {
        [self setNeedsUpdateOfPrefersPointerLocked];
    }
#endif
}

- (void) streamExitRequested {
    Log(LOG_I, @"Gamepad combo requested stream exit");
    
    [self returnToMainFrame];
}

- (void)userInteractionBegan {
    // Disable hiding home bar when user is interacting.
    // iOS will force it to be shown anyway, but it will
    // also discard our edges deferring system gestures unless
    // we willingly give up home bar hiding preference.
    _userIsInteracting = YES;
#if !TARGET_OS_TV
    if (@available(iOS 11.0, *)) {
        [self setNeedsUpdateOfHomeIndicatorAutoHidden];
    }
#endif
}

- (void)userInteractionEnded {
    // Enable home bar hiding again if conditions allow
    _userIsInteracting = NO;
#if !TARGET_OS_TV
    if (@available(iOS 11.0, *)) {
        [self setNeedsUpdateOfHomeIndicatorAutoHidden];
    }
#endif
}

#if !TARGET_OS_TV
- (void)applyMouseSettings {
    _mouseSettings = [MouseInputSettings load];
    [_streamView applyMouseSettings:_mouseSettings];
    [_controllerSupport applyMouseSettings:_mouseSettings];
    [self updateRemoteCursorCapture];
    [self updatePerformanceMeter];
    if (_statsUpdateTimer != nil) {
        // Show a change of meter style at once instead of on the next tick.
        [self updateStatsOverlay];
    }
    if (@available(iOS 14.0, *)) {
        [self setNeedsUpdateOfPrefersPointerLocked];
    }
}

- (void)setMouseInputAvailable:(BOOL)available {
    _mouseInputAvailable = available;
    [_streamView setMouseInputActive:available];
    [_controllerSupport setMouseInputActive:available];
    if (@available(iOS 14.0, *)) {
        [self setNeedsUpdateOfPrefersPointerLocked];
    }
}

- (void)updateMouseInputAvailability {
    BOOL active = UIApplication.sharedApplication.applicationState == UIApplicationStateActive;
    if (@available(iOS 13.0, *)) {
        UIWindowScene *scene = self.view.window.windowScene;
        active = active && (!scene || scene.activationState == UISceneActivationStateForegroundActive);
    }
    // The on-screen controls editor takes the pointer too, so nothing reaches the PC while it is open.
    [self setMouseInputAvailable:_mouseStreamConnected && !_mouseSettingsOpen && !_editingOnScreenControls &&
                                 self.view.window.isKeyWindow && active];
}

- (void)finishMouseSession {
    _mouseStreamConnected = NO;
    [self setMouseInputAvailable:NO];
    [self updateRemoteCursorCapture];
    _supportsRemoteCursorCapture = NO;
    _stockSunshineHost = NO;
}

- (BOOL)hostIsStockSunshine {
    NSArray<NSString*> *serverVersion = [self.streamConfig.appVersion componentsSeparatedByString:@"."];
    // moonlight-common-c identifies Sunshine by the negative fourth version component.
    return !_supportsRemoteCursorCapture && serverVersion.count == 4 && serverVersion.lastObject.intValue < 0;
}

// The PC's UUID stays the same across local, remote and IPv6 addresses.
- (NSString *)stockCursorStateKey {
    NSString *uuid = self.streamConfig.hostUUID;
    return uuid.length > 0 ? uuid : self.streamConfig.host;
}

// Stock Sunshine keeps its cursor flag only while it runs, and a session whose link was lost
// cannot restore the cursor on exit. A link lost with the host still up leaves the app
// running, so the next stream resumes it. If the app had to be launched afresh instead, the
// host most likely restarted (for example after a settings change) and draws its cursor
// again, so a remembered "hidden" state would keep Sunlink from hiding it.
- (void)forgetStaleStockCursorState {
    if (!_stockSunshineHost || self.streamConfig.resumedRunningApp) {
        return;
    }
    NSString *host = [self stockCursorStateKey];
    if ([MouseInputSettings stockCursorHiddenForHost:host]) {
        Log(LOG_I, @"Host launched the app afresh; assuming its cursor is visible again");
        [MouseInputSettings setStockCursorHidden:NO forHost:host];
    }
}

- (BOOL)wantsStockCursorHidden {
    return _mouseStreamConnected && _mouseSettings.mode == MouseInputModeNativeDesktop &&
           _mouseSettings.localCursor && _mouseSettings.hideRemoteCursor;
}

- (void)updateRemoteCursorCapture {
    NSString *status = @"unverified (stock host)";
    if (_supportsRemoteCursorCapture) {
        BOOL hide = _mouseStreamConnected && _mouseSettings.mode == MouseInputModeNativeDesktop &&
                    _mouseSettings.hideRemoteCursor;
        if (hide == _remoteCursorSuppressionSent || MLSetRemoteCursorHidden(hide) == 0) {
            _remoteCursorSuppressionSent = hide;
            status = hide ? @"hide requested" : @"host preference";
        } else {
            status = @"request could not be queued";
        }
    } else if (_stockSunshineHost) {
        // Stock Sunshine draws its cursor into the video until Ctrl+Alt+Shift+N toggles a
        // global flag. Hide it while the iPadOS cursor is used and restore it on exit.
        BOOL hide = [self wantsStockCursorHidden];
        NSString *host = [self stockCursorStateKey];
        BOOL hidden = [MouseInputSettings stockCursorHiddenForHost:host];
        if (hide != hidden && !_stockCursorLinkLost && MLToggleStockSunshineCursor() == 0) {
            hidden = hide;
            [MouseInputSettings setStockCursorHidden:hidden forHost:host];
        }
        status = hidden ? @"hidden by Sunlink (stock shortcut)" : @"visible (stock shortcut)";
    }
#ifdef LI_FF_CURSOR_SHAPE
    if ((_mouseStreamConnected || _remoteCursorShapeSubscribed) && (LiGetHostFeatureFlags() & LI_FF_CURSOR_SHAPE)) {
        BOOL subscribe = _mouseStreamConnected && _mouseSettings.mode == MouseInputModeNativeDesktop &&
                         _mouseSettings.localCursor && _mouseSettings.appearance == MouseCursorAppearanceWindows;
        if (subscribe != _remoteCursorShapeSubscribed && MLSetRemoteCursorShapeSubscription(subscribe) == 0) {
            _remoteCursorShapeSubscribed = subscribe;
            if (!subscribe) {
                [_streamView setRemoteCursorPixels:nil width:0 height:0 hotX:0 hotY:0];
            }
        }
    }
#endif
    _streamView.remoteCursorStatus = status;
    [_streamView updateMouseDiagnostics];
}

- (void)remoteCursorShape:(NSData*)pixels width:(uint8_t)width height:(uint8_t)height
                     hotX:(uint8_t)hotX hotY:(uint8_t)hotY {
    if (_mouseStreamConnected && _remoteCursorShapeSubscribed) {
        [_streamView setRemoteCursorPixels:pixels width:width height:height hotX:hotX hotY:hotY];
    }
}

- (void)mouseWindowFocusChanged:(NSNotification*)notification {
    if (notification.object == self.view.window) {
        [self updateMouseInputAvailability];
    }
}

- (void)mouseSceneFocusChanged:(NSNotification*)notification {
    if (@available(iOS 13.0, *)) {
        if (notification.object == self.view.window.windowScene) {
            if ([notification.name isEqualToString:UISceneWillDeactivateNotification]) {
                [self setMouseInputAvailable:NO];
            } else {
                [self updateMouseInputAvailability];
            }
        }
    }
}

- (void)pointerLockChanged:(NSNotification*)notification {
    if (@available(iOS 14.0, *)) {
        UIPointerLockState *lock = self.view.window.windowScene.pointerLockState;
        if (lock && !lock.locked && _mouseSettings.mode != MouseInputModeNativeDesktop) {
            [_streamView resetPointerInput];
            [_controllerSupport setMouseInputActive:NO];
            [_controllerSupport setMouseInputActive:_mouseInputAvailable];
        }
    }
    [_streamView updateMouseDiagnostics];
}

- (void)mouseSettingsEdgeSwiped:(UIScreenEdgePanGestureRecognizer*)gesture {
    if (gesture.state == UIGestureRecognizerStateRecognized) {
        [self openMouseInputSettings];
    }
}

- (void)openMouseInputSettings {
    if (!_mouseStreamConnected || _mouseSettingsOpen || _editingOnScreenControls || self.presentedViewController) {
        return;
    }
    _mouseSettingsOpen = YES;
    [self updateMouseInputAvailability];
    __weak StreamFrameViewController *weakSelf = self;
    BOOL (^toggleStockCursor)(void) = nil;
    if (_stockSunshineHost) {
        toggleStockCursor = ^BOOL{
            StreamFrameViewController *controller = weakSelf;
            if (!controller || !controller->_mouseStreamConnected || controller->_stockCursorLinkLost ||
                MLToggleStockSunshineCursor() != 0) {
                return NO;
            }
            // If the remembered state already matches the wanted state, the user saw the
            // opposite on screen (for example after Sunshine restarted), so the toggle
            // made the host match the remembered state. Otherwise the toggle changed it.
            NSString *host = [controller stockCursorStateKey];
            BOOL remembered = [MouseInputSettings stockCursorHiddenForHost:host];
            if (remembered != [controller wantsStockCursorHidden]) {
                [MouseInputSettings setStockCursorHidden:!remembered forHost:host];
            }
            [controller updateRemoteCursorCapture];
            return YES;
        };
    }
    UINavigationController *navigation = [MouseSettingsViewController navigationControllerWithHostCursorControl:@(_supportsRemoteCursorCapture) done:^{
        StreamFrameViewController *controller = weakSelf;
        if (controller) {
            controller->_mouseSettingsOpen = NO;
            [controller updateMouseInputAvailability];
            [controller->_streamView becomeFirstResponder];
        }
    } apply:^{
        [weakSelf applyMouseSettings];
    } toggleStockCursor:toggleStockCursor];
    MouseSettingsViewController *settings = (MouseSettingsViewController *)navigation.viewControllers.firstObject;
    if ([_streamView canEditOnScreenControls]) {
        settings.editOnScreenControls = ^{
            [weakSelf editOnScreenControls];
        };
    }
    else if (_settings.absoluteTouchMode) {
        settings.onScreenControlsNote = @"Los controles en pantalla están apagados porque Modo táctil está en Pantalla táctil. Elegí Panel táctil en Ajustes para usarlos y acomodarlos.";
    }
    else if ([_settings.onscreenControls integerValue] == OnScreenControlsLevelOff) {
        settings.onScreenControlsNote = @"Los controles en pantalla están apagados. Activalos en Ajustes para acomodarlos.";
    }
    else {
        // Auto hides them while a keyboard, a mouse or a complete controller is connected.
        settings.onScreenControlsNote = @"Los controles en pantalla están ocultos porque hay un teclado, un mouse o un mando conectado. Elegí Simple o Completo en Ajustes para que sigan en pantalla.";
    }
    [self presentViewController:navigation animated:YES completion:nil];
}

- (void)editOnScreenControls {
    if (_editingOnScreenControls || !_mouseStreamConnected || self.presentedViewController) {
        return;
    }
    // Edge swipes would leave the stream or reopen the settings while dragging a control.
    _editingOnScreenControls = YES;
    _exitSwipeRecognizer.enabled = NO;
    _mouseSettingsSwipeRecognizer.enabled = NO;
    [self updateMouseInputAvailability];
    __weak StreamFrameViewController *weakSelf = self;
    BOOL started = [_streamView editOnScreenControlsWithCompletion:^{
        [weakSelf onScreenControlsEditingEnded];
    }];
    if (!started) {
        [self onScreenControlsEditingEnded];
    }
}

- (void)onScreenControlsEditingEnded {
    _editingOnScreenControls = NO;
    _exitSwipeRecognizer.enabled = YES;
    _mouseSettingsSwipeRecognizer.enabled = YES;
    [self updateMouseInputAvailability];
    [_streamView becomeFirstResponder];
}

- (NSArray<UIKeyCommand*>*)keyCommands {
    if (@available(iOS 14.0, *)) {
        UIKeyCommand *command = [UIKeyCommand keyCommandWithInput:@"m" modifierFlags:UIKeyModifierCommand | UIKeyModifierShift
                                                          action:@selector(openMouseInputSettings)];
        command.discoverabilityTitle = @"Modo de entrada del mouse";
        UIKeyCommand *meter = [UIKeyCommand keyCommandWithInput:@"p" modifierFlags:UIKeyModifierCommand | UIKeyModifierShift
                                                         action:@selector(togglePerformanceMeter)];
        meter.discoverabilityTitle = @"Medidor de rendimiento (apagado, compacto, completo)";
        if (@available(iOS 15.0, *)) {
            command.wantsPriorityOverSystemBehavior = YES;
            meter.wantsPriorityOverSystemBehavior = YES;
        }
        return @[command, meter];
    }
    return [super keyCommands];
}

// Cycles off → compact → full → off.
- (void)togglePerformanceMeter {
    MouseInputSettings *settings = [MouseInputSettings load];
    if (![self performanceMeterEnabled]) {
        settings.performanceMeter = YES;
        settings.meterStyle = PerformanceMeterStyleCompact;
        _meterDismissed = NO;
    }
    else if (settings.meterStyle == PerformanceMeterStyleCompact) {
        settings.performanceMeter = YES;
        settings.meterStyle = PerformanceMeterStyleFull;
    }
    else {
        settings.performanceMeter = NO;
        // Hiding also overrides the Statistics Overlay setting for the rest of this stream.
        _meterDismissed = YES;
    }
    [settings save];
    [self applyMouseSettings];
}

// Require a confirmation when streaming to activate a system gesture
- (UIRectEdge)preferredScreenEdgesDeferringSystemGestures {
    return UIRectEdgeAll;
}

- (BOOL)prefersHomeIndicatorAutoHidden {
    if ([_controllerSupport getConnectedGamepadCount] > 0 &&
        [_streamView getCurrentOscState] == OnScreenControlsLevelOff &&
        _userIsInteracting == NO) {
        // Autohide the home bar when a gamepad is connected
        // and the on-screen controls are disabled. We can't
        // do this all the time because any touch on the display
        // will cause the home indicator to reappear, and our
        // preferredScreenEdgesDeferringSystemGestures will also
        // be suppressed (leading to possible errant exits of the
        // stream).
        return YES;
    }
    
    return NO;
}

- (BOOL)shouldAutorotate {
    return YES;
}

- (BOOL)prefersPointerLocked {
    // Pointer lock breaks the UIKit mouse APIs, which is a problem because
    // GCMouse is horribly broken on iOS 14.0 for certain mice. Only lock
    // the cursor if there is a GCMouse present.
    return _mouseInputAvailable && _mouseSettings.mode != MouseInputModeNativeDesktop && GCMouse.mice.count > 0;
}
#endif

@end
