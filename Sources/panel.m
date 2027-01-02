// The menu bar icon and its panel: a switch, the trackpad with what each part does, and the
// settings. The panel is built when it opens and thrown away when it closes.
#import "ui.h"

#include <stddef.h>

#define WIDTH 320.0
#define PAD 16.0
#define INNER (WIDTH - 2 * PAD)
#define PAGE_MAX 560.0

// ---------- controls ----------

// Rows on a rounded background with a line between them.
@interface LedgeGroup : LedgeFlipped
@property(nonatomic, strong) NSMutableArray<NSNumber *> *lines;
@end

@implementation LedgeGroup
- (void)drawRect:(NSRect)dirty {
  (void)dirty;
  fill(self.bounds, 10, ink(0.05));
  for (NSUInteger i = 0; i + 1 < _lines.count; i++) {
    [ink(0.09) setFill];
    NSRectFillUsingOperation(NSMakeRect(12, _lines[i].doubleValue, self.bounds.size.width - 12, 1),
                             NSCompositingOperationSourceOver);
  }
}
@end

// Something that lights up under the pointer.
@interface LedgeRow : LedgeFlipped
@property(nonatomic, copy) void (^over)(BOOL inside);
@end

@implementation LedgeRow {
  NSTrackingArea *_area;
}
- (void)updateTrackingAreas {
  [super updateTrackingAreas];
  if (_area) [self removeTrackingArea:_area];
  _area = [[NSTrackingArea alloc]
      initWithRect:self.bounds
           options:NSTrackingMouseEnteredAndExited | NSTrackingActiveAlways | NSTrackingInVisibleRect
             owner:self
          userInfo:nil];
  [self addTrackingArea:_area];
}
- (void)mouseEntered:(NSEvent *)event {
  (void)event;
  if (_over) _over(YES);
}
- (void)mouseExited:(NSEvent *)event {
  (void)event;
  if (_over) _over(NO);
}
@end

// A line of text to click, like in a menu. It draws itself: NSButton's own title stays empty, or
// AppKit would put it on top.
@interface LedgeMenuRow : NSButton
@property(nonatomic, copy) NSString *name, *symbol;
@end

@implementation LedgeMenuRow {
  NSTrackingArea *_area;
  BOOL _over;
}
- (BOOL)isFlipped {
  return YES;
}
- (BOOL)wantsUpdateLayer {
  return NO;
}
- (void)updateTrackingAreas {
  [super updateTrackingAreas];
  if (_area) [self removeTrackingArea:_area];
  _area = [[NSTrackingArea alloc]
      initWithRect:self.bounds
           options:NSTrackingMouseEnteredAndExited | NSTrackingActiveAlways | NSTrackingInVisibleRect
             owner:self
          userInfo:nil];
  [self addTrackingArea:_area];
}
- (void)mouseEntered:(NSEvent *)event {
  (void)event;
  _over = YES;
  self.needsDisplay = YES;
}
- (void)mouseExited:(NSEvent *)event {
  (void)event;
  _over = NO;
  self.needsDisplay = YES;
}
- (void)drawRect:(NSRect)dirty {
  (void)dirty;
  NSRect b = self.bounds;
  if (_over || self.highlighted) fill(b, 7, ink(self.highlighted ? 0.14 : 0.08));
  draw_symbol(_symbol, NSMakePoint(20, NSMidY(b)), 13, ink(0.6));
  NSDictionary *style = text_style(13, NSFontWeightRegular, NSColor.labelColor);
  double h = [_name sizeWithAttributes:style].height;
  [_name drawAtPoint:NSMakePoint(38, round(NSMidY(b) - h / 2)) withAttributes:style];
}
@end

// ---------- what each part of the trackpad can do ----------

static const EdgeUse SIDE_USES[] = {EDGE_VOLUME, EDGE_BRIGHTNESS, EDGE_OFF};

// In the order of the menu, which is not the order they are stored by.
static const CornerAction CORNER_ACTIONS[] = {
    ACT_NONE,         ACT_MUTE,      ACT_MUTE_MIC,   ACT_PLAY_PAUSE,      ACT_NEXT_TRACK,  ACT_MISSION_CONTROL, ACT_APP_WINDOWS,
    ACT_SHOW_DESKTOP, ACT_SPOTLIGHT, ACT_SCREENSHOT, ACT_SCREENSHOT_AREA, ACT_LOCK_SCREEN, ACT_SLEEP_DISPLAY,
};
_Static_assert(sizeof CORNER_ACTIONS / sizeof *CORNER_ACTIONS == ACT_COUNT, "the menu offers every action");

static NSArray<NSString *> *choices(PadZone zone, const Settings *s, int *now) {
  switch (zone) {
    case PAD_LEFT:
    case PAD_RIGHT: {
      EdgeUse use = zone == PAD_LEFT ? s->left : s->right;
      *now = use == EDGE_VOLUME ? 0 : use == EDGE_BRIGHTNESS ? 1 : 2;
      return @[ @"Volume", @"Brightness", @"Off" ];
    }
    case PAD_TOP: *now = s->top_strip ? 0 : 1; return @[ @"Keyboard light", @"Off" ];
    case PAD_BOTTOM:
      *now = !s->media_strip ? 2 : s->bottom_seek ? 0 : 1;
      return @[ @"Play, pause and skip", @"Swipe to change song", @"Off" ];
    case PAD_NONE: *now = 0; return [NSArray new];
    default: break;
  }
  *now = 0;
  NSMutableArray *all = [NSMutableArray new];
  for (int i = 0; i < ACT_COUNT; i++) {
    [all addObject:action_name(CORNER_ACTIONS[i])];
    if (CORNER_ACTIONS[i] == s->corner[zone - PAD_TL]) *now = i;
  }
  return all;
}

