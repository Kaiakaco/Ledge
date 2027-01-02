// The guide: what Ledge is, the one permission it needs, every gesture tried once, and the gestures
// at a glance. It opens by itself the first time, and later from "How to Use Ledge".
#import "ui.h"

#define WIDTH 480.0
#define HEIGHT 556.0
#define MARGIN 40.0

typedef enum { PAGE_WELCOME, PAGE_ACCESS, PAGE_PRACTICE, PAGE_GLANCE, PAGE_NEWS } Page;

// One gesture to try.
@interface LedgeTask : NSObject {
 @public
  PadZone zone;
  EdgeControl control;
  bool tap;  // or a slide
  NSString *title, *text, *done, *after;
}
@end
@implementation LedgeTask
@end

static LedgeTask *task(PadZone zone, EdgeControl control, bool tap, NSString *title, NSString *text, NSString *done,
                       NSString *after) {
  LedgeTask *t = [LedgeTask new];
  t->zone = zone;
  t->control = control;
  t->tap = tap;
  t->title = title;
  t->text = text;
  t->done = done;
  t->after = after;
  return t;
}

// ---------- pictures ----------

// Ledge's line in System Settings, being switched on.
@interface LedgeSwitchPicture : LedgeFlipped
@property(nonatomic) double on;  // 0..1
@end

@implementation LedgeSwitchPicture
- (void)drawRect:(NSRect)dirty {
  (void)dirty;
  NSRect b = self.bounds;
  fill(b, 14, ink(0.05));
  [@"Accessibility" drawAtPoint:NSMakePoint(20, 16) withAttributes:text_style(14, NSFontWeightBold, NSColor.labelColor)];
  // Two other apps, faint, and Ledge between them.
  for (int i = 0; i < 3; i++) {
    NSRect row = NSMakeRect(16, 48 + i * 50, b.size.width - 32, 44);
    BOOL mine = i == 1;
    fill(row, 9, ink(mine ? 0.08 : 0.035));
    double y = NSMidY(row), x = NSMaxX(row) - 52;
    NSRect icon = NSMakeRect(row.origin.x + 12, y - 14, 28, 28);
    if (mine) {
      [NSApp.applicationIconImage drawInRect:icon fromRect:NSZeroRect operation:NSCompositingOperationSourceOver fraction:1
                              respectFlipped:YES hints:nil];
      [@"Ledge" drawAtPoint:NSMakePoint(icon.origin.x + 38, y - 9) withAttributes:text_style(14, NSFontWeightMedium, NSColor.labelColor)];
    } else {
      fill(NSInsetRect(icon, 2, 2), 6, ink(0.08));
      fill(NSMakeRect(icon.origin.x + 38, y - 4, i ? 92 : 70, 8), 4, ink(0.08));
    }
    double on = mine ? _on : 0;
    NSRect track = NSMakeRect(x, y - 11, 40, 22);
    fill(track, 11, ink(mine ? 0.18 : 0.08));
    if (on > 0) fill(track, 11, [NSColor.controlAccentColor colorWithAlphaComponent:on]);
    fill(NSMakeRect(x + 2 + 18 * on, y - 9, 18, 18), 9, [NSColor colorWithWhite:1 alpha:mine ? 1 : 0.5]);
  }
}
@end

// How many gestures are done.
@interface LedgeDots : LedgeFlipped
@property(nonatomic) NSUInteger count, done;
@end

@implementation LedgeDots
- (void)drawRect:(NSRect)dirty {
  (void)dirty;
  double gap = 18, x = NSMidX(self.bounds) - gap * (double)(_count - 1) / 2, y = NSMidY(self.bounds);
  for (NSUInteger i = 0; i < _count; i++, x += gap)
    fill(NSMakeRect(x - 4, y - 4, 8, 8), 4, i < _done ? NSColor.controlAccentColor : ink(i == _done ? 0.35 : 0.14));
}
@end

// ---------- the guide ----------

@interface LedgeGuide () <NSWindowDelegate>
@end

