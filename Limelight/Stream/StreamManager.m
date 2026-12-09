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

#import <VideoToolbox/VideoToolbox.h>

#include <Limelight.h>

#include <sys/socket.h>
#include <sys/utsname.h>
#include <netdb.h>
#include <fcntl.h>
#include <unistd.h>

// Each statistics window is sent as one JSON datagram to this UDP port on the PC,
// where tools/telemetry/sunlink_telemetry.py records it.
#define TELEMETRY_PORT "48100"
// 2: late_frames and extra_delay_max_ms measure only new frames, not repeated ones.
#define TELEMETRY_SCHEMA 2

// Figures derived from one complete one-second statistics window.
typedef struct {
    video_stats_t stats;
    double windowEnd;
    double intervalS;
    double receivedFps;
    double receivedMbps;
    double lossPercent;
    BOOL hasHostLatency;
    double hostMs, hostMaxMs, hostMinMs;
    double receiveMs, receiveMaxMs;
    double queueMs, queueMaxMs;
    double submitMs, submitMaxMs;
    double gapMaxMs;
    int lateFrames;
    double extraDelayMaxMs;
    double hostGapMaxMs;
    BOOL hasRtt;
    uint32_t rtt, rttVariance;
    double networkMs;
    double refreshHz, displayMs, totalMs;
    // What the iPad's video renderer did with the frames of this window (iOS 17.4+).
    BOOL hasDisplay;
    long displayFrames, displaySkipped, displayCorrupted, displayDirect;
    BOOL hasDisplayDelay;
    double displayDelayMs;
} PerformanceSnapshot;

// A fixed number of decimals keeps the datagrams short; JSON has no NaN.
static id TelemetryNumber(double value, int decimals) {
    if (!isfinite(value)) {
        return [NSNull null];
    }
    return [NSDecimalNumber decimalNumberWithString:[NSString stringWithFormat:@"%.*f", decimals, value]];
}

@implementation StreamManager {
    StreamConfiguration* _config;

    StreamView* _renderView;
    id<ConnectionCallbacks> _callbacks;
    Connection* _connection;
    VideoDecoderRenderer* _renderer;

    // Telemetry state is only touched on the main thread.
    NSString* _telemetrySession;
    NSDictionary* _telemetryClient;
    int _telemetrySocket;
    struct sockaddr_storage _telemetryAddress;
    socklen_t _telemetryAddressLength;
    BOOL _telemetryResolving;
    BOOL _telemetryUnreachable;
    uint32_t _telemetrySequence;
    double _telemetryWindowEnd;
    CFTimeInterval _telemetryLastWindow;
    CFTimeInterval _telemetryLastStall;

    // Network-delayed frames in the last ten statistics windows, for the Wi-Fi warning.
    int _recentLate[10];
    int _recentLateIndex;
    double _recentLateWindowEnd;

    // The renderer's running display counters at the previous statistics window, and their
    // differences over the latest window. Main thread only.
    DisplayMetrics _displayBase;
    DisplayMetrics _displayWindow;
    double _displayWindowEnd;
}

- (id) initWithConfig:(StreamConfiguration*)config renderView:(StreamView*)view connectionCallbacks:(id<ConnectionCallbacks>)callbacks {
    self = [super init];
    _config = config;
    _renderView = view;
    _callbacks = callbacks;
    _config.riKey = [Utils randomBytes:16];
    _config.riKeyId = arc4random();
    _telemetrySocket = -1;
    _telemetrySession = [[[NSUUID UUID] UUIDString] substringToIndex:8].lowercaseString;
    return self;
}

