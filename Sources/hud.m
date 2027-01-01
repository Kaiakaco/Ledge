// The level display, and the preview of where a window will land. Each window is made when it is
// first needed and thrown away a few seconds after it was last seen.
#import "ledge.h"

#import <QuartzCore/QuartzCore.h>
#include <os/lock.h>

#define HUD_WIDTH 236.0
#define HUD_HEIGHT 46.0
#define LINGER 1.3  // seconds it stays after the last change
#define KEEP 6.0    // seconds the hidden window is kept for the next one

// "4:05", "1:02:09"
static NSString *clock_text(double seconds) {
  long s = lround(fmax(seconds, 0));
  return s < 3600 ? [NSString stringWithFormat:@"%ld:%02ld", s / 60, s % 60]
                  : [NSString stringWithFormat:@"%ld:%02ld:%02ld", s / 3600, s / 60 % 60, s % 60];
}

NSString *hud_text(Hud h) {
  if (h.kind == HUD_SEEK) {
    if (h.level >= 0) return clock_text(h.seconds);
    long s = lround(fabs(h.seconds));
    NSString *sign = h.seconds < 0 ? @"\u2212" : @"+";
    return s < 60 ? [NSString stringWithFormat:@"%@%ld s", sign, s] : [sign stringByAppendingString:clock_text(s)];
  }
  return h.muted ? @"Muted" : [NSString stringWithFormat:@"%ld%%", lroundf(h.level * 100)];
}

static NSString *symbol(Hud h) {
  switch (h.kind) {
    case HUD_VOLUME: return h.muted ? @"speaker.slash.fill" : @"speaker.wave.2.fill";
    case HUD_BRIGHTNESS: return @"sun.max.fill";
    case HUD_KEYLIGHT: return @"light.max";
    case HUD_MONITOR: return @"display";
    case HUD_SEEK: return h.level >= 0 ? @"play.fill" : h.seconds < 0 ? @"backward.fill" : @"forward.fill";
  }
}

@interface LedgeHudView : NSView
@property(nonatomic) Hud hud;
@end

@implementation LedgeHudView
- (void)setHud:(Hud)hud {
  _hud = hud;
  self.needsDisplay = YES;
}

- (void)drawRect:(NSRect)dirty {
  (void)dirty;
  NSRect b = self.bounds;
  NSImageSymbolConfiguration *size = [NSImageSymbolConfiguration configurationWithPointSize:17
                                                                                     weight:NSFontWeightMedium];
  NSImageSymbolConfiguration *white = [NSImageSymbolConfiguration configurationWithHierarchicalColor:NSColor.whiteColor];
  NSImage *icon = [[NSImage imageWithSystemSymbolName:symbol(_hud) accessibilityDescription:nil]
      imageWithSymbolConfiguration:[size configurationByApplyingConfiguration:white]];
  NSSize s = icon.size;
  [icon drawInRect:NSMakeRect(round(28 - s.width / 2), round((b.size.height - s.height) / 2), s.width, s.height)];

  NSString *text = hud_text(_hud);
  NSDictionary *style = @{
    NSFontAttributeName : [NSFont monospacedDigitSystemFontOfSize:text.length > 5 ? 11 : 14 weight:NSFontWeightSemibold],
    NSForegroundColorAttributeName : NSColor.whiteColor
  };
  NSSize t = [text sizeWithAttributes:style];
  double right = 58;  // room for the text, so the bar never moves
  [text drawAtPoint:NSMakePoint(round(NSMaxX(b) - right / 2 - 2 - t.width / 2), round((b.size.height - t.height) / 2))
      withAttributes:style];

  // A length that isn't known fills up with the jump instead: full at a minute.
  double level = _hud.muted ? 0 : _hud.level;
  if (_hud.kind == HUD_SEEK && _hud.level < 0) level = fabs(_hud.seconds) / 60;
  NSRect bar = NSMakeRect(50, round(b.size.height / 2) - 3, b.size.width - 50 - right, 6);
  [[NSColor colorWithWhite:1 alpha:0.22] setFill];
  [[NSBezierPath bezierPathWithRoundedRect:bar xRadius:3 yRadius:3] fill];
  bar.size.width *= fmin(fmax(level, 0), 1);
  if (bar.size.width < 0.5) return;
  [NSColor.whiteColor setFill];
  [NSGraphicsContext saveGraphicsState];
  [[NSBezierPath bezierPathWithRoundedRect:NSMakeRect(50, bar.origin.y, b.size.width - 50 - right, 6) xRadius:3 yRadius:3] addClip];
  [[NSBezierPath bezierPathWithRoundedRect:bar xRadius:3 yRadius:3] fill];
  [NSGraphicsContext restoreGraphicsState];
}
@end

