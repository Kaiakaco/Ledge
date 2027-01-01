// The bottom edge: scrubbing through what's playing, and previous, play/pause and next.
//
// The helper (nowplaying.m, running inside perl) is started when a finger lands on the bottom edge
// and ends by itself half a minute after it was last needed.
#import "ledge.h"

#include <fcntl.h>
#include <os/lock.h>
#include <poll.h>
#include <unistd.h>

#define KEEP_HELPER 30.0
// Seconds per full trackpad width when the length isn't known (then it moves in skips).
#define BLIND_SPAN 120.0

static dispatch_queue_t queue(void) {
  static dispatch_queue_t q;
  static dispatch_once_t once;
  dispatch_once(&once, ^{
    q = dispatch_queue_create("ledge.media", dispatch_queue_attr_make_with_qos_class(DISPATCH_QUEUE_SERIAL,
                                                                                     QOS_CLASS_USER_INTERACTIVE, 0));
  });
  return q;
}

// ---------- the helper (on the queue) ----------

static int gTo = -1, gFrom = -1;  // our ends of its stdin and stdout; -1 when it isn't running
static double gUsed;
static const char *gState = "not used yet";

static void stop_helper(void) {
  if (gTo >= 0) close(gTo);  // it ends when its input does
  if (gFrom >= 0) close(gFrom);
  gTo = gFrom = -1;
}

static void stop_helper_when_idle(void) {
  static bool due;
  if (due || gTo < 0) return;
  due = true;
  double wait = fmax(gUsed + KEEP_HELPER - now(), 1);
  dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(wait * NSEC_PER_SEC)), queue(), ^{
    due = false;
    if (now() - gUsed >= KEEP_HELPER) {
      stop_helper();
    } else {
      stop_helper_when_idle();
    }
  });
}

// perl loads the library, not Ledge, and macOS refuses it a file that still carries the mark of a
// download, even in an app you have agreed to open. So it gets a copy that Ledge made itself.
static NSString *helper_library(void) {
  NSString *ours = [NSBundle.mainBundle.privateFrameworksPath stringByAppendingPathComponent:@"libledgenp.dylib"];
  NSData *code = ours ? [NSData dataWithContentsOfFile:ours] : nil;
  NSString *support = NSSearchPathForDirectoriesInDomains(NSApplicationSupportDirectory, NSUserDomainMask, YES).firstObject;
  if (!code || !support) return code ? ours : nil;
  NSString *folder = [support stringByAppendingPathComponent:@"Ledge"];
  NSString *copy = [folder stringByAppendingPathComponent:@"libledgenp.dylib"];
  if ([[NSData dataWithContentsOfFile:copy] isEqual:code]) return copy;
  [NSFileManager.defaultManager createDirectoryAtPath:folder withIntermediateDirectories:YES attributes:nil error:NULL];
  // Replaced, never written over: macOS remembers the signature of the file it loaded before.
  return [code writeToFile:copy atomically:YES] ? copy : ours;
}

static bool start_helper(void) {
  gUsed = now();
  if (gTo >= 0) return true;  // if it died since, the next write or read finds out
  NSString *library = helper_library();
  if (!library || ![NSFileManager.defaultManager isExecutableFileAtPath:@"/usr/bin/perl"]) {
    gState = "helper missing";
    return false;
  }
  int to[2], from[2];
  if (pipe(to)) return false;
  if (pipe(from)) {
    close(to[0]);
    close(to[1]);
    return false;
  }
  // The helper gets one end of each and must not keep the others: it ends when its input does, and
  // that is how it knows that Ledge has quit.
  for (int i = 0; i < 2; i++) {
    fcntl(to[i], F_SETFD, FD_CLOEXEC);
    fcntl(from[i], F_SETFD, FD_CLOEXEC);
  }
  NSArray *command = @[
    @"/usr/bin/perl", @"-e",
    (@"use DynaLoader; my $l = DynaLoader::dl_load_file($ARGV[0], 0) or die DynaLoader::dl_error();"
     "my $s = DynaLoader::dl_find_symbol($l, 'ledge_np_loop') or die 'no symbol';"
     "DynaLoader::dl_install_xsub('main::np', $s); np();"),
    library
  ];
  bool ok = run_program(command, to[0], from[1], nil) != 0;
  close(to[0]);
  close(from[1]);
  gTo = to[1];
  gFrom = from[0];
  if (!ok) {
    gState = "helper didn't start";
    stop_helper();
    return false;
  }
  gState = "helper ran";
  stop_helper_when_idle();
  return true;
}

// Sends one line. A helper that died in the meantime is replaced once.
static bool tell(NSString *line) {
  NSData *bytes = [[line stringByAppendingString:@"\n"] dataUsingEncoding:NSUTF8StringEncoding];
  for (int i = 0; i < 2; i++) {
    if (!start_helper()) return false;
    // (SIGPIPE is ignored: see main.m.)
    if (write(gTo, bytes.bytes, bytes.length) == (ssize_t)bytes.length) return true;
    stop_helper();
  }
  return false;
}

static NSString *read_line(void) {
  char line[128];
  size_t n = 0;
  while (n < sizeof line - 1) {
    struct pollfd p = {.fd = gFrom, .events = POLLIN};
    if (poll(&p, 1, 3000) <= 0 || read(gFrom, line + n, 1) != 1) return nil;
    if (line[n] == '\n') break;
    n++;
  }
  line[n] = 0;
  return @(line);
}

