// Defaults and limits. Saving and loading is in store.m.
#include "settings.h"

Settings settings_defaults(void) {
  return (Settings){
      .enabled = true,
      .top_strip = true,
      .media_strip = true,
      .hold_pointer = true,
      .fine_control = true,
      .level_hud = true,
      .monitors = true,
      .bottom_seek = true,
      // Off until asked for: a swipe on a title bar that moves the window is a surprise otherwise.
      .window_gestures = false,
      .dock_gestures = false,
      .drag_dividers = true,
      .haptic = HAPTIC_MEDIUM,
      .updates = true,
      .area = AREA_WHOLE,
      .left = EDGE_BRIGHTNESS,
      .right = EDGE_VOLUME,
      .look = LOOK_SYSTEM,
      .corner = {[CORNER_TR] = ACT_MUTE},
      .sensitivity = 2.0f,
      .edge_width = 0.12f,
  };
}

static float limit(float v, float lo, float hi, float otherwise) {
  return !(v == v) ? otherwise : v < lo ? lo : v > hi ? hi : v;
}

Settings settings_clamped(Settings s) {
  Settings d = settings_defaults();
  s.sensitivity = limit(s.sensitivity, 0.5f, 3.0f, d.sensitivity);
  s.edge_width = limit(s.edge_width, 0.03f, 0.15f, d.edge_width);
  if ((unsigned)s.haptic > HAPTIC_STRONG) s.haptic = d.haptic;
  if ((unsigned)s.area > AREA_QUARTER) s.area = d.area;
  if ((unsigned)s.look > LOOK_DARK) s.look = d.look;
  if ((unsigned)s.left > EDGE_BRIGHTNESS) s.left = d.left;
  if ((unsigned)s.right > EDGE_BRIGHTNESS) s.right = d.right;
  for (int i = 0; i < CORNER_COUNT; i++)
    if ((unsigned)s.corner[i] >= ACT_COUNT) s.corner[i] = ACT_NONE;
  return s;
}
