#import "MouseSettingsViewController.h"
#import "MouseInputSettings.h"
#import "VideoDecoderRenderer.h"
#import "SunlinkTheme.h"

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
    self.title = @"Modo de entrada del mouse";
    self.view.backgroundColor = SunlinkNightColor();
    // A titled button, so it reads "Listo" whatever the iPad's language is.
    self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithTitle:@"Listo"
                                                                              style:UIBarButtonItemStyleDone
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
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"No se pudo enviar el atajo del cursor"
                                                                   message:@"Revisá la conexión de la transmisión y probá de nuevo si todavía se ven los dos cursores."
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

    [self addChoice:@"Modo" key:@"mode" options:@[@"Clásico", @"Escritorio nativo", @"Juegos"]];
    if (_settings.mode == MouseInputModeNativeDesktop) {
        [self addLabel:@"Recomendado para escritorio remoto. La velocidad del puntero sigue la de iPadOS."];
        [self addSwitch:@"Cursor local" key:@"localCursor" rebuild:YES];
        if (!_hostCursorControl || _hostCursorControl.boolValue) {
            [self addSwitch:@"Ocultar el cursor remoto" key:@"hideRemoteCursor" rebuild:NO];
        } else if (_toggleStockCursor && _settings.localCursor) {
            [self addSwitch:@"Ocultar el cursor de Windows automáticamente" key:@"hideRemoteCursor" rebuild:YES];
            [self addLabel:@"Sunlink envía el atajo del cursor de Sunshine al entrar al modo escritorio y otra vez al salir."];
        }
        // The toggle only corrects a mismatch with the state Sunlink manages, so it is
        // offered only while Sunlink hides the Windows cursor automatically.
        if (_toggleStockCursor && _settings.localCursor && _settings.hideRemoteCursor) {
            UIButton *toggle = [UIButton buttonWithType:UIButtonTypeSystem];
            toggle.contentHorizontalAlignment = UIControlContentHorizontalAlignmentLeading;
            [toggle setTitle:@"Mostrar u ocultar el cursor de Windows" forState:UIControlStateNormal];
            [toggle addTarget:self action:@selector(toggleCapturedCursor) forControlEvents:UIControlEventTouchUpInside];
            [toggle.heightAnchor constraintGreaterThanOrEqualToConstant:44].active = YES;
            [_rows addArrangedSubview:toggle];
            [self addLabel:@"Usalo si se siguen viendo los dos punteros, por ejemplo después de reiniciar Sunshine."];
        }
        if (_settings.localCursor) {
            [self addChoice:@"Apariencia del cursor" key:@"appearance"
                    options:@[@"Cursor de iPadOS", @"Cursor de Windows", @"Personalizado"]];
            if (_settings.appearance != MouseCursorAppearanceNative) {
                [self addSlider:@"Tamaño del cursor" key:@"cursorSize" min:12 max:64 format:@"  %.0f pt"];
            }
            if (_settings.appearance == MouseCursorAppearanceCustom) {
                [self addChoice:@"Forma" key:@"cursorShape" options:@[@"Flecha", @"Mira", @"Punto"]];
                [self addChoice:@"Color" key:@"cursorColor" options:@[@"Blanco", @"Amarillo", @"Cian", @"Magenta"]];
            }
        }
    } else if (_settings.mode == MouseInputModeRawGaming) {
        [self addSlider:@"Sensibilidad" key:@"sensitivity" min:0.1 max:5 format:@"  %.2f×"];
        [self addSlider:@"Sensibilidad horizontal" key:@"horizontalSensitivity" min:0.1 max:5 format:@"  %.2f×"];
        [self addSlider:@"Sensibilidad vertical" key:@"verticalSensitivity" min:0.1 max:5 format:@"  %.2f×"];
        [self addSlider:@"Aceleración" key:@"acceleration" min:0 max:2 format:@"  %.2f"];
    }
    if (_settings.mode != MouseInputModeLegacy) {
        [self addSwitch:@"Invertir el desplazamiento" key:@"invertScroll" rebuild:NO];
    }
    [self addSwitch:@"Diagnóstico de entrada" key:@"diagnostics" rebuild:NO];

    if (self.editOnScreenControls || self.onScreenControlsNote) {
        UILabel *controls = [self labelWithText:@"Controles en pantalla"];
        controls.font = [UIFont preferredFontForTextStyle:UIFontTextStyleHeadline];
        [_rows addArrangedSubview:controls];
        if (self.editOnScreenControls) {
            UIButton *arrange = [UIButton buttonWithType:UIButtonTypeSystem];
            arrange.contentHorizontalAlignment = UIControlContentHorizontalAlignmentLeading;
            [arrange setTitle:@"Acomodar los controles en pantalla" forState:UIControlStateNormal];
            [arrange addTarget:self action:@selector(arrangeOnScreenControls) forControlEvents:UIControlEventTouchUpInside];
            [arrange.heightAnchor constraintGreaterThanOrEqualToConstant:44].active = YES;
            [_rows addArrangedSubview:arrange];
            [self addLabel:@"Arrastrá los controles para moverlos y pellizcá o usá la barra para cambiar su tamaño. Simple, Completo y las disposiciones que aparecen con un mando conectado guardan cada una su propio arreglo."];
        }
        else {
            [self addLabel:self.onScreenControlsNote];
        }
    }

    UILabel *performance = [self labelWithText:@"Rendimiento"];
    performance.font = [UIFont preferredFontForTextStyle:UIFontTextStyleHeadline];
    [_rows addArrangedSubview:performance];
    [self addSwitch:@"Medidor de rendimiento" key:@"performanceMeter" rebuild:NO];
    [self addChoice:@"Estilo del medidor" key:@"meterStyle" options:@[@"Compacto", @"Completo"]];
    [self addLabel:@"Compacto muestra latencia, cuadros por segundo, RTT y tasa de bits en una línea, y las pérdidas o pausas cuando ocurren. Completo agrega video, red, partes de la latencia y datos del puntero. ⌘⇧P pasa por apagado, compacto y completo."];
    [self addSwitch:@"Decodificar el video al instante" key:@"immediateVideo" rebuild:NO];
    [self addLabel:@"Decodifica cada cuadro apenas llega y mantiene la pantalla en su frecuencia más alta. Viene activado; se aplica en la próxima conexión cuando Ritmo de cuadros está en Menor latencia."];
    if ([VideoDecoderRenderer supportsHardwareHEVC444]) {
        [self addSwitch:@"Texto más nítido (YUV 4:4:4)" key:@"fullChroma" rebuild:NO];
        [self addLabel:@"Transmite el color con resolución completa para que el texto de color y las líneas finas se vean nítidos. Viene activado; necesita HEVC (códec Auto o HEVC) y usa más tasa de bits (150 a 200 Mbps en juegos). Se aplica en la próxima conexión."];
    }
    else {
        [self addLabel:@"Texto más nítido (YUV 4:4:4) no está disponible: este dispositivo no decodifica HEVC 4:4:4 por hardware."];
    }
    [self addSwitch:@"Degradados suaves (10 bits)" key:@"deepColor" rebuild:NO];
    [self addLabel:[VideoDecoderRenderer supportsHardwareHEVC444TenBit] || ![VideoDecoderRenderer supportsHardwareHEVC444]
        ? @"Transmite color de 10 bits sin activar HDR, así los degradados oscuros y las sombras no muestran bandas. Viene activado; necesita HEVC o AV1. Se aplica en la próxima conexión."
        : @"Transmite color de 10 bits sin activar HDR, así los degradados oscuros y las sombras no muestran bandas. Viene activado; necesita HEVC o AV1. Este iPad no decodifica 4:4:4 a 10 bits, así que este ajuste tiene prioridad sobre Texto más nítido. Se aplica en la próxima conexión."];
    [self addSwitch:@"Avisar si el Wi-Fi es inestable" key:@"wifiWarning" rebuild:NO];
    [self addLabel:@"Muestra un aviso breve cuando la red sigue demorando cuadros de video, lo que suele indicar una señal de Wi-Fi débil en el iPad."];
    [self addSwitch:@"Enviar estadísticas a la PC" key:@"telemetry" rebuild:NO];
    [self addLabel:@"Envía los datos del medidor una vez por segundo al puerto UDP 48100 de la PC, donde el registro de telemetría de Sunlink los guarda para analizarlos. No salen de tu red."];

    UIButton *reset = [UIButton buttonWithType:UIButtonTypeSystem];
    reset.contentHorizontalAlignment = UIControlContentHorizontalAlignmentLeading;
    [reset setTitle:@"Restablecer valores" forState:UIControlStateNormal];
    [reset addTarget:self action:@selector(resetSettings) forControlEvents:UIControlEventTouchUpInside];
    [reset.heightAnchor constraintGreaterThanOrEqualToConstant:44].active = YES;
    [_rows addArrangedSubview:reset];
    SunlinkApplyAccent(_rows);
}

- (void)resetSettings {
    [MouseInputSettings reset];
    _settings = [MouseInputSettings load];
    [self settingsChanged];
    [self rebuildRows];
}

@end