@implementation LedgeGuide {
  NSWindow *_window;
  LedgeFlipped *_root;
  NSTimer *_beat;
  Page _page;
  double _since;  // when this page or gesture came up

  LedgeTrackpadView *_pad;
  LedgeSwitchPicture *_picture;
  LedgeDots *_dots;
  NSTextField *_title, *_text;
  NSButton *_main, *_other;
  NSSwitch *_login;

  NSArray<LedgeTask *> *_tasks;
  NSUInteger _at;
  float _low, _high;  // how far this slide went
  int _tips;          // said so far about this gesture
  BOOL _did;          // the gesture was just done; the next one follows
  BOOL _silent;       // practising turned the sound off
  BOOL _asked;        // System Settings was opened
  BOOL _news;         // opened to say what changed
}

+ (LedgeGuide *)shared {
  static LedgeGuide *shared;
  if (!shared) shared = [LedgeGuide new];
  return shared;
}

// ---------- the window ----------

- (void)openFromStart:(BOOL)start {
  _news = NO;
  [self openAt:start ? PAGE_WELCOME : app_trusted() ? PAGE_GLANCE : PAGE_ACCESS];
}

- (void)openNews {
  _news = YES;
  [self openAt:PAGE_NEWS];
}

- (void)openAt:(Page)page {
  if (!_window) {
    _window = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, WIDTH, HEIGHT)
                                          styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskClosable |
                                                    NSWindowStyleMaskFullSizeContentView
                                            backing:NSBackingStoreBuffered
                                              defer:NO];
    _window.releasedWhenClosed = NO;
    _window.title = @"Ledge";
    _window.titleVisibility = NSWindowTitleHidden;
    _window.titlebarAppearsTransparent = YES;
    _window.movableByWindowBackground = YES;
    _window.delegate = self;
    _root = [[LedgeFlipped alloc] initWithFrame:NSMakeRect(0, 0, WIDTH, HEIGHT)];
    _window.contentView = _root;
    [_window center];
    _asked = NO;
  }
  // While the guide is open Ledge is an ordinary app: in the Dock, and easy to find again after
  // System Settings has covered it.
  if (!NSApp.mainMenu) NSApp.mainMenu = [self appMenu];
  [NSApp setActivationPolicy:NSApplicationActivationPolicyRegular];
  ui_watch(WATCH_GUIDE, true);
  _window.appearance = chosen_look();
  [self go:page];
  [self comeForward];
  if (!_beat) {
    _beat = [NSTimer timerWithTimeInterval:1.0 / 30 target:self selector:@selector(beat:) userInfo:nil repeats:YES];
    [NSRunLoop.mainRunLoop addTimer:_beat forMode:NSRunLoopCommonModes];
  }
}

- (void)comeForward {
  [NSApp activateIgnoringOtherApps:YES];
  [_window makeKeyAndOrderFront:nil];
  [_window orderFrontRegardless];  // macOS may not let Ledge take over from System Settings
}

// Next to System Settings, which opens in the middle: still readable, and off the switch in question.
- (void)stepAside {
  NSRect frame = _window.frame;
  frame.origin.x = NSMinX((_window.screen ?: NSScreen.mainScreen).visibleFrame) + 16;
  _window.level = NSFloatingWindowLevel;
  [_window setFrame:frame display:YES animate:YES];
}

- (void)stepBack {
  if (_window.level == NSNormalWindowLevel) return;
  _window.level = NSNormalWindowLevel;
  [_window center];
}

- (NSMenu *)appMenu {
  NSMenu *bar = [[NSMenu alloc] initWithTitle:@""], *app = [[NSMenu alloc] initWithTitle:@"Ledge"];
  [app addItemWithTitle:@"Close Window" action:@selector(performClose:) keyEquivalent:@"w"];
  [app addItem:NSMenuItem.separatorItem];
  [app addItemWithTitle:@"Quit Ledge" action:@selector(terminate:) keyEquivalent:@"q"];
  NSMenuItem *item = [[NSMenuItem alloc] initWithTitle:@"Ledge" action:NULL keyEquivalent:@""];
  item.submenu = app;
  [bar addItem:item];
  return bar;
}