static void choose(PadZone zone, int i) {
  Settings s = settings_get();
  if (zone == PAD_LEFT || zone == PAD_RIGHT) {
    EdgeUse *mine = zone == PAD_LEFT ? &s.left : &s.right, *other = zone == PAD_LEFT ? &s.right : &s.left;
    // Giving one side what the other one does makes them trade places.
    if (SIDE_USES[i] != EDGE_OFF && SIDE_USES[i] == *other) *other = *mine;
    *mine = SIDE_USES[i];
  } else if (zone == PAD_TOP) {
    s.top_strip = i == 0;
  } else if (zone == PAD_BOTTOM) {
    s.media_strip = i < 2;
    if (i < 2) s.bottom_seek = i == 0;
  } else if (zone >= PAD_TL) {
    s.corner[zone - PAD_TL] = CORNER_ACTIONS[i];
  }
  settings_set(s);
}

static NSString *zone_name(PadZone zone) {
  return zone == PAD_LEFT     ? @"Left edge"
         : zone == PAD_RIGHT  ? @"Right edge"
         : zone == PAD_TOP    ? @"Top edge"
         : zone == PAD_BOTTOM ? @"Bottom edge"
         : zone >= PAD_TL     ? corner_name((Corner)(zone - PAD_TL))
                              : @"";
}

// ---------- the panel ----------

// Something to sort out, most pressing first.
enum { BANNER_NONE, BANNER_ACCESS, BANNER_BRINK, BANNER_UPDATE, BANNER_UPDATING };

@interface LedgePanel () <NSPopoverDelegate>
@end

@implementation LedgePanel {
  NSStatusItem *_item;
  NSPopover *_popover;
  NSView *_root;
  double _closed;  // when it last closed
  id _outside;     // closes it on a click anywhere else
  NSTimer *_looking;

  BOOL _showingSettings, _more;
  LedgeTrackpadView *_pad;
  NSMutableDictionary<NSNumber *, NSPopUpButton *> *_menus;  // by part of the trackpad
  NSSwitch *_switch;
  NSTextField *_status;
  NSScrollView *_scroll;
  PadZone _pointing;
  double _readoutUntil;
  int _banner;  // as last built
}

+ (LedgePanel *)shared {
  static LedgePanel *shared;
  if (!shared) shared = [LedgePanel new];
  return shared;
}

// ---------- the menu bar icon ----------

- (void)install {
  _item = [NSStatusBar.systemStatusBar statusItemWithLength:NSSquareStatusItemLength];
  NSImage *icon = [NSImage imageWithSize:NSMakeSize(18, 18) flipped:NO drawingHandler:^BOOL(NSRect r) {
    (void)r;
    [NSColor.blackColor set];
    NSBezierPath *pad = rounded(NSMakeRect(1.25, 3.25, 15.5, 11.5), 3);
    pad.lineWidth = 1.5;
    [pad stroke];
    [rounded(NSMakeRect(12, 5.75, 2.25, 6.5), 1.125) fill];
    return YES;
  }];
  icon.template = YES;
  NSStatusBarButton *b = _item.button;
  b.image = icon;
  b.toolTip = @"Ledge";
  b.accessibilityLabel = @"Ledge";
  b.target = self;
  b.action = @selector(clicked:);
  [b sendActionOn:NSEventMaskLeftMouseUp | NSEventMaskRightMouseUp];
  [self settingsChanged];
}

- (void)clicked:(id)sender {
  (void)sender;
  NSEvent *e = NSApp.currentEvent;
  if (e.type == NSEventTypeRightMouseUp || (e.modifierFlags & NSEventModifierFlagControl)) {
    // A menu shown this way belongs to the icon only while it is open.
    _item.menu = [self shortcuts];
    [_item.button performClick:nil];
    _item.menu = nil;
  } else if (_popover.shown) {
    [_popover performClose:nil];
  } else if (now() - _closed > 0.25) {  // the click that closed it shouldn't open it again
    [self open];
  }
}

- (NSMenu *)shortcuts {
  NSMenu *m = [[NSMenu alloc] initWithTitle:@""];
  bool on = settings_get().enabled;
  [m addItemWithTitle:on ? @"Turn Ledge Off" : @"Turn Ledge On" action:@selector(toggleEnabled:) keyEquivalent:@""];
  [m addItem:NSMenuItem.separatorItem];
  if (updates_ready()) [m addItemWithTitle:[NSString stringWithFormat:@"Update to Ledge %@…", updates_ready()] action:@selector(update:) keyEquivalent:@""];
  [m addItemWithTitle:@"How to Use Ledge" action:@selector(help:) keyEquivalent:@""];
  [m addItemWithTitle:@"Settings…" action:@selector(openSettings:) keyEquivalent:@""];
  [m addItem:NSMenuItem.separatorItem];
  [m addItemWithTitle:@"Quit Ledge" action:@selector(quit:) keyEquivalent:@""];
  for (NSMenuItem *i in m.itemArray) i.target = self;
  return m;
}

