// Window and Dock gestures through the Accessibility API, ported from Brink 1.0.11's window.rs.
//
// Finds what is under the pointer when two fingers land, previews where the window will go, and
// moves it there. Ledge remembers where it moved a window from, so swiping down puts it back, and
// which windows it put side by side, so dragging the edge between them resizes both.
//
// Coordinates are the Accessibility API's: points from the top-left of the main screen.
#import "ledge.h"

#import <Carbon/Carbon.h>
#include <os/lock.h>
#include <stdatomic.h>
#include <unistd.h>

// Title bars with a unified toolbar (Safari, Finder, Xcode) are at most about this tall...
#define TITLE_BAR 52.0
// ...and this much at the top of every window is title bar, whatever the app.
#define PLAIN_TITLE_BAR 28.0
// How close to the edge between two windows a drag has to start.
#define DIVIDER_REACH 8.0
// An app that doesn't answer within this long can't stall the trackpad.
#define PATIENCE 0.25f

static dispatch_queue_t queue(void) {
  // One at a time and in order, so a second swipe sees where the first one put the window.
  static dispatch_queue_t q;
  static dispatch_once_t once;
  dispatch_once(&once, ^{
    q = dispatch_queue_create("ledge.windows", dispatch_queue_attr_make_with_qos_class(DISPATCH_QUEUE_SERIAL,
                                                                                       QOS_CLASS_USER_INTERACTIVE, 0));
  });
  return q;
}

// ---------- the Accessibility API, with elements as objects ----------

static id get(id element, NSString *name) {
  CFTypeRef v = NULL;
  AXError err = AXUIElementCopyAttributeValue((__bridge AXUIElementRef)element, (__bridge CFStringRef)name, &v);
  if (err != kAXErrorSuccess) return nil;
  return CFBridgingRelease(v);
}

static void set(id element, NSString *name, id value) {
  AXUIElementSetAttributeValue((__bridge AXUIElementRef)element, (__bridge CFStringRef)name, (__bridge CFTypeRef)value);
}

static bool flag(id element, NSString *name) {
  id v = get(element, name);
  return [v isKindOfClass:NSNumber.class] && [v boolValue];
}

static bool is(id element, NSString *name, NSString *value) { return [get(element, name) isEqual:value]; }

static void raise_window(id window) { AXUIElementPerformAction((__bridge AXUIElementRef)window, CFSTR("AXRaise")); }

static void wait_up_to(id element, float seconds) {
  AXUIElementSetMessagingTimeout((__bridge AXUIElementRef)element, seconds);
}

static bool get_frame(id window, CGRect *r) {
  id p = get(window, @"AXPosition"), s = get(window, @"AXSize");
  return p && s && CFGetTypeID((__bridge CFTypeRef)p) == AXValueGetTypeID() &&
         CFGetTypeID((__bridge CFTypeRef)s) == AXValueGetTypeID() &&
         AXValueGetValue((__bridge AXValueRef)p, kAXValueTypeCGPoint, &r->origin) &&
         AXValueGetValue((__bridge AXValueRef)s, kAXValueTypeCGSize, &r->size);
}

static void set_frame(id window, CGRect r) {
  id p = CFBridgingRelease(AXValueCreate(kAXValueTypeCGPoint, &r.origin));
  id s = CFBridgingRelease(AXValueCreate(kAXValueTypeCGSize, &r.size));
  // Move first so the new size fits on screen, then size, then move again in case the app clamped
  // the size around its old place.
  set(window, @"AXPosition", p);
  set(window, @"AXSize", s);
  set(window, @"AXPosition", p);
}

// The window an element belongs to, if it is a normal window of another app.
static id window_of(id element) {
  id w = is(element, @"AXRole", @"AXWindow") ? element : get(element, @"AXWindow");
  pid_t pid = 0;
  if (!w || AXUIElementGetPid((__bridge AXUIElementRef)w, &pid) != kAXErrorSuccess || pid == getpid()) return nil;
  return is(w, @"AXSubrole", @"AXStandardWindow") ? w : nil;
}

