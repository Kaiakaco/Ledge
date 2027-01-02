// What the panel and the guide share: a few drawing helpers and the trackpad as a picture.
// Main thread only.
#ifndef LEDGE_UI_H
#define LEDGE_UI_H

#import "ledge.h"

// The text colour at some strength. Only while drawing, so it follows light and dark.
NSColor *ink(double alpha);
NSBezierPath *rounded(NSRect r, double radius);
void fill(NSRect r, double radius, NSColor *color);
void draw_symbol(NSString *name, NSPoint middle, double size, NSColor *color);
NSDictionary *text_style(double size, NSFontWeight weight, NSColor *color);
void draw_centred(NSString *text, NSPoint middle, NSDictionary *style);

NSTextField *label(NSString *text, double size, NSFontWeight weight, BOOL soft);
double place(NSTextField *l, double x, double y, double width);  // returns the height it took

NSString *action_name(CornerAction action);  // "Mute sound"
NSString *corner_name(Corner corner);        // "Top right corner"
NSString *use_name(EdgeUse use);             // "Volume"
NSString *in_a_sentence(NSString *name);     // "Mute sound" -> "mute sound"
NSAppearance *chosen_look(void);             // nil: whatever the Mac uses

// A part of the trackpad that does something.
typedef enum { PAD_NONE, PAD_LEFT, PAD_RIGHT, PAD_TOP, PAD_BOTTOM, PAD_TL, PAD_TR, PAD_BL, PAD_BR } PadZone;
static inline PadZone pad_corner(Corner k) { return (PadZone)(PAD_TL + (int)k); }

// Measures from the top, like everything in the interface.
@interface LedgeFlipped : NSView
@end

// The trackpad, live: levels on the edges, the finger where it is. It can also point at a part
// (`glow`) and show what to do there (`hint`), and be clicked.
@interface LedgeTrackpadView : LedgeFlipped
@property(nonatomic) Settings settings;
@property(nonatomic) Levels levels;
@property(nonatomic) BOOL touched;  // a finger is on this edge, `spot` of the way along
@property(nonatomic) EdgeControl edge;
@property(nonatomic) float spot;
@property(nonatomic) int flashing;  // the corner that just ran its action, or -1
@property(nonatomic) BOOL settingCorners;
@property(nonatomic, copy) NSString *bigText, *smallText;
@property(nonatomic) PadZone glow;
@property(nonatomic) double hint;   // where along `glow` a pretend finger is, or negative for none
@property(nonatomic) double press;  // 0..1 through a pretend tap, or negative
@property(nonatomic, copy) void (^hovered)(PadZone zone);
@property(nonatomic, copy) void (^picked)(PadZone zone, NSRect where);
- (NSRect)rectOf:(PadZone)zone;
// Takes over what there is to show; redraws only if something changed.
- (void)showSettings:(Settings)s levels:(Levels)l;
@end

// A tiny trackpad with some parts marked.
@interface LedgeMiniPad : LedgeFlipped
@property(nonatomic) unsigned zones;  // 1 << PadZone, added up
@end

// For ui.m.
@interface LedgePanel : NSObject
+ (LedgePanel *)shared;
- (void)install;
- (void)open;
- (void)settingsChanged;
- (void)accessChanged;
- (void)edge:(EdgeControl)control at:(float)at;
- (void)edgeEnd;
- (void)corner:(Corner)corner;
- (void)refresh;
@end

@interface LedgeGuide : NSObject
+ (LedgeGuide *)shared;
- (void)openFromStart:(BOOL)start;
- (void)openNews;
- (void)comeForward;
- (void)accessChanged;
- (void)edge:(EdgeControl)control at:(float)at;
- (void)edgeEnd;
- (void)corner:(Corner)corner;
- (void)media:(MediaKey)key;
- (void)refresh;
@end

// The panel and the guide say when they show, so gestures cost nothing extra otherwise.
typedef enum { WATCH_PANEL = 1, WATCH_GUIDE = 2 } Watcher;
void ui_watch(Watcher who, bool on);

#endif