- (void) dealloc {
    if (_telemetrySocket >= 0) {
        close(_telemetrySocket);
    }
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
        _config.resumedRunningApp = YES;
    } else {
        // Start app
        if (![self launchApp:hMan receiveSessionUrl:&sessionUrl]) {
            return;
        }
        _config.resumedRunningApp = NO;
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

- (BOOL) takePerformanceSnapshot:(PerformanceSnapshot*)s {
    memset(s, 0, sizeof(*s));
    if (!_connection || ![_connection getVideoStats:&s->stats]) {
        return NO;
    }
    const video_stats_t* stats = &s->stats;

    s->windowEnd = stats->endTime;
    s->intervalS = stats->endTime - stats->startTime;
    s->receivedFps = s->intervalS > 0 ? stats->receivedFrames / s->intervalS : 0;
    s->receivedMbps = s->intervalS > 0 ? stats->totalBytes * 8.0 / s->intervalS / 1000000.0 : 0;
    s->lossPercent = stats->totalFrames > 0 ? 100.0 * stats->networkDroppedFrames / stats->totalFrames : 0;

    // Sunshine reports capture plus encode time per frame in tenths of a millisecond.
    s->hasHostLatency = stats->framesWithHostProcessingLatency > 0;
    s->hostMs = s->hasHostLatency ? (double)stats->totalHostProcessingLatency / stats->framesWithHostProcessingLatency / 10.0 : 0;
    s->hostMaxMs = stats->maxHostProcessingLatency / 10.0;
    s->hostMinMs = stats->minHostProcessingLatency / 10.0;

    double timedFrames = stats->framesWithClientTiming;
    s->receiveMs = timedFrames > 0 ? stats->totalFrameReceiveTimeUs / timedFrames / 1000.0 : 0;
    s->receiveMaxMs = stats->maxFrameReceiveTimeUs / 1000.0;
    s->queueMs = timedFrames > 0 ? stats->totalClientQueueTimeUs / timedFrames / 1000.0 : 0;
    s->queueMaxMs = stats->maxClientQueueTimeUs / 1000.0;
    s->submitMs = stats->submittedFrames > 0 ? stats->totalSubmitTimeUs / (double)stats->submittedFrames / 1000.0 : 0;
    s->submitMaxMs = stats->maxSubmitTimeUs / 1000.0;
    s->gapMaxMs = stats->maxFrameGapUs / 1000.0;
    s->lateFrames = stats->lateFrames;
    s->extraDelayMaxMs = stats->maxExtraDelayUs / 1000.0;
    s->hostGapMaxMs = stats->maxHostGapUs / 1000.0;

    s->hasRtt = LiGetEstimatedRttInfo(&s->rtt, &s->rttVariance);
    s->networkMs = s->hasRtt ? s->rtt / 2.0 : 0;

    // A frame submitted immediately waits for the next refresh, about half an interval on
    // average. A frame pulled by the display link is shown one refresh after that callback.
    s->refreshHz = _renderer.displayRefreshRate;
    double refreshMs = s->refreshHz > 1 ? 1000.0 / s->refreshHz : 0;
    s->displayMs = _renderer.immediateSubmit ? refreshMs / 2 : refreshMs;
    s->totalMs = s->hostMs + s->networkMs + s->receiveMs + s->queueMs + s->submitMs + s->displayMs;

    [self updateDisplayWindowForStats:stats];
    if (_displayWindow.available) {
        s->hasDisplay = YES;
        s->displayFrames = _displayWindow.totalFrames;
        s->displaySkipped = _displayWindow.droppedFrames;
        s->displayCorrupted = _displayWindow.corruptedFrames;
        s->displayDirect = _displayWindow.directFrames;
        long shown = s->displayFrames - s->displaySkipped;
        if (shown > 0) {
            s->hasDisplayDelay = YES;
            s->displayDelayMs = _displayWindow.accumulatedDelayS * 1000.0 / shown;
        }
    }
    return YES;
}

// Turns the renderer's running counters into figures for the latest statistics window. The
// counters are read asynchronously, so each window uses the newest reading available.
- (void) updateDisplayWindowForStats:(const video_stats_t*)stats {
    [_renderer refreshDisplayMetrics];
    if (stats->endTime == _displayWindowEnd) {
        return;
    }
    _displayWindowEnd = stats->endTime;
    memset(&_displayWindow, 0, sizeof(_displayWindow));

    DisplayMetrics now = _renderer.displayMetrics;
    if (!now.available || now.readAt == _displayBase.readAt) {
        // Nothing new since the previous window; the next one covers both.
        return;
    }
    if (_displayBase.available) {
        DisplayMetrics from = _displayBase;
        if (now.generation != from.generation || now.totalFrames < from.totalFrames) {
            // A replaced display layer starts its counters from zero.
            memset(&from, 0, sizeof(from));
        }
        _displayWindow.available = YES;
        _displayWindow.totalFrames = now.totalFrames - from.totalFrames;
        _displayWindow.droppedFrames = MAX(0, now.droppedFrames - from.droppedFrames);
        _displayWindow.corruptedFrames = MAX(0, now.corruptedFrames - from.corruptedFrames);
        _displayWindow.directFrames = MAX(0, now.directFrames - from.directFrames);
        _displayWindow.accumulatedDelayS = MAX(0, now.accumulatedDelayS - from.accumulatedDelayS);
    }
    _displayBase = now;
}

- (NSString*) pipelineName {
    return _renderer.immediateSubmit ? @"immediate decode" :
           (_config.useFramePacing ? @"frame pacing" : @"display-link decode");
}

- (NSAttributedString*) performanceMeterTextWithDisplayPixels:(CGSize)displayPixels input:(NSString*)inputSummary compact:(BOOL)compact {
    PerformanceSnapshot s;
    if (![self takePerformanceSnapshot:&s]) {
        return nil;
    }
    const video_stats_t stats = s.stats;
    double receivedFps = s.receivedFps, receivedMbps = s.receivedMbps, lossPercent = s.lossPercent;
    BOOL hasHostLatency = s.hasHostLatency;
    double hostMs = s.hostMs, hostMaxMs = s.hostMaxMs;
    double receiveMs = s.receiveMs, queueMs = s.queueMs, queueMaxMs = s.queueMaxMs, submitMs = s.submitMs;
    double gapMaxMs = s.gapMaxMs;
    BOOL hasRtt = s.hasRtt;
    uint32_t rtt = s.rtt, rttVariance = s.rttVariance;
    double networkMs = s.networkMs, refreshHz = s.refreshHz, displayMs = s.displayMs, totalMs = s.totalMs;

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

    if (compact) {
        // One line: estimated latency, frame rate, RTT and bitrate. Losses, frames delayed by
        // the network and pauses on the PC appear only while they happen. The frame rate stays
        // neutral below the target because Sunshine sends fewer frames while the screen is still.
        append([NSString stringWithFormat:@"≈%.1f ms", totalMs], totalMs < 20 ? good : (totalMs < 40 ? fair : poor), boldFont);
        append([NSString stringWithFormat:@" · %.0f fps", receivedFps],
               (_config.frameRate > 0 && receivedFps >= _config.frameRate * 0.95) ? good : plain, font);
        if (hasRtt) {
            append([NSString stringWithFormat:@" · RTT %u", rtt], rtt <= 10 ? good : (rtt <= 30 ? fair : poor), font);
        }
        append([NSString stringWithFormat:@" · %.0f Mbps", receivedMbps], plain, font);
        if (lossPercent > 0) {
            append([NSString stringWithFormat:@" · lost %.1f%%", lossPercent], lossPercent < 1 ? fair : poor, font);
        }
        if (s.lateFrames > 0) {
            append([NSString stringWithFormat:@" · %d late", s.lateFrames], s.lateFrames < 3 ? fair : poor, font);
        }
        if (s.hasDisplay && s.displaySkipped > 0) {
            // Frames the iPad decoded or received but never showed: visible as stutter.
            append([NSString stringWithFormat:@" · %ld skipped", s.displaySkipped], s.displaySkipped < 3 ? fair : poor, font);
        }
        if (hasHostLatency && hostMaxMs > 30) {
            append([NSString stringWithFormat:@" · PC %.0f ms", hostMaxMs], fair, font);
        }
        return text;
    }

    NSString* pipeline = [self pipelineName];
    append(@"SUNLINK METER", plain, boldFont);
    append([NSString stringWithFormat:@"  %@\n", pipeline], muted, font);

    // Video
    BOOL scaled = displayPixels.width > 0 && displayPixels.height > 0 &&
                  (fabs(displayPixels.width - _config.width) > 1 || fabs(displayPixels.height - _config.height) > 1);
    append(@"Video    ", muted, font);
    NSString* codec = [_connection getActiveCodecName];
    append([NSString stringWithFormat:@"%d×%d %@", _config.width, _config.height, codec], plain, font);
    // H.264 needs a full key frame to recover from every loss and looks softer at the
    // same bitrate; HEVC and AV1 recover by invalidating reference frames instead.
    if ([codec hasPrefix:@"H.264"] && VTIsHardwareDecodeSupported(kCMVideoCodecType_HEVC)) {
        append(@" (try HEVC)", fair, font);
    }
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
    append([NSString stringWithFormat:@" · max gap %.1f ms (host %.1f)\n", gapMaxMs, s.hostGapMaxMs],
           (_config.frameRate > 0 && gapMaxMs > 2500.0 / _config.frameRate) ? fair : plain, font);

    // Display: the system video renderer's own counters (iOS 17.4+).
    if (s.hasDisplay) {
        long shown = MAX(0, s.displayFrames - s.displaySkipped);
        append(@"Display  ", muted, font);
        append([NSString stringWithFormat:@"%ld shown", shown], plain, font);
        append([NSString stringWithFormat:@" · skipped %ld", s.displaySkipped],
               s.displaySkipped == 0 ? good : (s.displaySkipped < 3 ? fair : poor), font);
        if (s.displayCorrupted > 0) {
            append([NSString stringWithFormat:@" · corrupt %ld", s.displayCorrupted], poor, font);
        }
        // On an iPad Pro, 4:4:4 frames mostly went direct even with this meter on screen,
        // while 4:2:0 frames never did.
        append([NSString stringWithFormat:@" · direct %.0f%%\n", shown > 0 ? 100.0 * s.displayDirect / shown : 0],
               muted, font);
    }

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
    append([NSString stringWithFormat:@" · lost frames %.2f%%", lossPercent],
           lossPercent == 0 ? good : (lossPercent < 1 ? fair : poor), font);
    append([NSString stringWithFormat:@" · late frames %d (max +%.0f ms)\n", s.lateFrames, s.extraDelayMaxMs],
           s.lateFrames == 0 ? good : (s.lateFrames < 3 ? fair : poor), font);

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

#pragma mark - Telemetry

// Resolves the PC address once, off the main thread, and opens a non-blocking UDP socket.
- (void) prepareTelemetrySocket {
    if (_telemetrySocket >= 0 || _telemetryResolving || _telemetryUnreachable) {
        return;
    }
    NSString* address = [Utils addressPortStringToAddress:_config.host];
    if (address.length == 0) {
        _telemetryUnreachable = YES;
        return;
    }
    _telemetryResolving = YES;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
        struct addrinfo hints;
        struct addrinfo* result = NULL;
        memset(&hints, 0, sizeof(hints));
        hints.ai_family = AF_UNSPEC;
        hints.ai_socktype = SOCK_DGRAM;
        hints.ai_flags = AI_NUMERICSERV;
        struct sockaddr_storage resolved;
        memset(&resolved, 0, sizeof(resolved));
        socklen_t length = 0;
        if (getaddrinfo(address.UTF8String, TELEMETRY_PORT, &hints, &result) == 0 && result != NULL &&
            result->ai_addrlen <= sizeof(resolved)) {
            memcpy(&resolved, result->ai_addr, result->ai_addrlen);
            length = (socklen_t)result->ai_addrlen;
        }
        if (result != NULL) {
            freeaddrinfo(result);
        }

        dispatch_async(dispatch_get_main_queue(), ^{
            self->_telemetryResolving = NO;
            int fd = length > 0 ? socket(resolved.ss_family, SOCK_DGRAM, IPPROTO_UDP) : -1;
            if (fd < 0) {
                Log(LOG_W, @"Telemetry disabled: cannot reach %@", address);
                self->_telemetryUnreachable = YES;
                return;
            }
            fcntl(fd, F_SETFL, fcntl(fd, F_GETFL, 0) | O_NONBLOCK);
            int noSigPipe = 1;
            setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &noSigPipe, sizeof(noSigPipe));
            self->_telemetryAddress = resolved;
            self->_telemetryAddressLength = length;
            self->_telemetrySocket = fd;
        });
    });
}

