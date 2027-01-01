// The trackpad as a picture, and the drawing helpers the rest of the interface uses.
#import "ui.h"

// ---------- helpers ----------

NSColor *ink(double alpha) { return [NSColor.labelColor colorWithAlphaComponent:alpha]; }

NSBezierPath *rounded(NSRect r, double radius) {
  return [NSBezierPath bezierPathWithRoundedRect:r xRadius:radius yRadius:radius];
}

void fill(NSRect r, double radius, NSColor *color) {
  [color setFill];
  [rounded(r, radius) fill];
}

void draw_symbol(NSString *name, NSPoint middle, double size, NSColor *color) {
  NSImageSymbolConfiguration *c = [NSImageSymbolConfiguration configurationWithPointSize:size weight:NSFontWeightMedium];
  c = [c configurationByApplyingConfiguration:[NSImageSymbolConfiguration configurationWithPaletteColors:@[ color ]]];
  NSImage *i = [[NSImage imageWithSystemSymbolName:name accessibilityDescription:nil] imageWithSymbolConfiguration:c];
  NSSize s = i.size;
  [i drawInRect:NSMakeRect(middle.x - s.width / 2, middle.y - s.height / 2, s.width, s.height)
            fromRect:NSZeroRect
           operation:NSCompositingOperationSourceOver
            fraction:1
      respectFlipped:YES
               hints:nil];
}

NSDictionary *text_style(double size, NSFontWeight weight, NSColor *color) {
  return @{
    NSFontAttributeName : [NSFont monospacedDigitSystemFontOfSize:size weight:weight],
    NSForegroundColorAttributeName : color
  };
}

void draw_centred(NSString *text, NSPoint middle, NSDictionary *style) {
  NSSize s = [text sizeWithAttributes:style];
  [text drawAtPoint:NSMakePoint(round(middle.x - s.width / 2), round(middle.y - s.height / 2)) withAttributes:style];
}

NSTextField *label(NSString *text, double size, NSFontWeight weight, BOOL soft) {
  NSTextField *l = [NSTextField wrappingLabelWithString:text];
  l.font = [NSFont systemFontOfSize:size weight:weight];
  l.textColor = soft ? NSColor.secondaryLabelColor : NSColor.labelColor;
  l.selectable = NO;
  return l;
}

double place(NSTextField *l, double x, double y, double width) {
  double h = ceil([l.cell cellSizeForBounds:NSMakeRect(0, 0, width, 1000)].height);
  l.frame = NSMakeRect(x, y, width, h);
  return h;
}

// ---------- words ----------

NSString *action_name(CornerAction action) {
  static NSString *const NAMES[ACT_COUNT] = {
      [ACT_NONE] = @"Nothing",
      [ACT_MUTE] = @"Mute sound",
      [ACT_MUTE_MIC] = @"Mute microphone",
      [ACT_PLAY_PAUSE] = @"Play or pause",
      [ACT_NEXT_TRACK] = @"Next song",
      [ACT_MISSION_CONTROL] = @"See all windows",
      [ACT_APP_WINDOWS] = @"See this app’s windows",
      [ACT_SHOW_DESKTOP] = @"Show the desktop",
      [ACT_SPOTLIGHT] = @"Search with Spotlight",
      [ACT_SCREENSHOT] = @"Take a screenshot",
      [ACT_SCREENSHOT_AREA] = @"Screenshot an area",
      [ACT_LOCK_SCREEN] = @"Lock the screen",
      [ACT_SLEEP_DISPLAY] = @"Turn the screen off",
  };
  return NAMES[action];
}

NSString *corner_name(Corner corner) {
  static NSString *const NAMES[CORNER_COUNT] = {@"Top left corner", @"Top right corner", @"Bottom left corner",
                                                @"Bottom right corner"};
  return NAMES[corner];
}

NSString *use_name(EdgeUse use) {
  return use == EDGE_VOLUME ? @"Volume" : use == EDGE_BRIGHTNESS ? @"Brightness" : @"Off";
}

