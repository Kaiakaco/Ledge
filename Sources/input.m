// Raw trackpad contacts from MultitouchSupport, fed into the gesture engines.
//
// The trackpad calls on_frame only while fingers touch it. Everything else here is a reaction too:
// IOKit says when a trackpad comes or goes, NSWorkspace when the Mac wakes. The engines' clock
// (tick) runs only while a gesture is open.
#import "ledge.h"

#import <IOKit/IOKitLib.h>
#include <os/lock.h>
#include <pthread.h>
#include <stdatomic.h>

// ---------- MultitouchSupport (private; the layout has been the same since 10.6) ----------

typedef const void *MTDeviceRef;  // a CF object
typedef struct {
  float x, y;
} MTPoint;
typedef struct {
  MTPoint position, velocity;
} MTVector;
typedef struct {
  int32_t frame;
  double timestamp;
  int32_t identifier;
  int32_t state;  // 3: finger landing, 4: on the glass
  int32_t finger_id, hand_id;
  MTVector normalized;  // 0..1, origin bottom-left
  float total;
  int32_t unknown1;
  float angle, major_axis, minor_axis;
  MTVector absolute;
  int32_t unknown2, unknown3;
  float density;
} MTTouch;
_Static_assert(sizeof(MTTouch) == 96, "MultitouchSupport's touch record is 96 bytes");

typedef int (*MTFrameCallback)(MTDeviceRef, const MTTouch *, int count, double timestamp, int frame);

static struct {
  CFArrayRef (*create_list)(void);
  void (*on_frames)(MTDeviceRef, MTFrameCallback);
  void (*off_frames)(MTDeviceRef, MTFrameCallback);
  int (*start)(MTDeviceRef, int);
  int (*stop)(MTDeviceRef);
  bool (*is_running)(MTDeviceRef);          // the rest may be missing
  int (*device_id)(MTDeviceRef, uint64_t *);
  int (*family_id)(MTDeviceRef, int *);
} mt;

static bool load_multitouch(void) {
  const char *lib = "/System/Library/PrivateFrameworks/MultitouchSupport.framework/MultitouchSupport";
  mt.create_list = system_symbol(lib, "MTDeviceCreateList");
  mt.on_frames = system_symbol(lib, "MTRegisterContactFrameCallback");
  mt.off_frames = system_symbol(lib, "MTUnregisterContactFrameCallback");
  mt.start = system_symbol(lib, "MTDeviceStart");
  mt.stop = system_symbol(lib, "MTDeviceStop");
  mt.is_running = system_symbol(lib, "MTDeviceIsRunning");
  mt.device_id = system_symbol(lib, "MTDeviceGetDeviceID");
  mt.family_id = system_symbol(lib, "MTDeviceGetFamilyID");
  return mt.create_list && mt.on_frames && mt.off_frames && mt.start && mt.stop;
}

// ---------- gestures ----------

static pthread_mutex_t gEdges = PTHREAD_MUTEX_INITIALIZER;  // the engines, and the order of effects
static Engine gPad, gMouse;
static pthread_mutex_t gTwoFingers = PTHREAD_MUTEX_INITIALIZER;
static WindowGesture gWindow;
static atomic_bool gTickDue;
static atomic_ulong gFrames;
static dispatch_queue_t gQueue;  // ticks, and everything that registers devices

static Mods modifiers(void) {
  CGEventFlags f = CGEventSourceFlagsState(kCGEventSourceStateCombinedSessionState);
  return (Mods){
      .fn_or_option = f & (kCGEventFlagMaskSecondaryFn | kCGEventFlagMaskAlternate),
      .shift_option = (f & kCGEventFlagMaskShift) && (f & kCGEventFlagMaskAlternate),
  };
}

// The Magic Mouse is a small surface: wide sides, no corners, no top or bottom strip.
static void for_mouse(Settings *s) {
  s->edge_width = fmaxf(s->edge_width, 0.2f);
  s->media_strip = s->top_strip = false;
  for (int i = 0; i < CORNER_COUNT; i++) s->corner[i] = ACT_NONE;
}

