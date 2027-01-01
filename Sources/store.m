// Settings on disk (NSUserDefaults) and in memory.
#import "ledge.h"

#include <os/lock.h>
#include <stddef.h>

typedef struct {
  const char *key;
  size_t at;
  char type;  // b: bool, i: an enum, f: float
} Field;

#define FIELD(type, name) {#name, offsetof(Settings, name), type}
static const Field FIELDS[] = {
    FIELD('b', enabled),       FIELD('b', top_strip),       FIELD('b', media_strip),   FIELD('b', welcomed),
    FIELD('b', require_modifier), FIELD('b', hold_pointer), FIELD('b', fine_control),  FIELD('b', precise),
    FIELD('b', level_hud),     FIELD('b', monitors),        FIELD('b', bottom_seek),   FIELD('b', reverse_media),
    FIELD('b', double_tap_play), FIELD('b', window_gestures), FIELD('b', dock_gestures), FIELD('b', drag_dividers),
    FIELD('b', window_keys),   FIELD('b', magic_mouse),     FIELD('i', left),          FIELD('i', right),
    FIELD('i', haptic),        FIELD('i', area),            FIELD('i', look),          FIELD('f', sensitivity),
    FIELD('f', edge_width),    FIELD('b', updates),
    {"corner_top_left", offsetof(Settings, corner) + CORNER_TL * sizeof(CornerAction), 'i'},
    {"corner_top_right", offsetof(Settings, corner) + CORNER_TR * sizeof(CornerAction), 'i'},
    {"corner_bottom_left", offsetof(Settings, corner) + CORNER_BL * sizeof(CornerAction), 'i'},
    {"corner_bottom_right", offsetof(Settings, corner) + CORNER_BR * sizeof(CornerAction), 'i'},
};
_Static_assert(sizeof(Haptic) == 4 && sizeof(CornerAction) == 4, "enums are stored as ints");

static Settings gSettings;
static os_unfair_lock gLock = OS_UNFAIR_LOCK_INIT;

Settings settings_get(void) {
  os_unfair_lock_lock(&gLock);
  Settings s = gSettings;
  os_unfair_lock_unlock(&gLock);
  return s;
}

static void keep(Settings s) {
  os_unfair_lock_lock(&gLock);
  gSettings = s;
  os_unfair_lock_unlock(&gLock);
}

static NSNumber *field_value(const Settings *s, const Field *f) {
  const void *p = (const char *)s + f->at;
  return f->type == 'b' ? @(*(const bool *)p) : f->type == 'i' ? @(*(const int *)p) : @(*(const float *)p);
}

void settings_load(void) {
  Settings s = settings_defaults();
  NSUserDefaults *d = NSUserDefaults.standardUserDefaults;
  if ([d boolForKey:@"swap_sides"]) {  // how version 1.0 said it
    s.left = EDGE_VOLUME;
    s.right = EDGE_BRIGHTNESS;
  }
  for (size_t i = 0; i < sizeof FIELDS / sizeof *FIELDS; i++) {
    const Field *f = &FIELDS[i];
    id v = [d objectForKey:@(f->key)];
    if (![v isKindOfClass:NSNumber.class]) continue;
    void *p = (char *)&s + f->at;
    if (f->type == 'b') {
      *(bool *)p = [v boolValue];
    } else if (f->type == 'i') {
      *(int *)p = [v intValue];
    } else {
      *(float *)p = [v floatValue];
    }
  }
  keep(settings_clamped(s));
}

void settings_set(Settings s) {
  Settings before = settings_get();
  s = settings_clamped(s);
  keep(s);
  NSUserDefaults *d = NSUserDefaults.standardUserDefaults;
  for (size_t i = 0; i < sizeof FIELDS / sizeof *FIELDS; i++) {
    NSNumber *v = field_value(&s, &FIELDS[i]);
    if (![v isEqual:field_value(&before, &FIELDS[i])]) [d setObject:v forKey:@(FIELDS[i].key)];
  }
  app_settings_changed(before, s);
}
