//
//  VideoDecoderRenderer.h
//  Moonlight
//
//  Created by Cameron Gutman on 10/18/14.
//  Copyright (c) 2014 Moonlight Stream. All rights reserved.
//

@import AVFoundation;

#import "ConnectionCallbacks.h"

#include "Limelight.h"

@class StreamView;

@interface VideoDecoderRenderer : NSObject

- (id)initWithView:(StreamView*)view callbacks:(id<ConnectionCallbacks>)callbacks useFramePacing:(BOOL)useFramePacing immediateSubmit:(BOOL)immediateSubmit;

// YES when this device decodes HEVC RExt 4:4:4 (8-bit) in hardware. Probed once with a
// built-in parameter set; needs iOS/tvOS 17 to rule out a software decoder.
+ (BOOL)supportsHardwareHEVC444;

// YES when moonlight-common-c submits frames directly from its decoder thread.
@property(nonatomic, readonly) BOOL immediateSubmit;
// Refresh rate measured by the display link, in Hz. Zero until the first callback.
@property(atomic, readonly) double displayRefreshRate;

- (void)setupWithVideoFormat:(int)videoFormat width:(int)videoWidth height:(int)videoHeight frameRate:(int)frameRate;
- (void)start;
- (void)stop;
- (void)setHdrMode:(BOOL)enabled;

- (int)submitDecodeBuffer:(unsigned char *)data length:(int)length bufferType:(int)bufferType decodeUnit:(PDECODE_UNIT)du;

@end