NSString *in_a_sentence(NSString *name) {
  return [[name substringToIndex:1].lowercaseString stringByAppendingString:[name substringFromIndex:1]];
}

NSAppearance *chosen_look(void) {
  Look look = settings_get().look;
  if (look == LOOK_SYSTEM) return nil;
  return [NSAppearance appearanceNamed:look == LOOK_LIGHT ? NSAppearanceNameAqua : NSAppearanceNameDarkAqua];
}

@implementation LedgeFlipped
- (BOOL)isFlipped {
  return YES;
}
@end

// ---------- the trackpad ----------

@implementation LedgeTrackpadView {
  NSTrackingArea *_area;
  PadZone _under;
  NSString *_drawn;
}

- (instancetype)initWithFrame:(NSRect)frame {
  self = [super initWithFrame:frame];
  _flashing = -1;
  _hint = _press = -1;
  return self;
}

// Everything is laid out for a picture 288 points wide and scales from there.
- (double)unit {
  return self.bounds.size.width / 288;
}

- (NSRect)rectOf:(PadZone)zone {
  double k = self.unit, w = self.bounds.size.width, h = self.bounds.size.height;
  double m = 10 * k, side = 36 * k, strip = 26 * k, in = m + side + 7 * k, c = 30 * k;
  switch (zone) {
    case PAD_LEFT: return NSMakeRect(m, m, side, h - 2 * m);
    case PAD_RIGHT: return NSMakeRect(w - m - side, m, side, h - 2 * m);
    case PAD_TOP: return NSMakeRect(in, m, w - 2 * in, strip);
    case PAD_BOTTOM: return NSMakeRect(in, h - m - strip, w - 2 * in, strip);
    case PAD_TL: return NSMakeRect(0, 0, c, c);
    case PAD_TR: return NSMakeRect(w - c, 0, c, c);
    case PAD_BL: return NSMakeRect(0, h - c, c, c);
    case PAD_BR: return NSMakeRect(w - c, h - c, c, c);
    case PAD_NONE: break;
  }
  return NSZeroRect;
}

- (PadZone)zoneAt:(NSPoint)p {
  static const PadZone ORDER[] = {PAD_TL, PAD_TR, PAD_BL, PAD_BR, PAD_LEFT, PAD_RIGHT, PAD_TOP, PAD_BOTTOM};
  for (int i = 0; i < 8; i++)
    if (NSPointInRect(p, [self rectOf:ORDER[i]])) return ORDER[i];
  return PAD_NONE;
}

// ---------- what to show ----------

- (void)showSettings:(Settings)s levels:(Levels)l {
  _settings = s;
  _levels = l;
  NSString *now = [NSString stringWithFormat:@"%.3f %.3f %d|%d %d %.3f|%@|%@|%d %.3f %.3f|%d%d%d%d%d|%d %d %d %d", l.volume,
                                             l.brightness, l.muted, _touched, _edge, _spot, _bigText, _smallText, _glow,
                                             _hint, _press, s.left, s.right, s.top_strip, s.media_strip, s.bottom_seek,
                                             s.corner[0], s.corner[1], s.corner[2], s.corner[3]];
  if (![now isEqual:_drawn]) self.needsDisplay = YES;
  _drawn = now;
}

- (void)setGlow:(PadZone)glow {
  if (glow != _glow) self.needsDisplay = YES;
  _glow = glow;
}

// ---------- the mouse ----------

- (void)updateTrackingAreas {
  [super updateTrackingAreas];
  if (_area) [self removeTrackingArea:_area];
  _area = nil;
  if (!_picked) return;
  _area = [[NSTrackingArea alloc]
      initWithRect:self.bounds
           options:NSTrackingMouseMoved | NSTrackingMouseEnteredAndExited | NSTrackingActiveAlways | NSTrackingInVisibleRect
             owner:self
          userInfo:nil];
  [self addTrackingArea:_area];
}