// On the system-wide element the timeout applies to every call.
static id system_wide(void) {
  static id s;
  static dispatch_once_t once;
  dispatch_once(&once, ^{
    s = CFBridgingRelease(AXUIElementCreateSystemWide());
    wait_up_to(s, PATIENCE);
  });
  return s;
}

// ---------- geometry ----------

static bool near(CGRect a, CGRect b) {
  return fabs(a.origin.x - b.origin.x) < 6 && fabs(a.origin.y - b.origin.y) < 6 &&
         fabs(a.size.width - b.size.width) < 6 && fabs(a.size.height - b.size.height) < 6;
}

// A part of `r` given as fractions, on whole points.
static CGRect part(CGRect r, double x, double y, double w, double h) {
  double x0 = round(r.size.width * x), x1 = round(r.size.width * (x + w));
  double y0 = round(r.size.height * y), y1 = round(r.size.height * (y + h));
  return CGRectMake(r.origin.x + x0, r.origin.y + y0, x1 - x0, y1 - y0);
}

typedef struct {
  CGRect full, usable;  // the whole screen, and without the menu bar and Dock
} Area;
enum { MAX_SCREENS = 12 };

// The first one is the main screen. NSScreen belongs to the main thread.
static int screens(Area *out) {
  __block int n = 0;
  dispatch_sync(dispatch_get_main_queue(), ^{
    CGFloat top = NSMaxY(NSScreen.screens.firstObject.frame);
    for (NSScreen *s in NSScreen.screens) {
      if (n == MAX_SCREENS) break;
      CGRect f = s.frame, v = s.visibleFrame;
      f.origin.y = top - NSMaxY(f);
      v.origin.y = top - NSMaxY(v);
      out[n++] = (Area){f, v};
    }
  });
  return n;
}

// ---------- what is under the pointer ----------

// Filled in on the trackpad's thread when two fingers land; the rest belongs to the queue.
@interface LedgeTarget : NSObject {
 @public
  id window;      // a window...
  NSString *app;  // ...or an app in the Dock, by the path of its bundle
}
@end
@implementation LedgeTarget
@end

static os_unfair_lock gLock = OS_UNFAIR_LOCK_INIT;
static LedgeTarget *gTarget;

static LedgeTarget *target(void) {
  os_unfair_lock_lock(&gLock);
  LedgeTarget *t = gTarget;
  os_unfair_lock_unlock(&gLock);
  return t;
}

static void set_target(LedgeTarget *t) {
  os_unfair_lock_lock(&gLock);
  LedgeTarget *old = gTarget;
  gTarget = t;
  os_unfair_lock_unlock(&gLock);
  (void)old;  // released out here
}

// Is the element part of something that scrolls or takes text, rather than window chrome?
static bool in_content(id element) {
  NSSet *content = [NSSet setWithObjects:@"AXScrollArea", @"AXWebArea", @"AXTextArea", @"AXTextField", @"AXTable",
                                         @"AXOutline", nil];
  for (int i = 0; i < 12 && element; i++) {
    NSString *role = get(element, @"AXRole");
    if (!role || [role isEqual:@"AXWindow"]) return false;
    if ([content containsObject:role]) return true;
    element = get(element, @"AXParent");
  }
  return false;
}

