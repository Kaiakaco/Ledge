// Edge and corner gestures. The rules and every threshold come from Brink 1.0.11's engine.rs
// (GPL-3.0, MuhammadaliMS); see engine.h for how to drive it.
#include "engine.h"

#include <math.h>
#include <string.h>

// Travel for one full (1/16) step at 1x sensitivity, as a fraction of the trackpad.
#define BASE_STEP 0.06f
#define SLIDE_START 0.012f
#define SWIPE_DISTANCE 0.16f
#define TAP_MAX_MOVE 0.025f
#define TAP_MAX_TIME 0.28
#define DOUBLE_TAP_GAP 0.40
// Corners reach this far in from the sides, and from the top and bottom.
#define CORNER_X 0.12f
#define CORNER_Y 0.20f
// Trackpads drop a finger for a frame or two mid-slide: wait this long for it to come back...
#define LOST_GRACE 0.18
// ...this close to where it was.
#define REACQUIRE 0.12f
// No frames for this long while a gesture is open: the device went away. Let go.
#define WATCHDOG 0.8
#define LONG_AGO -10.0

typedef struct {
  Effect *fx;
  int n;
} Out;

static Effect *push(Out *o, EffectKind kind) {
  // Can't happen (see ENGINE_MAX_FX); if it ever did, overwriting the last one beats a crash.
  Effect *e = &o->fx[o->n < ENGINE_MAX_FX ? o->n++ : ENGINE_MAX_FX - 1];
  memset(e, 0, sizeof *e);
  e->kind = kind;
  return e;
}

static void hold(Out *o, bool on) { push(o, FX_HOLD)->on = on; }

static void haptic(Out *o, const Settings *s) {
  if (s->haptic != HAPTIC_OFF) push(o, FX_HAPTIC);
}

static float clampf(float v, float lo, float hi) { return v < lo ? lo : v > hi ? hi : v; }

void engine_init(Engine *e) {
  memset(e, 0, sizeof *e);
  e->state = ST_IDLE;
  e->corner = -1;
  e->tap_corner = -1;
  e->bottom_tap = LONG_AGO;
}

EdgeControl engine_control(EdgeZone side, const Settings *s) {
  if (side == ZONE_TOP) return CTL_KEYLIGHT;
  if (side == ZONE_BOTTOM) return CTL_MEDIA;
  return (side == ZONE_RIGHT ? s->right : s->left) == EDGE_VOLUME ? CTL_VOLUME : CTL_BRIGHTNESS;
}

static float along(EdgeZone side, const Contact *c) { return side == ZONE_TOP || side == ZONE_BOTTOM ? c->x : c->y; }

// Height of the top and bottom strips. Capped: a wide side edge must not turn the top and bottom
// into a fifth of the trackpad.
static float strip(const Settings *s) { return clampf(s->edge_width * 0.9f, 0.06f, 0.1f); }

static bool frozen(const Engine *e) {
  switch (e->state) {
    case ST_CANDIDATE:
    case ST_SPENT: return e->frozen;
    case ST_SLIDING:
    case ST_LOST: return true;
    case ST_IDLE: break;
  }
  return false;
}

static void spend(Engine *e, bool keep_frozen) {
  e->state = ST_SPENT;
  e->frozen = keep_frozen;
}

static void show(Engine *e, Out *o, EdgeControl control, float at) {
  e->edge_shown = true;
  Effect *f = push(o, FX_EDGE);
  f->control = control;
  f->value = clampf(at, 0.0f, 1.0f);
}

static void finish(Engine *e, Out *o) {
  if (e->edge_shown) {
    e->edge_shown = false;
    push(o, FX_EDGE_END);
  }
  if (frozen(e)) hold(o, false);
}

static bool near_edge(const Contact *c, EdgeZone side, const Settings *s) {
  float reach = s->edge_width + REACQUIRE;
  switch (side) {
    case ZONE_LEFT: return c->x < reach;
    case ZONE_RIGHT: return c->x > 1.0f - reach;
    case ZONE_TOP: return c->y > 1.0f - strip(s) - REACQUIRE;
    case ZONE_BOTTOM: return c->y < strip(s) + REACQUIRE;
    default: return false;
  }
}

