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

// Counters the system video renderer keeps since the display layer was created
// (iOS/tvOS 17.4 and later). They restart from zero when the layer is replaced,
// which changes generation.
typedef struct {
    BOOL available;
    unsigned int generation;
    // When the counters were read (CACurrentMediaTime).
    double readAt;
    // Frames enqueued for display, including those dropped.
    long totalFrames;
    // Dropped before decoding or because they missed their display refresh.
    long droppedFrames;
    long corruptedFrames;
    // Full-screen frames shown without compositing with other UI, the most direct path
    // to the panel.
    long directFrames;
    // Sum over displayed frames of the time between each frame's due time and its display.
    double accumulatedDelayS;
} DisplayMetrics;

@interface VideoDecoderRenderer : NSObject

- (id)initWithView:(StreamView*)view callbacks:(id<ConnectionCallbacks>)callbacks useFramePacing:(BOOL)useFramePacing immediateSubmit:(BOOL)immediateSubmit;

// YES when this device decodes HEVC RExt 4:4:4 (8-bit) in hardware. Probed once with a
// built-in parameter set; needs iOS/tvOS 17 to rule out a software decoder.
+ (BOOL)supportsHardwareHEVC444;
// The same for HEVC RExt 4:4:4 10-bit.
+ (BOOL)supportsHardwareHEVC444TenBit;

// YES when moonlight-common-c submits frames directly from its decoder thread.
@property(nonatomic, readonly) BOOL immediateSubmit;
// Refresh rate measured by the display link, in Hz. Zero until the first callback.
@property(atomic, readonly) double displayRefreshRate;

// Asks the system renderer for fresh counters; they appear in displayMetrics shortly after.
// Call on the main thread. Does nothing before iOS/tvOS 17.4.
- (void)refreshDisplayMetrics;
// The latest counters read. available is NO until the first reading. Main thread only.
@property(nonatomic, readonly) DisplayMetrics displayMetrics;

- (void)setupWithVideoFormat:(int)videoFormat width:(int)videoWidth height:(int)videoHeight frameRate:(int)frameRate;
- (void)start;
- (void)stop;
- (void)setHdrMode:(BOOL)enabled;

- (int)submitDecodeBuffer:(unsigned char *)data length:(int)length bufferType:(int)bufferType decodeUnit:(PDECODE_UNIT)du;

@end