- (void)windowWillClose:(NSNotification *)note {
  (void)note;
  [_beat invalidate];
  _beat = nil;
  ui_watch(WATCH_GUIDE, false);
  [self soundBack];
  // What the switch shows is what happens, however the window is closed.
  if (_page == PAGE_GLANCE && (_login.state == NSControlStateValueOn) != app_login_item())
    app_set_login_item(_login.state == NSControlStateValueOn);
  // Closing it counts as having seen it, unless Ledge can't work yet.
  if (app_trusted()) [self welcomed];
  NSWindow *old = _window;
  _window = nil;
  [self forgetPage];
  _root = nil;
  _page = PAGE_WELCOME;  // nothing to practise any more
  dispatch_async(dispatch_get_main_queue(), ^{
    (void)old;
    if (!self->_window) [NSApp setActivationPolicy:NSApplicationActivationPolicyAccessory];  // the menu bar only
  });
}

- (void)welcomed {
  Settings s = settings_get();
  if (s.welcomed) return;
  s.welcomed = true;
  settings_set(s);
}

// ---------- pages ----------

- (void)forgetPage {
  _pad = nil;
  _picture = nil;
  _dots = nil;
  _title = _text = nil;
  _main = _other = nil;
  _login = nil;
}

- (void)go:(Page)page {
  [self soundBack];
  _page = page;
  _since = now();
  [self forgetPage];
  for (NSView *v in [_root.subviews copy]) [v removeFromSuperview];
  switch (page) {
    case PAGE_WELCOME: [self buildWelcome]; break;
    case PAGE_ACCESS: [self buildAccess]; break;
    case PAGE_PRACTICE: [self buildPractice]; break;
    case PAGE_GLANCE: [self buildGlance]; break;
    case PAGE_NEWS: [self buildNews]; break;
  }
  [self refresh];
}

- (void)addPad {
  _pad = [[LedgeTrackpadView alloc] initWithFrame:NSMakeRect(MARGIN, 48, WIDTH - 2 * MARGIN, 250)];
  [_root addSubview:_pad];
}

// The same place for words on every page with a picture, so nothing jumps.
- (void)say:(NSString *)title text:(NSString *)text {
  [_title removeFromSuperview];
  [_text removeFromSuperview];
  _title = label(title, 23, NSFontWeightBold, NO);
  _text = label(text, 14, NSFontWeightRegular, YES);
  _title.alignment = _text.alignment = NSTextAlignmentCenter;
  double y = 322;
  y += place(_title, 24, y, WIDTH - 48) + 8;
  place(_text, 52, y, WIDTH - 104);
  [_root addSubview:_title];
  [_root addSubview:_text];
}

- (void)button:(NSString *)title does:(SEL)action {
  _main = [NSButton buttonWithTitle:title target:self action:action];
  _main.controlSize = NSControlSizeLarge;
  _main.keyEquivalent = @"\r";
  [_main sizeToFit];
  NSSize s = NSMakeSize(fmax(_main.frame.size.width + 24, 190), fmax(_main.frame.size.height, 30));
  _main.frame = NSMakeRect(round((WIDTH - s.width) / 2), HEIGHT - 74, s.width, s.height);
  [_root addSubview:_main];
}

- (void)smallButton:(NSString *)title does:(SEL)action {
  _other = [NSButton buttonWithTitle:title target:self action:action];
  _other.bordered = NO;
  _other.contentTintColor = NSColor.secondaryLabelColor;
  _other.font = [NSFont systemFontOfSize:12];
  [_other sizeToFit];
  double w = _other.frame.size.width + 16;
  _other.frame = NSMakeRect(round((WIDTH - w) / 2), HEIGHT - 36, w, 22);
  [_root addSubview:_other];
}

- (void)buildWelcome {
  [self addPad];
  [self say:@"Welcome to Ledge"
       text:@"The edges of your trackpad are now controls. Slide a finger along them to change the volume, the brightness and more."];
  [self button:@"Get Started" does:@selector(next:)];
}

