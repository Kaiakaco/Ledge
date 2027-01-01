// Volume, display brightness and the keyboard light.
//
// They are set directly, so the display can show the exact percentage. Whatever can't be set that
// way gets the keyboard's own key instead, and with it macOS's display.
#import "ledge.h"

#import <CoreAudio/CoreAudio.h>
#include <os/lock.h>

typedef enum {
  ROUTE_SET,        // set; show `hud`
  ROUTE_ELSEWHERE,  // BetterDisplay does it, and reports the new level
  ROUTE_KEY,        // not ours to set: press the key
} Route;

static const char *const AUDIO_TOOLBOX = "/System/Library/Frameworks/AudioToolbox.framework/AudioToolbox";
static const char *const DISPLAY_SERVICES =
    "/System/Library/PrivateFrameworks/DisplayServices.framework/DisplayServices";
static const char *const CORE_BRIGHTNESS = "/System/Library/PrivateFrameworks/CoreBrightness.framework/CoreBrightness";

float level_after(float level, int steps, bool fine) {
  float n = fine ? 64.0f : 16.0f;
  float at = roundf(fminf(fmaxf(level, 0.0f), 1.0f) * n) + (float)steps;
  return fminf(fmaxf(at / n, 0.0f), 1.0f);
}

// ---------- volume ----------

// The volume slider's value. Its selector lives in AudioToolbox, and the plain CoreAudio calls
// answer to it as well on current systems.
enum { VIRTUAL_MAIN_VOLUME = 'vmvc' };
typedef OSStatus (*GetData)(AudioObjectID, const AudioObjectPropertyAddress *, UInt32, const void *, UInt32 *, void *);
typedef OSStatus (*SetData)(AudioObjectID, const AudioObjectPropertyAddress *, UInt32, const void *, UInt32, const void *);

static AudioObjectPropertyAddress output_property(AudioObjectPropertySelector selector) {
  return (AudioObjectPropertyAddress){selector, kAudioObjectPropertyScopeOutput, kAudioObjectPropertyElementMain};
}

static AudioObjectPropertyAddress global_property(AudioObjectPropertySelector selector) {
  return (AudioObjectPropertyAddress){selector, kAudioObjectPropertyScopeGlobal, kAudioObjectPropertyElementMain};
}

static AudioObjectID output_device(void) {
  AudioObjectPropertyAddress a = global_property(kAudioHardwarePropertyDefaultOutputDevice);
  AudioObjectID id = 0;
  UInt32 size = sizeof id;
  return AudioObjectGetPropertyData(kAudioObjectSystemObject, &a, 0, NULL, &size, &id) ? 0 : id;
}

static bool read_volume(AudioObjectID device, float *v) {
  static GetData get;
  static dispatch_once_t once;
  dispatch_once(&once, ^{
    get = system_symbol(AUDIO_TOOLBOX, "AudioHardwareServiceGetPropertyData");
    if (!get) get = AudioObjectGetPropertyData;
  });
  AudioObjectPropertyAddress a = output_property(VIRTUAL_MAIN_VOLUME);
  Float32 value = 0;
  UInt32 size = sizeof value;
  if (!device || get(device, &a, 0, NULL, &size, &value)) return false;
  *v = fminf(fmaxf(value, 0), 1);
  return true;
}

static bool write_volume(AudioObjectID device, Float32 v) {
  static SetData set;
  static dispatch_once_t once;
  dispatch_once(&once, ^{
    set = system_symbol(AUDIO_TOOLBOX, "AudioHardwareServiceSetPropertyData");
    if (!set) set = AudioObjectSetPropertyData;
  });
  AudioObjectPropertyAddress a = output_property(VIRTUAL_MAIN_VOLUME);
  return !set(device, &a, 0, NULL, sizeof v, &v);
}

static bool read_mute(AudioObjectID device) {
  AudioObjectPropertyAddress a = output_property(kAudioDevicePropertyMute);
  UInt32 muted = 0, size = sizeof muted;
  if (!device || !AudioObjectHasProperty(device, &a)) return false;
  return !AudioObjectGetPropertyData(device, &a, 0, NULL, &size, &muted) && muted;
}

static void write_mute(AudioObjectID device, bool mute) {
  AudioObjectPropertyAddress a = output_property(kAudioDevicePropertyMute);
  UInt32 value = mute;
  AudioObjectSetPropertyData(device, &a, 0, NULL, sizeof value, &value);
}

// The output is a display's own speakers.
static bool on_display(AudioObjectID device) {
  AudioObjectPropertyAddress a = global_property(kAudioDevicePropertyTransportType);
  UInt32 type = 0, size = sizeof type;
  if (AudioObjectGetPropertyData(device, &a, 0, NULL, &size, &type)) return false;
  return type == kAudioDeviceTransportTypeDisplayPort || type == kAudioDeviceTransportTypeHDMI;
}