- (void)pointAt:(PadZone)zone {
  if (zone == _under) return;
  _under = zone;
  if (_hovered) _hovered(zone);
}

- (void)mouseMoved:(NSEvent *)event {
  if (!_settingCorners) [self pointAt:[self zoneAt:[self convertPoint:event.locationInWindow fromView:nil]]];
}

- (void)mouseExited:(NSEvent *)event {
  (void)event;
  [self pointAt:PAD_NONE];
}

- (void)mouseDown:(NSEvent *)event {
  PadZone zone = [self zoneAt:[self convertPoint:event.locationInWindow fromView:nil]];
  if (zone != PAD_NONE && _picked && !_settingCorners) _picked(zone, [self rectOf:zone]);
}

- (void)resetCursorRects {
  if (!_picked || _settingCorners) return;
  for (int z = PAD_LEFT; z <= PAD_BR; z++) [self addCursorRect:[self rectOf:(PadZone)z] cursor:NSCursor.pointingHandCursor];
}

// ---------- drawing ----------

- (void)drawFinger:(NSPoint)p strength:(double)strength {
  double r = 8 * self.unit;
  NSRect dot = NSMakeRect(p.x - r, p.y - r, 2 * r, 2 * r);
  fill(dot, r, [NSColor colorWithWhite:1 alpha:0.95 * strength]);
  [[NSColor.controlAccentColor colorWithAlphaComponent:strength] setStroke];
  NSBezierPath *ring = rounded(NSInsetRect(dot, 1, 1), r - 1);
  ring.lineWidth = 2 * self.unit;
  [ring stroke];
}

// A side edge: a bar filled to the level it controls.
- (void)drawSide:(PadZone)zone use:(EdgeUse)use {
  NSRect r = [self rectOf:zone];
  double k = self.unit;
  if (use == EDGE_OFF) {
    fill(r, 10 * k, ink(0.03));
    draw_centred(@"Off", NSMakePoint(NSMidX(r), NSMidY(r)), text_style(11 * k, NSFontWeightMedium, ink(0.3)));
    return;
  }
  BOOL volume = use == EDGE_VOLUME, muted = volume && _levels.muted;
  float level = volume ? _levels.volume : _levels.brightness;
  BOOL here = _touched && _edge == (volume ? CTL_VOLUME : CTL_BRIGHTNESS);
  NSRect full = r;
  double shown = muted ? 0 : fmax(level, 0);
  full.origin.y += r.size.height * (1 - shown);
  full.size.height *= shown;
  fill(r, 10 * k, ink(0.07));
  NSString *text = level < 0 ? @"–" : muted ? @"Mute" : [NSString stringWithFormat:@"%ld", lroundf(level * 100)];
  NSString *icon = !volume ? @"sun.max.fill" : muted ? @"speaker.slash.fill" : @"speaker.wave.2.fill";
  // Once over the empty part and once over the full one, each in a colour that reads on it.
  for (int over = 0; over < 2; over++) {
    [NSGraphicsContext saveGraphicsState];
    [rounded(r, 10 * k) addClip];
    if (over) {
      [NSBezierPath clipRect:full];
      fill(r, 0, here ? NSColor.controlAccentColor : ink(0.2));
    }
    NSColor *color = over && here ? NSColor.whiteColor : ink(0.75);
    draw_centred(text, NSMakePoint(NSMidX(r), r.origin.y + 15 * k), text_style(11 * k, NSFontWeightSemibold, color));
    draw_symbol(icon, NSMakePoint(NSMidX(r), NSMaxY(r) - 17 * k), 14 * k, color);
    [NSGraphicsContext restoreGraphicsState];
  }
  if (here) [self drawFinger:NSMakePoint(NSMidX(r), NSMaxY(r) - r.size.height * _spot) strength:1];
}