static Under look(CGPoint p, LedgeTarget *t) {
  AXUIElementRef hit = NULL;
  if (AXUIElementCopyElementAtPosition((__bridge AXUIElementRef)system_wide(), (float)p.x, (float)p.y, &hit) !=
          kAXErrorSuccess ||
      !hit)
    return ON_NOTHING;
  id element = CFBridgingRelease(hit);
  if (is(element, @"AXSubrole", @"AXApplicationDockItem")) {
    id url = get(element, @"AXURL");
    t->app = [url isKindOfClass:NSURL.class] ? [url path] : nil;
    return t->app.length ? ON_DOCK : ON_NOTHING;
  }
  t->window = window_of(element);
  CGRect f;
  if (!t->window || !get_frame(t->window, &f)) return ON_NOTHING;
  if (p.x < CGRectGetMinX(f) || p.x >= CGRectGetMaxX(f) || p.y < f.origin.y || p.y >= f.origin.y + TITLE_BAR)
    return ON_NOTHING;
  // In full screen the top of the window is the app's content.
  if (flag(t->window, @"AXFullScreen")) return ON_NOTHING;
  // Below the bare title bar, something that scrolls up into the top strip keeps its scrolling.
  if (p.y >= f.origin.y + PLAIN_TITLE_BAR && in_content(element)) return ON_NOTHING;
  return ON_TITLE;
}

Under windows_under_pointer(void *unused) {
  (void)unused;
  @autoreleasepool {
    set_target(nil);
    // A held click (thumb on the trackpad) is a drag, not a gesture.
    if (CGEventSourceButtonState(kCGEventSourceStateCombinedSessionState, kCGMouseButtonLeft)) return ON_NOTHING;
    CGEventRef e = CGEventCreate(NULL);
    if (!e) return ON_NOTHING;
    CGPoint p = CGEventGetLocation(e);
    CFRelease(e);
    LedgeTarget *t = [LedgeTarget new];
    Under on = look(p, t);
    if (on != ON_NOTHING) set_target(t);
    return on;
  }
}

// ---------- where a window goes ----------

// Windows Ledge moved: where each was, and where Ledge put it. Only on the queue.
@interface LedgePlaced : NSObject {
 @public
  id window;
  CGRect from, to;
}
@end
@implementation LedgePlaced
@end

static NSMutableArray<LedgePlaced *> *gPlaced;
static atomic_int gPlacedCount;

static LedgePlaced *placed_entry(id window) {
  for (LedgePlaced *p in gPlaced)
    if (CFEqual((__bridge CFTypeRef)p->window, (__bridge CFTypeRef)window)) return p;
  return nil;
}

static void placed_changed(void) {
  atomic_store(&gPlacedCount, (int)gPlaced.count);
  dispatch_async(dispatch_get_main_queue(), ^{ windows_settings_changed(); });
}

typedef struct {
  Dir dir;      // a swipe, or
  CGRect part;  // a part of the screen, or neither: the middle
} WindowMove;

typedef enum { GO_NOWHERE, GO_PLACE, GO_BACK, GO_MINIMIZE, GO_LEAVE_FULL_SCREEN } Go;

typedef struct {
  Go go;
  CGRect to;
  CGRect from;  // where the window is now
  const char *label;
} Plan;

// The usable area of the display next to `full` on that side, if there is one.
static bool beside(const Area *a, int n, CGRect full, bool left, CGRect *usable) {
  for (int i = 0; i < n; i++) {
    CGRect o = a[i].full;
    bool touches = left ? fabs(CGRectGetMaxX(o) - CGRectGetMinX(full)) < 2 : fabs(CGRectGetMinX(o) - CGRectGetMaxX(full)) < 2;
    if (touches && CGRectGetMinY(o) < CGRectGetMaxY(full) && CGRectGetMaxY(o) > CGRectGetMinY(full)) {
      *usable = a[i].usable;
      return true;
    }
  }
  return false;
}

