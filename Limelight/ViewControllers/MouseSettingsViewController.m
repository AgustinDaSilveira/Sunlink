#import "MouseSettingsViewController.h"
#import "MouseInputSettings.h"
#import "VideoDecoderRenderer.h"

@implementation MouseSettingsViewController {
    MouseInputSettings *_settings;
    UIScrollView *_scrollView;
    UIStackView *_rows;
    NSNumber *_hostCursorControl;
    BOOL (^_toggleStockCursor)(void);
}

+ (UINavigationController *)navigationControllerWithHostCursorControl:(NSNumber *)hostCursorControl
                                                                  done:(void (^)(void))onDone
                                                                 apply:(void (^)(void))apply
                                                     toggleStockCursor:(BOOL (^)(void))toggleStockCursor {
    MouseSettingsViewController *settings = [[self alloc] init];
    settings.onDone = onDone;
    settings.applySettings = apply;
    settings->_hostCursorControl = hostCursorControl;
    settings->_toggleStockCursor = [toggleStockCursor copy];
    UINavigationController *navigation = [[UINavigationController alloc] initWithRootViewController:settings];
    navigation.modalPresentationStyle = UIModalPresentationFormSheet;
    if (@available(iOS 13.0, *)) {
        navigation.modalInPresentation = YES;
    }
    return navigation;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"Mouse Input Mode";
    self.view.backgroundColor = UIColor.systemBackgroundColor;
    self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemDone
                                                                                            target:self
                                                                                            action:@selector(done)];
    _settings = [MouseInputSettings load];
    _scrollView = [[UIScrollView alloc] init];
    _scrollView.translatesAutoresizingMaskIntoConstraints = NO;
    [self.view addSubview:_scrollView];
    UILayoutGuide *safeArea = self.view.safeAreaLayoutGuide;
    [NSLayoutConstraint activateConstraints:@[
        [_scrollView.leadingAnchor constraintEqualToAnchor:safeArea.leadingAnchor],
        [_scrollView.trailingAnchor constraintEqualToAnchor:safeArea.trailingAnchor],
        [_scrollView.topAnchor constraintEqualToAnchor:safeArea.topAnchor],
        [_scrollView.bottomAnchor constraintEqualToAnchor:safeArea.bottomAnchor]
    ]];
    [self rebuildRows];
}

- (void)done {
    [self dismissViewControllerAnimated:YES completion:self.onDone];
}

- (void)arrangeOnScreenControls {
    void (^onDone)(void) = self.onDone;
    void (^edit)(void) = self.editOnScreenControls;
    [self dismissViewControllerAnimated:YES completion:^{
        if (onDone) {
            onDone();
        }
        if (edit) {
            edit();
        }
    }];
}

- (void)toggleCapturedCursor {
    if (_toggleStockCursor && _toggleStockCursor()) {
        [self done];
        return;
    }
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"Could Not Send Cursor Shortcut"
                                                                   message:@"Check the stream connection and try again if both cursors are still visible."
                                                            preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleDefault handler:nil]];
    [self presentViewController:alert animated:YES completion:nil];
}

- (UILabel *)labelWithText:(NSString *)text {
    UILabel *label = [[UILabel alloc] init];
    label.text = text;
    label.font = [UIFont preferredFontForTextStyle:UIFontTextStyleBody];
    label.adjustsFontForContentSizeCategory = YES;
    label.numberOfLines = 0;
    return label;
}

- (void)addLabel:(NSString *)text {
    [_rows addArrangedSubview:[self labelWithText:text]];
}

- (void)addSwitch:(NSString *)title key:(NSString *)key rebuild:(BOOL)rebuild {
    UILabel *label = [self labelWithText:title];
    UISwitch *control = [[UISwitch alloc] init];
    control.on = [[_settings valueForKey:key] boolValue];
    control.accessibilityLabel = title;
    __weak MouseSettingsViewController *weakSelf = self;
    [control addAction:[UIAction actionWithHandler:^(__kindof UIAction *action) {
        MouseSettingsViewController *controller = weakSelf;
        if (!controller) {
            return;
        }
        UISwitch *sender = action.sender;
        [controller->_settings setValue:@(sender.on) forKey:key];
        [controller settingsChanged];
        if (rebuild) {
            [controller rebuildRows];
        }
    }] forControlEvents:UIControlEventValueChanged];
    UIStackView *row = [[UIStackView alloc] initWithArrangedSubviews:@[label, control]];
    row.alignment = UIStackViewAlignmentCenter;
    row.spacing = 12;
    [_rows addArrangedSubview:row];
}