static NSString *device_name(AudioObjectID device) {
  AudioObjectPropertyAddress a = global_property(kAudioObjectPropertyName);
  CFStringRef name = NULL;
  UInt32 size = sizeof name;
  if (AudioObjectGetPropertyData(device, &a, 0, NULL, &size, &name) || !name) return nil;
  return CFBridgingRelease(name);
}

static Route step_volume(int steps, bool fine, bool direct, Hud *hud) {
  AudioObjectID device = output_device();
  if (!device) return ROUTE_KEY;
  // BetterDisplay keeps a monitor's speaker volume itself. Setting the Mac's own volume for that
  // device as well would make two levels.
  if (on_display(device) && betterdisplay_running()) {
    betterdisplay_volume(device_name(device), steps, fine);
    return ROUTE_ELSEWHERE;
  }
  float level;
  if (!direct || !read_volume(device, &level)) return ROUTE_KEY;
  level = level_after(level, steps, fine);
  if (!write_volume(device, level)) return ROUTE_KEY;  // e.g. digital output with a fixed level
  bool mute = level <= 0;
  if (mute != read_mute(device)) write_mute(device, mute);  // like the keys: turning it up unmutes
  *hud = (Hud){.kind = HUD_VOLUME, .level = level, .muted = mute};
  return ROUTE_SET;
}

// ---------- display brightness ----------

static int (*ds_get)(CGDirectDisplayID, float *);
static int (*ds_set)(CGDirectDisplayID, float);
static bool (*ds_can)(CGDirectDisplayID);

static void load_display_services(void) {
  static dispatch_once_t once;
  dispatch_once(&once, ^{
    ds_get = system_symbol(DISPLAY_SERVICES, "DisplayServicesGetBrightness");
    ds_set = system_symbol(DISPLAY_SERVICES, "DisplayServicesSetBrightness");
    ds_can = system_symbol(DISPLAY_SERVICES, "DisplayServicesCanChangeBrightness");
  });
}

static CGDirectDisplayID builtin_display(void) {
  CGDirectDisplayID ids[16];
  uint32_t n = 0;
  if (CGGetOnlineDisplayList(16, ids, &n)) return 0;
  for (uint32_t i = 0; i < n; i++)
    if (CGDisplayIsBuiltin(ids[i])) return ids[i];
  return 0;
}

static CGDirectDisplayID display_under_pointer(void) {
  CGEventRef e = CGEventCreate(NULL);
  if (!e) return 0;
  CGPoint p = CGEventGetLocation(e);
  CFRelease(e);
  CGDirectDisplayID id = 0;
  uint32_t n = 0;
  return CGGetDisplaysWithPoint(p, 1, &id, &n) || !n ? 0 : id;
}

static bool step_display(CGDirectDisplayID display, int steps, bool fine, Hud *hud) {
  float level = 0;
  if (!display || !ds_get || !ds_set || ds_get(display, &level)) return false;
  level = level_after(level, steps, fine);
  if (ds_set(display, level)) return false;
  *hud = (Hud){.kind = HUD_BRIGHTNESS, .level = level};
  return true;
}

// The screen the pointer is on: the built-in one or an Apple display directly, another monitor over
// DDC/CI, or else the key, for a monitor app to handle.
static Route step_brightness(int steps, bool fine, const Settings *s, Hud *hud) {
  load_display_services();
  CGDirectDisplayID under = display_under_pointer();
  if (under && !CGDisplayIsBuiltin(under) && !(ds_can && ds_can(under))) {
    if (betterdisplay_running()) {
      betterdisplay_brightness(under, steps, fine);
      return ROUTE_ELSEWHERE;
    }
    // MonitorControl keeps a level of its own too: let it have the key, or the two drift apart.
    if (s->monitors && !app_running(@"me.guillaumeb.MonitorControl") && ddc_step(under, steps, fine, &hud->level)) {
      hud->kind = HUD_MONITOR;
      return ROUTE_SET;
    }
    return ROUTE_KEY;
  }
  if (!s->level_hud) return ROUTE_KEY;
  return step_display(under, steps, fine, hud) || step_display(builtin_display(), steps, fine, hud) ? ROUTE_SET : ROUTE_KEY;
}

// ---------- keyboard light ----------

// CoreBrightness's client, the one behind Control Center's slider.
@protocol LedgeKeyboardBrightness
- (NSArray<NSNumber *> *)copyKeyboardBacklightIDs;
- (float)brightnessForKeyboard:(uint64_t)keyboard;
- (BOOL)setBrightness:(float)brightness forKeyboard:(uint64_t)keyboard;
@end