static Plan plan(id window, WindowMove m) {
  Plan p = {0};
  wait_up_to(window, 1);
  if (!get_frame(window, &p.from)) return p;
  CGRect now_at = p.from;
  if (flag(window, @"AXFullScreen")) {
    // A full-screen window can't move; swiping down leaves full screen.
    return m.dir == DIR_DOWN ? (Plan){GO_LEAVE_FULL_SCREEN, now_at, now_at, "Leave full screen"} : p;
  }
  Area a[MAX_SCREENS];
  int n = screens(a), on = 0;
  if (!n) return p;
  CGPoint middle = CGPointMake(CGRectGetMidX(now_at), CGRectGetMidY(now_at));
  for (int i = n - 1; i >= 0; i--)
    if (CGRectContainsPoint(a[i].full, middle)) on = i;
  CGRect area = a[on].usable;

  LedgePlaced *was = placed_entry(window);
  bool can_go_back = was && near(now_at, was->to);
  Plan back = {GO_BACK, can_go_back ? was->from : CGRectZero, now_at, "Back"};

  CGRect to = CGRectZero;
  const char *label = "";
  switch (m.dir) {
    case DIR_DOWN: return can_go_back ? back : (Plan){GO_MINIMIZE, now_at, now_at, "Minimize"};
    case DIR_UP:
      to = area;
      label = "Fill screen";
      break;
    case DIR_LEFT:
    case DIR_RIGHT: {
      bool left = m.dir == DIR_LEFT;
      CGRect next;
      to = part(area, left ? 0 : 0.5, 0, 0.5, 1);
      label = left ? "Left half" : "Right half";
      // Already there: on to the display next to it, if there is one.
      if (near(now_at, to) && beside(a, n, a[on].full, left, &next)) {
        to = part(next, left ? 0.5 : 0, 0, 0.5, 1);
        label = "Next display";
      }
      break;
    }
    case DIR_UP_LEFT:
      to = part(area, 0, 0, 0.5, 0.5);
      label = "Top left";
      break;
    case DIR_UP_RIGHT:
      to = part(area, 0.5, 0, 0.5, 0.5);
      label = "Top right";
      break;
    case DIR_DOWN_LEFT:
      to = part(area, 0, 0.5, 0.5, 0.5);
      label = "Bottom left";
      break;
    case DIR_DOWN_RIGHT:
      to = part(area, 0.5, 0.5, 0.5, 0.5);
      label = "Bottom right";
      break;
    case DIR_NONE:
      if (m.part.size.width > 0) {
        to = part(area, m.part.origin.x, m.part.origin.y, m.part.size.width, m.part.size.height);
      } else {
        to.size = CGSizeMake(fmin(now_at.size.width, area.size.width), fmin(now_at.size.height, area.size.height));
        to.origin.x = area.origin.x + round((area.size.width - to.size.width) / 2);
        to.origin.y = area.origin.y + round((area.size.height - to.size.height) / 2);
      }
      break;
  }
  // The same move again on a window Ledge put there takes it back.
  if (can_go_back && near(now_at, to)) return back;
  return (Plan){GO_PLACE, to, now_at, label};
}

static void carry_out(id window, Plan p) {
  LedgePlaced *was = placed_entry(window);
  switch (p.go) {
    case GO_NOWHERE: return;
    case GO_MINIMIZE: set(window, @"AXMinimized", @YES); return;
    case GO_LEAVE_FULL_SCREEN: set(window, @"AXFullScreen", @NO); return;
    case GO_BACK:
      set_frame(window, p.to);
      [gPlaced removeObject:was];
      break;
    case GO_PLACE: {
      set_frame(window, p.to);
      LedgePlaced *entry = [LedgePlaced new];
      entry->window = window;
      // Moved by Ledge before and still there: "back" means where it was at first.
      entry->from = was && near(p.from, was->to) ? was->from : p.from;
      entry->to = p.to;
      if (!gPlaced) gPlaced = [NSMutableArray new];
      // Forget windows that were closed since, and keep the list short.
      for (LedgePlaced *p_ in [gPlaced copy]) {
        CGRect unused;
        if (p_ == was || gPlaced.count > 31 || !get_frame(p_->window, &unused)) [gPlaced removeObject:p_];
      }
      [gPlaced addObject:entry];
      break;
    }
  }
  placed_changed();
}

// ---------- the Dock ----------

static void open_app(NSString *path) { [NSWorkspace.sharedWorkspace openURL:[NSURL fileURLWithPath:path]]; }