// The corner the finger is in, if that corner has an action; -1 otherwise.
static int corner_at(const Contact *c, const Settings *s) {
  bool left = c->x < CORNER_X, right = c->x > 1.0f - CORNER_X;
  bool bottom = c->y < CORNER_Y, top = c->y > 1.0f - CORNER_Y;
  int k = left && top ? CORNER_TL : right && top ? CORNER_TR : left && bottom ? CORNER_BL : right && bottom ? CORNER_BR : -1;
  return k >= 0 && s->corner[k] != ACT_NONE ? k : -1;
}

static void touch_down(Engine *e, const Contact *c, double now, Mods mods, const Settings *s, Out *o) {
  if (s->require_modifier && !mods.fn_or_option) {
    spend(e, false);
    return;
  }
  float w = s->edge_width;
  EdgeZone side = c->x < w && s->left ? ZONE_LEFT : c->x > 1.0f - w && s->right ? ZONE_RIGHT : ZONE_NONE;
  int corner = corner_at(c, s);
  EdgeZone zone = ZONE_NONE;
  if (corner >= 0) {
    // A corner is also the end of a side edge, so a slide can start there too.
    zone = side != ZONE_NONE && area_top(s->area) >= c->y ? side : ZONE_CORNER;
  } else if (side != ZONE_NONE) {
    if (c->y <= area_top(s->area) + 0.001f) zone = side;
  } else if (s->media_strip && c->y < strip(s)) {
    zone = ZONE_BOTTOM;
  } else if (s->top_strip && c->y > 1.0f - strip(s)) {
    zone = ZONE_TOP;
  }
  if (zone == ZONE_NONE) {
    spend(e, false);
    return;
  }
  bool freeze = s->hold_pointer && zone != ZONE_CORNER;
  if (freeze) hold(o, true);
  e->state = ST_CANDIDATE;
  e->zone = zone;
  e->corner = corner;
  e->id = c->id;
  e->x0 = c->x;
  e->y0 = c->y;
  e->t0 = now;
  e->frozen = freeze;
}

static void begin_slide(Engine *e, float from) {
  e->state = ST_SLIDING;
  e->last = from;
  e->acc = 0.0f;
}

static void slide(Engine *e, const Contact *c, Mods mods, const Settings *s, Out *o) {
  bool fine = s->precise || (s->fine_control && mods.shift_option);
  float step = BASE_STEP / s->sensitivity;
  if (fine) step /= 4.0f;
  float pos = along(e->zone, c);
  e->acc += pos - e->last;
  EdgeControl control = engine_control(e->zone, s);
  int steps = 0;
  if (e->zone == ZONE_BOTTOM) {
    // The playhead follows the finger. A haptic tick per step of travel, like the other edges.
    float delta = pos - e->last;
    if (delta != 0.0f) {
      Effect *f = push(o, FX_SCRUB);
      f->value = s->reverse_media ? -delta : delta;
      f->fine = fine;
    }
    for (; fabsf(e->acc) >= step; steps++) e->acc -= copysignf(1.0f, e->acc) * step;
  } else {
    for (; e->acc >= step; steps++) e->acc -= step;
    for (; e->acc <= -step; steps--) e->acc += step;
    if (steps) {
      Effect *f = push(o, FX_STEP);
      f->control = control;
      f->steps = steps;
      f->fine = fine;
    }
  }
  if (steps) haptic(o, s);
  show(e, o, control, pos);
  e->last = pos;
}

static void corner_tap(Engine *e, int k, double now, const Settings *s, Out *o) {
  push(o, FX_SWALLOW_CLICKS);
  if (e->tap_corner != k || now - e->tap_at > DOUBLE_TAP_GAP) {
    e->tap_corner = k;
    e->tap_at = now;
    return;
  }
  e->tap_corner = -1;
  CornerAction a = s->corner[k];
  if (a == ACT_MUTE || a == ACT_PLAY_PAUSE || a == ACT_NEXT_TRACK) {
    push(o, FX_KEY)->key = a == ACT_MUTE ? KEY_MUTE : a == ACT_PLAY_PAUSE ? KEY_PLAY_PAUSE : KEY_NEXT;
  } else {
    push(o, FX_ACTION)->action = a;
  }
  push(o, FX_CORNER_FIRED)->corner = (Corner)k;
  if (s->haptic != HAPTIC_OFF) push(o, FX_HAPTIC_DOUBLE);
}

