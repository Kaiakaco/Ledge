// What a touch on the trackpad should and shouldn't do. Most cases come from Brink's own tests.
// Run with: ./build.sh test
#include <math.h>
#include <stdio.h>
#include <string.h>

#include "../Sources/engine.h"
#include "../Sources/windowgesture.h"

static int checks, failures;
#define CHECK(ok) check_(ok, #ok, __func__, __LINE__)
static void check_(bool ok, const char *what, const char *test, int line) {
  checks++;
  if (ok) return;
  failures++;
  printf("FAILED %s, line %d: %s\n", test, line, what);
}

// ---------- playing touches ----------

static Engine e;
static Settings s;
static Effect all[4096];
static int count;
static double t;

static void fresh(void) {
  engine_init(&e);
  s = settings_defaults();
  count = 0;
  t = 0;
}

static void frame(const Contact *c, int n, double dt) {
  Effect fx[ENGINE_MAX_FX];
  int k = engine_frame(&e, c, n, t, (Mods){false, false}, &s, fx);
  memcpy(all + count, fx, sizeof(Effect) * (size_t)k);
  count += k;
  t += dt;
}

static void tick(void) {
  Effect fx[ENGINE_MAX_FX];
  int k = engine_tick(&e, t, &s, fx);
  memcpy(all + count, fx, sizeof(Effect) * (size_t)k);
  count += k;
}

static void finger(float x, float y) { frame(&(Contact){1, x, y}, 1, 0.01); }
static void lift(void) { frame(NULL, 0, 0.01); }

static void move(float x0, float y0, float x1, float y1) {
  int n = (int)lroundf(fmaxf(fabsf(x1 - x0), fabsf(y1 - y0)) / 0.01f);
  for (int i = 0; i <= n; i++) finger(x0 + (x1 - x0) * (float)i / (float)n, y0 + (y1 - y0) * (float)i / (float)n);
}

static void tap(float x, float y) {
  for (int i = 0; i < 5; i++) finger(x, y);
  lift();
  t += 0.15;
}

static int number(EffectKind kind) {
  int n = 0;
  for (int i = 0; i < count; i++) n += all[i].kind == kind;
  return n;
}

static int steps(EdgeControl control) {
  int n = 0;
  for (int i = 0; i < count; i++)
    if (all[i].kind == FX_STEP && all[i].control == control) n += all[i].steps;
  return n;
}

static const Effect *last(EffectKind kind) {
  for (int i = count; i-- > 0;)
    if (all[i].kind == kind) return &all[i];
  return NULL;
}

// The pointer is never left held.
static bool pointer_free(void) {
  const Effect *h = last(FX_HOLD);
  return !h || !h->on;
}

// ---------- edges ----------

static void right_edge_is_volume(void) {
  fresh();
  move(0.98f, 0.2f, 0.98f, 0.6f);
  CHECK(steps(CTL_VOLUME) >= 12);
  CHECK(all[0].kind == FX_HOLD && all[0].on);
  lift();
  t += 0.3;
  tick();
  CHECK(number(FX_EDGE_END) == 1);
  CHECK(pointer_free());
  CHECK(!engine_busy(&e));
}

static void left_edge_is_brightness(void) {
  fresh();
  move(0.02f, 0.6f, 0.02f, 0.3f);
  CHECK(steps(CTL_BRIGHTNESS) <= -9);
  fresh();
  s.left = EDGE_VOLUME;
  move(0.02f, 0.6f, 0.02f, 0.3f);
  CHECK(steps(CTL_VOLUME) <= -9 && steps(CTL_BRIGHTNESS) == 0);
}

static void an_edge_that_is_off_is_just_trackpad(void) {
  fresh();
  s.left = EDGE_OFF;
  move(0.02f, 0.3f, 0.02f, 0.6f);
  CHECK(count == 0);
  lift();
  t += 1;
  move(0.98f, 0.3f, 0.98f, 0.6f);
  CHECK(steps(CTL_VOLUME) >= 9);
}

static void top_edge_is_the_keyboard_light(void) {
  fresh();
  move(0.3f, 0.97f, 0.6f, 0.97f);
  CHECK(steps(CTL_KEYLIGHT) >= 9);
  fresh();
  s.top_strip = false;
  move(0.3f, 0.97f, 0.6f, 0.97f);
  CHECK(count == 0);
}

static void moving_away_from_an_edge_is_just_the_pointer(void) {
  fresh();
  move(0.02f, 0.5f, 0.6f, 0.5f);
  CHECK(number(FX_STEP) == 0);
  CHECK(pointer_free());
}

static void sliding_onto_an_edge_does_nothing(void) {
  fresh();
  move(0.5f, 0.3f, 0.99f, 0.3f);
  move(0.99f, 0.3f, 0.99f, 0.9f);
  CHECK(count == 0);
}