- (void)open {
  if (_popover.shown || !_item.button) return;
  _showingSettings = _more = NO;
  [self show];
}

- (void)openSettings:(id)sender {
  (void)sender;
  if (_popover.shown) return;
  _showingSettings = YES;
  _more = NO;
  [self show];
}

- (void)show {
  _root = [[LedgeFlipped alloc] initWithFrame:NSMakeRect(0, 0, WIDTH, 100)];
  NSViewController *c = [NSViewController new];
  c.view = _root;
  _popover = [NSPopover new];
  _popover.behavior = NSPopoverBehaviorTransient;
  _popover.delegate = self;
  _popover.contentViewController = c;
  _popover.appearance = chosen_look();
  [self build];
  ui_watch(WATCH_PANEL, true);
  [NSApp activateIgnoringOtherApps:YES];
  [_popover showRelativeToRect:_item.button.bounds ofView:_item.button preferredEdge:NSRectEdgeMinY];
  [_root.window makeKeyWindow];
  __weak LedgePanel *me = self;
  _outside = [NSEvent addGlobalMonitorForEventsMatchingMask:NSEventMaskLeftMouseDown | NSEventMaskRightMouseDown
                                                    handler:^(NSEvent *e) {
                                                      (void)e;
                                                      [me close];
                                                    }];
  // Keys, Control Center and other apps change levels too.
  _looking = [NSTimer scheduledTimerWithTimeInterval:0.5 target:self selector:@selector(look) userInfo:nil repeats:YES];
  input_recheck();
}

- (void)close {
  [_popover performClose:nil];
}

- (void)popoverDidClose:(NSNotification *)note {
  (void)note;
  ui_watch(WATCH_PANEL, false);
  _closed = now();
  if (_outside) [NSEvent removeMonitor:_outside];
  [_looking invalidate];
  _outside = nil;
  _looking = nil;
  // It is still on its way out of this call: let it go a moment later.
  NSPopover *old = _popover;
  _popover = nil;
  _root = nil;
  [self forgetPage];
  dispatch_async(dispatch_get_main_queue(), ^{ (void)old; });
}

- (void)forgetPage {
  _pad = nil;
  _menus = nil;
  _switch = nil;
  _status = nil;
  _scroll = nil;
  _pointing = PAD_NONE;
}

// ---------- pages ----------

- (void)build {
  BOOL corners = _pad.settingCorners;
  NSPoint scrolled = _scroll.contentView.bounds.origin;
  [self forgetPage];
  for (NSView *v in [_root.subviews copy]) [v removeFromSuperview];
  double h = _showingSettings ? [self buildSettings] : [self buildMain];
  _root.frame = NSMakeRect(0, 0, WIDTH, h);
  _popover.contentSize = NSMakeSize(WIDTH, h);
  if (corners && _pad) [self setCorners:YES];
  if (_scroll) {
    // Back to where it was, but never past the end: the page may be shorter now.
    double most = ((NSView *)_scroll.documentView).frame.size.height - _scroll.contentView.bounds.size.height;
    [_scroll.contentView scrollToPoint:NSMakePoint(0, fmin(scrolled.y, fmax(most, 0)))];
    [_scroll reflectScrolledClipView:_scroll.contentView];
  }
  [self refresh];
}

- (void)flip:(id)sender {
  (void)sender;
  _showingSettings = !_showingSettings;
  _more = NO;
  [self build];
}

- (double)buildMain {
  Settings s = settings_get();
  double y = 13;
  NSTextField *title = label(@"Ledge", 15, NSFontWeightBold, NO);
  y += place(title, PAD - 2, y, 150);
  [_root addSubview:title];
  _status = label(@"", 11, NSFontWeightRegular, YES);
  y += place(_status, PAD - 2, y, 220) + 12;
  [_root addSubview:_status];
  _switch = [NSSwitch new];
  _switch.target = self;
  _switch.action = @selector(toggleEnabled:);
  _switch.accessibilityLabel = @"Ledge";
  [_switch sizeToFit];
  NSSize sw = _switch.frame.size;
  if (sw.width < 20) sw = NSMakeSize(38, 22);
  _switch.frame = NSMakeRect(WIDTH - PAD - sw.width, round(30 - sw.height / 2), sw.width, sw.height);
  [_root addSubview:_switch];

  _banner = [self bannerNeeded];
  if (_banner == BANNER_ACCESS) {
    y += [self banner:@"Ledge needs your permission before it can work." button:@"Set Up…" does:@selector(help:) at:y] + 12;
  } else if (_banner == BANNER_BRINK) {
    y += [self banner:@"Brink is running too, so every slide counts twice." button:@"Quit Brink"
                 does:@selector(quitBrink:)
                   at:y] +
         12;
  } else if (_banner == BANNER_UPDATE) {
    NSString *text = [NSString stringWithFormat:@"Ledge %@ is ready.", updates_ready()];
    y += [self banner:text button:@"Update" does:@selector(update:) at:y] + 12;
  } else if (_banner == BANNER_UPDATING) {
    y += [self banner:@"Getting the new version. Ledge will open again by itself." button:nil does:NULL at:y] + 12;
  }

  _pad = [[LedgeTrackpadView alloc] initWithFrame:NSMakeRect(PAD, y, INNER, 176)];
  __weak LedgePanel *me = self;
  _pad.hovered = ^(PadZone zone) { [me pointAt:zone]; };
  _pad.picked = ^(PadZone zone, NSRect where) { [me pick:zone at:where]; };
  [_root addSubview:_pad];
  y += 176 + 12;

  _menus = [NSMutableDictionary new];
  static const PadZone EDGES[] = {PAD_RIGHT, PAD_LEFT, PAD_TOP, PAD_BOTTOM};
  NSMutableArray *rows = [NSMutableArray new];
  for (int i = 0; i < 4; i++) {
    PadZone zone = EDGES[i];
    int at;
    NSArray *titles = choices(zone, &s, &at);
    NSPopUpButton *p = [self menu:titles now:at does:@selector(chose:)];
    p.tag = zone;
    _menus[@(zone)] = p;
    LedgeRow *row = [self line:zone_name(zone) control:p width:156];
    row.over = ^(BOOL inside) { [me pointAt:inside ? zone : PAD_NONE]; };
    [rows addObject:row];
  }
  NSButton *corners = [NSButton buttonWithTitle:@"Choose…" target:self action:@selector(toggleCorners:)];
  corners.controlSize = NSControlSizeSmall;
  corners.font = [NSFont systemFontOfSize:11];
  [rows addObject:[self line:@"Double-tap a corner" control:corners width:0]];
  y = [self group:rows on:_root at:y] + 8;

  y += [self menuRow:@"How to Use Ledge" symbol:@"questionmark.circle" at:y does:@selector(help:)];
  y += [self menuRow:@"Settings…" symbol:@"gearshape" at:y does:@selector(flip:)];
  y += [self menuRow:@"Quit Ledge" symbol:@"power" at:y does:@selector(quit:)];
  return y + 8;
}