static void dock_swipe(NSString *path, Dir dir) {
  pid_t pid = 0;
  for (NSRunningApplication *a in NSWorkspace.sharedWorkspace.runningApplications)
    if ([a.bundleURL.path isEqual:path]) pid = a.processIdentifier;
  if (!pid) {
    if (dir == DIR_UP) open_app(path);
    return;
  }
  id app = CFBridgingRelease(AXUIElementCreateApplication(pid));
  wait_up_to(app, 1);
  if (dir == DIR_DOWN) {
    set(app, @"AXHidden", @YES);
    return;
  }
  // The app's normal windows, front to back.
  NSMutableArray *windows = [NSMutableArray new];
  id all = get(app, @"AXWindows");
  if (![all isKindOfClass:NSArray.class]) all = nil;
  for (id w in (NSArray *)all)
    if (is(w, @"AXSubrole", @"AXStandardWindow") && (dir == DIR_UP || !flag(w, @"AXMinimized"))) [windows addObject:w];
  set(app, @"AXHidden", @NO);
  if (dir == DIR_UP) {
    for (id w in windows)
      if (flag(w, @"AXMinimized")) set(w, @"AXMinimized", @NO);
    // Back to front, so the window that was in front stays there.
    for (id w in windows.reverseObjectEnumerator) raise_window(w);
  } else {
    // Right brings up the back window, so repeats go through all of them; left goes back to the
    // one just behind the front.
    id w = dir == DIR_RIGHT || windows.count < 2 ? windows.lastObject : windows[1];
    if (w) {
      raise_window(w);
      set(w, @"AXMain", @YES);
    }
  }
  set(app, @"AXFrontmost", @YES);
  if (dir == DIR_UP && !windows.count) open_app(path);  // as clicking the icon does
}

// ---------- gestures ----------

static atomic_int gWanted;  // the direction the preview should show right now

void windows_preview(Dir dir) {
  atomic_store(&gWanted, dir);
  LedgeTarget *t = dir == DIR_NONE ? nil : target();
  dispatch_async(queue(), ^{
    @autoreleasepool {
      Plan p = {0};
      if (t && t->window && atomic_load(&gWanted) == (int)dir) p = plan(t->window, (WindowMove){.dir = dir});
      bool away = p.go == GO_MINIMIZE || p.go == GO_LEAVE_FULL_SCREEN;
      CGRect spot = p.go == GO_NOWHERE ? CGRectZero : p.to;
      NSString *label = p.label ? @(p.label) : @"";
      dispatch_async(dispatch_get_main_queue(), ^{
        // The fingers may have moved on while this was being worked out.
        if (atomic_load(&gWanted) == (int)dir) preview_show(NSRectFromCGRect(spot), label, away);
      });
    }
  });
}

void windows_swipe(Dir dir) {
  LedgeTarget *t = target();
  set_target(nil);
  if (!t) return;
  dispatch_async(queue(), ^{
    @autoreleasepool {
      if (t->window) {
        carry_out(t->window, plan(t->window, (WindowMove){.dir = dir}));
      } else {
        dock_swipe(t->app, dir);
      }
    }
  });
}

// ---------- dragging the edge between windows ----------

static double edge(CGRect r, bool vertical, bool before) {
  if (vertical) return before ? CGRectGetMaxX(r) : CGRectGetMinX(r);
  return before ? CGRectGetMaxY(r) : CGRectGetMinY(r);
}

static CGRect with_edge(CGRect r, bool vertical, bool before, double at) {
  if (vertical && before) r.size.width = at - r.origin.x;
  if (vertical && !before) r = CGRectMake(at, r.origin.y, CGRectGetMaxX(r) - at, r.size.height);
  if (!vertical && before) r.size.height = at - r.origin.y;
  if (!vertical && !before) r = CGRectMake(r.origin.x, at, r.size.width, CGRectGetMaxY(r) - at);
  return r;
}

enum { MAX_SHARING = 8 };
typedef struct {
  bool vertical;
  double at;
  int n;
  bool before[MAX_SHARING];
} Divider;

