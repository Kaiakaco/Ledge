// Carries gestures from the trackpad's thread to whatever part of the interface is showing.
#import "ui.h"

#include <stdatomic.h>

static atomic_int gWatching;

void ui_watch(Watcher who, bool on) {
  if (on) {
    atomic_fetch_or(&gWatching, who);
  } else {
    atomic_fetch_and(&gWatching, ~who);
  }
}

static void tell(void (^panel)(LedgePanel *), void (^guide)(LedgeGuide *)) {
  int who = atomic_load(&gWatching);
  if (!who) return;
  dispatch_async(dispatch_get_main_queue(), ^{
    if (who & WATCH_PANEL) panel(LedgePanel.shared);
    if (who & WATCH_GUIDE) guide(LedgeGuide.shared);
  });
}

void ui_edge(EdgeControl control, float at) {
  static _Atomic double last;
  if (!atomic_load(&gWatching)) return;
  double t = now();
  if (t - atomic_load(&last) < 0.033) return;  // 30 a second is plenty
  atomic_store(&last, t);
  tell(^(LedgePanel *p) { [p edge:control at:at]; }, ^(LedgeGuide *g) { [g edge:control at:at]; });
}

void ui_edge_end(void) {
  tell(^(LedgePanel *p) { [p edgeEnd]; }, ^(LedgeGuide *g) { [g edgeEnd]; });
}

void ui_corner(Corner corner) {
  tell(^(LedgePanel *p) { [p corner:corner]; }, ^(LedgeGuide *g) { [g corner:corner]; });
}

void ui_media(MediaKey key) {
  tell(^(LedgePanel *p) { (void)p; }, ^(LedgeGuide *g) { [g media:key]; });
}

void ui_levels_changed(void) {
  tell(^(LedgePanel *p) { [p refresh]; }, ^(LedgeGuide *g) { [g refresh]; });
}

void ui_start(void) { [LedgePanel.shared install]; }

void ui_open(void) {
  if (atomic_load(&gWatching) & WATCH_GUIDE) {
    [LedgeGuide.shared comeForward];
  } else if (app_trusted()) {
    [LedgePanel.shared open];
  } else {
    guide_open(false);
  }
}

void ui_settings_changed(void) {
  [LedgePanel.shared settingsChanged];
  if (atomic_load(&gWatching) & WATCH_GUIDE) [LedgeGuide.shared refresh];
}

void ui_access_changed(void) {
  int who = atomic_load(&gWatching);
  if (who & WATCH_PANEL) [LedgePanel.shared accessChanged];
  if (who & WATCH_GUIDE) [LedgeGuide.shared accessChanged];
}

void guide_open(bool from_start) { [LedgeGuide.shared openFromStart:from_start]; }

void guide_news(void) { [LedgeGuide.shared openNews]; }