- (void)addChoice:(NSString *)title key:(NSString *)key options:(NSArray<NSString *> *)options {
    NSInteger selection = [[_settings valueForKey:key] integerValue];
    UIButton *button = [UIButton buttonWithType:UIButtonTypeSystem];
    [button setTitle:[NSString stringWithFormat:@"%@  ·  %@", title, options[selection]] forState:UIControlStateNormal];
    button.contentHorizontalAlignment = UIControlContentHorizontalAlignmentLeading;
    button.titleLabel.numberOfLines = 0;
    NSMutableArray<UIAction *> *actions = [NSMutableArray array];
    __weak MouseSettingsViewController *weakSelf = self;
    for (NSUInteger index = 0; index < options.count; index++) {
        [actions addObject:[UIAction actionWithTitle:options[index] image:nil identifier:nil handler:^(__kindof UIAction *action) {
            MouseSettingsViewController *controller = weakSelf;
            if (controller) {
                [controller->_settings setValue:@(index) forKey:key];
                [controller settingsChanged];
                [controller rebuildRows];
            }
        }]];
        actions.lastObject.state = index == selection ? UIMenuElementStateOn : UIMenuElementStateOff;
    }
    button.menu = [UIMenu menuWithTitle:title children:actions];
    button.showsMenuAsPrimaryAction = YES;
    [button.heightAnchor constraintGreaterThanOrEqualToConstant:44].active = YES;
    [_rows addArrangedSubview:button];
}

- (void)addSlider:(NSString *)title key:(NSString *)key min:(float)min max:(float)max format:(NSString *)format {
    float value = [[_settings valueForKey:key] floatValue];
    UILabel *label = [self labelWithText:[title stringByAppendingFormat:format, value]];
    [_rows addArrangedSubview:label];
    UISlider *control = [[UISlider alloc] init];
    control.minimumValue = min;
    control.maximumValue = max;
    control.value = value;
    control.accessibilityLabel = title;
    control.accessibilityValue = [NSString stringWithFormat:format, value];
    __weak MouseSettingsViewController *weakSelf = self;
    [control addAction:[UIAction actionWithHandler:^(__kindof UIAction *action) {
        MouseSettingsViewController *controller = weakSelf;
        if (!controller) {
            return;
        }
        UISlider *sender = action.sender;
        [controller->_settings setValue:@(sender.value) forKey:key];
        label.text = [title stringByAppendingFormat:format, sender.value];
        sender.accessibilityValue = [NSString stringWithFormat:format, sender.value];
        [controller settingsChanged];
    }] forControlEvents:UIControlEventValueChanged];
    [_rows addArrangedSubview:control];
}

- (void)settingsChanged {
    [_settings save];
    if (self.applySettings) {
        self.applySettings();
    }
}

