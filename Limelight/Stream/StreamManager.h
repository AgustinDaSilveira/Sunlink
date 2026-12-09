//
//  StreamManager.h
//  Moonlight
//
//  Created by Diego Waxemberg on 10/20/14.
//  Copyright (c) 2014 Moonlight Stream. All rights reserved.
//

#import <UIKit/UIKit.h>
#import "StreamConfiguration.h"
#import "Connection.h"

@class StreamView;

@interface StreamManager : NSOperation

- (id) initWithConfig:(StreamConfiguration*)config renderView:(StreamView*)view connectionCallbacks:(id<ConnectionCallbacks>)callback;

- (void) stopStream;

// Live performance meter. displayPixels is the size of the stream view in device pixels.
// inputSummary is an optional line describing pointer input (full meter only). compact
// returns a single line. Returns nil until the first complete one-second statistics window.
- (NSAttributedString*) performanceMeterTextWithDisplayPixels:(CGSize)displayPixels input:(NSString*)inputSummary compact:(BOOL)compact;

// Whether the performance meter is on screen, recorded with the telemetry because overlays
// can keep video frames off the direct display path. Main thread only.
@property(nonatomic) BOOL performanceMeterVisible;
// Whether that meter is the one-line compact style rather than the full one.
@property(nonatomic) BOOL performanceMeterCompact;

// Telemetry for long-term analysis. Call on the main thread about twice per second: each
// new statistics window, or a stall after two seconds without one, is sent as a JSON
// datagram to UDP port 48100 on the PC. input holds optional pointer figures.
- (void) sendTelemetryWithDisplayPixels:(CGSize)displayPixels input:(NSDictionary*)input;
// Frames delayed by the network in the last ten statistics windows (about ten seconds).
// Call on the main thread about once per second.
- (int) recentLateFrames;

// Sends the closing record of the session. errorCode is 0 or the termination error.
- (void) finishTelemetryWithError:(int)errorCode;

@end