static bool step_keylight(int steps, bool fine, Hud *hud) {
  static id<LedgeKeyboardBrightness> client;
  static uint64_t keyboard;
  static dispatch_once_t once;
  @try {
    dispatch_once(&once, ^{
      if (!system_symbol(CORE_BRIGHTNESS, NULL)) return;
      id c = [NSClassFromString(@"KeyboardBrightnessClient") new];
      if (![c respondsToSelector:@selector(copyKeyboardBacklightIDs)] ||
          ![c respondsToSelector:@selector(brightnessForKeyboard:)] ||
          ![c respondsToSelector:@selector(setBrightness:forKeyboard:)])
        return;
      NSNumber *first = [c copyKeyboardBacklightIDs].firstObject;
      if (!first) return;  // no backlit keyboard
      keyboard = first.unsignedLongLongValue;
      client = c;
    });
    if (!client) return false;
    float level = level_after([client brightnessForKeyboard:keyboard], steps, fine);
    if (![client setBrightness:level forKeyboard:keyboard]) return false;
    *hud = (Hud){.kind = HUD_KEYLIGHT, .level = level};
    return true;
  } @catch (NSException *e) {
    NSLog(@"keyboard light: %@", e.reason);
    return false;
  }
}

// ---------- steps ----------

static dispatch_queue_t gQueue;
static os_unfair_lock gLock = OS_UNFAIR_LOCK_INIT;
static int gPending[CTL_MEDIA][2];  // per control: whole steps, quarter steps
static bool gDraining;
static const char *gRoute[CTL_MEDIA];  // what happened last, for diagnostics

static void press_keys(EdgeControl control, int steps, bool fine) {
  static const AuxKey KEYS[CTL_MEDIA][2] = {
      [CTL_BRIGHTNESS] = {AUX_BRIGHTNESS_DOWN, AUX_BRIGHTNESS_UP},
      [CTL_VOLUME] = {AUX_VOLUME_DOWN, AUX_VOLUME_UP},
      [CTL_KEYLIGHT] = {AUX_KEYLIGHT_DOWN, AUX_KEYLIGHT_UP},
  };
  for (int i = abs(steps); i > 0; i--) press_aux(KEYS[control][steps > 0], fine);
}

static void step(EdgeControl control, int steps, bool fine, const Settings *s) {
  Hud hud = {0};
  Route r = ROUTE_KEY;
  if (control == CTL_VOLUME) {
    r = step_volume(steps, fine, s->level_hud, &hud);
  } else if (control == CTL_BRIGHTNESS) {
    r = step_brightness(steps, fine, s, &hud);
  } else if (s->level_hud && step_keylight(steps, fine, &hud)) {
    r = ROUTE_SET;
  }
  if (r == ROUTE_SET) hud_show(hud);
  if (r == ROUTE_KEY) press_keys(control, steps, fine);
  gRoute[control] = r == ROUTE_SET ? "set directly" : r == ROUTE_ELSEWHERE ? "sent to BetterDisplay" : "pressed the key";
}

// A fast slide makes many steps a second; whatever piled up while the last one was being set is
// done in one go.
static void drain(void *unused) {
  (void)unused;
  @autoreleasepool {
    Settings s = settings_get();
    for (;;) {
      int todo[CTL_MEDIA][2];
      os_unfair_lock_lock(&gLock);
      memcpy(todo, gPending, sizeof todo);
      memset(gPending, 0, sizeof gPending);
      bool any = false;
      for (int i = 0; i < CTL_MEDIA; i++) any |= todo[i][0] || todo[i][1];
      if (!any) gDraining = false;
      os_unfair_lock_unlock(&gLock);
      if (!any) break;
      for (int i = 0; i < CTL_MEDIA; i++)
        for (int fine = 0; fine < 2; fine++)
          if (todo[i][fine]) step((EdgeControl)i, todo[i][fine], fine, &s);
    }
  }
  ui_levels_changed();
}

void levels_step(EdgeControl control, int steps, bool fine) {
  static dispatch_once_t once;
  dispatch_once(&once, ^{
    gQueue = dispatch_queue_create("ledge.levels", dispatch_queue_attr_make_with_qos_class(
                                                       DISPATCH_QUEUE_SERIAL, QOS_CLASS_USER_INTERACTIVE, 0));
  });
  if (control == CTL_MEDIA) return;
  os_unfair_lock_lock(&gLock);
  gPending[control][fine] += steps;
  bool start = !gDraining;
  gDraining = true;
  os_unfair_lock_unlock(&gLock);
  if (start) dispatch_async_f(gQueue, NULL, drain);
}

Levels levels_read(void) {
  load_display_services();
  Levels l = {-1, -1, false};
  AudioObjectID device = output_device();
  read_volume(device, &l.volume);
  l.muted = read_mute(device);
  CGDirectDisplayID display = builtin_display();
  if (!display) display = CGMainDisplayID();
  float b = 0;
  if (ds_get && !ds_get(display, &b)) l.brightness = fminf(fmaxf(b, 0), 1);
  return l;
}

NSString *levels_status(void) {
  const char *none = "not used yet";
  return [NSString stringWithFormat:@"volume %s, brightness %s, key light %s", gRoute[CTL_VOLUME] ?: none,
                                    gRoute[CTL_BRIGHTNESS] ?: none, gRoute[CTL_KEYLIGHT] ?: none];
}