// The top or bottom edge: a strip that is dim when switched off.
- (void)drawStrip:(PadZone)zone on:(BOOL)on {
  NSRect r = [self rectOf:zone];
  double k = self.unit, x = r.origin.x, w = r.size.width, y = NSMidY(r);
  BOOL here = _touched && _edge == (zone == PAD_TOP ? CTL_KEYLIGHT : CTL_MEDIA);
  fill(r, 9 * k, here ? [NSColor.controlAccentColor colorWithAlphaComponent:0.3] : ink(on ? 0.07 : 0.03));
  NSColor *color = ink(on ? 0.75 : 0.25);
  if (zone == PAD_TOP) {
    NSDictionary *s = text_style(11 * k, NSFontWeightMedium, color);
    NSString *name = @"Keyboard light";
    double text = [name sizeWithAttributes:s].width, left = round(x + (w - text - 22 * k) / 2);
    draw_symbol(@"light.max", NSMakePoint(left + 8 * k, y), 12 * k, color);
    draw_centred(name, NSMakePoint(left + 22 * k + text / 2, y), s);
  } else {
    draw_symbol(@"backward.fill", NSMakePoint(x + w / 6, y), 11 * k, color);
    draw_symbol(@"forward.fill", NSMakePoint(x + w * 5 / 6, y), 11 * k, color);
    if (_settings.bottom_seek) {
      draw_symbol(@"playpause.fill", NSMakePoint(x + w / 2, y), 12 * k, color);
    } else {
      draw_centred(@"Swipe", NSMakePoint(x + w / 2, y), text_style(11 * k, NSFontWeightMedium, color));
    }
  }
  if (here) [self drawFinger:NSMakePoint(x + w * _spot, y) strength:1];
}

// The stretch of outline around a corner.
- (NSBezierPath *)arc:(int)corner {
  double w = self.bounds.size.width, h = self.bounds.size.height, radius = 16 * self.unit, reach = 11 * self.unit;
  BOOL right = corner == CORNER_TR || corner == CORNER_BR, low = corner == CORNER_BL || corner == CORNER_BR;
  double x = right ? w - 1.5 : 1.5, y = low ? h - 1.5 : 1.5, dx = right ? -1 : 1, dy = low ? -1 : 1;
  double c = radius * 0.4477;  // a quarter circle as a curve
  NSBezierPath *arc = [NSBezierPath bezierPath];
  [arc moveToPoint:NSMakePoint(x, y + dy * (radius + reach))];
  [arc lineToPoint:NSMakePoint(x, y + dy * radius)];
  [arc curveToPoint:NSMakePoint(x + dx * radius, y)
      controlPoint1:NSMakePoint(x, y + dy * c)
      controlPoint2:NSMakePoint(x + dx * c, y)];
  [arc lineToPoint:NSMakePoint(x + dx * (radius + reach), y)];
  arc.lineCapStyle = NSLineCapStyleRound;
  return arc;
}

- (void)drawGlow {
  double k = self.unit;
  NSRect r = [self rectOf:_glow];
  if (_glow >= PAD_TL) {
    NSBezierPath *arc = [self arc:(int)_glow - PAD_TL];
    arc.lineWidth = 6 * k;
    [[NSColor.controlAccentColor colorWithAlphaComponent:0.55] setStroke];
    [arc stroke];
  } else {
    [NSColor.controlAccentColor setStroke];
    NSBezierPath *ring = rounded(NSInsetRect(r, -1.5 * k, -1.5 * k), 11 * k);
    ring.lineWidth = 2.5 * k;
    [ring stroke];
  }
  if (_hint < 0) return;
  // The pretend finger: along an edge, or in the corner.
  NSPoint p = NSMakePoint(NSMidX(r), NSMidY(r));
  if (_glow == PAD_LEFT || _glow == PAD_RIGHT) p.y = NSMaxY(r) - r.size.height * _hint;
  if (_glow == PAD_TOP || _glow == PAD_BOTTOM) p.x = r.origin.x + r.size.width * _hint;
  if (_press >= 0) {
    double out = (9 + 15 * _press) * k;
    [[NSColor.controlAccentColor colorWithAlphaComponent:0.7 * (1 - _press)] setStroke];
    NSBezierPath *wave = rounded(NSMakeRect(p.x - out, p.y - out, 2 * out, 2 * out), out);
    wave.lineWidth = 3 * k;
    [wave stroke];
  }
  [self drawFinger:p strength:_press >= 0 ? 1 : 0.9];
}