- (int)bannerNeeded {
  return updates_busy()     ? BANNER_UPDATING
         : !app_trusted()   ? BANNER_ACCESS
         : updates_ready()  ? BANNER_UPDATE
         : app_brink_runs() ? BANNER_BRINK
                            : BANNER_NONE;
}

// Something to sort out first, with the button that does it.
- (double)banner:(NSString *)text button:(NSString *)button does:(SEL)action at:(double)top {
  LedgeGroup *card = [[LedgeGroup alloc] initWithFrame:NSMakeRect(PAD, top, INNER, 10)];
  NSButton *b = button ? [NSButton buttonWithTitle:button target:self action:action] : nil;
  [b sizeToFit];
  NSSize size = b ? b.frame.size : NSZeroSize;
  NSTextField *t = label(text, 12, NSFontWeightMedium, NO);
  double h = place(t, 10, 10, INNER - 20 - size.width - 8);
  double all = fmax(h, size.height) + 20;
  t.frame = NSMakeRect(10, round((all - h) / 2), INNER - 20 - size.width - 8, h);
  b.frame = NSMakeRect(INNER - 8 - size.width, round((all - size.height) / 2), size.width, size.height);
  [card addSubview:t];
  if (b) [card addSubview:b];
  card.frame = NSMakeRect(PAD, top, INNER, all);
  [_root addSubview:card];
  return all;
}

- (double)menuRow:(NSString *)name symbol:(NSString *)symbol at:(double)y does:(SEL)action {
  LedgeMenuRow *r = [[LedgeMenuRow alloc] initWithFrame:NSMakeRect(8, y, WIDTH - 16, 28)];
  r.title = @"";
  r.bordered = NO;
  r.name = name;
  r.symbol = symbol;
  r.target = self;
  r.action = action;
  r.accessibilityLabel = name;
  [_root addSubview:r];
  return 28;
}

// ---------- rows ----------

- (double)group:(NSArray<NSView *> *)rows on:(NSView *)page at:(double)y {
  LedgeGroup *g = [[LedgeGroup alloc] initWithFrame:NSMakeRect(PAD, y, INNER, 10)];
  g.lines = [NSMutableArray new];
  double at = 0;
  for (NSView *row in rows) {
    [row setFrameOrigin:NSMakePoint(0, at)];
    [g addSubview:row];
    at += row.frame.size.height;
    [g.lines addObject:@(at)];
  }
  g.frame = NSMakeRect(PAD, y, INNER, at);
  [page addSubview:g];
  return y + at;
}

- (double)section:(NSString *)name on:(NSView *)page at:(double)y rows:(NSArray<NSView *> *)rows {
  NSTextField *title = label(name, 11, NSFontWeightSemibold, YES);
  y += place(title, PAD + 8, y, INNER - 16) + 4;
  [page addSubview:title];
  return [self group:rows on:page at:y] + 14;
}

// One line: a name and a control, `width` wide (0: as wide as it wants to be).
- (LedgeRow *)line:(NSString *)name control:(NSControl *)control width:(double)width {
  [control sizeToFit];
  NSSize c = control.frame.size;
  if (c.height < 12) c.height = 22;
  if (width > 0) c.width = width;
  LedgeRow *row = [[LedgeRow alloc] initWithFrame:NSMakeRect(0, 0, INNER, 32)];
  NSTextField *t = label(name, 12.5, NSFontWeightRegular, NO);
  double h = place(t, 10, 0, INNER - 30 - c.width);
  [t setFrameOrigin:NSMakePoint(10, round((32 - h) / 2))];
  control.frame = NSMakeRect(INNER - 10 - c.width, round((32 - c.height) / 2), c.width, c.height);
  control.accessibilityLabel = name;
  [row addSubview:t];
  [row addSubview:control];
  return row;
}