- (void)buildAccess {
  _tips = 0;
  _picture = [[LedgeSwitchPicture alloc] initWithFrame:NSMakeRect(MARGIN, 72, WIDTH - 2 * MARGIN, 204)];
  [_root addSubview:_picture];
  [self say:@"One switch to turn on"
       text:_asked ? @"Turn on Ledge in the list, and this window goes on by itself.\n\nIf your Mac asks a question first, click Open "
                      "System Settings."
                   : @"Your Mac wants your OK before an app may use the trackpad like this. Click the button, then turn on "
                      "Ledge in the list.\n\nLedge never sees what you type. It only goes online to look for updates."];
  [self button:_asked ? @"Open System Settings Again" : @"Open System Settings" does:@selector(ask:)];
}

- (void)buildPractice {
  Settings s = settings_get();
  if (!s.enabled) {  // nothing to try with Ledge switched off
    s.enabled = true;
    settings_set(s);
  }
  _tasks = [self tasks];
  _at = 0;
  _did = NO;
  [self addPad];
  _dots = [[LedgeDots alloc] initWithFrame:NSMakeRect(0, 458, WIDTH, 14)];
  _dots.count = _tasks.count;
  [_root addSubview:_dots];
  [self smallButton:@"Skip" does:@selector(next:)];
  if (!_tasks.count) {
    [self go:PAGE_GLANCE];
    return;
  }
  [self showTask];
}

// What changed, from Resources/News.txt: one line for each thing. After an update macOS wants the
// permission again, so this is also where that starts.
- (void)buildNews {
  NSString *file = [NSBundle.mainBundle pathForResource:@"News" ofType:@"txt"];
  NSString *news = file ? [NSString stringWithContentsOfFile:file encoding:NSUTF8StringEncoding error:NULL] : nil;
  NSString *version = [NSBundle.mainBundle objectForInfoDictionaryKey:@"CFBundleShortVersionString"] ?: @"";
  NSImageView *icon = [[NSImageView alloc] initWithFrame:NSMakeRect((WIDTH - 84) / 2, 52, 84, 84)];
  icon.image = NSApp.applicationIconImage;
  [_root addSubview:icon];
  _title = label([NSString stringWithFormat:@"Ledge is now %@", version], 23, NSFontWeightBold, NO);
  _title.alignment = NSTextAlignmentCenter;
  double y = 152;
  y += place(_title, 24, y, WIDTH - 48) + 20;
  [_root addSubview:_title];
  for (NSString *line in [news componentsSeparatedByString:@"\n"]) {
    if (!line.length || y > 380) continue;
    NSTextField *dot = label(@"•", 14, NSFontWeightBold, NO), *text = label(line, 14, NSFontWeightRegular, NO);
    place(dot, 62, y, 14);
    y += place(text, 80, y, WIDTH - 80 - 56) + 11;
    [_root addSubview:dot];
    [_root addSubview:text];
  }
  bool ready = app_trusted();
  _text = label(ready ? @"Everything is ready to use." : @"One thing is left: your Mac wants you to switch on the permission for the new version.", 13,
                NSFontWeightRegular, YES);
  _text.alignment = NSTextAlignmentCenter;
  place(_text, 56, 424, WIDTH - 112);
  [_root addSubview:_text];
  [self button:ready ? @"Done" : @"Continue" does:@selector(next:)];
}

