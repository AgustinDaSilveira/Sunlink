//
//  StreamManager.m
//  Moonlight
//
//  Created by Diego Waxemberg on 10/20/14.
//  Copyright (c) 2014 Moonlight Stream. All rights reserved.
//

#import "StreamManager.h"
#import "CryptoManager.h"
#import "HttpManager.h"
#import "Utils.h"

#import "StreamView.h"
#import "ServerInfoResponse.h"
#import "HttpResponse.h"
#import "HttpRequest.h"
#import "IdManager.h"

#include <Limelight.h>

@implementation StreamManager {
    StreamConfiguration* _config;

    StreamView* _renderView;
    id<ConnectionCallbacks> _callbacks;
    Connection* _connection;
    VideoDecoderRenderer* _renderer;
}

- (id) initWithConfig:(StreamConfiguration*)config renderView:(StreamView*)view connectionCallbacks:(id<ConnectionCallbacks>)callbacks {
    self = [super init];
    _config = config;
    _renderView = view;
    _callbacks = callbacks;
    _config.riKey = [Utils randomBytes:16];
    _config.riKeyId = arc4random();
    return self;
}

- (void)main {
    [CryptoManager generateKeyPairUsingSSL];
    
    HttpManager* hMan = [[HttpManager alloc] initWithAddress:_config.host httpsPort:_config.httpsPort
                                                     serverCert:_config.serverCert];
    
    ServerInfoResponse* serverInfoResp = [[ServerInfoResponse alloc] init];
    [hMan executeRequestSynchronously:[HttpRequest requestForResponse:serverInfoResp withUrlRequest:[hMan newServerInfoRequest:false]
                                       fallbackError:401 fallbackRequest:[hMan newHttpServerInfoRequest]]];
    NSString* pairStatus = [serverInfoResp getStringTag:@"PairStatus"];
    NSString* appversion = [serverInfoResp getStringTag:@"appversion"];
    NSString* gfeVersion = [serverInfoResp getStringTag:@"GfeVersion"];
    NSString* serverState = [serverInfoResp getStringTag:@"state"];
    if (![serverInfoResp isStatusOk]) {
        [_callbacks launchFailed:serverInfoResp.statusMessage];
        return;
    }
    else if (pairStatus == NULL || appversion == NULL || serverState == NULL) {
        [_callbacks launchFailed:@"Failed to connect to PC"];
        return;
    }
    
    if (![pairStatus isEqualToString:@"1"]) {
        // Not paired
        [_callbacks launchFailed:@"Device not paired to PC"];
        return;
    }
    
    // Only perform this check on GFE (as indicated by MJOLNIR in state value)
    if ((_config.width > 4096 || _config.height > 4096) && [serverState containsString:@"MJOLNIR"]) {
        // Pascal added support for 8K HEVC encoding support. Maxwell 2 could encode HEVC but only up to 4K.
        // We can't directly identify Pascal, but we can look for HEVC Main10 which was added in the same generation.
        NSString* codecSupport = [serverInfoResp getStringTag:@"ServerCodecModeSupport"];
        if (codecSupport == nil || !([codecSupport intValue] & 0x200)) {
            [_callbacks launchFailed:@"Your host PC's GPU doesn't support streaming video resolutions over 4K."];
            return;
        }
    }
    
    // Populate the config's version fields from serverinfo
    _config.appVersion = appversion;
    _config.gfeVersion = gfeVersion;
    
    // resumeApp and launchApp handle calling launchFailed
    NSString* sessionUrl;
    if ([serverState hasSuffix:@"_SERVER_BUSY"]) {
        // App already running, resume it
        if (![self resumeApp:hMan receiveSessionUrl:&sessionUrl]) {
            return;
        }
    } else {
        // Start app
        if (![self launchApp:hMan receiveSessionUrl:&sessionUrl]) {
            return;
        }
    }
    
    // Populate RTSP session URL from launch/resume response
    _config.rtspSessionUrl = sessionUrl;
    
    // Initializing the renderer must be done on the main thread
    dispatch_async(dispatch_get_main_queue(), ^{
        VideoDecoderRenderer* renderer = [[VideoDecoderRenderer alloc] initWithView:self->_renderView
                                                                         callbacks:self->_callbacks
                                                                    useFramePacing:self->_config.useFramePacing
                                                                   immediateSubmit:self->_config.immediateVideo];
        self->_renderer = renderer;
        self->_connection = [[Connection alloc] initWithConfig:self->_config renderer:renderer connectionCallbacks:self->_callbacks];
        NSOperationQueue* opQueue = [[NSOperationQueue alloc] init];
        [opQueue addOperation:self->_connection];
    });
}

- (void) stopStream
{
    [_connection terminate];
}