// The edge between windows Ledge placed next to each other, if the press is on one. `sharing`
// receives the windows on both sides of it.
static Divider divider_at(CGPoint p, NSMutableArray<LedgePlaced *> *sharing) {
  for (int v = 1; v >= 0; v--) {
    bool vertical = v;
    double pos = vertical ? p.x : p.y, along = vertical ? p.y : p.x;
    for (LedgePlaced *a in gPlaced) {
      CGRect r = a->to;
      double at = edge(r, vertical, true);
      double lo = vertical ? CGRectGetMinY(r) : CGRectGetMinX(r), hi = vertical ? CGRectGetMaxY(r) : CGRectGetMaxX(r);
      if (fabs(pos - at) > DIVIDER_REACH || along < lo || along >= hi) continue;
      Divider d = {.vertical = vertical, .at = at};
      bool both = false;
      [sharing removeAllObjects];
      for (LedgePlaced *b in gPlaced) {
        CGRect o = b->to;
        double olo = vertical ? CGRectGetMinY(o) : CGRectGetMinX(o), ohi = vertical ? CGRectGetMaxY(o) : CGRectGetMaxX(o);
        // Side by side with the pressed window, not just lined up with it somewhere else.
        if (olo >= hi || ohi <= lo || d.n == MAX_SHARING) continue;
        bool before = fabs(edge(o, vertical, true) - at) < 2, after = fabs(edge(o, vertical, false) - at) < 2;
        CGRect is_at;
        // Only windows still where Ledge put them.
        if (!(before || after) || !get_frame(b->window, &is_at) || !near(is_at, o)) continue;
        d.before[d.n++] = before;
        [sharing addObject:b];
        both |= !before;
      }
      if (both && [sharing containsObject:a]) return d;
    }
  }
  return (Divider){0};
}

static bool button_down(void) {
  return CGEventSourceButtonState(kCGEventSourceStateCombinedSessionState, kCGMouseButtonLeft);
}

// Follows a drag: whichever window macOS is resizing leads, the others follow.
static void follow(CGPoint p) {
  NSMutableArray<LedgePlaced *> *sharing = [NSMutableArray new];
  Divider d = divider_at(p, sharing);
  if (!d.n) return;
  double first[MAX_SHARING], at = d.at;
  for (int i = 0; i < d.n; i++) {
    CGRect f;
    first[i] = get_frame(sharing[(NSUInteger)i]->window, &f) ? edge(f, d.vertical, d.before[i]) : NAN;
  }
  int lead = -1;
  while (button_down()) {
    @autoreleasepool {
      usleep(15000);
      CGRect f[MAX_SHARING];
      bool there[MAX_SHARING];
      for (int i = 0; i < d.n; i++) {
        there[i] = get_frame(sharing[(NSUInteger)i]->window, &f[i]);
        if (lead < 0 && there[i] && fabs(edge(f[i], d.vertical, d.before[i]) - first[i]) > 1) lead = i;
      }
      if (lead < 0 || !there[lead]) continue;  // a click that doesn't drag moves nothing
      double to = edge(f[lead], d.vertical, d.before[lead]);
      if (fabs(to - at) <= 1) continue;
      for (int i = 0; i < d.n; i++) {
        // Apps that size in steps (Terminal) land a few points off; leave them be.
        if (i == lead || !there[i] || fabs(edge(f[i], d.vertical, d.before[i]) - to) <= 3) continue;
        set_frame(sharing[(NSUInteger)i]->window, with_edge(f[i], d.vertical, d.before[i], to));
      }
      at = to;
    }
  }
  // Remember the new sizes, so swiping down still puts them back.
  for (LedgePlaced *s in sharing) get_frame(s->window, &s->to);
}

// ---------- keyboard ----------