// The gestures at a glance, with the two things people most often want to change.
- (void)buildGlance {
  Settings s = settings_get();
  double y = 46;
  _title = label(s.welcomed ? @"How to use Ledge" : @"You’re all set", 23, NSFontWeightBold, NO);
  _title.alignment = NSTextAlignmentCenter;
  y += place(_title, 24, y, WIDTH - 48) + 18;
  [_root addSubview:_title];

  NSString *bottom = s.bottom_seek ? @"Tap the middle to play or pause, or the sides to skip. Drag to move through the song"
                                   : @"Swipe for the next or previous song";
  if (s.right) y = [self glance:1u << PAD_RIGHT name:@"Right edge" does:use_name(s.right) at:y];
  if (s.left) y = [self glance:1u << PAD_LEFT name:@"Left edge" does:use_name(s.left) at:y];
  if (s.top_strip) y = [self glance:1u << PAD_TOP name:@"Top edge" does:@"Keyboard light" at:y];
  if (s.media_strip) y = [self glance:1u << PAD_BOTTOM name:@"Bottom edge" does:bottom at:y];
  unsigned corners = 0;
  NSMutableArray<NSString *> *names = [NSMutableArray new], *each = [NSMutableArray new];
  for (int k = 0; k < CORNER_COUNT; k++) {
    if (s.corner[k] == ACT_NONE) continue;
    NSString *name = corner_name((Corner)k), *does = in_a_sentence(action_name(s.corner[k]));
    corners |= 1u << pad_corner((Corner)k);
    [names addObject:name];
    [each addObject:[NSString stringWithFormat:@"%@: %@", [name stringByReplacingOccurrencesOfString:@" corner" withString:@""], does]];
  }
  if (names.count == 1) {
    NSString *does = [[each[0] componentsSeparatedByString:@": "][1] description];
    y = [self glance:corners name:names[0] does:[@"Double-tap: " stringByAppendingString:does] at:y];
  } else if (names.count) {
    y = [self glance:corners name:@"Corners, double-tap" does:[each componentsJoinedByString:@". "] at:y];
  }

  y = fmax(y + 6, 348);
  _login = [NSSwitch new];
  _login.state = !s.welcomed || app_login_item() ? NSControlStateValueOn : NSControlStateValueOff;
  _login.target = self;
  _login.action = @selector(toggleLogin:);
  y = [self choice:@"Open Ledge when I log in" control:_login at:y];
  NSSwitch *windows = [NSSwitch new];
  windows.state = s.window_gestures ? NSControlStateValueOn : NSControlStateValueOff;
  windows.target = self;
  windows.action = @selector(toggleWindows:);
  y = [self choice:@"Move windows by swiping their title bar" control:windows at:y];
  _text = label(app_brink_runs() ? @"Brink is running too, so every slide counts twice. Quit it from its icon at the top of your screen."
                                 : @"To change anything, click the trackpad icon at the top of your screen. Can’t see it? Open Ledge again.",
                12, NSFontWeightRegular, YES);
  _text.alignment = NSTextAlignmentCenter;
  place(_text, 60, y + 8, WIDTH - 120);
  [_root addSubview:_text];
  [self button:@"Done" does:@selector(next:)];
  [self smallButton:@"Try the gestures" does:@selector(practise:)];
}

- (double)glance:(unsigned)zones name:(NSString *)name does:(NSString *)what at:(double)y {
  LedgeMiniPad *mini = [[LedgeMiniPad alloc] initWithFrame:NSMakeRect(MARGIN + 6, y + 1, 50, 33)];
  mini.zones = zones;
  [_root addSubview:mini];
  double x = MARGIN + 72, w = WIDTH - MARGIN - x;
  NSTextField *a = label(name, 13.5, NSFontWeightSemibold, NO), *b = label(what, 12, NSFontWeightRegular, YES);
  double h = place(a, x, y, w);
  h += place(b, x, y + h, w);
  [_root addSubview:a];
  [_root addSubview:b];
  return y + fmax(h, 36) + 11;
}

- (double)choice:(NSString *)name control:(NSSwitch *)control at:(double)y {
  control.controlSize = NSControlSizeSmall;
  [control sizeToFit];
  NSSize c = control.frame.size;
  if (c.width < 20 || c.height < 12) c = NSMakeSize(38, 22);
  NSTextField *l = label(name, 13, NSFontWeightRegular, NO);
  double h = place(l, MARGIN + 6, y, WIDTH - 2 * MARGIN - c.width - 20);
  control.frame = NSMakeRect(WIDTH - MARGIN - 6 - c.width, round(y + (h - c.height) / 2), c.width, c.height);
  control.accessibilityLabel = name;
  [_root addSubview:l];
  [_root addSubview:control];
  return y + fmax(h, c.height) + 9;
}

// ---------- practice ----------

