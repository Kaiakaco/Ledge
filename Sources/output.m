// Everything Ledge does to the pointer, clicks, scrolling and keys, and the trackpad's haptics.
//
// The event tap sees mouse, scroll and click events only. It is switched on when a finger lands on
// an edge (or two on a window's title bar) and off again right after, so the rest of the time no
// event on this Mac passes through Ledge. It never sees the keyboard.
#import "ledge.h"

#include <os/lock.h>
#include <pthread.h>

// ---------- the event tap ----------

// Rotate, begin/end gesture, gesture, magnify, swipe, smart magnify: no public CGEventType names.
#define GESTURE_EVENTS (1ull << 18 | 1ull << 19 | 1ull << 20 | 1ull << 29 | 1ull << 30 | 1ull << 31 | 1ull << 32)

static os_unfair_lock gLock = OS_UNFAIR_LOCK_INIT;  // guards g; never held while calling the system
static struct {
  bool open;    // a gesture is under way
  bool frozen;  // the pointer is held at `at`
  bool hidden;
  bool scroll;  // scrolling is held back
  bool dropped_down;
  CGPoint at;
  double momentum_until;  // the scrolling that coasts on after a window gesture is dropped until then
  double swallow_until;   // clicks are dropped until then
  double dropped_at;
  double last_down;
} g;

// Orders the calls that switch the tap. The tap's own thread never takes it, so it can't deadlock.
static pthread_mutex_t gSwitch = PTHREAD_MUTEX_INITIALIZER;
static CFMachPortRef gTap;
static bool gTapOn, gCheckPending;

static double tap_needed_until(double t) {
  if (g.open || g.frozen || g.scroll) return INFINITY;
  double until = fmax(g.momentum_until, g.swallow_until);
  if (g.dropped_down) until = fmax(until, g.dropped_at + 2.0);  // its mouse-up goes too
  return until > t ? until : 0;
}

static void tap_update(void) {
  pthread_mutex_lock(&gSwitch);
  double t = now();
  os_unfair_lock_lock(&gLock);
  double until = tap_needed_until(t);
  os_unfair_lock_unlock(&gLock);
  bool on = until > 0;
  if (gTap && on != gTapOn) {
    CGEventTapEnable(gTap, on);
    gTapOn = on;
  }
  if (on && !isinf(until) && !gCheckPending) {
    gCheckPending = true;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)((until - t + 0.02) * NSEC_PER_SEC)),
                   dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
                     pthread_mutex_lock(&gSwitch);
                     gCheckPending = false;
                     pthread_mutex_unlock(&gSwitch);
                     tap_update();
                   });
  }
  pthread_mutex_unlock(&gSwitch);
}

static CGEventRef tap_event(CGEventTapProxy proxy, CGEventType type, CGEventRef event, void *info) {
  (void)proxy;
  CFMachPortRef tap = *(CFMachPortRef *)info;
  double t = now();
  bool drop = false, warp = false;
  os_unfair_lock_lock(&gLock);
  CGPoint at = g.at;
  switch ((int64_t)type) {
    case kCGEventTapDisabledByTimeout:
    case kCGEventTapDisabledByUserInput: {
      bool needed = tap_needed_until(t) > 0;
      os_unfair_lock_unlock(&gLock);
      if (needed && tap) CGEventTapEnable(tap, true);
      return event;
    }
    case kCGEventMouseMoved:
    case kCGEventLeftMouseDragged: drop = warp = g.frozen; break;
    case kCGEventLeftMouseDown:
    case kCGEventRightMouseDown:
      drop = t < g.swallow_until;
      if (drop) {
        g.dropped_down = true;
        g.dropped_at = t;
      } else {
        g.last_down = t;
      }
      break;
    case kCGEventLeftMouseUp:
    case kCGEventRightMouseUp:
      drop = g.dropped_down;
      g.dropped_down = false;
      break;
    case kCGEventScrollWheel:
      drop = g.scroll ||
             (t < g.momentum_until && CGEventGetIntegerValueField(event, kCGScrollWheelEventMomentumPhase) != 0);
      break;
    default: drop = g.scroll; break;  // pinches and swipes
  }
  os_unfair_lock_unlock(&gLock);
  if (warp) CGWarpMouseCursorPosition(at);
  return drop ? NULL : event;
}

static dispatch_semaphore_t gTapReady;