- (NSDictionary*) telemetryClientInfo {
    if (_telemetryClient == nil) {
        struct utsname systemInfo;
        uname(&systemInfo);
        NSDictionary* info = NSBundle.mainBundle.infoDictionary;
        _telemetryClient = @{
            @"app": [NSString stringWithFormat:@"%@ %@ (%@)", info[@"CFBundleDisplayName"] ?: @"Sunlink",
                     info[@"CFBundleShortVersionString"] ?: @"?", info[@"CFBundleVersion"] ?: @"?"],
            @"device": [NSString stringWithUTF8String:systemInfo.machine] ?: @"?",
            @"os": UIDevice.currentDevice.systemVersion ?: @"?",
            @"max_fps": @(UIScreen.mainScreen.maximumFramesPerSecond)
        };
    }
    return _telemetryClient;
}

- (NSMutableDictionary*) telemetryRecord:(NSString*)type {
    NSProcessInfo* process = NSProcessInfo.processInfo;
    return [@{
        @"v": @TELEMETRY_SCHEMA,
        @"type": type,
        @"session": _telemetrySession,
        @"seq": @(_telemetrySequence++),
        @"t": TelemetryNumber(NSDate.date.timeIntervalSince1970, 3),
        @"client": [self telemetryClientInfo],
        @"stream": @{
            @"width": @(_config.width),
            @"height": @(_config.height),
            @"fps": @(_config.frameRate),
            @"bitrate_kbps": @(_config.bitRate),
            @"codec": [_connection getActiveCodecName] ?: @"?",
            @"pipeline": [self pipelineName],
            @"frame_pacing": @(_config.useFramePacing),
            @"immediate": @(_renderer.immediateSubmit),
            @"host_version": _config.appVersion ?: @"?",
            @"app_name": _config.appName ?: @"?"
        },
        @"thermal": @(process.thermalState),
        @"low_power": @(process.lowPowerModeEnabled)
    } mutableCopy];
}

