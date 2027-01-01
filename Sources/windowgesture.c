// Two-finger window gestures. Rules and thresholds from Brink 1.0.11's windows.rs (GPL-3.0,
// MuhammadaliMS); see windowgesture.h.
#include "windowgesture.h"

#include <math.h>
#include <string.h>

// The trackpad is about 1.6 times wider than tall; distances are measured in its height.
#define ASPECT 1.6f
// Travel that shows the preview, and below which it hides again (less, so it doesn't flicker).
#define SHOW 0.07f
#define HIDE 0.05f
// Dock swipes have no preview: they fire once the fingers travel this far.
#define DOCK_SWIPE 0.12f
// Fingers resting in a zone without moving: let scrolling go after this long.
#define IDLE_SECS 1.0
// No frames for this long mid-gesture (trackpad gone, Mac asleep): let go.
#define LOST_SECS 0.5
// Both fingers must move the same way: each at least this share of the other's travel, within
// about 45 degrees of each other. A resting thumb and a dragging finger is not a swipe.
#define TOGETHER 0.5f
#define SAME_WAY 0.7f
// Diagonal: the shorter side is at least this share of the longer one (tan 30 degrees).
#define DIAGONAL 0.58f

typedef struct {
  WinEffect *fx;
  int n;
} Out;

static void push(Out *o, WinEffectKind kind, Dir dir) {
  if (o->n < WINDOW_MAX_FX) o->fx[o->n++] = (WinEffect){kind, dir};
}

static Dir direction(float dx, float dy, bool diagonals) {
  float ax = fabsf(dx), ay = fabsf(dy);
  if (diagonals && fminf(ax, ay) >= fmaxf(ax, ay) * DIAGONAL) {
    if (dx > 0.0f) return dy > 0.0f ? DIR_UP_RIGHT : DIR_DOWN_RIGHT;
    return dy > 0.0f ? DIR_UP_LEFT : DIR_DOWN_LEFT;
  }
  if (ay >= ax) return dy > 0.0f ? DIR_UP : DIR_DOWN;
  return dx > 0.0f ? DIR_RIGHT : DIR_LEFT;
}

// How far the two fingers moved together (their average); false when they didn't move as one.
static bool moved(const WindowGesture *g, const Contact *a, const Contact *b, float *dx, float *dy) {
  float ax = a->x * ASPECT - g->sx[0], ay = a->y - g->sy[0];
  float bx = b->x * ASPECT - g->sx[1], by = b->y - g->sy[1];
  float la = sqrtf(ax * ax + ay * ay), lb = sqrtf(bx * bx + by * by);
  *dx = (ax + bx) / 2.0f;
  *dy = (ay + by) / 2.0f;
  if (fmaxf(la, lb) < 0.02f) return true;
  float same_way = (ax * bx + ay * by) / fmaxf(la * lb, 1e-6f);
  return fminf(la, lb) >= fmaxf(la, lb) * TOGETHER && same_way >= SAME_WAY;
}

// Lets go without acting. `lifted`: the fingers are off the trackpad, so momentum may follow.
static void cancel(WindowGesture *g, Out *o, bool lifted) {
  if (g->state == WG_ARMED && g->dir != DIR_NONE) push(o, WX_PREVIEW, DIR_NONE);
  if (g->state == WG_ARMED || g->state == WG_DONE) push(o, lifted ? WX_LIFTED : WX_RELEASE, DIR_NONE);
}

static void ignore(WindowGesture *g, Out *o) {
  cancel(g, o, false);
  g->state = WG_IGNORED;
}