static void *tap_thread(void *unused) {
  (void)unused;
  pthread_setname_np("ledge.tap");
  CGEventMask mask = CGEventMaskBit(kCGEventLeftMouseDown) | CGEventMaskBit(kCGEventLeftMouseUp) |
                     CGEventMaskBit(kCGEventRightMouseDown) | CGEventMaskBit(kCGEventRightMouseUp) |
                     CGEventMaskBit(kCGEventMouseMoved) | CGEventMaskBit(kCGEventLeftMouseDragged) |
                     CGEventMaskBit(kCGEventScrollWheel) | GESTURE_EVENTS;
  CFMachPortRef tap = NULL;
  tap = CGEventTapCreate(kCGSessionEventTap, kCGHeadInsertEventTap, kCGEventTapOptionDefault, mask, tap_event, &tap);
  CFRunLoopSourceRef source = tap ? CFMachPortCreateRunLoopSource(NULL, tap, 0) : NULL;
  if (source) {
    CFRunLoopAddSource(CFRunLoopGetCurrent(), source, kCFRunLoopCommonModes);
    CFRelease(source);
    CGEventTapEnable(tap, false);
    pthread_mutex_lock(&gSwitch);
    gTap = tap;
    gTapOn = false;
    pthread_mutex_unlock(&gSwitch);
  }
  dispatch_semaphore_signal(gTapReady);
  if (source) CFRunLoopRun();  // until the tap is invalidated
  if (tap) CFRelease(tap);
  return NULL;
}

// Main thread.
bool output_install_tap(void) {
  // Access was granted (again): a tap from before may be dead, so start with a new one.
  pthread_mutex_lock(&gSwitch);
  CFMachPortRef old = gTap;
  gTap = NULL;
  if (old) CFMachPortInvalidate(old);
  pthread_mutex_unlock(&gSwitch);

  // Without this macOS ignores a background app hiding the pointer.
  const char *skylight = "/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight";
  int (*connection)(void) = system_symbol(skylight, "SLSMainConnectionID");
  int (*set)(int, int, CFStringRef, CFTypeRef) = system_symbol(skylight, "SLSSetConnectionProperty");
  if (connection && set) set(connection(), connection(), CFSTR("SetsCursorInBackground"), kCFBooleanTrue);

  if (!gTapReady) gTapReady = dispatch_semaphore_create(0);
  pthread_attr_t attr;
  pthread_attr_init(&attr);
  pthread_attr_setdetachstate(&attr, PTHREAD_CREATE_DETACHED);
  pthread_attr_set_qos_class_np(&attr, QOS_CLASS_USER_INTERACTIVE, 0);
  pthread_t thread;
  int err = pthread_create(&thread, &attr, tap_thread, NULL);
  pthread_attr_destroy(&attr);
  if (err) return false;
  dispatch_semaphore_wait(gTapReady, DISPATCH_TIME_FOREVER);
  pthread_mutex_lock(&gSwitch);
  bool ok = gTap != NULL;
  pthread_mutex_unlock(&gSwitch);
  tap_update();
  return ok;
}

NSString *output_status(void) {
  pthread_mutex_lock(&gSwitch);
  NSString *s = !gTap ? @"missing" : !CFMachPortIsValid(gTap) ? @"invalid" : gTapOn ? @"on" : @"ready";
  pthread_mutex_unlock(&gSwitch);
  return s;
}

void output_gesture_open(bool open) {
  os_unfair_lock_lock(&gLock);
  bool changed = g.open != open;
  g.open = open;
  os_unfair_lock_unlock(&gLock);
  if (changed) tap_update();
}

// ---------- the pointer ----------

void pointer_hold(bool on) {
  CGPoint at = CGPointZero;
  if (on) {
    CGEventRef e = CGEventCreate(NULL);
    if (e) {
      at = CGEventGetLocation(e);
      CFRelease(e);
    }
  }
  os_unfair_lock_lock(&gLock);
  bool changed = g.frozen != on, show = false;
  if (changed) {
    g.frozen = on;
    if (on) g.at = at;
    show = !on && g.hidden;
    if (show) g.hidden = false;
  }
  os_unfair_lock_unlock(&gLock);
  if (!changed) return;
  tap_update();
  CGAssociateMouseAndMouseCursorPosition(!on);
  if (show) CGDisplayShowCursor(CGMainDisplayID());
}

void pointer_hide(void) {
  os_unfair_lock_lock(&gLock);
  bool hide = g.frozen && !g.hidden;
  if (hide) g.hidden = true;
  os_unfair_lock_unlock(&gLock);
  if (hide) CGDisplayHideCursor(CGMainDisplayID());
}