- (NSArray<LedgeTask *> *)tasks {
  Settings s = settings_get();
  NSMutableArray *all = [NSMutableArray new];
  // What someone may have switched on since, and would be stuck without.
  NSString *hold = s.require_modifier ? @"Hold Fn or ⌥. " : @"", *low = s.area == AREA_WHOLE ? @"" : @" Start near the bottom.";
  for (int i = 0; i < 2; i++) {
    EdgeUse use = i ? s.left : s.right;
    if (!use) continue;
    BOOL second = all.count > 0;
    NSString *what = use == EDGE_VOLUME ? @"the volume" : @"the brightness of your screen";
    NSString *how = second ? @"The same on the other side. This one changes %@." : @"One finger, up and down, right at the edge of your trackpad. It changes %@.";
    LedgeTask *t = task(i ? PAD_LEFT : PAD_RIGHT, use == EDGE_VOLUME ? CTL_VOLUME : CTL_BRIGHTNESS, false,
                        second ? @"Now the left edge" : i ? @"Slide along the left edge" : @"Slide along the right edge",
                        [hold stringByAppendingString:[[NSString stringWithFormat:how, what] stringByAppendingString:low]],
                        use == EDGE_VOLUME ? @"That’s the volume" : @"That’s the brightness", @"Nicely done.");
    [all addObject:t];
  }
  if (s.media_strip && s.bottom_seek) {
    [all addObject:task(PAD_BOTTOM, CTL_MEDIA, true,
                        s.double_tap_play ? @"Double-tap the bottom edge, in the middle" : @"Tap the bottom edge, in the middle",
                        [hold stringByAppendingString:@"A light tap plays or pauses your music or video. You can also drag along this edge to "
                                                       "move through it."],
                        @"That’s play and pause", @"It works whenever something is playing.")];
  } else if (s.media_strip) {
    [all addObject:task(PAD_BOTTOM, CTL_MEDIA, false, @"Swipe along the bottom edge",
                        [hold stringByAppendingString:@"To the right for the next song, to the left for the one before."],
                        @"That changes the song", @"It works whenever something is playing.")];
  }
  int corner = s.corner[CORNER_TR] != ACT_NONE ? CORNER_TR : -1;
  for (int k = 0; k < CORNER_COUNT && corner < 0; k++)
    if (s.corner[k] != ACT_NONE) corner = k;
  if (corner >= 0) {
    CornerAction a = s.corner[corner];
    NSString *does = a == ACT_MUTE ? @"Two quick taps, right in the corner, turn the sound off."
                                   : [NSString stringWithFormat:@"Two quick taps, right in the corner. This one is set to: %@.",
                                                                in_a_sentence(action_name(a))];
    [all addObject:task(pad_corner((Corner)corner), CTL_MEDIA, true,
                        [NSString stringWithFormat:@"Double-tap the %@", in_a_sentence(corner_name((Corner)corner))],
                        [hold stringByAppendingString:does],
                        a == ACT_MUTE ? @"The sound is back on" : @"That’s the corner", @"You know everything you need.")];
  }
  return all;
}

- (void)showTask {
  LedgeTask *t = _tasks[_at];
  _did = NO;
  _tips = 0;
  _low = 2;
  _high = -2;
  _since = now();
  [self say:t->title text:t->text];
  _pad.glow = t->zone;
  _dots.done = _at;
  _dots.needsDisplay = YES;
  [self refresh];
}

- (void)didTask {
  if (_did || _page != PAGE_PRACTICE) return;
  _did = YES;
  _silent = NO;
  [self say:[_tasks[_at]->done stringByAppendingString:@" ✓"] text:_tasks[_at]->after];
  _dots.done = _at + 1;
  _dots.needsDisplay = YES;
  NSUInteger was = _at;
  dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 1600 * NSEC_PER_MSEC), dispatch_get_main_queue(), ^{
    if (self->_page != PAGE_PRACTICE || self->_at != was || !self->_did) return;
    if (was + 1 < self->_tasks.count) {
      self->_at = was + 1;
      [self showTask];
    } else {
      [self go:PAGE_GLANCE];
    }
  });
}

// Practising must not leave the Mac silent.
- (void)soundBack {
  if (_silent && levels_read().muted) press_aux(AUX_MUTE, false);
  _silent = NO;
}

// ---------- what happens on the trackpad ----------