- (void)drawRect:(NSRect)dirty {
  (void)dirty;
  double k = self.unit;
  NSRect b = self.bounds;
  NSBezierPath *plate = rounded(NSInsetRect(b, 1.5, 1.5), 16 * k);
  [ink(0.045) setFill];
  [plate fill];
  [ink(0.16) setStroke];
  plate.lineWidth = 1;
  [plate stroke];

  // A corner with an action is marked in the accent colour.
  for (int c = 0; c < CORNER_COUNT; c++) {
    if (_settings.corner[c] == ACT_NONE) continue;
    NSBezierPath *arc = [self arc:c];
    arc.lineWidth = (_flashing == c ? 6 : 2.5) * k;
    [NSColor.controlAccentColor setStroke];
    [arc stroke];
  }
  if (_settingCorners) return;
  [self drawSide:PAD_LEFT use:_settings.left];
  [self drawSide:PAD_RIGHT use:_settings.right];
  [self drawStrip:PAD_TOP on:_settings.top_strip];
  [self drawStrip:PAD_BOTTOM on:_settings.media_strip];
  if (_glow != PAD_NONE) [self drawGlow];

  NSPoint middle = NSMakePoint(NSMidX(b), NSMidY(b));
  NSColor *soft = ink(0.55);
  if (_bigText.length) {
    double size = _bigText.length > 5 ? 17 : 28;
    draw_centred(_bigText, NSMakePoint(middle.x, middle.y - 7 * k), text_style(size * k, NSFontWeightSemibold, NSColor.labelColor));
    draw_centred(_smallText, NSMakePoint(middle.x, middle.y + 16 * k), text_style(11 * k, NSFontWeightRegular, soft));
  } else {
    draw_centred(_smallText ?: @"", middle, text_style(12 * k, NSFontWeightRegular, soft));
  }
}
@end

// ---------- a tiny one ----------

@implementation LedgeMiniPad
- (void)drawRect:(NSRect)dirty {
  (void)dirty;
  NSRect b = NSInsetRect(self.bounds, 1, 1);
  double w = b.size.width, h = b.size.height, x = b.origin.x, y = b.origin.y;
  NSBezierPath *plate = rounded(b, 6);
  [ink(0.05) setFill];
  [plate fill];
  [ink(0.35) setStroke];
  plate.lineWidth = 1.5;
  [plate stroke];
  const NSRect marks[] = {
      [PAD_LEFT] = NSMakeRect(x + 4, y + 5, 5, h - 10),
      [PAD_RIGHT] = NSMakeRect(x + w - 9, y + 5, 5, h - 10),
      [PAD_TOP] = NSMakeRect(x + 7, y + 4, w - 14, 5),
      [PAD_BOTTOM] = NSMakeRect(x + 7, y + h - 9, w - 14, 5),
      [PAD_TL] = NSMakeRect(x + 4, y + 4, 9, 9),
      [PAD_TR] = NSMakeRect(x + w - 13, y + 4, 9, 9),
      [PAD_BL] = NSMakeRect(x + 4, y + h - 13, 9, 9),
      [PAD_BR] = NSMakeRect(x + w - 13, y + h - 13, 9, 9),
  };
  for (int z = PAD_LEFT; z <= PAD_BR; z++)
    if (_zones & 1u << z) fill(marks[z], fmin(marks[z].size.width, marks[z].size.height) / 2, NSColor.controlAccentColor);
}
@end
