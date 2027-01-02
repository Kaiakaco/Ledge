// What the parts of Ledge offer each other.
//
// Ledge reacts; it doesn't run. With no finger on an edge there is no event tap, no helper and no
// window, and the only timer is one look a minute at whether the trackpad still answers.
#ifndef LEDGE_H
#define LEDGE_H

#import <Cocoa/Cocoa.h>

#include "engine.h"
#include "windowgesture.h"

// Seconds on a clock that stands still while the Mac sleeps.
double now(void);
// A function from a system library, or NULL. Private ones may move: whoever asks must cope.
void *system_symbol(const char *library, const char *name);

// ---- store.m: the settings. Read them from any thread; change them on the main thread.
void settings_load(void);
Settings settings_get(void);
void settings_set(Settings s);  // saves, then tells the app (app_settings_changed)

// ---- main.m
void app_settings_changed(Settings before, Settings after);
bool app_trusted(void);        // Accessibility is granted
void app_request_trust(void);  // asks macOS for it and opens the right settings pane
bool app_brink_runs(void);     // then every slide would count twice
void app_quit_brink(void);
void app_set_login_item(bool on);
bool app_login_item(void);
NSString *app_diagnostics(void);
bool app_ask(NSString *title, NSString *text, NSString *yes, NSString *no);  // a question; `no` may be nil
void app_offer_update(NSString *version);
NSString *app_replace_with(NSURL *app);  // puts that Ledge here and restarts, or returns what went wrong

// ---- updates.m: newer versions, from GitHub. Main thread.
void updates_start(void);
void updates_check(void (^done)(NSString *says));
NSString *updates_ready(void);  // the newer version, or nil
bool updates_busy(void);
void updates_install(void);

// ---- input.m: raw trackpad contacts in, effects out.
void input_start(void);
void input_let_go(void);   // end whatever gesture is under way
void input_recheck(void);  // look for trackpads that came, went or stopped
NSString *input_status(void);

// ---- output.m: pointer, clicks, scrolling, haptics, keys.
bool output_install_tap(void);  // needs Accessibility
NSString *output_status(void);
void output_gesture_open(bool open);  // the event tap runs only while a gesture is open
void pointer_hold(bool on);
void pointer_hide(void);  // while held, and only once something really slides
void clicks_swallow(double seconds);
bool clicked_within(double seconds);
void scroll_hold(WinEffectKind what);  // WX_HOLD, WX_LIFTED or WX_RELEASE
void haptic_play(uint64_t device, Haptic strength);
void haptic_forget(void);  // the trackpads changed
typedef enum {
  AUX_VOLUME_UP = 0,
  AUX_VOLUME_DOWN = 1,
  AUX_BRIGHTNESS_UP = 2,
  AUX_BRIGHTNESS_DOWN = 3,
  AUX_MUTE = 7,
  AUX_PLAY = 16,
  AUX_NEXT = 17,
  AUX_PREVIOUS = 18,
  AUX_KEYLIGHT_UP = 21,
  AUX_KEYLIGHT_DOWN = 22,
} AuxKey;  // <IOKit/hidsystem/ev_keymap.h>
void press_aux(AuxKey key, bool fine);
void press_key(CGKeyCode code, CGEventFlags flags);

// ---- levels.m: volume, brightness, keyboard light.
void levels_step(EdgeControl control, int steps, bool fine);
float level_after(float level, int steps, bool fine);  // on the same 16 (or 64) step grid as the keys
typedef struct {
  float volume, brightness;  // 0..1, or -1 when it can't be read
  bool muted;
} Levels;
Levels levels_read(void);
NSString *levels_status(void);

// ---- ddc.m: external monitors. Only from the levels queue.
bool ddc_step(CGDirectDisplayID display, int steps, bool fine, float *level);

// ---- betterdisplay.m: BetterDisplay keeps the level of the monitors it drives; ask it.
bool app_running(NSString *bundle_id);
bool betterdisplay_running(void);
void betterdisplay_brightness(CGDirectDisplayID display, int steps, bool fine);
void betterdisplay_volume(NSString *device, int steps, bool fine);

// ---- media.m: what's playing.
void media_prepare(void);  // a finger landed on the bottom edge: have the helper ready
void media_scrub_begin(void);
void media_scrub(float delta, bool fine);
void media_press(MediaKey key);
NSString *media_status(void);

// ---- actions.m
void action_run(CornerAction action);
// Starts a program (full path first) and cleans up after it. `in`, `out`: its stdin and stdout, or -1.
// `ended` (may be nil) runs on a background queue afterwards, with whether it worked. Returns 0 if it didn't start.
pid_t run_program(NSArray<NSString *> *command, int in, int out, void (^ended)(bool worked));

// ---- windows.m: window and Dock gestures.
Under windows_under_pointer(void *unused);
void windows_preview(Dir dir);
void windows_swipe(Dir dir);
void windows_settings_changed(void);  // dividers and keyboard shortcuts on or off

// ---- hud.m: the level display and the window preview. Any thread.
typedef enum { HUD_VOLUME, HUD_BRIGHTNESS, HUD_KEYLIGHT, HUD_MONITOR, HUD_SEEK } HudKind;
typedef struct {
  HudKind kind;
  float level;  // 0..1; for HUD_SEEK the playhead's place, or negative when the length isn't known
  bool muted;
  double seconds;  // HUD_SEEK: the playhead's time, or the seconds jumped
} Hud;
void hud_show(Hud h);
NSString *hud_text(Hud h);
// Where a window will land, in points from the top-left of the main screen. `away`: it leaves the
// screen (minimize). NSZeroRect hides the preview. Main thread.
void preview_show(NSRect spot, NSString *label, bool away);

// ---- ui.m: gestures as the interface hears of them. Any thread; free while nothing of it shows.
void ui_edge(EdgeControl control, float at);
void ui_edge_end(void);
void ui_corner(Corner corner);
void ui_media(MediaKey key);
void ui_levels_changed(void);
// Main thread.
void ui_start(void);             // the menu bar icon
void ui_open(void);              // the panel, or the guide while there is something to set up
void ui_settings_changed(void);
void ui_access_changed(void);
void guide_news(void);           // guide.m: what changed, after an update
void guide_open(bool from_start);  // guide.m: the first steps, or the gestures at a glance

#endif
