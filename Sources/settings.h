// Every setting, as one plain struct that the gesture code can copy cheaply.
#ifndef LEDGE_SETTINGS_H
#define LEDGE_SETTINGS_H

#include <stdbool.h>

typedef enum { HAPTIC_OFF, HAPTIC_LIGHT, HAPTIC_MEDIUM, HAPTIC_STRONG } Haptic;

// How much of the left and right edges, from the bottom up, a slide may start on.
typedef enum { AREA_WHOLE, AREA_THREE_QUARTERS, AREA_HALF, AREA_QUARTER } ActiveArea;

// What sliding along a side edge changes.
typedef enum { EDGE_OFF, EDGE_VOLUME, EDGE_BRIGHTNESS } EdgeUse;

typedef enum { LOOK_SYSTEM, LOOK_LIGHT, LOOK_DARK } Look;

// What a double-tap in a corner does. Stored by number: add new ones at the end.
typedef enum {
  ACT_NONE,
  ACT_MUTE,
  ACT_MUTE_MIC,
  ACT_PLAY_PAUSE,
  ACT_NEXT_TRACK,
  ACT_MISSION_CONTROL,
  ACT_APP_WINDOWS,
  ACT_SHOW_DESKTOP,
  ACT_SPOTLIGHT,
  ACT_SCREENSHOT,
  ACT_LOCK_SCREEN,
  ACT_SLEEP_DISPLAY,
  ACT_SCREENSHOT_AREA,
  ACT_COUNT
} CornerAction;

typedef enum { CORNER_TL, CORNER_TR, CORNER_BL, CORNER_BR, CORNER_COUNT } Corner;

typedef struct {
  bool enabled;
  // Edges
  bool top_strip;         // top edge: keyboard light
  bool media_strip;       // bottom edge: media
  bool require_modifier;  // slides only while Fn or Option is held
  // While sliding
  bool hold_pointer;  // the pointer stays put and hides
  bool fine_control;  // Shift-Option gives quarter steps
  bool precise;       // always quarter steps
  // Levels
  bool level_hud;  // set levels directly and show Ledge's own display with the percentage
  bool monitors;   // external monitor brightness over DDC/CI
  // Media
  bool bottom_seek;      // drag to scrub; off: swipe to skip tracks
  bool reverse_media;    // left goes forward
  bool double_tap_play;  // the middle of the bottom edge needs two taps
  // Windows
  bool window_gestures;
  bool dock_gestures;
  bool drag_dividers;
  bool window_keys;
  // General
  bool magic_mouse;
  bool welcomed;  // has been through the guide
  bool updates;   // look for newer versions
  Haptic haptic;
  ActiveArea area;
  EdgeUse left, right;
  Look look;
  CornerAction corner[CORNER_COUNT];
  float sensitivity;  // 0.5 .. 3.0
  float edge_width;   // 0.03 .. 0.15 of the trackpad's width
} Settings;

Settings settings_defaults(void);
Settings settings_clamped(Settings s);

static inline float area_top(ActiveArea a) {
  return a == AREA_THREE_QUARTERS ? 0.75f : a == AREA_HALF ? 0.5f : a == AREA_QUARTER ? 0.25f : 1.0f;
}

#endif
