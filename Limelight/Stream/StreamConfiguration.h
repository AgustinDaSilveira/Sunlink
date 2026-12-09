//
//  StreamConfiguration.h
//  Moonlight
//
//  Created by Diego Waxemberg on 10/20/14.
//  Copyright (c) 2014 Moonlight Stream. All rights reserved.
//

@interface StreamConfiguration : NSObject

@property NSString* host;
@property NSString* hostUUID;
@property unsigned short httpsPort;
@property NSString* appVersion;
@property NSString* gfeVersion;
@property NSString* appID;
@property NSString* appName;
@property NSString* rtspSessionUrl;
@property int serverCodecModeSupport;
@property int width;
@property int height;
@property int frameRate;
@property int bitRate;
@property int riKeyId;
@property NSData* riKey;
@property int gamepadMask;
@property BOOL optimizeGameSettings;
@property BOOL playAudioOnPC;
@property BOOL swapABXYButtons;
@property int audioConfiguration;
@property int supportedVideoFormats;
// Asks the host to switch its display to HDR (hdrMode in the launch request). Separate from
// the 10-bit formats, which Sunshine also encodes as 10-bit SDR.
@property BOOL requestHdr;
@property BOOL multiController;
@property BOOL useFramePacing;
@property BOOL immediateVideo;
@property NSData* serverCert;
// YES when the host still had the app running and the stream resumed it, NO when the app
// was launched afresh. Set by StreamManager before the connection starts.
@property BOOL resumedRunningApp;

@end