- (void) sendTelemetryRecord:(NSDictionary*)record {
    NSData* json = [NSJSONSerialization dataWithJSONObject:record options:0 error:nil];
    if (json.length > 0) {
        sendto(_telemetrySocket, json.bytes, json.length, 0,
               (const struct sockaddr*)&_telemetryAddress, _telemetryAddressLength);
    }
}

- (void) sendTelemetryWithDisplayPixels:(CGSize)displayPixels input:(NSDictionary*)input {
    if (_telemetrySocket < 0) {
        // Windows that close while the address resolves are not sent, so gaps in
        // "seq" only ever mean lost datagrams.
        [self prepareTelemetrySocket];
        return;
    }

    CFTimeInterval now = CACurrentMediaTime();
    PerformanceSnapshot s;
    BOOL haveWindow = [self takePerformanceSnapshot:&s];
    NSMutableDictionary* record;
    if (haveWindow && s.windowEnd != _telemetryWindowEnd) {
        _telemetryWindowEnd = s.windowEnd;
        _telemetryLastWindow = now;
        record = [self telemetryRecord:@"window"];
        const video_stats_t* stats = &s.stats;
        [record addEntriesFromDictionary:@{
            @"interval_s": TelemetryNumber(s.intervalS, 3),
            @"fps": TelemetryNumber(s.receivedFps, 2),
            @"mbps": TelemetryNumber(s.receivedMbps, 2),
            @"frames": @(stats->totalFrames),
            @"received": @(stats->receivedFrames),
            @"dropped": @(stats->networkDroppedFrames),
            @"submitted": @(stats->submittedFrames),
            @"idr": @(stats->idrFrames),
            @"loss_pct": TelemetryNumber(s.lossPercent, 3),
            @"host_ms": s.hasHostLatency ? TelemetryNumber(s.hostMs, 2) : [NSNull null],
            @"host_min_ms": s.hasHostLatency ? TelemetryNumber(s.hostMinMs, 1) : [NSNull null],
            @"host_max_ms": s.hasHostLatency ? TelemetryNumber(s.hostMaxMs, 1) : [NSNull null],
            @"rtt_ms": s.hasRtt ? @(s.rtt) : [NSNull null],
            @"rtt_var_ms": s.hasRtt ? @(s.rttVariance) : [NSNull null],
            @"network_ms": s.hasRtt ? TelemetryNumber(s.networkMs, 1) : [NSNull null],
            @"receive_ms": TelemetryNumber(s.receiveMs, 2),
            @"receive_max_ms": TelemetryNumber(s.receiveMaxMs, 2),
            @"queue_ms": TelemetryNumber(s.queueMs, 2),
            @"queue_max_ms": TelemetryNumber(s.queueMaxMs, 2),
            @"submit_ms": TelemetryNumber(s.submitMs, 3),
            @"submit_max_ms": TelemetryNumber(s.submitMaxMs, 3),
            @"gap_max_ms": TelemetryNumber(s.gapMaxMs, 2),
            @"host_gap_max_ms": TelemetryNumber(s.hostGapMaxMs, 2),
            @"late_frames": @(s.lateFrames),
            @"extra_delay_max_ms": TelemetryNumber(s.extraDelayMaxMs, 1),
            @"refresh_hz": TelemetryNumber(s.refreshHz, 1),
            @"display_ms": TelemetryNumber(s.displayMs, 2),
            @"latency_ms": TelemetryNumber(s.totalMs, 2),
            @"meter_visible": @(self.performanceMeterVisible),
            @"meter_style": !self.performanceMeterVisible ? @"off" :
                            (self.performanceMeterCompact ? @"compact" : @"full")
        }];
        if (s.hasDisplay) {
            [record addEntriesFromDictionary:@{
                @"display_frames": @(s.displayFrames),
                @"display_skipped": @(s.displaySkipped),
                @"display_corrupt": @(s.displayCorrupted),
                @"display_direct": @(s.displayDirect),
                @"display_delay_ms": s.hasDisplayDelay ? TelemetryNumber(s.displayDelayMs, 2) : [NSNull null]
            }];
        }
    }
    else if (_telemetryLastWindow > 0 && now - _telemetryLastWindow >= 2.0 && now - _telemetryLastStall >= 1.0) {
        // Statistics windows close only when frames arrive, so a missing window means
        // the video has stalled.
        _telemetryLastStall = now;
        record = [self telemetryRecord:@"stall"];
        record[@"stalled_s"] = TelemetryNumber(now - _telemetryLastWindow, 1);
        uint32_t rtt = 0, rttVariance = 0;
        if (LiGetEstimatedRttInfo(&rtt, &rttVariance)) {
            record[@"rtt_ms"] = @(rtt);
            record[@"rtt_var_ms"] = @(rttVariance);
        }
    }
    else {
        return;
    }

    if (displayPixels.width > 0 && displayPixels.height > 0) {
        record[@"display_w"] = TelemetryNumber(displayPixels.width, 0);
        record[@"display_h"] = TelemetryNumber(displayPixels.height, 0);
    }
    if (input != nil) {
        record[@"input"] = input;
    }
    [self sendTelemetryRecord:record];
}

- (int) recentLateFrames {
    video_stats_t stats;
    if (_connection && [_connection getVideoStats:&stats] && stats.endTime != _recentLateWindowEnd) {
        _recentLateWindowEnd = stats.endTime;
        _recentLate[_recentLateIndex] = stats.lateFrames;
        _recentLateIndex = (_recentLateIndex + 1) % 10;
    }
    int total = 0;
    for (int i = 0; i < 10; i++) {
        total += _recentLate[i];
    }
    return total;
}

- (void) finishTelemetryWithError:(int)errorCode {
    if (_telemetrySocket >= 0 && _telemetrySequence > 0) {
        NSMutableDictionary* record = [self telemetryRecord:@"end"];
        record[@"error"] = @(errorCode);
        [self sendTelemetryRecord:record];
    }
}

@end
