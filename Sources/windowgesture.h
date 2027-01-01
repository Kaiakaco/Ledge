// Two-finger window gestures. Pure C, like engine.h.
//
// Two fingers of one hand (the same touch as scrolling) land while the pointer is on the top of a
// window or on an app in the Dock. On a window: up fills the screen, left or right takes a half,
// diagonals a quarter, down puts it back or minimizes; a preview shows where it will go, lifting
// places it, sliding back cancels. On a Dock icon: up shows the app's windows, down hides them,
// left or right goes to its next window. Anywhere else two fingers scroll as usual.
#ifndef LEDGE_WINDOWGESTURE_H
#define LEDGE_WINDOWGESTURE_H

#include "engine.h"

typedef enum { ON_NOTHING, ON_TITLE, ON_DOCK } Under;

typedef enum {
  DIR_NONE,
  DIR_UP,
  DIR_DOWN,
  DIR_LEFT,
  DIR_RIGHT,
  DIR_UP_LEFT,
  DIR_UP_RIGHT,
  DIR_DOWN_LEFT,
  DIR_DOWN_RIGHT
} Dir;

typedef enum {
  WX_HOLD,     // landed in a gesture zone: hold scrolling back so the window doesn't also scroll
  WX_LIFTED,   // the fingers lifted: stop holding, except the momentum scrolling that follows
  WX_RELEASE,  // not a gesture after all, fingers still down: let scrolling through at once
  WX_PREVIEW,  // show where the window would go for `dir`; DIR_NONE hides it
  WX_SWIPE,    // do it
} WinEffectKind;

typedef struct {
  WinEffectKind kind;
  Dir dir;
} WinEffect;

enum { WINDOW_MAX_FX = 8 };

typedef enum { WG_IDLE, WG_IGNORED, WG_ARMED, WG_DONE } WinState;

typedef struct {
  WinState state;
  Under on;
  double t0;
  int32_t id[2];
  float sx[2], sy[2];  // where the two fingers landed
  Dir dir;             // what the preview shows
  int fingers;
  double last_frame;
} WindowGesture;

// `probe` is asked once, when two fingers land: what is the pointer on?
int wg_frame(WindowGesture *g, const Contact *c, int n, double now, const Settings *s, Under (*probe)(void *), void *ctx,
             WinEffect *out);
// Call about every 50 ms while wg_busy().
int wg_tick(WindowGesture *g, double now, WinEffect *out);
int wg_reset(WindowGesture *g, WinEffect *out);
bool wg_busy(const WindowGesture *g);

#endif