// ---------- clicks and scrolling ----------

void clicks_swallow(double seconds) {
  double until = now() + seconds;
  os_unfair_lock_lock(&gLock);
  g.swallow_until = fmax(g.swallow_until, until);
  os_unfair_lock_unlock(&gLock);
  tap_update();
}

bool clicked_within(double seconds) {
  os_unfair_lock_lock(&gLock);
  bool yes = g.last_down > 0 && now() - g.last_down <= seconds;
  os_unfair_lock_unlock(&gLock);
  return yes;
}

void scroll_hold(WinEffectKind what) {
  os_unfair_lock_lock(&gLock);
  if (what == WX_LIFTED && g.scroll) g.momentum_until = now() + 1.5;
  if (what == WX_RELEASE) g.momentum_until = 0;
  g.scroll = what == WX_HOLD;
  os_unfair_lock_unlock(&gLock);
  tap_update();
}

// ---------- haptics ----------

static const char *const MULTITOUCH = "/System/Library/PrivateFrameworks/MultitouchSupport.framework/MultitouchSupport";

typedef struct {
  uint64_t device;
  CFTypeRef actuator;
} Actuator;
static Actuator gActuators[4];
static int gActuatorCount;
static pthread_mutex_t gActuatorLock = PTHREAD_MUTEX_INITIALIZER;

void haptic_play(uint64_t device, Haptic strength) {
  // The trackpad's built-in waveforms.
  static const int WAVEFORM[] = {[HAPTIC_LIGHT] = 3, [HAPTIC_MEDIUM] = 4, [HAPTIC_STRONG] = 6};
  static CFTypeRef (*create)(uint64_t);
  static int (*open)(CFTypeRef);
  static int (*actuate)(CFTypeRef, int, uint32_t, float, float);
  static dispatch_once_t once;
  dispatch_once(&once, ^{
    create = system_symbol(MULTITOUCH, "MTActuatorCreateFromDeviceID");
    open = system_symbol(MULTITOUCH, "MTActuatorOpen");
    actuate = system_symbol(MULTITOUCH, "MTActuatorActuate");
  });
  if (strength == HAPTIC_OFF || !device || !create || !open || !actuate) return;
  pthread_mutex_lock(&gActuatorLock);
  Actuator *a = NULL;
  for (int i = 0; i < gActuatorCount; i++)
    if (gActuators[i].device == device) a = &gActuators[i];
  if (!a && gActuatorCount < 4) {
    a = &gActuators[gActuatorCount++];
    *a = (Actuator){device, create(device)};  // NULL: a trackpad without Force Touch
    if (a->actuator) open(a->actuator);
  }
  if (a && a->actuator) actuate(a->actuator, WAVEFORM[strength], 0, 0.0f, 2.0f);
  pthread_mutex_unlock(&gActuatorLock);
}

void haptic_forget(void) {
  pthread_mutex_lock(&gActuatorLock);
  for (int i = 0; i < gActuatorCount; i++)
    if (gActuators[i].actuator) CFRelease(gActuators[i].actuator);
  gActuatorCount = 0;
  pthread_mutex_unlock(&gActuatorLock);
}

// ---------- keys ----------

// The same event the keyboard's media keys send. macOS answers with its own display, and
// Shift-Option makes it a quarter step.
void press_aux(AuxKey key, bool fine) {
  @autoreleasepool {
    NSEventModifierFlags mods = fine ? NSEventModifierFlagShift | NSEventModifierFlagOption : 0;
    for (int down = 1; down >= 0; down--) {
      NSInteger state = (down ? 0xA : 0xB) << 8;
      NSEvent *e = [NSEvent otherEventWithType:NSEventTypeSystemDefined
                                      location:NSZeroPoint
                                 modifierFlags:mods | (NSEventModifierFlags)state
                                     timestamp:0
                                  windowNumber:0
                                       context:nil
                                       subtype:8  // NX_SUBTYPE_AUX_CONTROL_BUTTONS
                                         data1:((NSInteger)key << 16) | state
                                         data2:-1];
      if (e.CGEvent) CGEventPost(kCGHIDEventTap, e.CGEvent);
    }
  }
}

void press_key(CGKeyCode code, CGEventFlags flags) {
  for (int down = 1; down >= 0; down--) {
    CGEventRef e = CGEventCreateKeyboardEvent(NULL, code, down);
    if (!e) return;
    CGEventSetFlags(e, flags);
    CGEventPost(kCGHIDEventTap, e);
    CFRelease(e);
  }
}