// A window that floats over everything on every Space and never takes a click or the focus.
static NSPanel *overlay(NSRect frame) {
  NSPanel *w = [[NSPanel alloc] initWithContentRect:frame
                                          styleMask:NSWindowStyleMaskBorderless | NSWindowStyleMaskNonactivatingPanel
                                            backing:NSBackingStoreBuffered
                                              defer:YES];
  w.releasedWhenClosed = NO;
  w.opaque = NO;
  w.backgroundColor = NSColor.clearColor;
  w.ignoresMouseEvents = YES;
  w.hidesOnDeactivate = NO;
  w.level = NSStatusWindowLevel;
  w.collectionBehavior = NSWindowCollectionBehaviorCanJoinAllSpaces | NSWindowCollectionBehaviorStationary |
                         NSWindowCollectionBehaviorIgnoresCycle | NSWindowCollectionBehaviorFullScreenAuxiliary;
  return w;
}

// Main thread only.
@interface LedgeOverlays : NSObject
@end

@implementation LedgeOverlays {
  NSPanel *_hud;
  LedgeHudView *_view;
  NSPanel *_preview;
  NSTextField *_label;
  BOOL _previewing;
}

+ (LedgeOverlays *)shared {
  static LedgeOverlays *shared;
  if (!shared) shared = [LedgeOverlays new];
  return shared;
}

- (void)after:(double)seconds call:(SEL)what {
  [NSObject cancelPreviousPerformRequestsWithTarget:self selector:what object:nil];
  if (seconds > 0)
    [self performSelector:what withObject:nil afterDelay:seconds inModes:@[ NSRunLoopCommonModes ]];
}

// ---------- levels ----------

- (void)makeHud {
  NSRect r = NSMakeRect(0, 0, HUD_WIDTH, HUD_HEIGHT);
  _hud = overlay(r);
  _hud.hasShadow = YES;
  NSVisualEffectView *glass = [[NSVisualEffectView alloc] initWithFrame:r];
  glass.material = NSVisualEffectMaterialHUDWindow;
  glass.blendingMode = NSVisualEffectBlendingModeBehindWindow;
  glass.state = NSVisualEffectStateActive;
  glass.appearance = [NSAppearance appearanceNamed:NSAppearanceNameVibrantDark];
  glass.maskImage = [NSImage imageWithSize:r.size flipped:NO drawingHandler:^BOOL(NSRect rect) {
    [NSColor.blackColor setFill];
    [[NSBezierPath bezierPathWithRoundedRect:rect xRadius:HUD_HEIGHT / 2 yRadius:HUD_HEIGHT / 2] fill];
    return YES;
  }];
  _view = [[LedgeHudView alloc] initWithFrame:r];
  [glass addSubview:_view];
  _hud.contentView = glass;
}

- (void)showHud:(Hud)h {
  if (!_hud) [self makeHud];
  _view.hud = h;
  // Bottom centre of the screen the pointer is on, above the Dock.
  NSScreen *screen = NSScreen.mainScreen;
  NSPoint mouse = NSEvent.mouseLocation;
  for (NSScreen *s in NSScreen.screens)
    if (NSMouseInRect(mouse, s.frame, NO)) screen = s;
  NSRect v = screen.visibleFrame;
  [_hud setFrameOrigin:NSMakePoint(round(NSMidX(v) - HUD_WIDTH / 2), v.origin.y + 44)];
  [NSAnimationContext runAnimationGroup:^(NSAnimationContext *c) {
    c.duration = 0;  // also stops a fade that is under way
    self->_hud.animator.alphaValue = 1;
  }];
  [_hud orderFrontRegardless];
  [self after:0 call:@selector(dropHud)];
  [self after:LINGER call:@selector(hideHud)];
}