static void active_area(void) {
  fresh();
  s.area = AREA_HALF;
  move(0.98f, 0.7f, 0.98f, 0.5f);
  CHECK(number(FX_STEP) == 0);
  lift();
  move(0.98f, 0.4f, 0.98f, 0.2f);
  CHECK(number(FX_STEP) > 0);
}

static void quarter_steps(void) {
  fresh();
  s.precise = true;
  move(0.98f, 0.2f, 0.98f, 0.4f);
  CHECK(steps(CTL_VOLUME) >= 24 && last(FX_STEP)->fine);
}

static void only_with_a_held_key(void) {
  fresh();
  s.require_modifier = true;
  move(0.98f, 0.2f, 0.98f, 0.6f);
  CHECK(count == 0);
}

static void two_fingers_are_scrolling(void) {
  fresh();
  finger(0.98f, 0.3f);
  for (int i = 0; i < 20; i++) {
    float y = 0.3f + 0.01f * (float)i;
    frame((Contact[]){{1, 0.98f, y}, {2, 0.9f, y}}, 2, 0.01);
  }
  CHECK(number(FX_STEP) == 0);
  CHECK(pointer_free());
}

static void a_resting_thumb_does_not_end_a_slide(void) {
  fresh();
  move(0.98f, 0.2f, 0.98f, 0.3f);
  int before = steps(CTL_VOLUME);
  for (int i = 0; i < 20; i++) frame((Contact[]){{9, 0.4f, 0.05f}, {1, 0.98f, 0.31f + 0.01f * (float)i}}, 2, 0.01);
  CHECK(steps(CTL_VOLUME) > before + 3);
  CHECK(number(FX_EDGE_END) == 0);
}

static void a_finger_lost_for_a_moment(void) {
  fresh();
  move(0.98f, 0.2f, 0.98f, 0.4f);
  frame(NULL, 0, 0.04);
  tick();
  CHECK(number(FX_EDGE_END) == 0);
  int before = steps(CTL_VOLUME);
  for (int i = 0; i < 20; i++) frame(&(Contact){7, 0.97f, 0.41f + 0.01f * (float)i}, 1, 0.01);
  CHECK(steps(CTL_VOLUME) > before + 3);
  lift();
  t += 0.3;
  tick();
  CHECK(number(FX_EDGE_END) == 1);
  CHECK(pointer_free());
}

static void the_trackpad_disappears(void) {
  fresh();
  move(0.98f, 0.2f, 0.98f, 0.4f);
  t += 5;
  tick();
  CHECK(pointer_free());
  CHECK(!engine_busy(&e));
}

// ---------- corners ----------

static void corners(void) {
  fresh();
  s.corner[CORNER_TL] = ACT_MISSION_CONTROL;
  tap(0.95f, 0.95f);
  CHECK(number(FX_KEY) == 0);
  tap(0.95f, 0.95f);
  CHECK(number(FX_KEY) == 1 && last(FX_KEY)->key == KEY_MUTE);
  CHECK(number(FX_HAPTIC_DOUBLE) == 1);
  CHECK(number(FX_SWALLOW_CLICKS) == 2);
  tap(0.04f, 0.95f);
  tap(0.95f, 0.95f);
  CHECK(number(FX_KEY) == 1 && number(FX_ACTION) == 0);  // two different corners
  t += 1;
  tap(0.04f, 0.95f);
  tap(0.04f, 0.95f);
  CHECK(number(FX_ACTION) == 1 && last(FX_ACTION)->action == ACT_MISSION_CONTROL);
  CHECK(pointer_free());
}

static void a_corner_without_an_action_is_left_alone(void) {
  fresh();
  tap(0.05f, 0.15f);
  tap(0.05f, 0.15f);
  CHECK(number(FX_SWALLOW_CLICKS) == 0 && number(FX_ACTION) == 0);
}

static void a_slide_can_start_in_a_corner(void) {
  fresh();
  s.corner[CORNER_BL] = ACT_LOCK_SCREEN;
  move(0.03f, 0.05f, 0.03f, 0.5f);
  CHECK(steps(CTL_BRIGHTNESS) >= 5);
}

static void taps_across_sleep_do_not_pair_up(void) {
  fresh();
  tap(0.97f, 0.97f);
  Effect fx[ENGINE_MAX_FX];
  engine_reset(&e, fx);
  tap(0.97f, 0.97f);
  CHECK(number(FX_KEY) == 0);
}

// ---------- the bottom edge ----------

static void dragging_scrubs(void) {
  fresh();
  move(0.3f, 0.02f, 0.5f, 0.02f);
  double travel = 0;
  for (int i = 0; i < count; i++)
    if (all[i].kind == FX_SCRUB) travel += all[i].value;
  CHECK(number(FX_SCRUB_START) == 1);
  CHECK(fabs(travel - 0.2) < 1e-4);
  CHECK(number(FX_KEY) == 0);
}

