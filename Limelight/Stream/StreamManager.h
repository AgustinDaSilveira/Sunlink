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
// inputSummary is an optional line describing pointer input. Returns nil until the first
// complete one-second statistics window is available.
- (NSAttributedString*) performanceMeterTextWithDisplayPixels:(CGSize)displayPixels input:(NSString*)inputSummary;

@end
