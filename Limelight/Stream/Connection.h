//
//  Connection.h
//  Moonlight
//
//  Created by Diego Waxemberg on 1/19/14.
//  Copyright (c) 2014 Moonlight Stream. All rights reserved.
//

#import "VideoDecoderRenderer.h"
#import "StreamConfiguration.h"

#define CONN_TEST_SERVER "ios.conntest.moonlight-stream.org"

typedef struct {
    CFTimeInterval startTime;
    CFTimeInterval endTime;
    int totalFrames;
    int receivedFrames;
    int networkDroppedFrames;
    int framesWithClientTiming;
    uint64_t totalFrameReceiveTimeUs;
    uint64_t totalClientQueueTimeUs;
    uint64_t maxClientQueueTimeUs;
    int totalHostProcessingLatency;
    int framesWithHostProcessingLatency;
    int maxHostProcessingLatency;
    int minHostProcessingLatency;
    uint64_t totalBytes;
    uint64_t maxFrameReceiveTimeUs;
    uint64_t maxFrameGapUs;
    int submittedFrames;
    uint64_t totalSubmitTimeUs;
    uint64_t maxSubmitTimeUs;
    int idrFrames;
    // Frames whose first packet arrived more than 40 ms later than the fastest recent
    // frame relative to when the host sent it: delays added by the network
    // (typically Wi-Fi), independent of how often the host sends frames.
    int lateFrames;
    uint64_t maxExtraDelayUs;
    // Largest gap between host capture times of consecutive frames.
    uint64_t maxHostGapUs;
} video_stats_t;

@interface Connection : NSOperation <NSStreamDelegate>

-(id) initWithConfig:(StreamConfiguration*)config renderer:(VideoDecoderRenderer*)myRenderer connectionCallbacks:(id<ConnectionCallbacks>)callbacks;
-(void) terminate;
-(void) main;
-(BOOL) getVideoStats:(video_stats_t*)stats;
-(NSString*) getActiveCodecName;

@end