- (NSView *)row:(NSString *)title about:(NSString *)about control:(NSControl *)control {
  control.controlSize = NSControlSizeSmall;
  [control sizeToFit];
  NSSize c = control.frame.size;
  if (c.width < 20 || c.height < 12) c = NSMakeSize(38, 22);
  double w = INNER - 12 - 12 - c.width - 8, y = 8;
  LedgeFlipped *row = [[LedgeFlipped alloc] initWithFrame:NSMakeRect(0, 0, INNER, 10)];
  NSTextField *t = label(title, 12.5, NSFontWeightRegular, NO);
  [row addSubview:t];
  y += place(t, 10, y, w + 4);
  if (about) {
    NSTextField *a = label(about, 10.5, NSFontWeightRegular, YES);
    [row addSubview:a];
    y += place(a, 10, y, w + 4);
  }
  y += 8;
  control.frame = NSMakeRect(INNER - 12 - c.width, round((fmin(y, 44) - c.height) / 2), c.width, c.height);
  control.accessibilityLabel = title;
  [row addSubview:control];
  row.frame = NSMakeRect(0, 0, INNER, y);
  return row;
}

// A slider between two words.
- (NSView *)slide:(NSString *)title from:(NSString *)low to:(NSString *)high min:(double)min max:(double)max now:(double)now
             does:(SEL)action {
  LedgeFlipped *row = [[LedgeFlipped alloc] initWithFrame:NSMakeRect(0, 0, INNER, 34)];
  NSTextField *t = label(title, 12.5, NSFontWeightRegular, NO), *a = label(low, 10.5, NSFontWeightRegular, YES),
              *b = label(high, 10.5, NSFontWeightRegular, YES);
  double h = place(t, 10, 0, 76), small = place(a, 88, 0, 34);
  place(b, INNER - 46, 0, 40);
  [t setFrameOrigin:NSMakePoint(10, round((34 - h) / 2))];
  [a setFrameOrigin:NSMakePoint(88, round((34 - small) / 2))];
  [b setFrameOrigin:NSMakePoint(INNER - 46, round((34 - small) / 2))];
  a.alignment = NSTextAlignmentRight;
  NSSlider *s = [NSSlider sliderWithValue:now minValue:min maxValue:max target:self action:action];
  s.controlSize = NSControlSizeSmall;
  s.frame = NSMakeRect(126, 7, INNER - 126 - 50, 20);
  s.accessibilityLabel = title;
  for (NSView *v in @[ t, a, s, b ]) [row addSubview:v];
  return row;
}

- (NSPopUpButton *)menu:(NSArray<NSString *> *)options now:(int)now does:(SEL)action {
  NSPopUpButton *p = [[NSPopUpButton alloc] initWithFrame:NSMakeRect(0, 0, 100, 22) pullsDown:NO];
  p.controlSize = NSControlSizeSmall;
  p.font = [NSFont systemFontOfSize:11];
  [p addItemsWithTitles:options];
  [p selectItemAtIndex:now];
  p.target = self;
  p.action = action;
  return p;
}

typedef struct {
  NSString *__unsafe_unretained title, *__unsafe_unretained about;
  size_t setting;  // a bool in Settings
} Toggle;

#define TOGGLE(title, about, name) {title, about, offsetof(Settings, name)}

- (NSArray<NSView *> *)rows:(const Toggle *)list count:(size_t)n {
  Settings s = settings_get();
  NSMutableArray *rows = [NSMutableArray new];
  for (size_t i = 0; i < n; i++) {
    NSSwitch *sw = [NSSwitch new];
    sw.tag = (NSInteger)list[i].setting;
    sw.state = *(const bool *)((const char *)&s + list[i].setting) ? NSControlStateValueOn : NSControlStateValueOff;
    sw.target = self;
    sw.action = @selector(toggleSetting:);
    [rows addObject:[self row:list[i].title about:list[i].about control:sw]];
  }
  return rows;
}

// ---------- settings ----------

