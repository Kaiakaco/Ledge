// Reads and controls what's playing, through MediaRemote (the private framework behind the Now
// Playing widget). Since macOS 15.4 only Apple's own programs may read it, so Ledge has one load
// this library: /usr/bin/perl, which calls ledge_np_loop. The approach is Brink's.
//
// One command a line on stdin:
//   get          answers "<elapsed> <duration>" in seconds, "live" for something without a length,
//                "none" when no app is in Now Playing, "unknown" when macOS didn't say in time
//   set <secs>   moves the playhead
//   skip <secs>  skips by that much, back when negative
//   cmd <n>      sends a MediaRemote command (2 play/pause, 4 next, 5 previous)
// It ends when stdin closes: Ledge quit, or hasn't needed it for a while.
#import <Foundation/Foundation.h>
#include <dlfcn.h>
#include <math.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

typedef void (*GetInfo)(dispatch_queue_t, void (^)(CFDictionaryRef));
typedef void (*SetElapsed)(double);
typedef bool (*Send)(unsigned, CFDictionaryRef);

static NSString *playing(GetInfo get) {
  dispatch_semaphore_t done = dispatch_semaphore_create(0);
  __block NSString *answer = @"unknown";
  get(dispatch_get_global_queue(QOS_CLASS_USER_INTERACTIVE, 0), ^(CFDictionaryRef info) {
    NSDictionary *d = (__bridge NSDictionary *)info;
    double duration = [d[@"kMRMediaRemoteNowPlayingInfoDuration"] doubleValue];
    double elapsed = [d[@"kMRMediaRemoteNowPlayingInfoElapsedTime"] doubleValue];
    double rate = [d[@"kMRMediaRemoteNowPlayingInfoPlaybackRate"] doubleValue];
    NSDate *as_of = d[@"kMRMediaRemoteNowPlayingInfoTimestamp"];
    // The elapsed time is as of its timestamp: while playing, move it on to now.
    if (rate > 0 && [as_of isKindOfClass:NSDate.class]) elapsed -= rate * as_of.timeIntervalSinceNow;
    answer = !d.count ? @"none" : duration <= 0 ? @"live" : [NSString stringWithFormat:@"%.3f %.3f", elapsed, duration];
    dispatch_semaphore_signal(done);
  });
  dispatch_semaphore_wait(done, dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.5 * NSEC_PER_SEC)));
  return answer;
}

__attribute__((visibility("default"))) void ledge_np_loop(void) {
  void *remote = dlopen("/System/Library/PrivateFrameworks/MediaRemote.framework/MediaRemote", RTLD_NOW);
  GetInfo get = remote ? (GetInfo)dlsym(remote, "MRMediaRemoteGetNowPlayingInfo") : NULL;
  SetElapsed set = remote ? (SetElapsed)dlsym(remote, "MRMediaRemoteSetElapsedTime") : NULL;
  Send send = remote ? (Send)dlsym(remote, "MRMediaRemoteSendCommand") : NULL;
  char line[64];
  while (fgets(line, sizeof line, stdin)) {
    @autoreleasepool {
      if (!strncmp(line, "get", 3)) {
        puts(get ? playing(get).UTF8String : "unknown");
        fflush(stdout);
      } else if (!strncmp(line, "set ", 4)) {
        if (set) set(atof(line + 4));
      } else if (!strncmp(line, "skip ", 5)) {
        double secs = atof(line + 5);
        NSDictionary *by = @{@"kMRMediaRemoteOptionSkipInterval" : @(fabs(secs))};
        if (send) send(secs < 0 ? 18 : 17, (__bridge CFDictionaryRef)by);
      } else if (!strncmp(line, "cmd ", 4)) {
        if (send) send((unsigned)atoi(line + 4), NULL);
      }
    }
  }
}