// Two taps close together; the second one resets the count.
static bool second_bottom_tap(Engine *e, double now) {
  bool second = now - e->bottom_tap <= DOUBLE_TAP_GAP;
  e->bottom_tap = second ? LONG_AGO : now;
  return second;
}

static void bottom_tap(Engine *e, double now, const Settings *s, Out *o) {
  if (!s->bottom_seek) {
    // Swipe mode: taps do nothing, except an optional double-tap for play/pause.
    if (s->double_tap_play && second_bottom_tap(e, now)) {
      push(o, FX_KEY)->key = KEY_PLAY_PAUSE;
      haptic(o, s);
      push(o, FX_SWALLOW_CLICKS);
    }
    return;
  }
  // Like a player's buttons: previous | play/pause | next.
  MediaKey key = e->x0 < 1.0f / 3.0f ? KEY_PREVIOUS : e->x0 > 2.0f / 3.0f ? KEY_NEXT : KEY_PLAY_PAUSE;
  if (s->reverse_media && key != KEY_PLAY_PAUSE) key = key == KEY_NEXT ? KEY_PREVIOUS : KEY_NEXT;
  bool fire = true;
  if (key == KEY_PLAY_PAUSE && s->double_tap_play) {
    // The middle waits for a second tap, so a stray one (a palm, a resting thumb) does nothing.
    fire = second_bottom_tap(e, now);
  } else {
    e->bottom_tap = LONG_AGO;
  }
  if (fire) {
    Effect *f = push(o, FX_MEDIA_TAP);
    f->key = key;
    f->held = now - e->t0;
    haptic(o, s);
  }
  push(o, FX_SWALLOW_CLICKS);
}

static void lift(Engine *e, double now, const Settings *s, Out *o) {
  if (e->state == ST_CANDIDATE && now - e->t0 <= TAP_MAX_TIME) {
    // The corner's action may have been switched off since the finger landed.
    if (e->corner >= 0) {
      if (s->corner[e->corner] != ACT_NONE) corner_tap(e, e->corner, now, s, o);
    } else if (e->zone == ZONE_BOTTOM) {
      bottom_tap(e, now, s, o);
    }
  }
  if (e->state == ST_SLIDING || e->state == ST_LOST) push(o, FX_SWALLOW_CLICKS);
  finish(e, o);
  e->state = ST_IDLE;
}

static void candidate(Engine *e, const Contact *c, Mods mods, const Settings *s, Out *o) {
  float dx = c->x - e->x0, dy = c->y - e->y0;
  if (e->zone == ZONE_CORNER) {
    if (fmaxf(fabsf(dx), fabsf(dy)) > TAP_MAX_MOVE * 2.0f) spend(e, e->frozen);
    return;
  }
  if (e->zone == ZONE_BOTTOM) {
    show(e, o, CTL_MEDIA, c->x);
    if (fabsf(dy) > 0.10f && fabsf(dy) > fabsf(dx)) {
      if (e->frozen) hold(o, false);
      spend(e, false);
    } else if (s->bottom_seek && fabsf(dx) > SLIDE_START) {
      push(o, FX_SCRUB_START);
      begin_slide(e, e->x0);
      slide(e, c, mods, s, o);
    } else if (!s->bottom_seek && fabsf(dx) >= SWIPE_DISTANCE) {
      push(o, FX_KEY)->key = (dx > 0.0f) != s->reverse_media ? KEY_NEXT : KEY_PREVIOUS;
      haptic(o, s);
      spend(e, e->frozen);
    }
    return;
  }
  // Along the edge is a slide; across it means the user is just moving the pointer from there.
  bool top = e->zone == ZONE_TOP;
  float on = fabsf(top ? dx : dy), off = fabsf(top ? dy : dx);
  if (off > s->edge_width + 0.05f && off > on * 1.5f) {
    if (e->frozen) hold(o, false);
    spend(e, false);
  } else if (on > SLIDE_START) {
    begin_slide(e, top ? e->x0 : e->y0);
    slide(e, c, mods, s, o);
  }
}