typedef enum { PLAYING_UNKNOWN, PLAYING_NOTHING, PLAYING_LIVE, PLAYING_TIMED } Playing;

static Playing ask(double *at, double *length) {
  for (int i = 0; i < 2; i++) {
    if (!tell(@"get")) return PLAYING_UNKNOWN;
    NSString *answer = read_line();
    if (!answer) {
      stop_helper();  // it died or hangs: a fresh one gets one more try
      gState = "helper doesn't answer";
      continue;
    }
    if ([answer isEqual:@"none"]) return PLAYING_NOTHING;
    if ([answer isEqual:@"live"]) return PLAYING_LIVE;
    if (sscanf(answer.UTF8String, "%lf %lf", at, length) != 2 || !(*length > 0)) return PLAYING_UNKNOWN;
    *at = fmin(fmax(*at, 0), *length);
    return PLAYING_TIMED;
  }
  return PLAYING_UNKNOWN;
}

void media_prepare(void) {
  dispatch_async(queue(), ^{ start_helper(); });
}

NSString *media_status(void) { return @(gState); }

// ---------- buttons ----------

void media_press(MediaKey key) {
  dispatch_async(queue(), ^{
    double at, length;
    // With nothing in Now Playing macOS hands these to Apple Music and opens it, which a stray tap
    // should never do.
    if (ask(&at, &length) == PLAYING_NOTHING) return;
    int command = key == KEY_NEXT ? 4 : key == KEY_PREVIOUS ? 5 : 2;
    if (!tell([NSString stringWithFormat:@"cmd %d", command]))
      press_aux(key == KEY_NEXT ? AUX_NEXT : key == KEY_PREVIOUS ? AUX_PREVIOUS : AUX_PLAY, false);
  });
}

// ---------- scrubbing ----------

// One slide. A slide begins by reading where the playhead is and how long the item is; from then on
// the finger moves it: the trackpad's width spans the whole item, ten minutes at most.
static struct {
  bool open;
  Playing playing;
  double at, length;  // when PLAYING_TIMED
  double moved;  // seconds moved so far
  double sent;   // as last sent
  double sent_at;
} gScrub;

static os_unfair_lock gLock = OS_UNFAIR_LOCK_INIT;
static double gTravel;  // trackpad widths not handled yet
static bool gDraining;

static void scrub_open(void) {
  gScrub.at = gScrub.length = gScrub.moved = gScrub.sent = gScrub.sent_at = 0;
  gScrub.playing = ask(&gScrub.at, &gScrub.length);
  gScrub.open = true;
}

// Sends the new place, at most every 60 ms: what comes sooner waits its turn, unless the slide is over.
static void scrub_send(bool over) {
  static bool waiting;
  double d = gScrub.moved - gScrub.sent, early = gScrub.sent_at + 0.06 - now();
  if (fabs(d) < 0.25) return;
  if (early > 0 && !over) {
    if (waiting) return;
    waiting = true;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(early * NSEC_PER_SEC)), queue(), ^{
      waiting = false;
      scrub_send(false);
    });
    return;
  }
  if (gScrub.playing == PLAYING_TIMED) {
    tell([NSString stringWithFormat:@"set %.3f", gScrub.at + gScrub.moved]);
    gScrub.sent = gScrub.moved;
  } else {
    double step = round(d);  // some apps ignore this one
    if (!step) return;
    tell([NSString stringWithFormat:@"skip %.0f", step]);
    gScrub.sent += step;
  }
  gScrub.sent_at = now();
}

static void scrub_drain(void *unused) {
  (void)unused;
  @autoreleasepool {
    if (!gScrub.open) scrub_open();
    os_unfair_lock_lock(&gLock);
    double travel = gTravel;
    gTravel = 0;
    gDraining = false;
    os_unfair_lock_unlock(&gLock);
    if (gScrub.playing == PLAYING_NOTHING) return;
    bool timed = gScrub.playing == PLAYING_TIMED;
    gScrub.moved += travel * (timed ? fmin(gScrub.length, 600) : BLIND_SPAN);
    // Stop at the ends, so dragging back from past one moves at once.
    if (timed) gScrub.moved = fmin(fmax(gScrub.moved, -gScrub.at), gScrub.length - gScrub.at);
    scrub_send(false);
    if (!settings_get().level_hud) return;
    double to = gScrub.at + gScrub.moved;
    hud_show(timed ? (Hud){.kind = HUD_SEEK, .level = (float)(to / gScrub.length), .seconds = to}
                          : (Hud){.kind = HUD_SEEK, .level = -1, .seconds = gScrub.moved});
  }
}

void media_scrub_begin(void) {
  dispatch_async(queue(), ^{
    if (gScrub.open) scrub_send(true);  // the end of the last slide
    scrub_open();
  });
}

void media_scrub(float delta, bool fine) {
  os_unfair_lock_lock(&gLock);
  gTravel += fine ? delta / 4.0 : delta;
  bool start = !gDraining;
  gDraining = true;
  os_unfair_lock_unlock(&gLock);
  if (start) dispatch_async_f(queue(), NULL, scrub_drain);
}