static void armed(WindowGesture *g, const Contact *c, int n, double now, Out *o) {
  const Contact *a = NULL, *b = NULL;
  for (int i = 0; i < n; i++) {
    if (c[i].id == g->id[0]) {
      if (!a) a = &c[i];
    } else if (c[i].id == g->id[1]) {
      if (!b) b = &c[i];
    } else {
      ignore(g, o);  // a third finger: this is something else
      return;
    }
  }
  if (!a || !b) {
    // Lifting (one finger usually goes first): place the window where the preview showed.
    if (g->dir != DIR_NONE) {
      push(o, WX_PREVIEW, DIR_NONE);
      push(o, WX_SWIPE, g->dir);
    }
    g->state = WG_DONE;
    if (n == 0) {
      g->state = WG_IDLE;
      push(o, WX_LIFTED, DIR_NONE);
    }
    return;
  }
  float dx, dy;
  bool together = moved(g, a, b, &dx, &dy);
  if (!together) dx = dy = 0.0f;
  float travel = sqrtf(dx * dx + dy * dy);
  bool resting = now - g->t0 > IDLE_SECS;
  if (g->on == ON_DOCK) {
    if (together && travel >= DOCK_SWIPE) {
      g->state = WG_DONE;
      push(o, WX_SWIPE, direction(dx, dy, false));
    } else if (resting) {
      ignore(g, o);
    }
    return;
  }
  bool showing = g->dir != DIR_NONE;
  Dir next = travel >= SHOW || (showing && travel >= HIDE) ? direction(dx, dy, true) : DIR_NONE;
  if (next == DIR_NONE && !showing && resting) {
    ignore(g, o);
  } else if (next != g->dir) {
    push(o, WX_PREVIEW, next);
    g->dir = next;
  }
}

int wg_frame(WindowGesture *g, const Contact *c, int n, double now, const Settings *s, Under (*probe)(void *), void *ctx,
             WinEffect *out) {
  Out o = {out, 0};
  bool landed = n == 2 && g->fingers < 2;
  g->fingers = n;
  g->last_frame = now;
  if (!s->enabled || !(s->window_gestures || s->dock_gestures)) {
    cancel(g, &o, n == 0);
    g->state = n == 0 ? WG_IDLE : WG_IGNORED;
    return o.n;
  }
  switch (g->state) {
    case WG_IDLE: {
      // One finger may land a moment before the second: stay idle until both are down.
      if (n > 2) g->state = WG_IGNORED;
      if (!landed) break;
      g->state = WG_IGNORED;
      // A finger in an edge zone belongs to the edge controls.
      float lo = s->left ? s->edge_width : 0.0f, hi = s->right ? 1.0f - s->edge_width : 1.0f;
      if (c[0].x < lo || c[0].x > hi || c[1].x < lo || c[1].x > hi) break;
      Under on = probe(ctx);
      if (!((on == ON_TITLE && s->window_gestures) || (on == ON_DOCK && s->dock_gestures))) break;
      g->state = WG_ARMED;
      g->on = on;
      g->t0 = now;
      g->dir = DIR_NONE;
      for (int i = 0; i < 2; i++) {
        g->id[i] = c[i].id;
        g->sx[i] = c[i].x * ASPECT;
        g->sy[i] = c[i].y;
      }
      push(&o, WX_HOLD, DIR_NONE);
      break;
    }
    case WG_IGNORED:
      if (n == 0) g->state = WG_IDLE;
      break;
    case WG_DONE:
      if (n == 0) {
        g->state = WG_IDLE;
        push(&o, WX_LIFTED, DIR_NONE);
      }
      break;
    case WG_ARMED: armed(g, c, n, now, &o); break;
  }
  return o.n;
}

int wg_tick(WindowGesture *g, double now, WinEffect *out) {
  return wg_busy(g) && now - g->last_frame > LOST_SECS ? wg_reset(g, out) : 0;
}

int wg_reset(WindowGesture *g, WinEffect *out) {
  Out o = {out, 0};
  cancel(g, &o, true);
  g->state = WG_IDLE;
  g->fingers = 0;
  return o.n;
}

bool wg_busy(const WindowGesture *g) { return g->state == WG_ARMED || g->state == WG_DONE; }