- (void)rebuildRows {
    [_rows removeFromSuperview];
    _rows = [[UIStackView alloc] init];
    _rows.axis = UILayoutConstraintAxisVertical;
    _rows.spacing = 10;
    _rows.translatesAutoresizingMaskIntoConstraints = NO;
    [_scrollView addSubview:_rows];
    UILayoutGuide *content = _scrollView.contentLayoutGuide;
    [NSLayoutConstraint activateConstraints:@[
        [_rows.leadingAnchor constraintEqualToAnchor:content.leadingAnchor constant:20],
        [_rows.trailingAnchor constraintEqualToAnchor:content.trailingAnchor constant:-20],
        [_rows.topAnchor constraintEqualToAnchor:content.topAnchor constant:16],
        [_rows.bottomAnchor constraintEqualToAnchor:content.bottomAnchor constant:-16],
        [_rows.widthAnchor constraintEqualToAnchor:_scrollView.frameLayoutGuide.widthAnchor constant:-40]
    ]];

    [self addChoice:@"Mode" key:@"mode" options:@[
        [MouseInputSettings nameForMode:MouseInputModeLegacy],
        [MouseInputSettings nameForMode:MouseInputModeNativeDesktop],
        [MouseInputSettings nameForMode:MouseInputModeRawGaming]
    ]];
    if (_settings.mode == MouseInputModeNativeDesktop) {
        [self addLabel:@"Recommended for remote desktops. Pointer speed follows iPadOS."];
        [self addSwitch:@"Local Cursor" key:@"localCursor" rebuild:YES];
        if (!_hostCursorControl || _hostCursorControl.boolValue) {
            [self addSwitch:@"Hide Remote Cursor" key:@"hideRemoteCursor" rebuild:NO];
        } else if (_toggleStockCursor && _settings.localCursor) {
            [self addSwitch:@"Hide Windows Cursor Automatically" key:@"hideRemoteCursor" rebuild:YES];
            [self addLabel:@"Sunlink sends Sunshine's cursor shortcut when desktop mode starts and again when it ends."];
        }
        // The toggle only corrects a mismatch with the state Sunlink manages, so it is
        // offered only while Sunlink hides the Windows cursor automatically.
        if (_toggleStockCursor && _settings.localCursor && _settings.hideRemoteCursor) {
            UIButton *toggle = [UIButton buttonWithType:UIButtonTypeSystem];
            toggle.contentHorizontalAlignment = UIControlContentHorizontalAlignmentLeading;
            [toggle setTitle:@"Toggle Windows Cursor" forState:UIControlStateNormal];
            [toggle addTarget:self action:@selector(toggleCapturedCursor) forControlEvents:UIControlEventTouchUpInside];
            [toggle.heightAnchor constraintGreaterThanOrEqualToConstant:44].active = YES;
            [_rows addArrangedSubview:toggle];
            [self addLabel:@"Use this if both pointers are still visible, for example after Sunshine restarted."];
        }
        if (_settings.localCursor) {
            [self addChoice:@"Cursor Appearance" key:@"appearance"
                    options:@[@"Native iPadOS Cursor", @"Windows Cursor", @"Custom Cursor"]];
            if (_settings.appearance != MouseCursorAppearanceNative) {
                [self addSlider:@"Cursor Size" key:@"cursorSize" min:12 max:64 format:@"  %.0f pt"];
            }
            if (_settings.appearance == MouseCursorAppearanceCustom) {
                [self addChoice:@"Shape" key:@"cursorShape" options:@[@"Arrow", @"Crosshair", @"Dot"]];
                [self addChoice:@"Color" key:@"cursorColor" options:@[@"White", @"Yellow", @"Cyan", @"Magenta"]];
            }
        }
    } else if (_settings.mode == MouseInputModeRawGaming) {
        [self addSlider:@"Sensitivity" key:@"sensitivity" min:0.1 max:5 format:@"  %.2f×"];
        [self addSlider:@"Horizontal Sensitivity" key:@"horizontalSensitivity" min:0.1 max:5 format:@"  %.2f×"];
        [self addSlider:@"Vertical Sensitivity" key:@"verticalSensitivity" min:0.1 max:5 format:@"  %.2f×"];
        [self addSlider:@"Acceleration" key:@"acceleration" min:0 max:2 format:@"  %.2f"];
    }
    if (_settings.mode != MouseInputModeLegacy) {
        [self addSwitch:@"Invert Scrolling" key:@"invertScroll" rebuild:NO];
    }
    [self addSwitch:@"Input Diagnostics" key:@"diagnostics" rebuild:NO];

    if (self.editOnScreenControls || self.onScreenControlsNote) {
        UILabel *controls = [self labelWithText:@"On-Screen Controls"];
        controls.font = [UIFont preferredFontForTextStyle:UIFontTextStyleHeadline];
        [_rows addArrangedSubview:controls];
        if (self.editOnScreenControls) {
            UIButton *arrange = [UIButton buttonWithType:UIButtonTypeSystem];
            arrange.contentHorizontalAlignment = UIControlContentHorizontalAlignmentLeading;
            [arrange setTitle:@"Arrange On-Screen Controls" forState:UIControlStateNormal];
            [arrange addTarget:self action:@selector(arrangeOnScreenControls) forControlEvents:UIControlEventTouchUpInside];
            [arrange.heightAnchor constraintGreaterThanOrEqualToConstant:44].active = YES;
            [_rows addArrangedSubview:arrange];
            [self addLabel:@"Drag the controls to move them, and pinch or use the slider to resize them. Simple, Full and the layouts shown with a controller connected each keep their own arrangement."];
        }
        else {
            [self addLabel:self.onScreenControlsNote];
        }
    }

    UILabel *performance = [self labelWithText:@"Performance"];
    performance.font = [UIFont preferredFontForTextStyle:UIFontTextStyleHeadline];
    [_rows addArrangedSubview:performance];
    [self addSwitch:@"Performance Meter" key:@"performanceMeter" rebuild:NO];
    [self addChoice:@"Meter Style" key:@"meterStyle" options:@[@"Compact", @"Full"]];
    [self addLabel:@"Compact shows latency, frame rate, RTT and bitrate on one line, plus losses or pauses when they happen. Full adds video, network, latency parts and pointer figures. ⌘⇧P cycles off, compact and full."];
    [self addSwitch:@"Immediate Video Decode" key:@"immediateVideo" rebuild:NO];
    [self addLabel:@"Decodes each frame as soon as it arrives and keeps the display at its highest refresh rate. On by default; applies to the next connection when Frame Pacing is set to Lowest Latency."];
    if ([VideoDecoderRenderer supportsHardwareHEVC444]) {
        [self addSwitch:@"Sharper Text (YUV 4:4:4)" key:@"fullChroma" rebuild:NO];
        [self addLabel:@"Streams full colour resolution so coloured text and thin lines stay crisp. On by default; needs HEVC (Automatic or HEVC codec) and uses more bitrate (150 to 200 Mbps for games). Applies to the next connection."];
    }
    else {
        [self addLabel:@"Sharper Text (YUV 4:4:4) is unavailable: this device does not decode HEVC 4:4:4 in hardware."];
    }
    [self addSwitch:@"Smooth Gradients (10-bit)" key:@"deepColor" rebuild:NO];
    [self addLabel:[VideoDecoderRenderer supportsHardwareHEVC444TenBit] || ![VideoDecoderRenderer supportsHardwareHEVC444]
        ? @"Streams 10-bit colour without turning on HDR, so dark gradients and shadows show no bands. On by default; needs HEVC or AV1. Applies to the next connection."
        : @"Streams 10-bit colour without turning on HDR, so dark gradients and shadows show no bands. On by default; needs HEVC or AV1. This iPad cannot decode 4:4:4 at 10 bits, so this setting takes priority over Sharper Text. Applies to the next connection."];
    [self addSwitch:@"Warn About Unstable Wi-Fi" key:@"wifiWarning" rebuild:NO];
    [self addLabel:@"Shows a short notice when the network keeps delaying video frames, which usually means a weak Wi-Fi signal on the iPad."];
    [self addSwitch:@"Send Stats to PC" key:@"telemetry" rebuild:NO];
    [self addLabel:@"Sends the meter figures once per second to UDP port 48100 on the streaming PC, where the Sunlink telemetry logger keeps them for analysis. They stay on your network."];

    UIButton *reset = [UIButton buttonWithType:UIButtonTypeSystem];
    reset.contentHorizontalAlignment = UIControlContentHorizontalAlignmentLeading;
    [reset setTitle:@"Restore Defaults" forState:UIControlStateNormal];
    [reset addTarget:self action:@selector(resetSettings) forControlEvents:UIControlEventTouchUpInside];
    [reset.heightAnchor constraintGreaterThanOrEqualToConstant:44].active = YES;
    [_rows addArrangedSubview:reset];

}

- (void)resetSettings {
    [MouseInputSettings reset];
    _settings = [MouseInputSettings load];
    [self settingsChanged];
    [self rebuildRows];
}

@end
