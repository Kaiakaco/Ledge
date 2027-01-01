// Edge and corner gestures. Pure C: no macOS calls, no allocation, no clock of its own.
//
// Feed it one frame of trackpad contacts at a time (0..1, origin bottom-left) and carry out the
// effects it returns. While engine_busy() is true also call engine_tick() about every 50 ms: the
// trackpad stops sending frames once every finger is gone, and some decisions (a lost finger, a
// stuck slide) are made on time alone. When it isn't busy, nothing needs to run at all.
#ifndef LEDGE_ENGINE_H
#define LEDGE_ENGINE_H

#include <stdint.h>

#include "settings.h"

typedef struct {
  int32_t id;
  float x, y;
} Contact;

typedef struct {
  bool fn_or_option;
  bool shift_option;
} Mods;

typedef enum { CTL_BRIGHTNESS, CTL_VOLUME, CTL_KEYLIGHT, CTL_MEDIA } EdgeControl;
typedef enum { KEY_MUTE, KEY_PLAY_PAUSE, KEY_NEXT, KEY_PREVIOUS } MediaKey;

typedef enum {
  FX_STEP,            // change `control` by `steps`; `fine`: quarter steps
  FX_KEY,             // press media key `key`
  FX_HAPTIC,          // one tick at the strength in settings
  FX_HAPTIC_DOUBLE,   // two strong pulses: a corner action, felt without looking
  FX_HOLD,            // hold (`on`) or release the pointer
  FX_SWALLOW_CLICKS,  // a gesture tap is not a click: drop clicks for a moment
  FX_EDGE,            // a finger is on `control`'s edge, `value` 0..1 along it
  FX_EDGE_END,        // it left
  FX_ACTION,          // run corner action `action`
  FX_CORNER_FIRED,    // `corner` just ran its action (the panel flashes it)
  FX_SCRUB_START,     // a bottom-edge slide began
  FX_SCRUB,           // the scrubbing finger moved `value` of the trackpad's width
  FX_MEDIA_TAP,       // tap on the bottom edge: `key`, finger down for `held` seconds
} EffectKind;

typedef struct {
  EffectKind kind;
  EdgeControl control;
  MediaKey key;
  CornerAction action;
  Corner corner;
  int steps;
  bool fine;
  bool on;
  float value;
  double held;
} Effect;

// No frame or tick returns more effects than this.
enum { ENGINE_MAX_FX = 16 };

typedef enum { ST_IDLE, ST_CANDIDATE, ST_SLIDING, ST_LOST, ST_SPENT } EngineState;
typedef enum { ZONE_NONE, ZONE_LEFT, ZONE_RIGHT, ZONE_TOP, ZONE_BOTTOM, ZONE_CORNER } EdgeZone;

typedef struct {
  EngineState state;
  EdgeZone zone;       // candidate: where the finger landed; slide: the edge it follows
  int corner;      // candidate: the corner it also landed in, or -1
  bool frozen;     // candidate, spent: the pointer is being held
  bool edge_shown; // the panel was told about an edge and is owed an FX_EDGE_END
  int32_t id;
  float x0, y0;      // candidate: where the finger landed
  float last, acc;   // slide: last position along the edge, travel not yet turned into steps
  double t0;         // candidate: when it landed
  double since;      // lost: when the finger vanished
  double last_frame;
  int tap_corner;    // the last single tap in a corner, waiting for a second one (-1: none)
  double tap_at;
  double bottom_tap;
} Engine;

void engine_init(Engine *e);
int engine_frame(Engine *e, const Contact *c, int n, double now, Mods mods, const Settings *s, Effect *out);
int engine_tick(Engine *e, double now, const Settings *s, Effect *out);
// Lets go of whatever is under way and forgets everything (the device list changed, the Mac slept).
int engine_reset(Engine *e, Effect *out);

bool engine_busy(const Engine *e);
// Whether the next frame could look at the modifier keys; reading them costs a system call.
bool engine_wants_mods(const Engine *e, double now, const Settings *s);
EdgeControl engine_control(EdgeZone side, const Settings *s);

#endif