static void carry_out(const Effect *fx, int n, const Settings *s, uint64_t device) {
  for (int i = 0; i < n; i++) {
    const Effect *f = &fx[i];
    switch (f->kind) {
      case FX_STEP:
        pointer_hide();
        levels_step(f->control, f->steps, f->fine);
        break;
      case FX_KEY:
        if (f->key == KEY_MUTE) {
          press_aux(AUX_MUTE, false);
        } else {
          media_press(f->key);
          ui_media(f->key);
        }
        break;
      case FX_HAPTIC: haptic_play(device, s->haptic); break;
      case FX_HAPTIC_DOUBLE:
        haptic_play(device, HAPTIC_STRONG);
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 70 * NSEC_PER_MSEC), gQueue, ^{
          haptic_play(device, HAPTIC_STRONG);
        });
        break;
      case FX_HOLD: pointer_hold(f->on); break;
      case FX_SWALLOW_CLICKS: clicks_swallow(0.35); break;
      case FX_EDGE: ui_edge(f->control, f->value); break;
      case FX_EDGE_END: ui_edge_end(); break;
      case FX_ACTION: action_run(f->action); break;
      case FX_CORNER_FIRED: ui_corner(f->corner); break;
      case FX_SCRUB_START: media_scrub_begin(); break;
      case FX_SCRUB:
        pointer_hide();
        media_scrub(f->value, f->fine);
        break;
      case FX_MEDIA_TAP:
        // A real click while that finger was down (a thumb pressing the trackpad's bottom edge)
        // was a click, not a tap on the player's buttons.
        if (clicked_within(f->held + 0.05)) break;
        media_press(f->key);
        ui_media(f->key);
        break;
    }
  }
}

static void carry_out_window(const WinEffect *fx, int n, const Settings *s, uint64_t device) {
  for (int i = 0; i < n; i++) {
    switch (fx[i].kind) {
      case WX_HOLD:
      case WX_LIFTED:
      case WX_RELEASE: scroll_hold(fx[i].kind); break;
      case WX_PREVIEW:
        // A light tick each time the preview shows or changes, none when it hides.
        if (fx[i].dir != DIR_NONE) haptic_play(device, MIN(s->haptic, HAPTIC_LIGHT));
        windows_preview(fx[i].dir);
        break;
      case WX_SWIPE:
        haptic_play(device, s->haptic);
        windows_swipe(fx[i].dir);
        break;
    }
  }
}

static bool edges_busy(void) { return engine_busy(&gPad) || engine_busy(&gMouse); }

static void tick(void *unused);

static void tick_soon(void) {
  if (!atomic_exchange(&gTickDue, true))
    dispatch_after_f(dispatch_time(DISPATCH_TIME_NOW, 50 * NSEC_PER_MSEC), gQueue, NULL, tick);
}

// Runs every 50 ms, but only until no gesture is open.
static void tick(void *unused) {
  (void)unused;
  atomic_store(&gTickDue, false);
  Settings s = settings_get();
  Effect fx[ENGINE_MAX_FX];
  WinEffect wx[WINDOW_MAX_FX];
  pthread_mutex_lock(&gEdges);
  carry_out(fx, engine_tick(&gPad, now(), &s, fx), &s, 0);
  Settings m = s;
  for_mouse(&m);
  carry_out(fx, engine_tick(&gMouse, now(), &m, fx), &m, 0);
  bool busy = edges_busy();
  output_gesture_open(busy);
  pthread_mutex_unlock(&gEdges);
  pthread_mutex_lock(&gTwoFingers);
  carry_out_window(wx, wg_tick(&gWindow, now(), wx), &s, 0);
  busy |= wg_busy(&gWindow);
  pthread_mutex_unlock(&gTwoFingers);
  if (busy) tick_soon();
}

void input_let_go(void) {
  Settings s = settings_get();
  Effect fx[ENGINE_MAX_FX];
  WinEffect wx[WINDOW_MAX_FX];
  pthread_mutex_lock(&gEdges);
  carry_out(fx, engine_reset(&gPad, fx), &s, 0);
  carry_out(fx, engine_reset(&gMouse, fx), &s, 0);
  output_gesture_open(false);
  pthread_mutex_unlock(&gEdges);
  pthread_mutex_lock(&gTwoFingers);
  carry_out_window(wx, wg_reset(&gWindow, wx), &s, 0);
  pthread_mutex_unlock(&gTwoFingers);
}

// ---------- devices ----------

typedef struct {
  MTDeviceRef ref;
  uint64_t id;
  bool mouse;
} Device;
enum { MAX_DEVICES = 8 };
static os_unfair_lock gDeviceLock = OS_UNFAIR_LOCK_INIT;
static Device gDevices[MAX_DEVICES];
static int gDeviceCount;