// A slide follows its own finger and ignores the rest (a resting thumb, a palm).
static void sliding(Engine *e, const Contact *c, int n, double now, Mods mods, const Settings *s, Out *o) {
  const Contact *own = NULL;
  for (int i = 0; i < n && !own; i++)
    if (c[i].id == e->id) own = &c[i];
  for (int i = 0; i < n && !own; i++)
    if (near_edge(&c[i], e->zone, s) && fabsf(along(e->zone, &c[i]) - e->last) < REACQUIRE) own = &c[i];
  if (own) {
    e->state = ST_SLIDING;
    e->id = own->id;
    slide(e, own, mods, s, o);
  } else if (e->state == ST_SLIDING) {
    e->state = ST_LOST;
    e->since = now;
  } else if (n > 0) {
    // A different finger, somewhere else: the slide is over.
    lift(e, now, s, o);
    if (n == 1) {
      touch_down(e, c, now, mods, s, o);
    } else {
      spend(e, false);
    }
  }
  // Otherwise still waiting for it to come back; engine_tick decides.
}

static void frame(Engine *e, const Contact *c, int n, double now, Mods mods, const Settings *s, Out *o) {
  // Frames had stopped (the trackpad went away) and nothing was ticking: start over.
  bool stale = e->state != ST_IDLE && now - e->last_frame > WATCHDOG;
  e->last_frame = now;
  if (!s->enabled || stale) {
    if (e->state != ST_IDLE) {
      finish(e, o);
      e->state = ST_IDLE;
    }
    if (!s->enabled) return;
  }
  if (e->state == ST_SLIDING || e->state == ST_LOST) {
    sliding(e, c, n, now, mods, s, o);
    return;
  }
  if (n == 0) {
    lift(e, now, s, o);
    return;
  }
  if (n > 1) {
    // Two or more fingers before a slide began: scrolling, pinching. Not ours.
    if (e->state != ST_SPENT) {
      if (frozen(e)) hold(o, false);
      spend(e, false);
    }
    return;
  }
  if (e->state == ST_CANDIDATE && e->id != c->id) {
    finish(e, o);
    e->state = ST_IDLE;
  }
  if (e->state == ST_IDLE) {
    touch_down(e, c, now, mods, s, o);
  } else if (e->state == ST_CANDIDATE) {
    candidate(e, c, mods, s, o);
  }
}

int engine_frame(Engine *e, const Contact *c, int n, double now, Mods mods, const Settings *s, Effect *out) {
  Out o = {out, 0};
  frame(e, c, n, now, mods, s, &o);
  return o.n;
}

int engine_tick(Engine *e, double now, const Settings *s, Effect *out) {
  Out o = {out, 0};
  if (e->state == ST_LOST && now - e->since > LOST_GRACE) {
    lift(e, now, s, &o);
  } else if (e->state != ST_IDLE && now - e->last_frame > WATCHDOG) {
    finish(e, &o);
    e->state = ST_IDLE;
  }
  return o.n;
}

int engine_reset(Engine *e, Effect *out) {
  Out o = {out, 0};
  finish(e, &o);
  engine_init(e);
  return o.n;
}

bool engine_busy(const Engine *e) {
  return e->edge_shown || (e->state == ST_SPENT ? e->frozen : e->state != ST_IDLE);
}

bool engine_wants_mods(const Engine *e, double now, const Settings *s) {
  bool stale = now - e->last_frame > WATCHDOG;  // the next frame starts over, as if idle
  if (s->require_modifier && e->state != ST_SLIDING && (e->state != ST_SPENT || stale)) return true;
  return s->fine_control && !s->precise && e->state != ST_IDLE && e->state != ST_SPENT;
}