- (double)buildSettings {
  static const Toggle WINDOWS[] = {
      TOGGLE(@"Move windows with two fingers",
             @"Swipe a window’s title bar: up fills the screen, left or right takes half, down puts it back", window_gestures),
      TOGGLE(@"Swipe on Dock icons", @"Up shows an app’s windows, down hides it", dock_gestures),
  };
  static const Toggle SHOW[] = {
      TOGGLE(@"Show the exact level", @"Ledge’s own display instead of the Mac’s", level_hud),
      TOGGLE(@"Look for updates", @"Asks GitHub once a day, and nothing about you", updates),
  };
  static const Toggle SLIDING[] = {
      TOGGLE(@"Keep the pointer still", @"It stays put and hides while you slide", hold_pointer),
      TOGGLE(@"Small steps with ⇧⌥", @"Hold Shift and Option while sliding", fine_control),
      TOGGLE(@"Always use small steps", @"For finer changes", precise),
      TOGGLE(@"Only while holding Fn or ⌥", @"If you touch the edges by accident", require_modifier),
  };
  static const Toggle MUSIC[] = {
      TOGGLE(@"Two taps to play or pause", @"If you tap the bottom edge by accident", double_tap_play),
      TOGGLE(@"Reverse the bottom edge", @"Left goes forward", reverse_media),
  };
  static const Toggle DEVICES[] = {
      TOGGLE(@"Dim external monitors too", @"When the pointer is on them", monitors),
      TOGGLE(@"Magic Mouse", @"Slide along the mouse’s sides", magic_mouse),
      TOGGLE(@"Resize side-by-side windows together", @"After placing them with two fingers", drag_dividers),
      TOGGLE(@"Window keyboard shortcuts", @"⌃⌥ with arrows, U I J K, D F G, E T or C", window_keys),
  };
#define ROWS(list) [self rows:list count:sizeof list / sizeof *list]

  Settings s = settings_get();
  LedgeFlipped *page = [[LedgeFlipped alloc] initWithFrame:NSMakeRect(0, 0, WIDTH, 100)];
  double y = 0;
  y = [self section:@"Feel" on:page at:y rows:@[
    [self slide:@"Speed" from:@"Slow" to:@"Fast" min:0.5 max:3 now:s.sensitivity does:@selector(slideSpeed:)],
    [self slide:@"Edge size" from:@"Thin" to:@"Wide" min:3 max:15 now:s.edge_width * 100 does:@selector(slideWidth:)],
    [self line:@"Vibration" control:[self menu:@[ @"Off", @"Light", @"Medium", @"Strong" ] now:(int)s.haptic
                                          does:@selector(chooseHaptic:)]
         width:100],
  ]];
  y = [self section:@"Windows" on:page at:y rows:ROWS(WINDOWS)];
  NSSwitch *login = [NSSwitch new];
  login.state = app_login_item() ? NSControlStateValueOn : NSControlStateValueOff;
  login.target = self;
  login.action = @selector(toggleLogin:);
  y = [self section:@"General" on:page at:y
               rows:[@[
                 [self row:@"Open when I log in" about:nil control:login],
                 [self line:@"Appearance" control:[self menu:@[ @"Same as Mac", @"Light", @"Dark" ] now:(int)s.look
                                                        does:@selector(chooseLook:)]
                      width:112],
               ] arrayByAddingObjectsFromArray:ROWS(SHOW)]];

  if (_more) {
    NSView *area = [self line:@"Slides can start on"
                      control:[self menu:@[ @"The whole edge", @"The bottom ¾", @"The bottom half", @"The bottom quarter" ]
                                     now:(int)s.area
                                    does:@selector(chooseArea:)]
                        width:136];
    y = [self section:@"While sliding" on:page at:y rows:[ROWS(SLIDING) arrayByAddingObject:area]];
    y = [self section:@"Music and video" on:page at:y rows:ROWS(MUSIC)];
    y = [self section:@"Extras" on:page at:y rows:ROWS(DEVICES)];
  }

  double x = PAD - 2, first = y;
  y = [self button:_more ? @"Fewer Options" : @"More Options" does:@selector(toggleMore:) on:page x:&x y:y];
  if (updates_ready()) {
    [self button:[@"Update to Ledge " stringByAppendingString:updates_ready()] does:@selector(update:) on:page x:&x y:first];
  } else {
    [self button:@"Check for Updates" does:@selector(checkForUpdates:) on:page x:&x y:first];
  }
  if (_more) {
    x = PAD - 2;
    double row = y;
    [self button:@"Reset All Settings" does:@selector(reset:) on:page x:&x y:row];
    y = [self button:@"Copy Diagnostics" does:@selector(copyDiagnostics:) on:page x:&x y:row];
  }
  NSString *version = [NSBundle.mainBundle objectForInfoDictionaryKey:@"CFBundleShortVersionString"] ?: @"";
  NSTextField *about = label([NSString stringWithFormat:@"Ledge collects nothing about you. Version %@, based on Brink by MuhammadaliMS. Free software (GPL-3.0).", version],
                             10.5, NSFontWeightRegular, YES);
  y += 4;
  y += place(about, PAD, y, INNER) + 14;
  [page addSubview:about];
  page.frame = NSMakeRect(0, 0, WIDTH, y);

  double head = 44, height = fmin(head + y, PAGE_MAX);
  NSImage *arrow = [NSImage imageWithSystemSymbolName:@"chevron.left" accessibilityDescription:@"Back"];
  NSButton *back = [NSButton buttonWithTitle:@" Back" target:self action:@selector(flip:)];
  back.image = [arrow imageWithSymbolConfiguration:[NSImageSymbolConfiguration configurationWithPointSize:12
                                                                                                  weight:NSFontWeightSemibold]];
  back.imagePosition = NSImageLeft;
  back.bordered = NO;
  back.keyEquivalent = @"\033";  // Escape
  [back sizeToFit];
  back.frame = NSMakeRect(PAD - 4, 10, back.frame.size.width + 8, 24);
  [_root addSubview:back];
  NSTextField *title = label(@"Settings", 14, NSFontWeightBold, NO);
  title.alignment = NSTextAlignmentCenter;
  place(title, 80, 13, WIDTH - 160);
  [_root addSubview:title];
  _scroll = [[NSScrollView alloc] initWithFrame:NSMakeRect(0, head, WIDTH, height - head)];
  _scroll.drawsBackground = NO;
  _scroll.hasVerticalScroller = YES;
  _scroll.autohidesScrollers = YES;
  _scroll.scrollerStyle = NSScrollerStyleOverlay;
  _scroll.documentView = page;
  [_root addSubview:_scroll];
  return height;
}