// The gesture asked for in this part, if it is still to be done.
- (LedgeTask *)wanted:(PadZone)zone {
  return _page == PAGE_PRACTICE && !_did && _tasks[_at]->zone == zone ? _tasks[_at] : nil;
}

- (void)edge:(EdgeControl)control at:(float)at {
  _pad.touched = YES;
  _pad.edge = control;
  _pad.spot = at;
  LedgeTask *t = [self wanted:PAD_RIGHT] ?: [self wanted:PAD_LEFT];
  if (t && t->control == control) {
    _low = fminf(_low, at);
    _high = fmaxf(_high, at);
    if (_high - _low > 0.1f) [self didTask];
  }
  [self refresh];
}

- (void)edgeEnd {
  _pad.touched = NO;
  _low = 2;
  _high = -2;
  [self refresh];
}

- (void)media:(MediaKey)key {
  LedgeTask *t = [self wanted:PAD_BOTTOM];
  if (!t) return;
  if (t->tap && key != KEY_PLAY_PAUSE) {
    [self say:t->title text:@"That was the side of the edge, which skips to another song. Tap nearer the middle."];
  } else {
    [self didTask];
  }
}

- (void)corner:(Corner)k {
  _pad.flashing = (int)k;
  _pad.needsDisplay = YES;
  dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 500 * NSEC_PER_MSEC), dispatch_get_main_queue(), ^{
    self->_pad.flashing = -1;
    self->_pad.needsDisplay = YES;
  });
  if (![self wanted:pad_corner(k)]) return;
  if (settings_get().corner[k] != ACT_MUTE) {
    [self didTask];
    return;
  }
  // It takes a moment until the Mac says whether it is silent now.
  dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 300 * NSEC_PER_MSEC), dispatch_get_main_queue(), ^{
    if (![self wanted:pad_corner(k)]) return;
    if (levels_read().muted) {
      self->_silent = YES;
      [self say:@"The sound is off" text:@"Double-tap the corner again to turn it back on."];
    } else {
      [self didTask];
    }
  });
}

- (void)accessChanged {
  if (_page == PAGE_ACCESS && app_trusted()) {
    [self stepBack];
    [self go:_news ? PAGE_NEWS : settings_get().welcomed ? PAGE_GLANCE : PAGE_PRACTICE];
    [self comeForward];
  } else if (_page == PAGE_NEWS) {
    [self go:PAGE_NEWS];
  } else if (_page == PAGE_PRACTICE && !app_trusted()) {
    [self go:PAGE_ACCESS];
  }
}

// ---------- pictures that move ----------

// Where the pretend finger is, `t` seconds in.
static void act_out(LedgeTrackpadView *pad, PadZone zone, bool tap, double t) {
  pad.glow = zone;
  pad.press = -1;
  if (NSWorkspace.sharedWorkspace.accessibilityDisplayShouldReduceMotion) t = 0;
  if (!tap) {
    pad.hint = 0.5 + 0.27 * sin(t * 2.1);
    return;
  }
  pad.hint = 0.5;
  double c = fmod(t, 2.0);
  if (c < 0.4) {
    pad.press = c / 0.4;
  } else if (zone >= PAD_TL && c >= 0.45 && c < 0.85) {
    pad.press = (c - 0.45) / 0.4;
  }
}

- (void)beat:(NSTimer *)timer {
  (void)timer;
  double t = now() - _since;
  if (_page == PAGE_ACCESS) {
    double c = fmod(t, 2.6);
    _picture.on = c < 0.7 ? 0 : c < 0.95 ? (c - 0.7) / 0.25 : 1;
    _picture.needsDisplay = YES;
    if (_asked && !_tips && t > 25) {
      _tips = 1;
      [self say:_title.stringValue
           text:@"Still waiting for the switch.\n\nIs Ledge on already? Turn it off and on again. Is it not in the list? Click + "
                 "and choose Ledge in Applications."];
    }
  } else if (_page == PAGE_WELCOME || _page == PAGE_PRACTICE) {
    [self refresh];
  }
  // Someone may be stuck: say the thing that usually helps.
  if (_page == PAGE_PRACTICE && !_did && !_silent && t > 12 && !_pad.touched) {
    _since = now();
    NSString *help = _tasks[_at]->tap ? @"Not working? Tap lightly, right at the edge, and lift your finger at once."
                                      : @"Not working? Put your finger down right where the trackpad ends, and then slide.";
    if (_tips++) help = @"Still nothing? You can skip this. In Settings, under More Options, Copy Diagnostics tells what is wrong.";
    [self say:_tasks[_at]->title text:help];
  }
}

