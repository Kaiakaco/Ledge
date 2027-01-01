// When BetterDisplay runs, a monitor's brightness and speaker volume are its to keep: its level is
// the one the keyboard keys use. Ledge asks it to make the change, then asks for the new level.
//
// Requests and answers are distributed notifications with JSON in the object; see
// betterdisplay.pro/guide/integration/third-party-apps.
#import "ledge.h"

#define CHANNEL @"pro.betterdisplay.BetterDisplay"

bool app_running(NSString *bundle_id) {
  return [NSRunningApplication runningApplicationsWithBundleIdentifier:bundle_id].count > 0;
}

// Only from the levels queue. Checked at most every two seconds: a slide asks at every step.
bool betterdisplay_running(void) {
  static double checked = -10;
  static bool running;
  if (now() - checked > 2) {
    checked = now();
    running = app_running(CHANNEL);
  }
  return running;
}

// An answer as a level 0..1. Its format isn't fixed: "0.62", "62%", "62", or a number in JSON.
static float level_in(NSString *payload) {
  if (!payload) return -1;
  NSData *data = [payload dataUsingEncoding:NSUTF8StringEncoding];
  id v = [NSJSONSerialization JSONObjectWithData:data ?: NSData.data options:NSJSONReadingFragmentsAllowed error:NULL];
  if ([v isKindOfClass:NSDictionary.class]) v = v[@"value"];
  if ([v isKindOfClass:NSArray.class]) v = [v firstObject];
  if ([v isKindOfClass:NSString.class]) payload = v;
  double n;
  bool percent = false;
  if ([v isKindOfClass:NSNumber.class]) {
    n = [v doubleValue];
  } else {
    NSScanner *scan = [NSScanner scannerWithString:payload];
    if (![scan scanDouble:&n]) return -1;
    percent = [payload containsString:@"%"];
  }
  if (percent || n > 1) n /= 100;
  return n >= 0 ? (float)fmin(n, 1) : -1;
}

@interface LedgeBetterDisplay : NSObject
@end

// Main thread only: distributed notifications arrive on the thread that asked for them.
@implementation LedgeBetterDisplay {
  NSMutableDictionary<NSString *, NSNumber *> *_waiting;  // request id -> what its answer is a level of
  unsigned _requests;
}

+ (LedgeBetterDisplay *)link {
  static LedgeBetterDisplay *link;
  if (!link) {
    link = [LedgeBetterDisplay new];
    link->_waiting = [NSMutableDictionary new];
    [NSDistributedNotificationCenter.defaultCenter addObserver:link
                                                      selector:@selector(answered:)
                                                          name:CHANNEL @".response"
                                                        object:nil
                                            suspensionBehavior:NSNotificationSuspensionBehaviorDeliverImmediately];
  }
  return link;
}

- (void)ask:(NSString *)command with:(NSDictionary *)parameters kind:(NSNumber *)kind {
  NSString *uuid = [NSString stringWithFormat:@"ledge-%d-%u", NSProcessInfo.processInfo.processIdentifier, ++_requests];
  if (_waiting.count > 32) [_waiting removeAllObjects];  // answers that never came
  _waiting[uuid] = kind;
  NSDictionary *request = @{@"uuid" : uuid, @"commands" : @[ command ], @"parameters" : parameters};
  NSData *json = [NSJSONSerialization dataWithJSONObject:request options:0 error:NULL];
  NSString *text = [[NSString alloc] initWithData:json encoding:NSUTF8StringEncoding];
  [NSDistributedNotificationCenter.defaultCenter postNotificationName:CHANNEL @".request"
                                                               object:text
                                                             userInfo:nil
                                                   deliverImmediately:YES];
}

- (void)answered:(NSNotification *)note {
  NSData *data = [[note.object description] dataUsingEncoding:NSUTF8StringEncoding];
  NSDictionary *answer = data ? [NSJSONSerialization JSONObjectWithData:data options:0 error:NULL] : nil;
  if (![answer isKindOfClass:NSDictionary.class]) return;
  NSString *uuid = [answer[@"uuid"] description];
  NSNumber *kind = uuid ? _waiting[uuid] : nil;
  if (!kind) return;
  [_waiting removeObjectForKey:uuid];
  if ([answer[@"result"] isEqual:@NO]) return;
  float level = level_in([answer[@"payload"] description]);
  if (level >= 0) hud_show((Hud){.kind = (HudKind)kind.intValue, .level = level});
}
@end

// One change as an offset from BetterDisplay's own level, then a question about where that left it.
static void change(NSString *what, NSDictionary *target, int steps, bool fine, HudKind kind) {
  NSString *offset = [NSString stringWithFormat:@"%g%%", steps * 100.0 / (fine ? 64 : 16)];
  dispatch_async(dispatch_get_main_queue(), ^{
    NSMutableDictionary *set = [target mutableCopy], *get = [target mutableCopy];
    set[what] = offset;
    set[@"offset"] = NSNull.null;
    get[what] = NSNull.null;
    [LedgeBetterDisplay.link ask:@"set" with:set kind:nil];
    [LedgeBetterDisplay.link ask:@"get" with:get kind:@(kind)];
  });
}

void betterdisplay_brightness(CGDirectDisplayID display, int steps, bool fine) {
  change(@"brightness", @{@"displayID" : @(display).stringValue}, steps, fine, HUD_MONITOR);
}

void betterdisplay_volume(NSString *device, int steps, bool fine) {
  // BetterDisplay pairs a sound output with its display by name.
  change(@"volume", device ? @{@"nameLike" : device} : @{@"displayWithMouse" : NSNull.null}, steps, fine, HUD_VOLUME);
}