static void taps_are_player_buttons(void) {
  const float x[] = {0.2f, 0.5f, 0.8f};
  const MediaKey key[] = {KEY_PREVIOUS, KEY_PLAY_PAUSE, KEY_NEXT};
  for (int i = 0; i < 3; i++) {
    fresh();
    tap(x[i], 0.03f);
    CHECK(number(FX_MEDIA_TAP) == 1 && last(FX_MEDIA_TAP)->key == key[i]);
  }
  fresh();
  s.double_tap_play = true;
  tap(0.5f, 0.03f);
  CHECK(number(FX_MEDIA_TAP) == 0);
  tap(0.5f, 0.03f);
  CHECK(number(FX_MEDIA_TAP) == 1);
}

static void swiping_skips(void) {
  for (int reverse = 0; reverse < 2; reverse++) {
    fresh();
    s.bottom_seek = false;
    s.reverse_media = reverse;
    move(0.3f, 0.02f, 0.6f, 0.02f);
    CHECK(number(FX_KEY) == 1 && last(FX_KEY)->key == (reverse ? KEY_PREVIOUS : KEY_NEXT));
  }
}

// ---------- windows ----------

static WindowGesture g;
static WinEffect win[256];
static int wins;
static Under on(void *under) { return *(Under *)under; }

static void two(float x0, float y0, float x1, float y1, Under under, bool let_go) {
  memset(&g, 0, sizeof g);
  s = settings_defaults();
  s.window_gestures = s.dock_gestures = true;
  wins = 0;
  for (int i = 0; i <= 11; i++) {
    float k = fminf((float)i / 10, 1), x = x0 + (x1 - x0) * k, y = y0 + (y1 - y0) * k;
    Contact c[] = {{1, x, y}, {2, x + 0.16f, y}};
    wins += wg_frame(&g, c, i <= 10 || !let_go ? 2 : 0, i * 0.016, &s, on, &under, win + wins);
  }
}

static Dir swiped(void) {
  for (int i = 0; i < wins; i++)
    if (win[i].kind == WX_SWIPE) return win[i].dir;
  return DIR_NONE;
}

static void window_swipes(void) {
  const struct {
    float x, y;
    Dir dir;
  } TO[] = {{0.42f, 0.75f, DIR_UP},      {0.42f, 0.25f, DIR_DOWN},    {0.24f, 0.5f, DIR_LEFT},
            {0.60f, 0.5f, DIR_RIGHT},    {0.32f, 0.65f, DIR_UP_LEFT}, {0.52f, 0.65f, DIR_UP_RIGHT},
            {0.32f, 0.35f, DIR_DOWN_LEFT}, {0.52f, 0.35f, DIR_DOWN_RIGHT}};
  for (int i = 0; i < 8; i++) {
    two(0.42f, 0.5f, TO[i].x, TO[i].y, ON_TITLE, true);
    CHECK(swiped() == TO[i].dir);
    CHECK(win[0].kind == WX_HOLD && win[wins - 1].kind == WX_LIFTED);
  }
  two(0.42f, 0.5f, 0.42f, 0.8f, ON_NOTHING, true);
  CHECK(wins == 0);
  two(0.42f, 0.5f, 0.43f, 0.53f, ON_TITLE, true);
  CHECK(swiped() == DIR_NONE);
  two(0.42f, 0.5f, 0.42f, 0.75f, ON_DOCK, true);
  CHECK(swiped() == DIR_UP);
}

static void scrolling_is_given_back(void) {
  two(0.42f, 0.5f, 0.42f, 0.65f, ON_TITLE, false);
  CHECK(wg_busy(&g));
  wins += wg_tick(&g, 5, win + wins);  // the trackpad went away
  CHECK(!wg_busy(&g) && win[wins - 1].kind == WX_LIFTED && swiped() == DIR_NONE);
}

int main(void) {
  right_edge_is_volume();
  left_edge_is_brightness();
  an_edge_that_is_off_is_just_trackpad();
  top_edge_is_the_keyboard_light();
  moving_away_from_an_edge_is_just_the_pointer();
  sliding_onto_an_edge_does_nothing();
  active_area();
  quarter_steps();
  only_with_a_held_key();
  two_fingers_are_scrolling();
  a_resting_thumb_does_not_end_a_slide();
  a_finger_lost_for_a_moment();
  the_trackpad_disappears();
  corners();
  a_corner_without_an_action_is_left_alone();
  a_slide_can_start_in_a_corner();
  taps_across_sleep_do_not_pair_up();
  dragging_scrubs();
  taps_are_player_buttons();
  swiping_skips();
  window_swipes();
  scrolling_is_given_back();
  printf("%d checks, %d failed\n", checks, failures);
  return failures != 0;
}