// The welcome page shows every gesture in turn, on a trackpad of its own.
- (Levels)demo {
  static const struct {
    PadZone zone;
    bool tap;
    const char *name, *how;
  } ACTS[] = {{PAD_RIGHT, false, "Volume", "Right edge"},
              {PAD_LEFT, false, "Brightness", "Left edge"},
              {PAD_BOTTOM, true, "Play or pause", "Bottom edge"},
              {PAD_TR, true, "Mute", "Double-tap a corner"}};
  double t = now() - _since, each = 3;
  int i = (int)(t / each) % 4;
  act_out(_pad, ACTS[i].zone, ACTS[i].tap, fmod(t, each));
  _pad.bigText = @(ACTS[i].name);
  _pad.smallText = @(ACTS[i].how);
  Levels l = {0.5f, 0.6f, false};
  if (i == 0) l.volume = (float)_pad.hint;
  if (i == 1) l.brightness = (float)_pad.hint;
  l.muted = i == 3 && fmod(t, 2 * each) > 1;
  return l;
}

- (void)refresh {
  if (!_pad) return;
  Settings s = settings_get();
  if (_page == PAGE_WELCOME) {
    Settings all = settings_defaults();
    [_pad showSettings:all levels:[self demo]];
    return;
  }
  Levels l = levels_read();
  _pad.bigText = @"";
  _pad.smallText = @"";
  if (_page == PAGE_PRACTICE) {
    LedgeTask *t = _tasks[_at];
    _pad.smallText = _pad.touched || _did ? @"" : @"Try it on your trackpad";
    if (_pad.touched || _did) {
      _pad.hint = _pad.press = -1;
      if (_pad.edge == CTL_VOLUME && l.volume >= 0) _pad.bigText = [NSString stringWithFormat:@"%ld%%", lroundf(l.volume * 100)];
      if (_pad.edge == CTL_BRIGHTNESS && l.brightness >= 0)
        _pad.bigText = [NSString stringWithFormat:@"%ld%%", lroundf(l.brightness * 100)];
    } else {
      act_out(_pad, t->zone, t->tap, now() - _since);
    }
  }
  [_pad showSettings:s levels:l];
}

// ---------- buttons ----------

- (void)next:(id)sender {
  (void)sender;
  switch (_page) {
    case PAGE_WELCOME:
    case PAGE_ACCESS: [self go:app_trusted() ? PAGE_PRACTICE : PAGE_ACCESS]; break;
    case PAGE_PRACTICE: [self go:PAGE_GLANCE]; break;
    case PAGE_GLANCE: [_window close]; break;
    case PAGE_NEWS:
      if (app_trusted()) {
        [_window close];
      } else {
        [self go:PAGE_ACCESS];
      }
      break;
  }
}

- (void)practise:(id)sender {
  (void)sender;
  [self go:PAGE_PRACTICE];
}

- (void)ask:(id)sender {
  (void)sender;
  _asked = YES;
  [self stepAside];
  [self go:PAGE_ACCESS];
  app_request_trust();  // last: if it turns out to be granted already, the guide goes on at once
}

- (void)toggleLogin:(NSSwitch *)sender {
  // The first time it is only a proposal, until Done.
  if (!settings_get().welcomed) return;
  app_set_login_item(sender.state == NSControlStateValueOn);
  sender.state = app_login_item() ? NSControlStateValueOn : NSControlStateValueOff;
}

- (void)toggleWindows:(NSSwitch *)sender {
  Settings s = settings_get();
  s.window_gestures = sender.state == NSControlStateValueOn;
  settings_set(s);
}
@end