// Control-Option shortcuts, close to the usual window managers'. macOS hands over exactly these
// keys and no others.
static const struct {
  UInt32 key;
  WindowMove move;
} KEYS[] = {
    {kVK_LeftArrow, {.dir = DIR_LEFT}},
    {kVK_RightArrow, {.dir = DIR_RIGHT}},
    {kVK_UpArrow, {.dir = DIR_UP}},
    {kVK_Return, {.dir = DIR_UP}},
    {kVK_DownArrow, {.dir = DIR_DOWN}},
    {kVK_ANSI_U, {.dir = DIR_UP_LEFT}},
    {kVK_ANSI_I, {.dir = DIR_UP_RIGHT}},
    {kVK_ANSI_J, {.dir = DIR_DOWN_LEFT}},
    {kVK_ANSI_K, {.dir = DIR_DOWN_RIGHT}},
    {kVK_ANSI_D, {.part = {{0, 0}, {1.0 / 3, 1}}}},
    {kVK_ANSI_F, {.part = {{1.0 / 3, 0}, {1.0 / 3, 1}}}},
    {kVK_ANSI_G, {.part = {{2.0 / 3, 0}, {1.0 / 3, 1}}}},
    {kVK_ANSI_E, {.part = {{0, 0}, {2.0 / 3, 1}}}},
    {kVK_ANSI_T, {.part = {{1.0 / 3, 0}, {2.0 / 3, 1}}}},
    {kVK_ANSI_C, {.dir = DIR_NONE}},
};
enum { KEY_COUNT = sizeof KEYS / sizeof *KEYS, HOT_KEY_SIGNATURE = 'Ldge' };

static OSStatus hot_key(EventHandlerCallRef next, EventRef event, void *context) {
  (void)next;
  (void)context;
  EventHotKeyID id_ = {0};
  GetEventParameter(event, kEventParamDirectObject, typeEventHotKeyID, NULL, sizeof id_, NULL, &id_);
  if (id_.signature != HOT_KEY_SIGNATURE || id_.id >= KEY_COUNT) return eventNotHandledErr;
  WindowMove m = KEYS[id_.id].move;
  dispatch_async(queue(), ^{
    @autoreleasepool {
      id app = get(system_wide(), @"AXFocusedApplication");
      id focused = app ? get(app, @"AXFocusedWindow") : nil;
      id window = focused ? window_of(focused) : nil;
      if (window) carry_out(window, plan(window, m));
    }
  });
  return noErr;
}

static void set_keys(bool on) {
  static EventHotKeyRef keys[KEY_COUNT];
  static bool registered;
  if (on == registered) return;
  registered = on;
  if (on) {
    static dispatch_once_t once;
    dispatch_once(&once, ^{
      EventTypeSpec pressed = {kEventClassKeyboard, kEventHotKeyPressed};
      InstallEventHandler(GetApplicationEventTarget(), hot_key, 1, &pressed, NULL, NULL);
    });
  }
  for (UInt32 i = 0; i < KEY_COUNT; i++) {
    if (on) {
      EventHotKeyID id_ = {HOT_KEY_SIGNATURE, i};
      RegisterEventHotKey(KEYS[i].key, controlKey | optionKey, id_, GetApplicationEventTarget(), 0, &keys[i]);
    } else if (keys[i]) {
      UnregisterEventHotKey(keys[i]);
      keys[i] = NULL;
    }
  }
}

// Main thread. Clicks are watched only while there is an edge between two windows to drag.
void windows_settings_changed(void) {
  static id monitor;
  Settings s = settings_get();
  set_keys(s.enabled && s.window_keys);
  bool watch = s.enabled && s.drag_dividers && atomic_load(&gPlacedCount) > 1;
  if (watch && !monitor) {
    monitor = [NSEvent addGlobalMonitorForEventsMatchingMask:NSEventMaskLeftMouseDown handler:^(NSEvent *event) {
      CGEventRef e = event.CGEvent;
      if (!e) return;
      CGPoint p = CGEventGetLocation(e);
      dispatch_async(queue(), ^{
        @autoreleasepool {
          if (button_down()) follow(p);
        }
      });
    }];
  } else if (!watch && monitor) {
    [NSEvent removeMonitor:monitor];
    monitor = nil;
  }
}