- (void)hideHud {
  [NSAnimationContext runAnimationGroup:^(NSAnimationContext *c) {
    c.duration = 0.25;
    self->_hud.animator.alphaValue = 0;
  }];
  [self after:KEEP call:@selector(dropHud)];
}

- (void)dropHud {
  [_hud close];
  _hud = nil;
  _view = nil;
}

// ---------- where a window will land ----------

// Plain colour and a border: layers like these keep no bitmap, however large the window gets.
- (void)makePreview {
  _preview = overlay(NSMakeRect(0, 0, 200, 200));
  NSView *shape = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 200, 200)];
  shape.wantsLayer = YES;
  shape.layer.cornerRadius = 12;
  shape.layer.borderWidth = 2;
  _label = [NSTextField labelWithString:@""];
  _label.font = [NSFont systemFontOfSize:15 weight:NSFontWeightSemibold];
  _label.textColor = NSColor.whiteColor;
  _label.alignment = NSTextAlignmentCenter;
  _label.wantsLayer = YES;
  NSShadow *shadow = [NSShadow new];
  shadow.shadowBlurRadius = 6;
  shadow.shadowColor = [NSColor colorWithWhite:0 alpha:0.5];
  _label.shadow = shadow;
  _label.autoresizingMask = NSViewWidthSizable | NSViewMinYMargin | NSViewMaxYMargin;
  [shape addSubview:_label];
  _preview.contentView = shape;
}

- (void)preview:(NSRect)spot label:(NSString *)label away:(bool)away {
  if (NSIsEmptyRect(spot)) {
    _previewing = NO;
    [_preview orderOut:nil];
    [self after:KEEP call:@selector(dropPreview)];
    return;
  }
  [self after:0 call:@selector(dropPreview)];
  if (!_preview) [self makePreview];
  NSColor *tint = away ? NSColor.blackColor : NSColor.controlAccentColor;
  CALayer *layer = _preview.contentView.layer;
  layer.backgroundColor = [tint colorWithAlphaComponent:0.28].CGColor;
  layer.borderColor = away ? [NSColor colorWithWhite:1 alpha:0.5].CGColor : tint.CGColor;
  _label.stringValue = label;
  [_label sizeToFit];

  // From the top-left of the main screen to AppKit's bottom-left.
  spot.origin.y = NSMaxY(NSScreen.screens.firstObject.frame) - NSMaxY(spot);
  spot = NSInsetRect(spot, 6, 6);
  double h = _label.frame.size.height;
  if (_previewing && !NSWorkspace.sharedWorkspace.accessibilityDisplayShouldReduceMotion) {
    [NSAnimationContext runAnimationGroup:^(NSAnimationContext *c) {
      c.duration = 0.16;
      c.timingFunction = [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseOut];
      [self->_preview.animator setFrame:spot display:YES];
    }];
  } else {
    [_preview setFrame:spot display:YES];
  }
  NSRect in = _preview.contentView.bounds;
  _label.frame = NSMakeRect(0, round((in.size.height - h) / 2), in.size.width, h);
  _previewing = YES;
  [_preview orderFrontRegardless];
}

- (void)dropPreview {
  [_preview close];
  _preview = nil;
  _label = nil;
}
@end

static os_unfair_lock gLock = OS_UNFAIR_LOCK_INIT;
static Hud gLatest;
static bool gDue;

// Levels can change faster than the screen refreshes: only the latest is ever shown.
void hud_show(Hud h) {
  os_unfair_lock_lock(&gLock);
  gLatest = h;
  bool due = gDue;
  gDue = true;
  os_unfair_lock_unlock(&gLock);
  if (due) return;
  dispatch_async(dispatch_get_main_queue(), ^{
    os_unfair_lock_lock(&gLock);
    Hud latest = gLatest;
    gDue = false;
    os_unfair_lock_unlock(&gLock);
    [LedgeOverlays.shared showHud:latest];
  });
}

void preview_show(NSRect spot, NSString *label, bool away) { [LedgeOverlays.shared preview:spot label:label away:away]; }