- (double)button:(NSString *)title does:(SEL)action on:(NSView *)page x:(double *)x y:(double)y {
  NSButton *b = [NSButton buttonWithTitle:title target:self action:action];
  b.controlSize = NSControlSizeSmall;
  b.font = [NSFont systemFontOfSize:11];
  [b sizeToFit];
  [b setFrameOrigin:NSMakePoint(*x, y)];
  *x += b.frame.size.width + 4;
  [page addSubview:b];
  return y + b.frame.size.height + 6;
}

// ---------- what the controls do ----------

- (void)toggleEnabled:(id)sender {
  (void)sender;
  Settings s = settings_get();
  s.enabled = !s.enabled;
  settings_set(s);
}

- (void)toggleSetting:(NSSwitch *)sw {
  Settings s = settings_get();
  *(bool *)((char *)&s + sw.tag) = sw.state == NSControlStateValueOn;
  settings_set(s);
}

- (void)chose:(NSPopUpButton *)p {
  choose((PadZone)p.tag, (int)p.indexOfSelectedItem);
}

- (void)choseItem:(NSMenuItem *)item {
  choose((PadZone)(item.tag / 100), (int)(item.tag % 100));
}

- (void)chooseHaptic:(NSPopUpButton *)p {
  Settings s = settings_get();
  s.haptic = (Haptic)p.indexOfSelectedItem;
  settings_set(s);
}

- (void)chooseArea:(NSPopUpButton *)p {
  Settings s = settings_get();
  s.area = (ActiveArea)p.indexOfSelectedItem;
  settings_set(s);
}

- (void)chooseLook:(NSPopUpButton *)p {
  Settings s = settings_get();
  s.look = (Look)p.indexOfSelectedItem;
  settings_set(s);
}

- (void)slideSpeed:(NSSlider *)slider {
  Settings s = settings_get();
  s.sensitivity = (float)(round(slider.doubleValue * 4) / 4);
  settings_set(s);
}

- (void)slideWidth:(NSSlider *)slider {
  Settings s = settings_get();
  s.edge_width = (float)(round(slider.doubleValue) / 100);
  settings_set(s);
}

- (void)toggleLogin:(NSSwitch *)sw {
  app_set_login_item(sw.state == NSControlStateValueOn);
  sw.state = app_login_item() ? NSControlStateValueOn : NSControlStateValueOff;
}

- (void)toggleMore:(id)sender {
  (void)sender;
  _more = !_more;
  [self build];
}

// The first click asks, the second one does it.
- (void)reset:(NSButton *)sender {
  if (sender.tag == 0) {
    sender.tag = 1;
    sender.title = @"Really reset?";
    return;
  }
  Settings s = settings_defaults();
  s.welcomed = settings_get().welcomed;
  settings_set(s);
  [self build];
}

- (void)copyDiagnostics:(NSButton *)sender {
  [NSPasteboard.generalPasteboard clearContents];
  [NSPasteboard.generalPasteboard setString:app_diagnostics() forType:NSPasteboardTypeString];
  sender.title = @"Copied";
}

- (void)checkForUpdates:(NSButton *)sender {
  sender.title = @"Checking…";
  sender.enabled = NO;
  updates_check(^(NSString *says) {
    sender.title = says;
    [sender sizeToFit];
    sender.enabled = YES;
    if (updates_ready()) sender.action = @selector(update:);
  });
}

- (void)update:(id)sender {
  if ([sender isKindOfClass:NSButton.class]) {
    [(NSButton *)sender setTitle:@"Updating…"];
    [(NSButton *)sender setEnabled:NO];
  }
  updates_install();
  [self look];
}

- (void)help:(id)sender {
  (void)sender;
  [self close];
  guide_open(false);
}

- (void)quitBrink:(id)sender {
  (void)sender;
  app_quit_brink();
}

- (void)quit:(id)sender {
  (void)sender;
  [NSApp terminate:nil];
}

// ---------- pointing at and clicking the trackpad ----------

- (void)pointAt:(PadZone)zone {
  _pointing = _pad.settingCorners ? PAD_NONE : zone;
  _pad.glow = _pointing;
  [self refresh];
}

- (NSMenu *)menuFor:(PadZone)zone {
  NSMenu *m = [[NSMenu alloc] initWithTitle:@""];
  m.autoenablesItems = NO;
  NSString *name = zone_name(zone);
  NSMenuItem *heading = [[NSMenuItem alloc]
      initWithTitle:zone >= PAD_TL ? [NSString stringWithFormat:@"Double-tap: %@", name.lowercaseString] : name
             action:NULL
      keyEquivalent:@""];
  heading.enabled = NO;
  [m addItem:heading];
  Settings s = settings_get();
  int now;
  NSArray *titles = choices(zone, &s, &now);
  for (int i = 0; i < (int)titles.count; i++) {
    NSMenuItem *item = [[NSMenuItem alloc] initWithTitle:titles[(NSUInteger)i] action:@selector(choseItem:) keyEquivalent:@""];
    item.target = self;
    item.tag = zone * 100 + i;
    item.state = i == now ? NSControlStateValueOn : NSControlStateValueOff;
    [m addItem:item];
  }
  return m;
}