static int on_frame(MTDeviceRef ref, const MTTouch *touches, int count, double timestamp, int frame) {
  (void)timestamp;
  (void)frame;
  Device d = {0};
  os_unfair_lock_lock(&gDeviceLock);
  for (int i = 0; i < gDeviceCount; i++)
    if (gDevices[i].ref == ref) d = gDevices[i];
  os_unfair_lock_unlock(&gDeviceLock);
  if (!d.ref) return 0;  // let go of a moment ago

  Settings s = settings_get();
  if (d.mouse) {
    if (!s.magic_mouse) return 0;
    for_mouse(&s);
  }
  Contact c[16];
  int n = 0;
  for (int i = 0; touches && i < count && n < 16; i++) {
    const MTTouch *t = &touches[i];
    MTPoint p = t->normalized.position;
    bool sane = p.x > -0.5f && p.x < 1.5f && p.y > -0.5f && p.y < 1.5f;  // also false for NaN
    if ((t->state == 3 || t->state == 4) && sane) c[n++] = (Contact){t->identifier, p.x, p.y};
  }
  double t = now();
  atomic_fetch_add_explicit(&gFrames, 1, memory_order_relaxed);

  Effect fx[ENGINE_MAX_FX];
  Engine *e = d.mouse ? &gMouse : &gPad;
  pthread_mutex_lock(&gEdges);
  EngineState was = e->state;
  Mods mods = engine_wants_mods(e, t, &s) ? modifiers() : (Mods){0};
  int k = engine_frame(e, c, n, t, mods, &s, fx);
  if (k) carry_out(fx, k, &s, d.id);
  if (e->state == ST_CANDIDATE && was != ST_CANDIDATE && e->zone == ZONE_BOTTOM) media_prepare();
  bool busy = edges_busy();
  output_gesture_open(busy);
  pthread_mutex_unlock(&gEdges);

  if (!d.mouse) {
    WinEffect wx[WINDOW_MAX_FX];
    pthread_mutex_lock(&gTwoFingers);
    k = wg_frame(&gWindow, c, n, t, &s, windows_under_pointer, NULL, wx);
    if (k) carry_out_window(wx, k, &s, d.id);
    busy |= wg_busy(&gWindow);
    pthread_mutex_unlock(&gTwoFingers);
  }
  if (busy) tick_soon();
  return 0;
}

// Drops every registration and registers what is connected now, once each. Only on gQueue.
static void attach(void) {
  // Taken out of the list first: on_frame needs that lock, and stopping a device can wait for it.
  Device old[MAX_DEVICES];
  os_unfair_lock_lock(&gDeviceLock);
  int olds = gDeviceCount;
  memcpy(old, gDevices, sizeof old);
  gDeviceCount = 0;
  os_unfair_lock_unlock(&gDeviceLock);
  for (int i = 0; i < olds; i++) {
    mt.off_frames(old[i].ref, on_frame);
    mt.stop(old[i].ref);
    CFRelease(old[i].ref);
  }
  input_let_go();
  haptic_forget();

  Device fresh[MAX_DEVICES];
  int n = 0;
  CFArrayRef list = mt.create_list();
  for (CFIndex i = 0; list && i < CFArrayGetCount(list) && n < MAX_DEVICES; i++) {
    MTDeviceRef ref = CFArrayGetValueAtIndex(list, i);
    if (!ref) continue;
    Device d = {.ref = CFRetain(ref)};
    int family = 0;
    if (mt.device_id) mt.device_id(ref, &d.id);
    if (mt.family_id) mt.family_id(ref, &family);
    d.mouse = family == 112 || family == 113;  // Magic Mouse; everything else here is a trackpad
    fresh[n++] = d;
  }
  if (list) CFRelease(list);
  // Listed before they start, so on_frame knows them from the first frame.
  os_unfair_lock_lock(&gDeviceLock);
  memcpy(gDevices, fresh, sizeof(Device) * (size_t)n);
  gDeviceCount = n;
  os_unfair_lock_unlock(&gDeviceLock);
  for (int i = 0; i < n; i++) {
    mt.on_frames(fresh[i].ref, on_frame);
    int err = mt.start(fresh[i].ref, 0);
    if (err) NSLog(@"a trackpad didn't start (%#x)", err);
  }
  NSLog(@"listening to %d trackpad%s", n, n == 1 ? "" : "s");
}

// Looks without touching anything: registers again only if a device came, went or stopped.
static void look_again(void) {
  os_unfair_lock_lock(&gDeviceLock);
  int n = gDeviceCount;
  uint64_t known = 0, found = 0;
  bool stopped = false;
  for (int i = 0; i < n; i++) {
    known += gDevices[i].id;
    if (mt.is_running && !mt.is_running(gDevices[i].ref)) stopped = true;
  }
  os_unfair_lock_unlock(&gDeviceLock);
  CFArrayRef list = mt.create_list();
  CFIndex count = list ? CFArrayGetCount(list) : 0;
  for (CFIndex i = 0; i < count; i++) {
    uint64_t id = 0;
    if (mt.device_id) mt.device_id(CFArrayGetValueAtIndex(list, i), &id);
    found += id;
  }
  if (list) CFRelease(list);
  if (stopped || count != n || found != known) attach();
}