- (BOOL) launchApp:(HttpManager*)hMan receiveSessionUrl:(NSString**)sessionUrl {
    HttpResponse* launchResp = [[HttpResponse alloc] init];
    [hMan executeRequestSynchronously:[HttpRequest requestForResponse:launchResp withUrlRequest:[hMan newLaunchOrResumeRequest:@"launch" config:_config]]];
    NSString *gameSession = [launchResp getStringTag:@"gamesession"];
    if (![launchResp isStatusOk]) {
        [_callbacks launchFailed:launchResp.statusMessage];
        Log(LOG_E, @"Failed Launch Response: %@", launchResp.statusMessage);
        return FALSE;
    } else if (gameSession == NULL || [gameSession isEqualToString:@"0"]) {
        [_callbacks launchFailed:@"Failed to launch app"];
        Log(LOG_E, @"Failed to parse game session");
        return FALSE;
    }
    
    *sessionUrl = [launchResp getStringTag:@"sessionUrl0"];
    return TRUE;
}

- (BOOL) resumeApp:(HttpManager*)hMan receiveSessionUrl:(NSString**)sessionUrl {
    HttpResponse* resumeResp = [[HttpResponse alloc] init];
    [hMan executeRequestSynchronously:[HttpRequest requestForResponse:resumeResp withUrlRequest:[hMan newLaunchOrResumeRequest:@"resume" config:_config]]];
    NSString* resume = [resumeResp getStringTag:@"resume"];
    if (![resumeResp isStatusOk]) {
        [_callbacks launchFailed:resumeResp.statusMessage];
        Log(LOG_E, @"Failed Resume Response: %@", resumeResp.statusMessage);
        return FALSE;
    } else if (resume == NULL || [resume isEqualToString:@"0"]) {
        [_callbacks launchFailed:@"Failed to resume app"];
        Log(LOG_E, @"Failed to parse resume response");
        return FALSE;
    }
    
    *sessionUrl = [resumeResp getStringTag:@"sessionUrl0"];
    return TRUE;
}