- (void)pick:(PadZone)zone at:(NSRect)where {
  [[self menuFor:zone] popUpMenuPositioningItem:nil atLocation:NSMakePoint(NSMinX(where), NSMaxY(where)) inView:_pad];
}

// ---------- corners ----------

- (void)toggleCorners:(NSButton *)sender {
  [self setCorners:!_pad.settingCorners];
  sender.title = _pad.settingCorners ? @"Done" : @"Choose…";
}

// Each corner's menu sits in the corner it sets.
- (void)setCorners:(BOOL)on {
  for (NSView *v in [_pad.subviews copy]) [v removeFromSuperview];
  _pad.settingCorners = on;
  _pad.glow = PAD_NONE;
  _pad.needsDisplay = YES;
  [_pad.window invalidateCursorRectsForView:_pad];
  if (!on) return;
  Settings s = settings_get();
  NSSize size = _pad.bounds.size;
  double w = 126, h = 22;
  for (int k = 0; k < CORNER_COUNT; k++) {
    BOOL right = k == CORNER_TR || k == CORNER_BR, low = k == CORNER_BL || k == CORNER_BR;
    PadZone zone = pad_corner((Corner)k);
    int now;
    NSArray *titles = choices(zone, &s, &now);
    NSPopUpButton *p = [self menu:titles now:now does:@selector(chose:)];
    p.tag = zone;
    p.accessibilityLabel = corner_name((Corner)k);
    double x = right ? size.width - 12 - w : 12, y = low ? size.height - 14 - h : 32;
    p.frame = NSMakeRect(x, y, w, h);
    NSTextField *name = label(corner_name((Corner)k), 10.5, NSFontWeightMedium, YES);
    name.alignment = right ? NSTextAlignmentRight : NSTextAlignmentLeft;
    place(name, x, y - 17, w);
    [_pad addSubview:p];
    [_pad addSubview:name];
  }
  NSTextField *hint = label(@"Tap a corner twice, quickly, to do this", 11, NSFontWeightRegular, YES);
  hint.alignment = NSTextAlignmentCenter;
  place(hint, 10, round(size.height / 2) - 8, size.width - 20);
  [_pad addSubview:hint];
}

// ---------- keeping it true ----------

- (void)settingsChanged {
  Settings s = settings_get();
  _item.button.appearsDisabled = !s.enabled;
  _popover.appearance = chosen_look();
  for (NSNumber *zone in _menus) {
    int now;
    choices((PadZone)zone.intValue, &s, &now);
    [_menus[zone] selectItemAtIndex:now];
  }
  [self refresh];
}

- (void)accessChanged {
  if (_root) [self build];
}

- (void)edge:(EdgeControl)control at:(float)at {
  _pad.touched = YES;
  _pad.edge = control;
  _pad.spot = at;
  [self refresh];
}

- (void)edgeEnd {
  _pad.touched = NO;
  _readoutUntil = now() + 1.2;  // the last value stays a moment
  [self refresh];
}

- (void)corner:(Corner)k {
  _pad.flashing = (int)k;
  _pad.needsDisplay = YES;
  dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 500 * NSEC_PER_MSEC), dispatch_get_main_queue(), ^{
    self->_pad.flashing = -1;
    self->_pad.needsDisplay = YES;
  });
}

- (void)readout:(const Settings *)s levels:(Levels)l {
  _pad.bigText = @"";
  if (_pad.touched || now() < _readoutUntil) {
    if (_pad.edge == CTL_VOLUME) {
      _pad.bigText = l.muted ? @"Mute" : l.volume < 0 ? @"" : [NSString stringWithFormat:@"%ld%%", lroundf(l.volume * 100)];
      _pad.smallText = @"Volume";
    } else if (_pad.edge == CTL_BRIGHTNESS) {
      _pad.bigText = l.brightness < 0 ? @"" : [NSString stringWithFormat:@"%ld%%", lroundf(l.brightness * 100)];
      _pad.smallText = @"Brightness";
    } else {
      _pad.smallText = _pad.edge == CTL_KEYLIGHT ? @"Keyboard light" : @"Music and video";
    }
  } else if (_pointing != PAD_NONE) {
    int now;
    NSArray *titles = choices(_pointing, s, &now);
    _pad.bigText = titles[(NSUInteger)now];
    _pad.smallText = zone_name(_pointing);
  } else {
    _pad.smallText = !s->enabled ? @"Ledge is off" : @"Click a part to change it";
  }
}

- (void)look {
  // Someone may have fixed what a banner was about.
  if (_pad && _banner != [self bannerNeeded]) {
    [self build];
  } else {
    [self refresh];
  }
}

- (void)refresh {
  if (!_pad) return;
  Settings s = settings_get();
  _status.stringValue = !app_trusted() ? @"Waiting for permission" : s.enabled ? @"On. Slide the edges of your trackpad" : @"Off";
  _switch.state = s.enabled ? NSControlStateValueOn : NSControlStateValueOff;
  Levels l = levels_read();
  [self readout:&s levels:l];
  [_pad showSettings:s levels:l];
  _pad.accessibilityElement = YES;
  _pad.accessibilityRole = NSAccessibilityImageRole;
  _pad.accessibilityLabel = [NSString stringWithFormat:@"Trackpad. Right edge: %@. Left edge: %@.", use_name(s.right), use_name(s.left)];
}
@end