static atomic_int gAttachWave;

// Registers again after `delay` seconds; asking again in the meantime starts the wait over.
static void attach_in(double delay) {
  int wave = atomic_fetch_add(&gAttachWave, 1) + 1;
  dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(delay * NSEC_PER_SEC)), gQueue, ^{
    if (atomic_load(&gAttachWave) == wave) attach();
  });
}

static void look_again_in(double delay) {
  dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(delay * NSEC_PER_SEC)), gQueue, ^{ look_again(); });
}

void input_recheck(void) {
  if (gQueue) look_again_in(0);
}

// After sleep a trackpad can look fine and deliver nothing, so it is always registered again. It
// needs a moment to come back; if it takes longer, the later looks catch it.
static void woke(void) {
  attach_in(1);
  look_again_in(5);
  look_again_in(20);
}

static void devices_changed(void *context, io_iterator_t iterator) {
  // IOKit only reports the next change once this one has been read to the end.
  for (io_object_t o; (o = IOIteratorNext(iterator));) IOObjectRelease(o);
  if (context) attach_in(0.5);
}

static void watch_devices(void) {
  IONotificationPortRef port = IONotificationPortCreate(MACH_PORT_NULL);
  if (!port) return;
  CFRunLoopAddSource(CFRunLoopGetMain(), IONotificationPortGetRunLoopSource(port), kCFRunLoopCommonModes);
  const char *const EVENTS[] = {kIOFirstMatchNotification, kIOTerminatedNotification};
  for (int i = 0; i < 2; i++) {
    io_iterator_t iterator = 0;
    kern_return_t err = IOServiceAddMatchingNotification(port, EVENTS[i], IOServiceMatching("AppleMultitouchDevice"),
                                                         devices_changed, port, &iterator);
    if (!err) devices_changed(NULL, iterator);  // the ones already here
  }
}

void input_start(void) {
  engine_init(&gPad);
  engine_init(&gMouse);
  gQueue = dispatch_queue_create("ledge.input", dispatch_queue_attr_make_with_qos_class(
                                                    DISPATCH_QUEUE_SERIAL, QOS_CLASS_USER_INTERACTIVE, 0));
  if (!load_multitouch()) {
    NSLog(@"this macOS has no MultitouchSupport: the trackpad can't be read");
    return;
  }
  dispatch_async(gQueue, ^{ attach(); });
  watch_devices();

  NSNotificationCenter *center = NSWorkspace.sharedWorkspace.notificationCenter;
  NSOperationQueue *main = NSOperationQueue.mainQueue;
  [center addObserverForName:NSWorkspaceWillSleepNotification object:nil queue:main usingBlock:^(NSNotification *n) {
    (void)n;
    input_let_go();
  }];
  for (NSNotificationName name in @[
         NSWorkspaceDidWakeNotification, NSWorkspaceScreensDidWakeNotification,
         NSWorkspaceSessionDidBecomeActiveNotification
       ]) {
    [center addObserverForName:name object:nil queue:main usingBlock:^(NSNotification *n) {
      (void)n;
      woke();
    }];
  }
  // A safety net for a trackpad that stops without a word: one look a minute, whenever the Mac is
  // awake anyway.
  static dispatch_source_t net;
  net = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, 0, gQueue);
  dispatch_source_set_timer(net, dispatch_time(DISPATCH_TIME_NOW, 60 * NSEC_PER_SEC), 60 * NSEC_PER_SEC,
                            30 * NSEC_PER_SEC);
  dispatch_source_set_event_handler(net, ^{ look_again(); });
  dispatch_resume(net);
}

NSString *input_status(void) {
  os_unfair_lock_lock(&gDeviceLock);
  int pads = 0, mice = 0, running = 0;
  for (int i = 0; i < gDeviceCount; i++) {
    if (gDevices[i].mouse) {
      mice++;
    } else {
      pads++;
    }
    if (mt.is_running && mt.is_running(gDevices[i].ref)) running++;
  }
  os_unfair_lock_unlock(&gDeviceLock);
  return [NSString stringWithFormat:@"%d trackpad, %d mouse, %d running, %lu frames%@", pads, mice, running,
                                    atomic_load(&gFrames), mt.create_list ? @"" : @", MultitouchSupport missing"];
}