- (NSAttributedString*) performanceMeterTextWithDisplayPixels:(CGSize)displayPixels input:(NSString*)inputSummary {
    video_stats_t stats;

    if (!_connection || ![_connection getVideoStats:&stats]) {
        return nil;
    }

    CFTimeInterval interval = stats.endTime - stats.startTime;
    double receivedFps = interval > 0 ? stats.receivedFrames / interval : 0;
    double receivedMbps = interval > 0 ? stats.totalBytes * 8.0 / interval / 1000000.0 : 0;
    double lossPercent = stats.totalFrames > 0 ? 100.0 * stats.networkDroppedFrames / stats.totalFrames : 0;

    // Sunshine reports capture plus encode time per frame in tenths of a millisecond.
    BOOL hasHostLatency = stats.framesWithHostProcessingLatency > 0;
    double hostMs = hasHostLatency ? (double)stats.totalHostProcessingLatency / stats.framesWithHostProcessingLatency / 10.0 : 0;
    double hostMaxMs = stats.maxHostProcessingLatency / 10.0;

    double timedFrames = stats.framesWithClientTiming;
    double receiveMs = timedFrames > 0 ? stats.totalFrameReceiveTimeUs / timedFrames / 1000.0 : 0;
    double queueMs = timedFrames > 0 ? stats.totalClientQueueTimeUs / timedFrames / 1000.0 : 0;
    double queueMaxMs = stats.maxClientQueueTimeUs / 1000.0;
    double submitMs = stats.submittedFrames > 0 ? stats.totalSubmitTimeUs / (double)stats.submittedFrames / 1000.0 : 0;
    double gapMaxMs = stats.maxFrameGapUs / 1000.0;

    uint32_t rtt = 0, rttVariance = 0;
    BOOL hasRtt = LiGetEstimatedRttInfo(&rtt, &rttVariance);
    double networkMs = hasRtt ? rtt / 2.0 : 0;

    // A frame submitted immediately waits for the next refresh, about half an interval on
    // average. A frame pulled by the display link is shown one refresh after that callback.
    double refreshHz = _renderer.displayRefreshRate;
    double refreshMs = refreshHz > 1 ? 1000.0 / refreshHz : 0;
    double displayMs = _renderer.immediateSubmit ? refreshMs / 2 : refreshMs;
    double totalMs = hostMs + networkMs + receiveMs + queueMs + submitMs + displayMs;

    UIFont* font = [UIFont monospacedDigitSystemFontOfSize:12 weight:UIFontWeightRegular];
    UIFont* boldFont = [UIFont monospacedDigitSystemFontOfSize:12 weight:UIFontWeightBold];
    UIColor* plain = [UIColor colorWithWhite:0.93 alpha:1];
    UIColor* muted = [UIColor colorWithWhite:0.68 alpha:1];
    UIColor* good = [UIColor colorWithRed:0.45 green:0.88 blue:0.50 alpha:1];
    UIColor* fair = [UIColor colorWithRed:1.00 green:0.80 blue:0.32 alpha:1];
    UIColor* poor = [UIColor colorWithRed:1.00 green:0.45 blue:0.42 alpha:1];

    NSMutableAttributedString* text = [[NSMutableAttributedString alloc] init];
    void (^append)(NSString*, UIColor*, UIFont*) = ^(NSString* string, UIColor* color, UIFont* textFont) {
        [text appendAttributedString:[[NSAttributedString alloc] initWithString:string
                                                                     attributes:@{NSFontAttributeName: textFont,
                                                                                  NSForegroundColorAttributeName: color}]];
    };

    NSString* pipeline = _renderer.immediateSubmit ? @"immediate decode" :
                         (_config.useFramePacing ? @"frame pacing" : @"display-link decode");
    append(@"SUNLINK METER", plain, boldFont);
    append([NSString stringWithFormat:@"  %@\n", pipeline], muted, font);

    // Video
    BOOL scaled = displayPixels.width > 0 && displayPixels.height > 0 &&
                  (fabs(displayPixels.width - _config.width) > 1 || fabs(displayPixels.height - _config.height) > 1);
    append(@"Video    ", muted, font);
    append([NSString stringWithFormat:@"%d×%d %@", _config.width, _config.height, [_connection getActiveCodecName]], plain, font);
    if (displayPixels.width > 0) {
        append([NSString stringWithFormat:@" → %.0f×%.0f px", displayPixels.width, displayPixels.height],
               scaled ? fair : good, font);
        append(scaled ? @" (scaled)\n" : @" (1:1)\n", scaled ? fair : good, font);
    }
    else {
        append(@"\n", plain, font);
    }

    // Frames
    double fpsRatio = _config.frameRate > 0 ? receivedFps / _config.frameRate : 0;
    append(@"Frames   ", muted, font);
    append([NSString stringWithFormat:@"%.1f / %d fps", receivedFps, _config.frameRate],
           fpsRatio >= 0.95 ? good : (fpsRatio >= 0.8 ? fair : poor), font);
    append([NSString stringWithFormat:@" · panel %.0f Hz", refreshHz],
           refreshHz + 1 >= _config.frameRate ? plain : fair, font);
    append([NSString stringWithFormat:@" · max gap %.1f ms\n", gapMaxMs],
           (_config.frameRate > 0 && gapMaxMs > 2500.0 / _config.frameRate) ? fair : plain, font);

    // Bitrate
    append(@"Bitrate  ", muted, font);
    append([NSString stringWithFormat:@"%.1f Mbps", receivedMbps], plain, font);
    append([NSString stringWithFormat:@" of %.0f · key frames %d\n", _config.bitRate / 1000.0, stats.idrFrames],
           stats.idrFrames > 1 ? fair : muted, font);

    // Network
    append(@"Network  ", muted, font);
    if (hasRtt) {
        append([NSString stringWithFormat:@"RTT %u ±%u ms", rtt, rttVariance],
               rtt <= 10 ? good : (rtt <= 30 ? fair : poor), font);
    }
    else {
        append(@"RTT n/a", muted, font);
    }
    append([NSString stringWithFormat:@" · lost frames %.2f%%\n", lossPercent],
           lossPercent == 0 ? good : (lossPercent < 1 ? fair : poor), font);

    // Latency
    append(@"Latency  ", muted, font);
    append([NSString stringWithFormat:@"≈ %.1f ms", totalMs], totalMs < 20 ? good : (totalMs < 40 ? fair : poor), boldFont);
    append(@" capture to screen, decode not included\n", muted, font);
    append([NSString stringWithFormat:@"         host %@ · network %@ · receive %.1f · queue %.1f (max %.1f) · submit %.2f · display %.1f ms\n",
            hasHostLatency ? [NSString stringWithFormat:@"%.1f (max %.1f)", hostMs, hostMaxMs] : @"n/a",
            hasRtt ? [NSString stringWithFormat:@"%.1f", networkMs] : @"n/a",
            receiveMs, queueMs, queueMaxMs, submitMs, displayMs], plain, font);

    // Input
    if (inputSummary.length > 0) {
        append(@"Input    ", muted, font);
        append(inputSummary, plain, font);
    }

    // Drop a trailing line break so the label hugs its text.
    if ([text.string hasSuffix:@"\n"]) {
        [text deleteCharactersInRange:NSMakeRange(text.length - 1, 1)];
    }
    return text;
}

@end
