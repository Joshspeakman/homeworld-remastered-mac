/* Homeworld Remastered launcher, in the manner of the Dungeon Siege ports' launch windows: the collection's logo over the
 * starfield of Aspyr's own launcher, a card for each game (a screenshot with the game's logo, lit when chosen), a row
 * of setting tiles (Display, Renderer, Movies, Saves, Updates) and Quit / Play. Then the recompiled game
 * (Contents/MacOS/hw2hd) starts in this process, so the app in the Dock is the game.
 *
 * Art: the logos (with their hover glow) and the background come from the game's own Resources folder (Aspyr's
 * launcher art, in the user's copy, Info.plist HWGamePath); the cards' screenshots from the data folder's art/ (or a
 * copy in the app's Resources/art), fetched at install time by tools/hw_art.py. Nothing from the game is in this project.
 * Updates: install.sh gives the app an updater (Contents/MacOS/update) that rebuilds it from the branch it follows.
 * The window moves: the store's screenshots drifting and crossfading behind the logo, the starfield's stars drifting past
 * in three depths and twinkling, a nebula's glow breathing; the collection's capsule in a frame with the game's
 * selection brackets; the chosen card's brackets and Play's glow pulsing. The still part (logo, cards, tiles, buttons,
 * the panel) is drawn once into a picture and again only when it changes: 60 fps. Art also: slide-<n>.jpg (the store's
 * screenshots) and portrait.jpg (the library capsule), from tools/hw_art.py. The home folder is $HOME's.
 * Development: HW_LAUNCHER_SHOT=<png> renders the window to an image (HW_LAUNCHER_HOVER=<code> lights an item,
 * HW_LAUNCHER_TIME=<s> the clock, HW_LAUNCHER_TIMING=1 what a frame costs, or frames a second in the window). */
#import <Cocoa/Cocoa.h>
#import <GameController/GameController.h>
#import <QuartzCore/QuartzCore.h>
#include <math.h>
#include <unistd.h>
/* the crash log ("Keep a crash log"): the game (hw2hd) writes how its run ended to a session file; a crash starts this
 * launcher again with --crash-report, and the log is shown before the window (crash_log.m does the text and the window) */
#define CRASHLOG_GAME @"Homeworld Remastered"
#define CRASHLOG_REPO @"Joshspeakman/homeworld-remastered-mac"
#define CRASHLOG_NO_HOST
#include "crash_log.m"
static NSString *hw_release;            /* the downloaded app: its release's tag (its updater follows releases) */
static BOOL hw_setup_pending;           /* the downloaded app before its game is set up: Play is Set Up */
static NSArray<NSString *> *hw_pending_open;

static NSColor *accent(void) { return [NSColor colorWithSRGBRed:0.40 green:0.80 blue:1.00 alpha:1]; }
static NSColor *accent_dim(void) { return [NSColor colorWithSRGBRed:0.20 green:0.42 blue:0.58 alpha:1]; }
static NSColor *text_c(void) { return [NSColor colorWithSRGBRed:0.90 green:0.95 blue:1.00 alpha:1]; }
static NSColor *dim(void) { return [NSColor colorWithSRGBRed:0.55 green:0.66 blue:0.75 alpha:1]; }
static NSFont *hwfont(CGFloat size) { return [NSFont fontWithName:@"AvenirNext-Bold" size:size] ?: [NSFont systemFontOfSize:size weight:NSFontWeightBold]; }
static NSFont *body(CGFloat size, BOOL bold)
{ return [NSFont fontWithName:bold ? @"AvenirNext-DemiBold" : @"AvenirNext-Medium" size:size] ?: [NSFont systemFontOfSize:size weight:bold ? NSFontWeightSemibold : NSFontWeightRegular]; }
static NSString *hw_user_home(void) { const char *h = getenv("HW_LAUNCHER_HOME") ?: getenv("HOME"); return h && *h ? @(h) : NSHomeDirectory(); }   /* $HOME (tests point it elsewhere) */
static void on_main(dispatch_block_t b) { CFRunLoopPerformBlock(CFRunLoopGetMain(), kCFRunLoopCommonModes, b); CFRunLoopWakeUp(CFRunLoopGetMain()); }

// ---------------------------------------------------------------- settings tiles
@interface HWTile : NSObject
@property NSString *title, *key; @property NSArray<NSDictionary *> *choices; @property NSInteger index;
@property (copy) void (^activate)(void);            /* a tile that runs something instead of cycling (Saves, Updates) */
@property (copy) NSString *(^summary)(void);        /* a tile showing others' values (Graphics Options) */
@property BOOL wide;
@end
@implementation HWTile @end

// ---------------------------------------------------------------- the view
enum { HIT_NONE = -1, HIT_PLAY = 100, HIT_QUIT = 101, HIT_BACK = 102, HIT_CARD = 200, HIT_TILE = 300, HIT_ROW = 400 };   /* tiles, panel rows: + 10*k + 0 left / 1 value / 2 right */
enum { W = 960, H = 660 };

@interface HWLaunchView : NSView
@property NSArray<HWTile *> *tiles; @property NSInteger game, hover, pressed, focus;   /* focus: -1 the cards, else a tile */
@property NSArray<HWTile *> *rows; @property BOOL open; @property NSInteger rowFocus;   /* the Graphics Options panel */
@property NSString *panelTitle, *panelCaption;                     /* another panel (Crash Log): its title and a paragraph under its rows */
@property NSImage *backdrop, *collection, *portrait; @property NSArray<NSImage *> *shots, *logos, *logosLit, *slides; @property NSString *hint;
@property double t; @property NSMutableDictionary *cache;   /* the animation's clock; pictures drawn once */
@property (copy) void (^onPlay)(void); @property (copy) void (^onQuit)(void); @property (copy) void (^onChange)(void);
@end

@implementation HWLaunchView
- (BOOL)isFlipped { return YES; }
- (BOOL)acceptsFirstResponder { return YES; }
- (BOOL)acceptsFirstMouse:(NSEvent *)e { return YES; }
- (NSRect)cardRect:(NSInteger)i { return NSMakeRect(60 + i * 436, 246, 404, 228); }
/* the tiles in a row under the cards (a wide one counts twice) */
- (NSRect)tileRect:(NSInteger)k
{
    NSInteger units = 0, at = 0, n = (NSInteger)self.tiles.count;
    for (NSInteger j = 0; j < n; j++) { if (j == k) at = units; units += self.tiles[j].wide ? 2 : 1; }
    CGFloat u = (840 - 16 * (units - 1)) / (CGFloat)units;
    return NSMakeRect(60 + at * (u + 16), 500, self.tiles[k].wide ? 2 * u + 16 : u, 66);
}
- (NSRect)arrow:(NSInteger)k right:(BOOL)right { NSRect r = [self tileRect:k]; return NSMakeRect(right ? NSMaxX(r) - 22 : r.origin.x + 1, r.origin.y + 26, 21, 34); }
- (NSRect)playRect { return NSMakeRect(W - 60 - 200, H - 68, 200, 46); }
- (NSRect)quitRect { return NSMakeRect(W - 60 - 200 - 20 - 150, H - 68, 150, 46); }
/* the Graphics Options panel over the window, its rows, and each row's arrows and value */
- (NSRect)panelRect { CGFloat h = 86 + 60 * (CGFloat)self.rows.count + (self.panelCaption.length ? 92 : 0); return NSMakeRect(130, MAX(40, 492 - h), 700, h); }
- (NSRect)rowRect:(NSInteger)k { NSRect p = self.panelRect; return NSMakeRect(p.origin.x + 30, p.origin.y + 72 + 60 * k, p.size.width - 60, 52); }
- (NSRect)rowArrow:(NSInteger)k right:(BOOL)right { NSRect r = [self rowRect:k]; return NSMakeRect(right ? NSMaxX(r) - 34 : NSMaxX(r) - 330, r.origin.y + 3, 30, 30); }
- (NSRect)rowValue:(NSInteger)k { NSRect r = [self rowRect:k]; return NSMakeRect(NSMaxX(r) - 300, r.origin.y + 4, 262, 28); }
- (void)openPanel { self.open = YES; self.rowFocus = 0; self.hover = HIT_NONE; self.needsDisplay = YES; }
- (void)closePanel { self.open = NO; self.hover = HIT_NONE; self.needsDisplay = YES; }
- (NSInteger)hit:(NSPoint)p
{
    if (NSPointInRect(p, self.playRect)) return HIT_PLAY;
    if (NSPointInRect(p, self.quitRect)) return self.open ? HIT_BACK : HIT_QUIT;
    if (self.open) {
        for (NSInteger k = 0; k < (NSInteger)self.rows.count; k++) {
            if (NSPointInRect(p, [self rowArrow:k right:NO])) return HIT_ROW + 10 * k;
            if (NSPointInRect(p, [self rowArrow:k right:YES])) return HIT_ROW + 10 * k + 2;
            if (NSPointInRect(p, [self rowRect:k])) return HIT_ROW + 10 * k + 1;
        }
        return NSPointInRect(p, self.panelRect) ? HIT_NONE : HIT_BACK;    /* a click outside the panel closes it */
    }
    for (NSInteger i = 0; i < 2; i++) if (NSPointInRect(p, [self cardRect:i])) return HIT_CARD + i;
    for (NSInteger k = 0; k < (NSInteger)self.tiles.count; k++) {
        if (!NSPointInRect(p, [self tileRect:k])) continue;
        if (self.tiles[k].activate) return HIT_TILE + 10 * k + 1;
        if (NSPointInRect(p, [self arrow:k right:NO])) return HIT_TILE + 10 * k;
        if (NSPointInRect(p, [self arrow:k right:YES])) return HIT_TILE + 10 * k + 2;
        return HIT_TILE + 10 * k + 1;
    }
    return HIT_NONE;
}
- (void)updateTrackingAreas
{
    for (NSTrackingArea *t in self.trackingAreas) [self removeTrackingArea:t];
    [self addTrackingArea:[[NSTrackingArea alloc] initWithRect:self.bounds options:NSTrackingMouseMoved | NSTrackingMouseEnteredAndExited | NSTrackingActiveAlways | NSTrackingInVisibleRect owner:self userInfo:nil]];
}
- (void)mouseMoved:(NSEvent *)e { NSInteger h = [self hit:[self convertPoint:e.locationInWindow fromView:nil]]; if (h != self.hover) { self.hover = h; self.needsDisplay = YES; } }
- (void)mouseExited:(NSEvent *)e { self.hover = HIT_NONE; self.needsDisplay = YES; }
- (void)mouseDown:(NSEvent *)e
{
    NSInteger h = [self hit:[self convertPoint:e.locationInWindow fromView:nil]];
    if (h >= HIT_CARD && h < HIT_CARD + 2 && e.clickCount == 2) { self.game = h - HIT_CARD; if (self.onPlay) self.onPlay(); return; }   /* double-click: play that one */
    self.pressed = h; self.needsDisplay = YES;
}
- (void)mouseUp:(NSEvent *)e
{
    NSInteger h = [self hit:[self convertPoint:e.locationInWindow fromView:nil]], p = self.pressed; self.pressed = HIT_NONE; self.needsDisplay = YES;
    if (h != p || h == HIT_NONE) return;
    if (h == HIT_PLAY) { if (self.onPlay) self.onPlay(); return; }
    if (h == HIT_QUIT) { if (self.onQuit) self.onQuit(); return; }
    if (h == HIT_BACK) { [self closePanel]; return; }
    if (h >= HIT_ROW) { NSInteger k = (h - HIT_ROW) / 10; self.rowFocus = k; [self stepRow:k by:(h - HIT_ROW) % 10 == 0 ? -1 : 1]; return; }
    if (h >= HIT_CARD && h < HIT_CARD + 2) { self.game = h - HIT_CARD; self.focus = -1; if (self.onChange) self.onChange(); return; }
    NSInteger k = (h - HIT_TILE) / 10, part = (h - HIT_TILE) % 10; self.focus = k;
    [self step:k by:part == 0 ? -1 : 1];
}
- (void)step:(NSInteger)k by:(NSInteger)dir
{
    if (k < 0) { self.game = (self.game + 2 + dir) % 2; self.needsDisplay = YES; if (self.onChange) self.onChange(); return; }
    HWTile *t = self.tiles[k];
    if (t.activate) { t.activate(); self.needsDisplay = YES; return; }
    NSInteger n = (NSInteger)t.choices.count; t.index = (t.index + dir + n) % n;
    self.needsDisplay = YES; if (self.onChange) self.onChange();
}
- (void)stepRow:(NSInteger)k by:(NSInteger)dir
{
    HWTile *t = self.rows[k]; NSInteger n = (NSInteger)t.choices.count; t.index = (t.index + dir + n) % n;
    self.needsDisplay = YES; if (self.onChange) self.onChange();
}
- (void)keyDown:(NSEvent *)e
{
    if (self.open) {
        NSInteger rn = (NSInteger)self.rows.count;
        switch (e.keyCode) {
        case 0x24: case 0x4c: case 0x35: [self closePanel]; return;                          /* Return, Escape: back */
        case 0x7b: [self stepRow:self.rowFocus by:-1]; return;
        case 0x7c: [self stepRow:self.rowFocus by:1]; return;
        case 0x7e: self.rowFocus = (self.rowFocus + rn - 1) % rn; self.needsDisplay = YES; return;
        case 0x7d: case 0x30: self.rowFocus = (self.rowFocus + 1) % rn; self.needsDisplay = YES; return;
        }
        [super keyDown:e]; return;
    }
    NSInteger n = (NSInteger)self.tiles.count;
    switch (e.keyCode) {
    case 0x24: case 0x4c: if (self.focus >= 0 && self.tiles[self.focus].activate) { [self step:self.focus by:1]; return; }   /* Return */
                          if (self.onPlay) self.onPlay(); return;
    case 0x35: if (self.onQuit) self.onQuit(); return;                                       /* Escape */
    case 0x7b: [self step:self.focus by:-1]; return;                                         /* left / right: the focused row */
    case 0x7c: [self step:self.focus by:1]; return;
    case 0x7e: self.focus = self.focus < 0 ? n - 1 : self.focus - 1; self.needsDisplay = YES; return;   /* up / down: cards, then each tile */
    case 0x7d: case 0x30: self.focus = self.focus + 1 >= n ? -1 : self.focus + 1; self.needsDisplay = YES; return;   /* also Tab */
    }
    [super keyDown:e];
}

static void draw_text(NSString *s, NSFont *f, NSColor *c, NSRect r, NSTextAlignment al, NSShadow *sh, CGFloat kern)
{
    NSMutableParagraphStyle *ps = [NSMutableParagraphStyle new]; ps.alignment = al; ps.lineBreakMode = NSLineBreakByTruncatingTail;
    NSMutableDictionary *a = [@{NSFontAttributeName: f, NSForegroundColorAttributeName: c, NSParagraphStyleAttributeName: ps, NSKernAttributeName: @(kern)} mutableCopy];
    if (sh) a[NSShadowAttributeName] = sh;
    [s drawInRect:r withAttributes:a];
}
static void brackets(NSRect r, CGFloat len, CGFloat w, NSColor *c)     /* corner marks, like the game's selection brackets */
{
    [c setStroke]; NSBezierPath *p = [NSBezierPath bezierPath]; p.lineWidth = w; p.lineCapStyle = NSLineCapStyleSquare;
    CGFloat x0 = r.origin.x, y0 = r.origin.y, x1 = NSMaxX(r), y1 = NSMaxY(r);
    [p moveToPoint:NSMakePoint(x0, y0 + len)]; [p lineToPoint:NSMakePoint(x0, y0)]; [p lineToPoint:NSMakePoint(x0 + len, y0)];
    [p moveToPoint:NSMakePoint(x1 - len, y0)]; [p lineToPoint:NSMakePoint(x1, y0)]; [p lineToPoint:NSMakePoint(x1, y0 + len)];
    [p moveToPoint:NSMakePoint(x1, y1 - len)]; [p lineToPoint:NSMakePoint(x1, y1)]; [p lineToPoint:NSMakePoint(x1 - len, y1)];
    [p moveToPoint:NSMakePoint(x0 + len, y1)]; [p lineToPoint:NSMakePoint(x0, y1)]; [p lineToPoint:NSMakePoint(x0, y1 - len)];
    [p stroke];
}
static void fill_over(NSRect r) { NSRectFillUsingOperation(r, NSCompositingOperationSourceOver); }
/* an image filling a rectangle, aspect kept (cropped); `keep` = the share of the image's height to use, from the top */
static void draw_cover(NSImage *img, NSRect r, CGFloat fraction, CGFloat keep, CGFloat focusX)
{
    NSSize is = img.size; is.height *= keep;
    CGFloat sc = MAX(r.size.width / is.width, r.size.height / is.height), w = r.size.width / sc, h = r.size.height / sc;
    NSRect from = NSMakeRect((img.size.width - w) * focusX, img.size.height - h - (is.height - h) / 2, w, h);   /* NSImage rows: bottom-up */
    [img drawInRect:r fromRect:from operation:NSCompositingOperationSourceOver fraction:fraction respectFlipped:YES hints:@{NSImageHintInterpolation: @(NSImageInterpolationHigh)}];
}
static void draw_fit(NSImage *img, NSRect r, CGFloat fraction)           /* aspect kept, inside r, centred */
{
    CGFloat sc = MIN(r.size.width / img.size.width, r.size.height / img.size.height), w = img.size.width * sc, h = img.size.height * sc;
    [img drawInRect:NSMakeRect(NSMidX(r) - w / 2, NSMidY(r) - h / 2, w, h) fromRect:NSZeroRect operation:NSCompositingOperationSourceOver fraction:fraction respectFlipped:YES hints:@{NSImageHintInterpolation: @(NSImageInterpolationHigh)}];
}
- (void)drawButton:(NSRect)r title:(NSString *)title code:(NSInteger)code primary:(BOOL)primary
{
    BOOL hot = self.hover == code, down = self.pressed == code;
    if (primary) {
        NSGradient *g = [[NSGradient alloc] initWithStartingColor:[accent() colorWithAlphaComponent:down ? 0.75 : hot ? 0.62 : 0.48] endingColor:[accent_dim() colorWithAlphaComponent:down ? 0.8 : 0.6]];
        [g drawInRect:r angle:90];
        NSShadow *glow = [NSShadow new]; glow.shadowColor = [accent() colorWithAlphaComponent:hot ? 0.9 : 0.55]; glow.shadowBlurRadius = hot ? 18 : 12; glow.shadowOffset = NSZeroSize;
        [NSGraphicsContext saveGraphicsState]; [glow set]; [accent() setStroke]; NSBezierPath *b = [NSBezierPath bezierPathWithRect:NSInsetRect(r, 0.5, 0.5)]; b.lineWidth = 1.2; [b stroke]; [NSGraphicsContext restoreGraphicsState];
    } else {
        [[NSColor colorWithSRGBRed:0.02 green:0.05 blue:0.09 alpha:down ? 0.95 : 0.75] setFill]; fill_over(r);
        [(hot ? accent() : accent_dim()) setStroke]; NSBezierPath *b = [NSBezierPath bezierPathWithRect:NSInsetRect(r, 0.5, 0.5)]; b.lineWidth = 1; [b stroke];
    }
    brackets(NSInsetRect(r, -4, -4), 9, 2, primary || hot ? accent() : accent_dim());
    NSShadow *sh = [NSShadow new]; sh.shadowColor = [NSColor colorWithWhite:0 alpha:0.8]; sh.shadowOffset = NSMakeSize(0, -1); sh.shadowBlurRadius = 2;
    NSFont *f = hwfont(primary ? 19 : 16);
    NSDictionary *at = @{NSFontAttributeName: f, NSForegroundColorAttributeName: primary || hot ? NSColor.whiteColor : text_c(), NSShadowAttributeName: sh, NSKernAttributeName: @5};
    NSSize sz = [title sizeWithAttributes:at];
    [title drawAtPoint:NSMakePoint(NSMidX(r) - sz.width / 2 + 2.5, round(NSMidY(r) - f.capHeight / 2 - (f.ascender - f.capHeight))) withAttributes:at];
}
- (void)drawCard:(NSInteger)i shadow:(NSShadow *)sh
{
    NSRect r = [self cardRect:i]; BOOL sel = self.game == i, hot = self.hover == HIT_CARD + i, foc = sel && self.focus == -1;
    if (sel) {                                                           /* the chosen game: a glow behind the card */
        NSShadow *glow = [NSShadow new]; glow.shadowColor = [accent() colorWithAlphaComponent:0.55]; glow.shadowBlurRadius = 26; glow.shadowOffset = NSZeroSize;
        [NSGraphicsContext saveGraphicsState]; [glow set]; [NSColor.blackColor setFill]; NSRectFill(r); [NSGraphicsContext restoreGraphicsState];
    }
    [NSColor.blackColor setFill]; NSRectFill(r);
    NSImage *shot = i < (NSInteger)self.shots.count ? self.shots[i] : nil;
    if (shot && shot.size.width > 16) draw_cover(shot, r, sel ? 1 : hot ? 0.85 : 0.62, 0.86, 0.5);   /* the Steam caption at the foot: left off */
    NSGradient *foot = [[NSGradient alloc] initWithColorsAndLocations:[NSColor colorWithWhite:0 alpha:0], 0.0, [NSColor colorWithWhite:0 alpha:0.35], 0.45, [NSColor colorWithSRGBRed:0 green:0.02 blue:0.05 alpha:0.92], 1.0, nil];
    [foot drawInRect:r angle:90];
    if (!sel) { [[NSColor colorWithSRGBRed:0.01 green:0.03 blue:0.07 alpha:hot ? 0.18 : 0.34] setFill]; fill_over(r); }
    NSImage *logo = (sel || hot) && i < (NSInteger)self.logosLit.count ? self.logosLit[i] : i < (NSInteger)self.logos.count ? self.logos[i] : nil;
    NSRect lr = NSMakeRect(r.origin.x + 18, NSMaxY(r) - 82, 330, 66);
    if (logo.size.width > 16) draw_fit(logo, lr, sel || hot ? 1 : 0.75);
    else draw_text(i ? @"HOMEWORLD 2 REMASTERED" : @"HOMEWORLD REMASTERED", hwfont(20), text_c(), NSMakeRect(lr.origin.x, lr.origin.y + 20, lr.size.width, 30), NSTextAlignmentLeft, sh, 3);
    [(sel ? accent() : hot ? [accent() colorWithAlphaComponent:0.7] : [accent_dim() colorWithAlphaComponent:0.7]) setStroke];
    NSBezierPath *b = [NSBezierPath bezierPathWithRect:NSInsetRect(r, 0.5, 0.5)]; b.lineWidth = sel ? 1.5 : 1; [b stroke];
    if (sel) {
        brackets(NSInsetRect(r, -6, -6), foc ? 22 : 16, foc ? 3 : 2.5, accent());
        NSRect tag = NSMakeRect(NSMaxX(r) - 104, r.origin.y + 12, 92, 22);    /* "SELECTED" tag, top right */
        [[accent() colorWithAlphaComponent:0.9] setFill]; fill_over(tag);
        draw_text(@"SELECTED", hwfont(10.5), [NSColor colorWithSRGBRed:0.01 green:0.06 blue:0.12 alpha:1], NSMakeRect(tag.origin.x, tag.origin.y + 4, tag.size.width, 16), NSTextAlignmentCenter, nil, 2.5);
    }
}
- (void)drawArrow:(NSRect)r right:(BOOL)right lit:(BOOL)lit
{
    NSBezierPath *p = [NSBezierPath bezierPath]; CGFloat x0 = NSMidX(r) - 4, x1 = NSMidX(r) + 4, y0 = NSMidY(r) - 7, y1 = NSMidY(r) + 7, ym = NSMidY(r);
    if (right) { [p moveToPoint:NSMakePoint(x0, y0)]; [p lineToPoint:NSMakePoint(x1, ym)]; [p lineToPoint:NSMakePoint(x0, y1)]; }
    else { [p moveToPoint:NSMakePoint(x1, y0)]; [p lineToPoint:NSMakePoint(x0, ym)]; [p lineToPoint:NSMakePoint(x1, y1)]; }
    p.lineWidth = 2; p.lineCapStyle = NSLineCapStyleRound; p.lineJoinStyle = NSLineJoinStyleRound;
    [(lit ? NSColor.whiteColor : accent()) setStroke]; [p stroke];
}
- (void)drawTile:(NSInteger)k shadow:(NSShadow *)sh
{
    HWTile *t = self.tiles[k]; NSRect r = [self tileRect:k]; NSDictionary *c = t.choices[t.index];
    BOOL hot = self.hover >= HIT_TILE + 10 * k && self.hover <= HIT_TILE + 10 * k + 2, foc = self.focus == k, special = [c[@"accent"] boolValue];
    [[NSColor colorWithSRGBRed:0.02 green:0.05 blue:0.09 alpha:hot ? 0.88 : 0.72] setFill]; fill_over(r);
    [((hot || foc) ? accent() : [accent_dim() colorWithAlphaComponent:0.8]) setStroke];
    NSBezierPath *b = [NSBezierPath bezierPathWithRect:NSInsetRect(r, 0.5, 0.5)]; b.lineWidth = 1; [b stroke];
    [((hot || foc) ? accent() : accent_dim()) setFill]; NSRectFill(NSMakeRect(r.origin.x, r.origin.y, r.size.width, 2));   /* a lit top edge */
    if (foc) brackets(NSInsetRect(r, -4, -4), 8, 2, accent());
    CGFloat ty = r.size.height < 60 ? 8 : 11;
    draw_text(t.title.uppercaseString, hwfont(10.5), (hot || foc) ? accent() : dim(), NSMakeRect(r.origin.x, r.origin.y + ty, r.size.width, 16), NSTextAlignmentCenter, nil, 3);
    NSColor *vc = special ? accent() : self.hover == HIT_TILE + 10 * k + 1 ? NSColor.whiteColor : text_c();
    draw_text(t.summary ? t.summary() : c[@"label"], body(15, YES), vc, NSMakeRect(r.origin.x + 17, r.origin.y + ty + 23, r.size.width - 34, 24), NSTextAlignmentCenter, sh, 0.2);
    if (!t.activate) {
        [self drawArrow:[self arrow:k right:NO] right:NO lit:self.hover == HIT_TILE + 10 * k];
        [self drawArrow:[self arrow:k right:YES] right:YES lit:self.hover == HIT_TILE + 10 * k + 2];
    }
}
- (void)drawPanel:(NSShadow *)sh                        /* Graphics Options: a panel over the window, a row per setting */
{
    [[NSColor colorWithSRGBRed:0 green:0.01 blue:0.03 alpha:0.62] setFill]; fill_over(NSMakeRect(0, 0, W, H - 92));
    NSRect p = self.panelRect;
    NSShadow *glow = [NSShadow new]; glow.shadowColor = [accent() colorWithAlphaComponent:0.35]; glow.shadowBlurRadius = 30; glow.shadowOffset = NSZeroSize;
    [NSGraphicsContext saveGraphicsState]; [glow set]; [[NSColor colorWithSRGBRed:0.02 green:0.04 blue:0.08 alpha:0.97] setFill]; NSRectFill(p); [NSGraphicsContext restoreGraphicsState];
    [accent_dim() setStroke]; NSBezierPath *bp = [NSBezierPath bezierPathWithRect:NSInsetRect(p, 0.5, 0.5)]; bp.lineWidth = 1; [bp stroke];
    brackets(NSInsetRect(p, -6, -6), 22, 3, accent());
    draw_text(self.panelTitle ?: @"GRAPHICS OPTIONS", hwfont(20), accent(), NSMakeRect(p.origin.x, p.origin.y + 22, p.size.width, 28), NSTextAlignmentCenter, sh, 6);
    [[accent_dim() colorWithAlphaComponent:0.6] setFill]; fill_over(NSMakeRect(p.origin.x + 30, p.origin.y + 60, p.size.width - 60, 1));
    for (NSInteger k = 0; k < (NSInteger)self.rows.count; k++) {
        HWTile *t = self.rows[k]; NSRect r = [self rowRect:k]; NSDictionary *c = t.choices[t.index];
        BOOL hot = self.hover >= HIT_ROW + 10 * k && self.hover <= HIT_ROW + 10 * k + 2, foc = self.rowFocus == k;
        if (foc || hot) { [[accent() colorWithAlphaComponent:foc ? 0.12 : 0.07] setFill]; fill_over(NSInsetRect(r, -10, -2));
                          if (foc) { [accent() setFill]; NSRectFill(NSMakeRect(r.origin.x - 10, r.origin.y - 2, 3, r.size.height + 4)); } }
        draw_text(t.title.uppercaseString, hwfont(16), foc || hot ? accent() : text_c(), NSMakeRect(r.origin.x + 6, r.origin.y + 8, 260, 24), NSTextAlignmentLeft, sh, 3);
        [self drawArrow:[self rowArrow:k right:NO] right:NO lit:self.hover == HIT_ROW + 10 * k];
        [self drawArrow:[self rowArrow:k right:YES] right:YES lit:self.hover == HIT_ROW + 10 * k + 2];
        draw_text(c[@"label"], body(18, YES), self.hover == HIT_ROW + 10 * k + 1 ? NSColor.whiteColor : text_c(), [self rowValue:k], NSTextAlignmentCenter, sh, 0.3);
        draw_text(c[@"note"] ?: @"", body(12, NO), dim(), NSMakeRect(r.origin.x + 6, r.origin.y + 32, r.size.width - 12, 18), NSTextAlignmentRight, nil, 0);
        if (k + 1 < (NSInteger)self.rows.count) { [[accent_dim() colorWithAlphaComponent:0.3] setFill]; fill_over(NSMakeRect(r.origin.x, NSMaxY(r) + 4, r.size.width, 1)); }
    }
    if (self.panelCaption.length && self.rows.count) { NSRect last = [self rowRect:(NSInteger)self.rows.count - 1];
        [self.panelCaption drawWithRect:NSMakeRect(last.origin.x + 6, NSMaxY(last) + 14, last.size.width - 12, 80) options:NSStringDrawingUsesLineFragmentOrigin
                             attributes:@{NSFontAttributeName: body(13, NO), NSForegroundColorAttributeName: text_c()}]; }
}
- (NSString *)currentHint
{
    if (self.open) return @"←/→ change  ·  ↑/↓ move  ·  Return or Esc goes back";
    NSInteger k = -1;
    if (self.hover >= HIT_TILE && self.hover < HIT_ROW) k = (self.hover - HIT_TILE) / 10; else if (self.hover == HIT_NONE && self.focus >= 0) k = self.focus;
    if (k >= 0 && k < (NSInteger)self.tiles.count) { HWTile *t = self.tiles[k]; return t.choices[t.index][@"note"]; }
    if (self.hover >= HIT_CARD && self.hover < HIT_CARD + 2)
        return self.hover == HIT_CARD ? @"The Kushan exile, remastered: the original campaign. Double-click to play." : @"The Hiigaran war against the Vaygr, remastered. Double-click to play.";
    return self.hint;
}
/* ---- the moving part (see the top of the file) ---- */
static double hash01(double x) { double s = sin(x * 12.9898) * 43758.5453; return s - floor(s); }
static NSImage *offscreen(NSSize size, CGFloat scale, void (^draw)(void))
{
    NSBitmapImageRep *rep = [[NSBitmapImageRep alloc] initWithBitmapDataPlanes:NULL pixelsWide:(NSInteger)ceil(size.width * scale) pixelsHigh:(NSInteger)ceil(size.height * scale)
                                                                 bitsPerSample:8 samplesPerPixel:4 hasAlpha:YES isPlanar:NO colorSpaceName:NSCalibratedRGBColorSpace bytesPerRow:0 bitsPerPixel:0];
    rep = [rep bitmapImageRepByRetaggingWithColorSpace:NSColorSpace.sRGBColorSpace] ?: rep;
    rep.size = size;
    CGContextRef cg = [NSGraphicsContext graphicsContextWithBitmapImageRep:rep].CGContext;
    [NSGraphicsContext saveGraphicsState];
    CGContextTranslateCTM(cg, 0, size.height); CGContextScaleCTM(cg, 1, -1);
    [NSGraphicsContext setCurrentContext:[NSGraphicsContext graphicsContextWithCGContext:cg flipped:YES]];
    draw();
    [NSGraphicsContext restoreGraphicsState];
    NSImage *img = [[NSImage alloc] initWithSize:size]; [img addRepresentation:rep];
    return img;
}
static void draw_fill_z(NSImage *img, NSRect r, CGFloat alpha, CGFloat z, CGFloat fx, CGFloat fy, NSImageInterpolation q)
{
    if (!img) return; NSSize s = img.size; if (s.width <= 0 || s.height <= 0) return;
    CGFloat k = MAX(r.size.width / s.width, r.size.height / s.height) * z, w = r.size.width / k, h = r.size.height / k;
    [img drawInRect:r fromRect:NSMakeRect((s.width - w) * fx, (s.height - h) * (1 - fy), w, h) operation:NSCompositingOperationSourceOver fraction:alpha respectFlipped:YES hints:@{NSImageHintInterpolation: @(q)}];
}
- (CGFloat)scale { return self.window ? self.window.backingScaleFactor : 2; }
- (NSRect)portraitRect { return NSMakeRect(W - 60 - 168, 26, 168, 186); }
- (NSImage *)sprite:(NSString *)key colors:(NSArray<NSColor *> *)cols
{
    NSImage *c = self.cache[key]; if (c) return c;
    c = offscreen(NSMakeSize(128, 128), 1, ^{ [[[NSGradient alloc] initWithColors:cols] drawFromCenter:NSMakePoint(64, 64) radius:0 toCenter:NSMakePoint(64, 64) radius:64 options:0]; });
    self.cache[key] = c; return c;
}
static void draw_sprite(NSImage *img, NSPoint c, CGFloat rx, CGFloat ry, CGFloat alpha)
{
    if (alpha <= 0.002) return;
    [img drawInRect:NSMakeRect(c.x - rx, c.y - ry, 2 * rx, 2 * ry) fromRect:NSZeroRect operation:NSCompositingOperationSourceOver fraction:MIN(1, alpha) respectFlipped:YES hints:@{NSImageHintInterpolation: @(NSImageInterpolationLow)}];
}
- (void)slidesIn:(NSRect)r alpha:(CGFloat)alpha
{
    NSArray<NSImage *> *sc = self.slides; NSUInteger n = sc.count; if (!n) return; double tt = MAX(0.0, self.t), per = 8.0, fadeT = 1.8;
    void (^slide)(NSUInteger, double, CGFloat) = ^(NSUInteger j, double local, CGFloat a) {
        double p = local / (per + fadeT); CGFloat dir = (j % 2) ? 1 : -1;
        draw_fill_z(sc[j % n], r, a * alpha, (CGFloat)(1.04 + 0.07 * p), (CGFloat)(0.5 + dir * 0.08 * (p - 0.5)), 0.42, NSImageInterpolationMedium);
    };
    NSUInteger k = (NSUInteger)(tt / per); double local = tt - (double)k * per;
    if (local < fadeT && k > 0) { slide(k - 1, local + per, 1); slide(k, local, (CGFloat)(local / fadeT)); } else slide(k, local, 1);
}
- (NSImage *)gradeImage   /* drawn once: deep space over the slides, darker under the cards */
{
    NSImage *c = self.cache[@"grade"]; if (c) return c;
    NSRect b = self.bounds;
    c = offscreen(b.size, 1, ^{
        [[NSColor colorWithSRGBRed:0.0 green:0.04 blue:0.10 alpha:0.18] setFill]; NSRectFillUsingOperation(b, NSCompositingOperationSourceOver);
        NSGradient *down = [[NSGradient alloc] initWithColorsAndLocations:[NSColor colorWithSRGBRed:0.01 green:0.02 blue:0.05 alpha:0.05], 0.0, [NSColor colorWithSRGBRed:0.01 green:0.02 blue:0.05 alpha:0.12], 0.26,
                            [NSColor colorWithSRGBRed:0.01 green:0.02 blue:0.05 alpha:0.85], 0.44, [NSColor colorWithSRGBRed:0.01 green:0.02 blue:0.05 alpha:0.96], 1.0, nil];
        [down drawInRect:b angle:-90];
        NSGradient *vig = [[NSGradient alloc] initWithColorsAndLocations:[NSColor colorWithWhite:0 alpha:0], 0.0, [NSColor colorWithWhite:0 alpha:0.35], 1.0, nil];
        [vig drawInRect:b relativeCenterPosition:NSMakePoint(0, 0.2)];
    });
    self.cache[@"grade"] = c; return c;
}
- (NSString *)signature
{
    NSMutableString *s = [NSMutableString stringWithFormat:@"%ld|%ld|%ld|%ld|%d|%ld|%@|%.0f|%d", (long)self.game, (long)self.hover, (long)self.pressed, (long)self.focus, self.open, (long)self.rowFocus, self.currentHint ?: @"", self.scale, hw_setup_pending];
    for (HWTile *t in self.tiles) [s appendFormat:@"|%@", t.summary ? t.summary() : t.choices[t.index][@"label"]];
    for (HWTile *t in self.rows) [s appendFormat:@"|%ld", (long)t.index];
    return s;
}
static int frames_drawn;
- (void)drawRect:(NSRect)dirty
{
    NSRect b = self.bounds; double T = self.t; frames_drawn++;
    if (!self.cache) self.cache = [NSMutableDictionary dictionary];
    if (![self.cache[@"scale"] isEqual:@(self.scale)]) { [self.cache removeAllObjects]; self.cache[@"scale"] = @(self.scale); }
    [[NSColor colorWithSRGBRed:0.01 green:0.02 blue:0.05 alpha:1] setFill]; NSRectFill(b);
    [self slidesIn:NSMakeRect(0, 0, W, 300) alpha:1];
    if (self.backdrop) draw_fill_z(self.backdrop, b, 0.30, (CGFloat)(1.03 + 0.02 * sin(T * 0.07)), 0.5, 0.5, NSImageInterpolationMedium);   /* Aspyr's starfield, its horizon line */
    [self.gradeImage drawInRect:b fromRect:NSZeroRect operation:NSCompositingOperationSourceOver fraction:1 respectFlipped:YES hints:@{NSImageHintInterpolation: @(NSImageInterpolationLow)}];
    /* a nebula's glow breathing behind the logo; stars drifting past in three depths, twinkling */
    NSImage *neb = [self sprite:@"neb" colors:@[[accent() colorWithAlphaComponent:0.55], [NSColor colorWithSRGBRed:0.10 green:0.25 blue:0.60 alpha:0.18], [NSColor colorWithWhite:0 alpha:0]]];
    draw_sprite(neb, NSMakePoint(330, 100), 360, 130, 0.30 + 0.10 * sin(T * 0.8));
    NSImage *st = [self sprite:@"star" colors:@[[NSColor colorWithSRGBRed:0.85 green:0.93 blue:1 alpha:1], [NSColor colorWithSRGBRed:0.5 green:0.75 blue:1 alpha:0.25], [NSColor colorWithWhite:0 alpha:0]]];
    for (int layer = 0; layer < 3; layer++) for (int i = 0; i < 40; i++) {
        double sp = (layer + 1) * 4.0, sx = hash01(i * 1.618 + layer * 31), sy = hash01(i * 2.414 + layer * 17);
        double x = fmod(sx * (W + 40) - T * sp, W + 40); if (x < 0) x += W + 40; x -= 20;
        double tw = 0.5 + 0.5 * sin(T * (1.0 + hash01(i + layer)) + i * 3.1), r = 0.6 + 0.7 * layer;
        draw_sprite(st, NSMakePoint(x, sy * H), r * 3, r * 3, (0.25 + 0.25 * layer) * (0.5 + 0.5 * tw));
    }
    /* the capsule in its frame (the frame is in the still part) */
    {
        NSRect in = NSInsetRect(self.portraitRect, 6, 6);
        [NSGraphicsContext saveGraphicsState]; NSRectClip(in); [NSColor.blackColor setFill]; NSRectFill(in);
        draw_fill_z(self.portrait, in, 1, (CGFloat)(1.40 + 0.03 * sin(T * 0.21)), (CGFloat)(0.5 + 0.02 * sin(T * 0.13)), 0.0, NSImageInterpolationHigh);   /* (the capsule's logo off its foot) */
        double ph = fmod(T * 0.18, 1.0);
        [[[NSGradient alloc] initWithColors:@[[accent() colorWithAlphaComponent:0], [accent() colorWithAlphaComponent:0.14], [accent() colorWithAlphaComponent:0]]] drawInRect:NSMakeRect(in.origin.x, in.origin.y + ph * in.size.height - 24, in.size.width, 48) angle:90];
        [NSGraphicsContext restoreGraphicsState];
    }
    NSString *sig = self.signature;
    if (!self.cache[@"ui"] || ![self.cache[@"uiSig"] isEqual:sig]) { self.cache[@"ui"] = offscreen(b.size, self.scale, ^{ [self drawStill]; }); self.cache[@"uiSig"] = sig; }
    [(NSImage *)self.cache[@"ui"] drawInRect:b fromRect:NSZeroRect operation:NSCompositingOperationSourceOver fraction:1 respectFlipped:YES hints:nil];
    if (!self.open) {                                                    /* the chosen card's brackets and Play's glow, pulsing */
        double k = 0.5 + 0.5 * sin(T * 2.2); brackets(NSInsetRect([self cardRect:self.game], -9 - 2 * k, -9 - 2 * k), 18, 1.5, [accent() colorWithAlphaComponent:0.25 + 0.3 * k]);
        NSRect p = self.playRect; draw_sprite(neb, NSMakePoint(NSMidX(p), NSMidY(p)), p.size.width * 0.7, p.size.height * 1.1, 0.15 + 0.2 * k);
    }
}
- (void)drawStill
{
    NSRect b = self.bounds; (void)b;
    NSShadow *sh = [NSShadow new]; sh.shadowColor = [NSColor colorWithWhite:0 alpha:0.85]; sh.shadowOffset = NSMakeSize(0, -1); sh.shadowBlurRadius = 3;
    {   /* the capsule's frame: a thin blue edge, the game's selection brackets; its window clear */
        NSRect pr = self.portraitRect, in = NSInsetRect(pr, 6, 6);
        NSShadow *ps = [NSShadow new]; ps.shadowColor = [NSColor colorWithWhite:0 alpha:0.8]; ps.shadowBlurRadius = 18; ps.shadowOffset = NSZeroSize;
        [NSGraphicsContext saveGraphicsState]; [ps set]; [[NSColor colorWithSRGBRed:0.02 green:0.06 blue:0.12 alpha:1] setFill]; NSRectFill(pr); [NSGraphicsContext restoreGraphicsState];
        [[accent_dim() colorWithAlphaComponent:0.9] setStroke]; NSBezierPath *e = [NSBezierPath bezierPathWithRect:NSInsetRect(pr, 0.5, 0.5)]; e.lineWidth = 1; [e stroke];
        NSRectFillUsingOperation(in, NSCompositingOperationClear);
        brackets(NSInsetRect(pr, -5, -5), 18, 2.5, accent());
    }
    /* the collection's logo, the subtitle under it */
    if (self.collection.size.width > 16) {
        NSShadow *glow = [NSShadow new]; glow.shadowColor = [accent() colorWithAlphaComponent:0.45]; glow.shadowOffset = NSZeroSize; glow.shadowBlurRadius = 22;
        [NSGraphicsContext saveGraphicsState]; [glow set]; draw_fit(self.collection, NSMakeRect(60, 46, 600, 110), 1); [NSGraphicsContext restoreGraphicsState];
    } else draw_text(@"HOMEWORLD", hwfont(64), text_c(), NSMakeRect(60, 60, 600, 80), NSTextAlignmentCenter, sh, 10);
    draw_text(@"NATIVE FOR APPLE SILICON  ·  METAL", hwfont(11.5), accent(), NSMakeRect(60, 170, 600, 18), NSTextAlignmentCenter, sh, 5);
    draw_text(@"CHOOSE YOUR CAMPAIGN", hwfont(10.5), dim(), NSMakeRect(60, 222, 400, 16), NSTextAlignmentLeft, sh, 3.5);
    for (NSInteger i = 0; i < 2; i++) [self drawCard:i shadow:sh];
    NSInteger hov = self.hover, foc = self.focus; if (self.open) self.hover = self.focus = HIT_NONE;   /* under the panel: nothing lit */
    for (NSInteger k = 0; k < (NSInteger)self.tiles.count; k++) [self drawTile:k shadow:sh];
    self.hover = hov; self.focus = foc;
    [[accent_dim() colorWithAlphaComponent:0.5] setFill]; fill_over(NSMakeRect(60, H - 92, 840, 1));
    if (self.open) [self drawPanel:sh];
    NSString *hint = [self currentHint];
    if (hint.length) draw_text(hint, body(12.5, NO), dim(), NSMakeRect(60, H - 56, 400, 36), NSTextAlignmentLeft, sh, 0.2);
    [self drawButton:self.quitRect title:self.open ? @"BACK" : @"QUIT" code:self.open ? HIT_BACK : HIT_QUIT primary:NO];
    [self drawButton:self.playRect title:hw_setup_pending ? @"SET UP" : @"PLAY" code:HIT_PLAY primary:YES];
}
@end

// ---------------------------------------------------------------- updates (the Dungeon Siege ports' updater)
enum { UPD_NONE, UPD_CHECKING, UPD_CURRENT, UPD_AVAILABLE, UPD_ERROR };
static NSString *short_commit(NSString *c) { return c.length > 7 ? [c substringToIndex:7] : (c ?: @""); }
static NSString *update_check(NSString *updater)     /* the newest commit of the branch on GitHub; nil if it can't be reached */
{
    NSTask *t = [NSTask new]; t.executableURL = [NSURL fileURLWithPath:@"/bin/bash"]; t.arguments = @[updater, @"--check"];
    NSPipe *p = [NSPipe pipe]; t.standardOutput = p; t.standardError = [NSFileHandle fileHandleWithNullDevice];
    if (![t launchAndReturnError:nil]) return nil;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 20 * NSEC_PER_SEC), dispatch_get_global_queue(0, 0), ^{ if (t.running) [t terminate]; });
    NSData *d = [p.fileHandleForReading readDataToEndOfFile]; [t waitUntilExit];
    NSString *out = [[[NSString alloc] initWithData:d encoding:NSUTF8StringEncoding] stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    if (t.terminationStatus != 0 || !out.length) return nil;
    if (out.length >= 40) return [out substringToIndex:40];   /* a commit (an app built from source) */
    return [out rangeOfCharacterFromSet:NSCharacterSet.whitespaceAndNewlineCharacterSet].location == NSNotFound ? out : nil;   /* a release's tag (the downloaded app) */
}
static NSArray<NSDictionary *> *update_choice(int state, NSString *branch, NSString *built, NSString *latest)
{
    NSString *label = @"Unavailable", *note = @"This copy wasn't installed from the GitHub repository"; BOOL lit = NO;
    switch (state) {
    case UPD_CHECKING: label = @"Checking…"; note = [NSString stringWithFormat:@"Asking GitHub for the newest %@", branch]; break;
    case UPD_CURRENT: label = @"Up to Date"; note = [NSString stringWithFormat:@"%@ %@ · click to check again", branch, short_commit(built)]; break;
    case UPD_AVAILABLE: label = @"Update Ready"; lit = YES; note = [NSString stringWithFormat:@"%@ → %@: click to install", short_commit(built), short_commit(latest)]; break;
    case UPD_ERROR: label = @"Can’t Check"; note = @"GitHub unreachable or not signed in: click to retry"; break;
    }
    return @[@{@"value": @"", @"label": label, @"note": note, @"accent": @(lit)}];
}
static NSString *update_phase(NSString *line, NSString *branch)
{
    if ([branch isEqualToString:@"release"]) {   /* the downloaded app's updater (setup/update.sh) */
        if ([line hasPrefix:@"== downloading "]) return [NSString stringWithFormat:@"Downloading %@ from GitHub", [line substringFromIndex:15]];
        if ([line hasPrefix:@"== unpacking"]) return @"Unpacking it";
        if ([line hasPrefix:@"== installing"]) return @"Installing the new app";
        return nil;
    }
    if ([line hasPrefix:@"== fetching"]) return @"Downloading the update from GitHub";
    if ([line hasPrefix:[NSString stringWithFormat:@"== %@:", branch]]) return [@"Got " stringByAppendingString:[line substringFromIndex:branch.length + 4]];
    if ([line hasPrefix:@"== recompiling"]) return @"Rebuilding from your game: translating it to native code (1 of 2)";
    if ([line hasPrefix:@"== building"]) return @"Installing the new app (2 of 2)";
    return nil;
}
@interface HWBlockTarget : NSObject
@property (copy) void (^fire)(void);
- (void)clicked:(id)b;
@end
@implementation HWBlockTarget
- (void)clicked:(id)b { (void)b; if (self.fire) self.fire(); }
@end
static BOOL update_run(NSWindow *parent, NSString *updater, NSString *branch, NSString *logPath)   /* modal progress; YES when rebuilt */
{
    NSPanel *pn = [[NSPanel alloc] initWithContentRect:NSMakeRect(0, 0, 520, 170) styleMask:NSWindowStyleMaskTitled backing:NSBackingStoreBuffered defer:NO];
    pn.title = @"Updating";
    NSTextField *title = [NSTextField labelWithString:@"Updating to the newest version"]; title.font = [NSFont boldSystemFontOfSize:14]; title.frame = NSMakeRect(20, 128, 480, 22);
    NSTextField *status = [NSTextField wrappingLabelWithString:@"Starting…"]; status.frame = NSMakeRect(20, 64, 480, 56);
    NSProgressIndicator *spin = [[NSProgressIndicator alloc] initWithFrame:NSMakeRect(20, 44, 480, 12)]; spin.indeterminate = YES; [spin startAnimation:nil];
    NSTextField *time = [NSTextField labelWithString:@"This takes a few minutes. Your profiles, saves and settings are kept."]; time.font = [NSFont systemFontOfSize:11]; time.textColor = NSColor.secondaryLabelColor; time.frame = NSMakeRect(20, 14, 370, 18);
    NSButton *btn = [NSButton buttonWithTitle:@"Close" target:nil action:nil]; btn.frame = NSMakeRect(400, 8, 100, 30); btn.hidden = YES;
    for (NSView *x in @[title, status, spin, time, btn]) [pn.contentView addSubview:x];
    if (parent) [pn setFrameOrigin:NSMakePoint(NSMidX(parent.frame) - 260, NSMidY(parent.frame) - 85)]; else [pn center];
    [[NSFileManager defaultManager] createFileAtPath:logPath contents:nil attributes:nil];
    NSFileHandle *log = [NSFileHandle fileHandleForWritingAtPath:logPath];
    NSTask *t = [NSTask new]; t.executableURL = [NSURL fileURLWithPath:@"/bin/bash"]; t.arguments = @[updater];
    NSPipe *pipe = [NSPipe pipe]; t.standardOutput = pipe; t.standardError = pipe;
    NSMutableString *pending = [NSMutableString new], *tail = [NSMutableString new];
    pipe.fileHandleForReading.readabilityHandler = ^(NSFileHandle *h) {
        NSData *d = h.availableData; if (!d.length) return;
        [log writeData:d];
        NSString *chunk = [[NSString alloc] initWithData:d encoding:NSUTF8StringEncoding] ?: @"";
        @synchronized (pending) {
            [pending appendString:chunk]; NSRange nl;
            while ((nl = [pending rangeOfString:@"\n"]).location != NSNotFound) {
                NSString *line = [pending substringToIndex:nl.location]; [pending deleteCharactersInRange:NSMakeRange(0, nl.location + 1)];
                [tail appendFormat:@"%@\n", line]; if (tail.length > 600) [tail deleteCharactersInRange:NSMakeRange(0, tail.length - 600)];
                NSString *ph = update_phase(line, branch); if (ph) on_main(^{ status.stringValue = ph; });
            }
        }
    };
    __block BOOL ok = NO;
    __attribute__((objc_precise_lifetime)) HWBlockTarget *bt = [HWBlockTarget new];   /* a button's target is weak: kept here */
    bt.fire = ^{ [NSApp stopModal]; }; btn.target = bt; btn.action = @selector(clicked:);
    t.terminationHandler = ^(NSTask *task) {
        int code = task.terminationStatus;
        on_main(^{
            pipe.fileHandleForReading.readabilityHandler = nil; [log closeFile];
            [spin stopAnimation:nil]; spin.hidden = YES; btn.hidden = NO;
            if (code == 0) { ok = YES; title.stringValue = @"Updated"; status.stringValue = @"The new version is installed. The app restarts when you press Restart."; btn.title = @"Restart"; }
            else {
                NSString *last; @synchronized (pending) { last = [[tail componentsSeparatedByString:@"\n"] componentsJoinedByString:@" "]; }
                title.stringValue = @"The update didn't finish";
                status.stringValue = [NSString stringWithFormat:@"Nothing was changed if it stopped before installing. Details: %@  (%@)", logPath, last.length > 160 ? [last substringFromIndex:last.length - 160] : last];
                time.stringValue = @"";
            }
        });
    };
    if (![t launchAndReturnError:nil]) { [log closeFile]; return NO; }
    [pn makeKeyAndOrderFront:nil]; [NSApp runModalForWindow:pn]; [pn orderOut:nil];
    return ok;
}

// ---------------------------------------------------------------- the window
static NSInteger index_of(NSArray<NSDictionary *> *c, id v, NSInteger dflt)
{ for (NSUInteger k = 0; k < c.count; k++) if ([c[k][@"value"] isEqual:v]) return (NSInteger)k; return dflt; }
static NSImage *image_at(NSArray<NSString *> *dirs, NSString *name)
{
    for (NSString *d in dirs) { NSImage *i = [[NSImage alloc] initWithContentsOfFile:[d stringByAppendingPathComponent:name]]; if (i.size.width > 16) return i; }
    return nil;
}

@interface Launcher : NSObject <NSApplicationDelegate>
@property (strong) NSWindow *window; @property (strong) HWLaunchView *view;
@property (strong) HWTile *display, *notch, *resolution, *vsync, *renderer, *movies, *saves, *updates, *crash;
@property NSString *gamePath, *dataPath;
@property NSString *libDir;                                     /* the downloaded app: the game's library, set up in ~/Games */
@property BOOL dropin, ready;                                   /* the downloaded app (setup/hw2hd.json); its game set up */
@end

@implementation Launcher
- (void)applicationDidFinishLaunching:(NSNotification *)n
{
    NSUserDefaults *d = [NSUserDefaults standardUserDefaults];
    [d registerDefaults:@{@"game": @0, @"fullscreen": @NO, @"skipIntro": @NO, @"appleGL": @NO, @"notch": @"hide", @"retina": @NO, @"vsync": @YES, @"crashLog": @YES}];
    NSDictionary *info = NSBundle.mainBundle.infoDictionary;
    self.gamePath = info[@"HWGamePath"] ?: @"";
    self.dataPath = info[@"HWDataPath"] ?: [hw_user_home() stringByAppendingPathComponent:@"Games/HomeworldNative"];
    self.ready = YES;
    NSData *sj = [NSData dataWithContentsOfFile:[NSBundle.mainBundle.resourcePath stringByAppendingPathComponent:@"setup/hw2hd.json"]];
    NSDictionary *sc = sj ? [NSJSONSerialization JSONObjectWithData:sj options:0 error:nil] : nil;
    if (sc) {   /* the downloaded app (make_suite.sh): hw2hd sets the game up in ~/Games/<folder> (setup/setup_ui.m) */
        NSString *root = [hw_user_home() stringByAppendingPathComponent:[@"Games" stringByAppendingPathComponent:sc[@"folder"]]];
        self.dropin = YES; self.dataPath = root; self.gamePath = [root stringByAppendingPathComponent:@"game-files"];   /* the copied HomeworldRemastered.app */
        self.libDir = [root stringByAppendingPathComponent:@"recomp"];
        NSData *rj = [NSData dataWithContentsOfFile:[self.libDir stringByAppendingPathComponent:@"ready.json"]];
        NSDictionary *ready = rj ? [NSJSONSerialization JSONObjectWithData:rj options:0 error:nil] : nil;
        self.ready = [ready[@"code"] isEqual:sc[@"code"]] && [[NSFileManager defaultManager] fileExistsAtPath:[self.libDir stringByAppendingPathComponent:@"libgame.dylib"]];
        hw_release = sc[@"release"] ?: @""; hw_setup_pending = !self.ready;
    }
    NSString *res = [self.gamePath stringByAppendingPathComponent:@"Contents/Resources"];
    NSArray *artDirs = @[[self.dataPath stringByAppendingPathComponent:@"art"], [NSBundle.mainBundle.resourcePath stringByAppendingPathComponent:@"art"] ?: @"", res];

    HWLaunchView *v = [[HWLaunchView alloc] initWithFrame:NSMakeRect(0, 0, W, H)]; self.view = v;
    v.hover = v.pressed = HIT_NONE; v.focus = -1; v.game = [d integerForKey:@"game"] == 1 ? 1 : 0;
    v.backdrop = image_at(@[res], @"HW-GG3-Background-Main.jpg");
    v.collection = image_at(@[res], @"HWRM_Logo_Large.png");
    NSImage *none = [NSImage new];
    v.shots = @[image_at(artDirs, @"shot_hw1.jpg") ?: image_at(@[res], @"HW-GG3-Background-Popup.jpg") ?: none,
                image_at(artDirs, @"shot_hw2.jpg") ?: image_at(@[res], @"HW-GG3-Background-Offline.jpg") ?: none];
    v.logos = @[image_at(@[res], @"HW1RM_Logo_Default.png") ?: none, image_at(@[res], @"HW2RM_Logo_Default.png") ?: none];
    v.logosLit = @[image_at(@[res], @"HW1RM_Logo_Hover.png") ?: none, image_at(@[res], @"HW2RM_Logo_Hover.png") ?: none];
    {   /* the slides: the store's screenshots (the cards' two among them), the capsule */
        NSMutableArray *sl = [NSMutableArray array];
        for (NSString *n in @[@"shot_hw1.jpg", @"slide-1.jpg", @"slide-2.jpg", @"slide-3.jpg", @"shot_hw2.jpg", @"slide-4.jpg", @"slide-7.jpg", @"slide-8.jpg"]) { NSImage *im = image_at(artDirs, n); if (im) [sl addObject:im]; }
        if (!sl.count && v.backdrop) [sl addObject:v.backdrop];
        v.slides = sl; v.portrait = image_at(artDirs, @"portrait.jpg") ?: v.shots.firstObject;
    }
    v.hint = @"←/→ choose · ↑/↓ settings · Return plays · Esc quits";

    self.display = [HWTile new]; self.display.title = @"Display";
    self.display.choices = @[@{@"value": @NO, @"label": @"Window", @"note": @"A window on the desktop; ⌘-Tab and the Dock work as usual"},
                             @{@"value": @YES, @"label": @"Full Screen", @"note": @"The whole display, the Dock and menu bar out of the way: turns on Game Mode"}];
    self.display.index = index_of(self.display.choices, @([d boolForKey:@"fullscreen"]), 0);
    /* a display with a notch: full screen below the camera housing, or over the whole display around it (HW_NOTCH) */
    CGFloat notchH = 0; if (@available(macOS 12.0, *)) notchH = NSScreen.mainScreen.safeAreaInsets.top;
    self.notch = [HWTile new]; self.notch.title = @"Notch";
    self.notch.choices = @[@{@"value": @"hide", @"label": @"Below It", @"note": @"Full screen below the camera, a black band beside it"},
                           @{@"value": @"around", @"label": @"Around It", @"note": @"Full screen on the whole display, the notch over the picture's top"}];
    self.notch.index = index_of(self.notch.choices, [d stringForKey:@"notch"], 0);
    /* Retina: the game draws every pixel of the display (sharper; about 2.5x the GPU time, still within a 120 Hz frame on
     * an M1 Pro); its HUD is drawn at a fixed pixel size, so it comes out smaller. Standard: the size macOS gives in points. */
    CGFloat scale = NSScreen.mainScreen.backingScaleFactor; NSSize pts = NSScreen.mainScreen.frame.size;
    self.resolution = [HWTile new]; self.resolution.title = @"Resolution";
    self.resolution.choices = @[@{@"value": @NO, @"label": @"Standard", @"note": [NSString stringWithFormat:@"The display's size in points (%.0f × %.0f full screen), scaled up by macOS; HUD at its designed size", pts.width, pts.height]},
                                @{@"value": @YES, @"label": @"Retina", @"note": [NSString stringWithFormat:@"Every pixel (%.0f × %.0f full screen): sharpest; the HUD comes out smaller", pts.width * scale, pts.height * scale]}];
    self.resolution.index = index_of(self.resolution.choices, @([d boolForKey:@"retina"]), 0);
    /* VSync: frames paced to the display (no tearing), or as fast as the Mac draws them */
    NSInteger hz = NSScreen.mainScreen.maximumFramesPerSecond; if (hz <= 0) hz = 60;
    self.vsync = [HWTile new]; self.vsync.title = @"VSync";
    self.vsync.choices = @[@{@"value": @YES, @"label": @"On", @"short": @"VSync", @"note": [NSString stringWithFormat:@"Frames paced to the display's %ld Hz: smooth, no tearing", (long)hz]},
                           @{@"value": @NO, @"label": @"Off", @"short": @"Uncapped", @"note": @"As many frames as the Mac can draw: lowest latency, may tear, more power"}];
    self.vsync.index = index_of(self.vsync.choices, @([d boolForKey:@"vsync"]), 0);
    self.renderer = [HWTile new]; self.renderer.title = @"Renderer";
    self.renderer.choices = @[@{@"value": @NO, @"label": @"Metal", @"note": @"The port's own renderer: the game's OpenGL translated to Metal (recommended)"},
                              @{@"value": @YES, @"label": @"Apple GL", @"note": @"macOS's own OpenGL: a fallback if something looks wrong on Metal"}];
    self.renderer.index = index_of(self.renderer.choices, @([d boolForKey:@"appleGL"]), 0);
    self.movies = [HWTile new]; self.movies.title = @"Movies";
    self.movies.choices = @[@{@"value": @NO, @"label": @"Play All", @"note": @"The intros and the campaign's cinematics, as the game shipped"},
                            @{@"value": @YES, @"label": @"Skip All", @"note": @"Straight to the menu; also skips the mission cinematics"}];
    self.movies.index = index_of(self.movies.choices, @([d boolForKey:@"skipIntro"]), 0);
    NSString *userdata = [self.dataPath stringByAppendingPathComponent:@"userdata"];
    self.saves = [HWTile new]; self.saves.title = @"Saves";
    self.saves.choices = @[@{@"value": @"", @"label": @"Open", @"note": [@"Profiles, saves, settings and the game's log: " stringByAppendingString:[userdata stringByAbbreviatingWithTildeInPath]]}];
    self.saves.activate = ^{ [[NSFileManager defaultManager] createDirectoryAtPath:userdata withIntermediateDirectories:YES attributes:nil error:nil];
                             [[NSWorkspace sharedWorkspace] openURL:[NSURL fileURLWithPath:userdata isDirectory:YES]]; };
    [self setupUpdates];
    v.rows = notchH > 0 ? @[self.display, self.notch, self.resolution, self.vsync, self.renderer] : @[self.display, self.resolution, self.vsync, self.renderer];
    HWTile *gfx = [HWTile new]; gfx.title = @"Graphics Options"; gfx.wide = YES;
    gfx.choices = @[@{@"value": @"", @"label": @"", @"note": notchH > 0 ? @"Display, notch, resolution, VSync and renderer" : @"Display, resolution, VSync and renderer"}];
    __weak Launcher *wl = self;
    gfx.summary = ^NSString * {
        Launcher *l = wl; NSMutableArray *a = [NSMutableArray array];
        for (HWTile *t in @[l.display, l.resolution, l.vsync, l.renderer]) [a addObject:t.choices[t.index][@"short"] ?: t.choices[t.index][@"label"]];
        return [a componentsJoinedByString:@"  ·  "];
    };
    NSArray<HWTile *> *gfxRows = v.rows;
    __weak HWLaunchView *wv = v; gfx.activate = ^{ wv.rows = gfxRows; wv.panelTitle = nil; wv.panelCaption = nil; [wv openPanel]; };
    self.crash = [HWTile new]; self.crash.title = @"Crash Log";   /* the crash log (crash_log.h): a panel with its row and what it keeps */
    NSArray *cc = crashlog_choices();
    self.crash.choices = @[@{@"value": @YES, @"label": cc[0][@"label"], @"note": cc[0][@"note"]}, @{@"value": @NO, @"label": cc[1][@"label"], @"note": cc[1][@"note"]}];
    self.crash.index = [d boolForKey:@"crashLog"] ? 0 : 1;
    HWTile *crashTile = self.crash; __weak HWTile *wc = crashTile;
    crashTile.summary = ^NSString * { return wc.index ? @"Off" : @"On"; };
    crashTile.activate = ^{ HWTile *c = wc; if (!c) return; wv.rows = @[c]; wv.panelTitle = @"CRASH LOG"; wv.panelCaption = CRASHLOG_CAPTION; [wv openPanel]; };
    v.tiles = @[gfx, self.movies, self.saves, self.crash, self.updates];
    __weak Launcher *ws = self;
    v.onPlay = ^{ [ws play]; };
    v.onQuit = ^{ [NSApp terminate:nil]; };
    v.onChange = ^{ [ws save]; };

    const char *shot = getenv("HW_LAUNCHER_SHOT");
    if (!shot) [self showCrashIfAny];                                    /* the last run crashed: its log first */
    if (shot) {                                                          /* development: the window as an image */
        if (getenv("HW_LAUNCHER_HOVER")) v.hover = atoi(getenv("HW_LAUNCHER_HOVER"));
        if (getenv("HW_LAUNCHER_GAME")) v.game = atoi(getenv("HW_LAUNCHER_GAME"));
        if (getenv("HW_LAUNCHER_OPEN")) { if (!strcmp(getenv("HW_LAUNCHER_OPEN"), "crash")) crashTile.activate(); else v.open = YES; }
        v.t = getenv("HW_LAUNCHER_TIME") ? atof(getenv("HW_LAUNCHER_TIME")) : 4.0;
        NSBitmapImageRep *rep = [[NSBitmapImageRep alloc] initWithBitmapDataPlanes:NULL pixelsWide:(NSInteger)v.bounds.size.width * 2 pixelsHigh:(NSInteger)v.bounds.size.height * 2
                                                                    bitsPerSample:8 samplesPerPixel:4 hasAlpha:YES isPlanar:NO colorSpaceName:NSCalibratedRGBColorSpace bytesPerRow:0 bitsPerPixel:0];
        rep.size = v.bounds.size;
        [v displayRectIgnoringOpacity:v.bounds inContext:[NSGraphicsContext graphicsContextWithBitmapImageRep:rep]];
        if (getenv("HW_LAUNCHER_TIMING")) {
            double t0 = CACurrentMediaTime();
            for (int k = 0; k < 60; k++) { v.t += 1.0 / 60; [v displayRectIgnoringOpacity:v.bounds inContext:[NSGraphicsContext graphicsContextWithBitmapImageRep:rep]]; }
            fprintf(stderr, "frame: %.1f ms\n", (CACurrentMediaTime() - t0) * 1000 / 60);
        }
        [[rep representationUsingType:NSBitmapImageFileTypePNG properties:@{}] writeToFile:@(shot) atomically:YES];
        exit(0);
    }
    NSWindow *w = [[NSWindow alloc] initWithContentRect:v.frame styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskClosable | NSWindowStyleMaskMiniaturizable | NSWindowStyleMaskFullSizeContentView
                                                backing:NSBackingStoreBuffered defer:NO];
    w.releasedWhenClosed = NO; w.titlebarAppearsTransparent = YES; w.titleVisibility = NSWindowTitleHidden; w.movableByWindowBackground = YES;
    w.title = @"Homeworld Remastered Collection"; w.backgroundColor = NSColor.blackColor; w.contentView = v;
    self.window = w; [w center]; [w makeKeyAndOrderFront:nil]; [w makeFirstResponder:v];
    [NSApp activateIgnoringOtherApps:YES];
    /* the animation, 60 times a second (in a modal loop's mode too); a controller: the d-pad or the left stick (held:
     * repeats), A chooses, B goes back or quits, Start plays */
    double t0 = CACurrentMediaTime(); __block int held = 0; __block double next = 0; __block uint32_t was = 0; __weak HWLaunchView *wv2 = v;
    [GCController startWirelessControllerDiscoveryWithCompletionHandler:nil];
    void (^key)(unsigned short) = ^(unsigned short code) {
        [wv2 keyDown:[NSEvent keyEventWithType:NSEventTypeKeyDown location:NSZeroPoint modifierFlags:0 timestamp:0 windowNumber:wv2.window.windowNumber context:nil characters:@"" charactersIgnoringModifiers:@"" isARepeat:NO keyCode:code]];
    };
    NSTimer *anim = [NSTimer timerWithTimeInterval:1.0 / 60 repeats:YES block:^(NSTimer *tm) {
        HWLaunchView *sv = wv2; if (!sv) return; double t = sv.t = CACurrentMediaTime() - t0;
        GCExtendedGamepad *gp = (GCController.current ?: GCController.controllers.firstObject).extendedGamepad;
        if (gp && NSApp.active && sv.window.isKeyWindow) {
            float x = gp.leftThumbstick.xAxis.value, y = gp.leftThumbstick.yAxis.value;
            int dir = gp.dpad.left.pressed || x < -0.6f ? 0x7b : gp.dpad.right.pressed || x > 0.6f ? 0x7c : gp.dpad.up.pressed || y > 0.6f ? 0x7e : gp.dpad.down.pressed || y < -0.6f ? 0x7d : 0;
            if (dir != held) { held = dir; next = t + 0.38; if (dir) key((unsigned short)dir); }
            else if (dir && t >= next) { next = t + 0.14; key((unsigned short)dir); }
            uint32_t now = (gp.buttonA.pressed ? 1u : 0) | (gp.buttonB.pressed ? 2u : 0) | (gp.buttonMenu.pressed ? 4u : 0), down = now & ~was; was = now;
            if (down & 1) key(0x24); else if (down & 2) key(0x35); else if ((down & 4) && sv.onPlay) sv.onPlay();
        } else { held = 0; was = 0; }
        sv.needsDisplay = YES;
        static double lastT; if (getenv("HW_LAUNCHER_TIMING") && t - lastT >= 1) { fprintf(stderr, "fps: %.0f\n", frames_drawn / (t - lastT)); frames_drawn = 0; lastT = t; }
    }];
    [[NSRunLoop currentRunLoop] addTimer:anim forMode:NSRunLoopCommonModes];
    if (getenv("HW_LAUNCHER_PLAY")) dispatch_async(dispatch_get_main_queue(), ^{ [ws play]; });   /* development: Play at once */
    if (hw_pending_open) { NSArray *p = hw_pending_open; hw_pending_open = nil; dispatch_async(dispatch_get_main_queue(), ^{ [ws application:NSApp openFiles:p]; }); }
}
- (void)setupUpdates
{
    NSDictionary *info = NSBundle.mainBundle.infoDictionary;
    NSString *updater = [NSBundle.mainBundle.executablePath.stringByDeletingLastPathComponent stringByAppendingPathComponent:@"update"];
    if (![[NSFileManager defaultManager] isExecutableFileAtPath:updater]) updater = nil;
    NSString *branch = info[@"HWBranch"] ?: @"main", *built = info[@"HWBuilt"] ?: @"";
    if (hw_release) { branch = @"release"; built = hw_release; }   /* the downloaded app (setup/update.sh) */
    HWTile *u = [HWTile new]; u.title = @"Updates"; self.updates = u;
    __block int state = updater ? UPD_CHECKING : UPD_NONE; __block NSString *latest = nil;
    u.choices = update_choice(state, branch, built, nil);
    __weak HWTile *wu = u; __weak Launcher *ws = self;
    void (^check)(void) = ^{
        if (!updater) return;
        state = UPD_CHECKING; wu.choices = update_choice(state, branch, built, nil); ws.view.needsDisplay = YES;
        void (^done)(NSString *) = ^(NSString *l) {
            latest = l; state = !l ? UPD_ERROR : [l isEqualToString:built] ? UPD_CURRENT : UPD_AVAILABLE;
            wu.choices = update_choice(state, branch, built, l); ws.view.needsDisplay = YES;
        };
        if (getenv("HW_LAUNCHER_SHOT")) { done(update_check(updater)); return; }
        dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{ NSString *l = update_check(updater); on_main(^{ done(l); }); });
    };
    check();
    u.activate = ^{
        if (state == UPD_CHECKING || state == UPD_NONE) return;
        if (state != UPD_AVAILABLE) { check(); return; }
        NSAlert *a = [NSAlert new];
        a.messageText = [NSString stringWithFormat:@"Update to the newest %@?", [branch isEqualToString:@"nightly"] ? @"Nightly" : @"version"];
        a.informativeText = [branch isEqualToString:@"release"] ? [NSString stringWithFormat:@"%@ is downloaded from GitHub and replaces this app. Your game, saves and settings are kept; if the game's code changed, it is rebuilt from your copy when the app starts again.", latest]
                          : [NSString stringWithFormat:@"The %@ branch (%@) is downloaded from GitHub and the app is rebuilt from your own copy of the game, "
                             "which takes a few minutes. Your profiles, saves and settings are kept. The app restarts when it is done.", branch, short_commit(latest)];
        [a addButtonWithTitle:@"Update"]; [a addButtonWithTitle:@"Cancel"];
        if ([a runModal] != NSAlertFirstButtonReturn) return;
        if (update_run(ws.window, updater, branch, [ws.dataPath stringByAppendingPathComponent:@"update.log"])) {
            NSString *app = NSBundle.mainBundle.bundlePath;                 /* the rebuilt app is at the same path */
            NSTask *o = [NSTask new]; o.executableURL = [NSURL fileURLWithPath:@"/usr/bin/open"]; o.arguments = @[@"-n", app];
            [o launchAndReturnError:nil]; [o waitUntilExit];
            exit(0);
        }
        check();
    };
}
- (BOOL)applicationShouldTerminateAfterLastWindowClosed:(NSApplication *)a { return YES; }
/* the downloaded app: hw2hd shows its setup window (Drop, Choose, Search; setup/setup_ui.m), given a folder when one was
 * dropped on the app, and comes back here when the game is ready (DS_SUITE) */
- (void)setUp:(NSString *)folder
{
    [self save];
    setenv("DS_SUITE", NSBundle.mainBundle.executablePath.fileSystemRepresentation, 1);
    if (folder) setenv("DS_SETUP_FOLDER", folder.fileSystemRepresentation, 1); else unsetenv("DS_SETUP_FOLDER");
    NSString *exe = [NSBundle.mainBundle.executablePath.stringByDeletingLastPathComponent stringByAppendingPathComponent:@"hw2hd"];
    char *const av[] = {(char *)exe.fileSystemRepresentation, NULL};
    execv(av[0], av);
    NSAlert *a = [NSAlert new]; a.messageText = @"Setup did not start"; [a runModal];
}
- (void)application:(NSApplication *)app openFiles:(NSArray<NSString *> *)paths
{
    if (!self.dropin) { [app replyToOpenOrPrint:NSApplicationDelegateReplyFailure]; return; }
    if (!self.view) { hw_pending_open = paths; return; }                 /* the app opened by the drop: once its window is up */
    if (self.ready) { [app replyToOpenOrPrint:NSApplicationDelegateReplySuccess]; return; }   /* set up already */
    [self setUp:paths.firstObject];                                     /* setup checks what it is */
}
- (void)save
{
    NSUserDefaults *d = [NSUserDefaults standardUserDefaults];
    [d setInteger:self.view.game forKey:@"game"];
    [d setBool:[self.display.choices[self.display.index][@"value"] boolValue] forKey:@"fullscreen"];
    [d setBool:[self.renderer.choices[self.renderer.index][@"value"] boolValue] forKey:@"appleGL"];
    [d setBool:[self.movies.choices[self.movies.index][@"value"] boolValue] forKey:@"skipIntro"];
    [d setObject:self.notch.choices[self.notch.index][@"value"] forKey:@"notch"];
    [d setBool:[self.resolution.choices[self.resolution.index][@"value"] boolValue] forKey:@"retina"];
    [d setBool:[self.vsync.choices[self.vsync.index][@"value"] boolValue] forKey:@"vsync"];
    if (self.crash) [d setBool:self.crash.index == 0 forKey:@"crashLog"];
    [d synchronize];
}
/* The crash log: where the game writes how its run ended (HW_CRASH_SESSION), and this launcher to show a crash */
- (NSString *)crashFolder { return [self.dataPath stringByAppendingPathComponent:@"crash-logs"]; }
- (void)crashSession
{
    BOOL on = self.crash ? self.crash.index == 0 : [[NSUserDefaults standardUserDefaults] boolForKey:@"crashLog"];
    setenv("CRASH_LOG", on ? "1" : "0", 1);
    if (!on) { unsetenv("HW_CRASH_SESSION"); return; }
    [[NSFileManager defaultManager] createDirectoryAtPath:self.crashFolder withIntermediateDirectories:YES attributes:nil error:nil];
    setenv("HW_CRASH_SESSION", [self.crashFolder stringByAppendingPathComponent:@".session"].fileSystemRepresentation, 1);
    setenv("HW_CRASH_LAUNCHER", NSBundle.mainBundle.executablePath.fileSystemRepresentation, 1);
}
/* A run that crashed (a signal, or a failing exit): its log, shown once. Called at start; the run's own launch of this
 * launcher (--crash-report) comes here a moment after the crash, so the system's summary is waited for. */
- (void)showCrashIfAny
{
    NSString *f = [self.crashFolder stringByAppendingPathComponent:@".session"];
    NSString *s = [NSString stringWithContentsOfFile:f encoding:NSUTF8StringEncoding error:nil];
    if (!s.length || ![[NSUserDefaults standardUserDefaults] boolForKey:@"crashLog"]) return;
    long start = 0, sig = 0, code = 0; BOOL exited = NO;
    for (NSString *l in [s componentsSeparatedByString:@"\n"]) {
        NSArray *w = [l componentsSeparatedByString:@" "]; if (w.count < 2) continue;
        if ([w[0] isEqualToString:@"start"]) start = [w[1] longLongValue];
        else if ([w[0] isEqualToString:@"signal"]) sig = [w[1] longLongValue];
        else if ([w[0] isEqualToString:@"exit"]) { exited = YES; code = [w[1] longLongValue]; }
    }
    if (!(sig && sig != SIGHUP) && !(exited && code != 0)) return;           /* ended normally (or no word of how) */
    [[NSFileManager defaultManager] moveItemAtPath:f toPath:[f stringByAppendingString:@"-shown"] error:nil];
    [[NSFileManager defaultManager] removeItemAtPath:[f stringByAppendingString:@"-shown"] error:nil];
    NSDate *began = [NSDate dateWithTimeIntervalSince1970:start];
    NSString *ips = nil;                                              /* the report macOS writes, a moment after the crash */
    if (sig) for (int k = 0; k < 40 && !(ips = crashlog_ips_path(@"hw2hd", 0, began)); k++) usleep(500000);
    NSString *ended = sig ? [NSString stringWithFormat:@"crashed on signal %ld (%s)", sig, sig < NSIG ? sys_signame[sig] : "?"] : [NSString stringWithFormat:@"exit status %ld", code];
    NSString *build = NSBundle.mainBundle.infoDictionary[@"HWBuilt"] ?: hw_release ?: @"local build";
    NSString *log = [NSString stringWithContentsOfFile:[self.dataPath stringByAppendingPathComponent:@"userdata/hw2hd.log"] encoding:NSUTF8StringEncoding error:nil]
                    ?: [NSString stringWithContentsOfFile:[self.dataPath stringByAppendingPathComponent:@"userdata/hw2hd.log"] encoding:NSISOLatin1StringEncoding error:nil];
    NSString *runtime = [NSString stringWithFormat:@"WHAT HAPPENED\n  Homeworld Remastered %@.\n  Played: %.0f s\n", ended, start ? [NSDate.date timeIntervalSinceDate:began] : 0];
    NSArray *r = crashlog_report(build, [self crashOptions], @"Homeworld Remastered stopped unexpectedly.", runtime, ips ? crashlog_apple_text(ips, build) : nil,
                                 [log ?: @"" componentsSeparatedByString:@"\n"]);
    NSString *file = crashlog_save(r[0], self.dataPath, @"crash");
    [NSApp activateIgnoringOtherApps:YES];
    crashlog_present_report(@"Homeworld Remastered stopped unexpectedly.", r[0], r[1], file);
}
- (NSString *)crashOptions
{
    NSUserDefaults *d = [NSUserDefaults standardUserDefaults];
    return [NSString stringWithFormat:@"%@, notch %@, %@, vsync %@, renderer %@", [d boolForKey:@"fullscreen"] ? @"full screen" : @"window", [d stringForKey:@"notch"],
            [d boolForKey:@"retina"] ? @"retina" : @"standard resolution", [d boolForKey:@"vsync"] ? @"on" : @"off", [d boolForKey:@"appleGL"] ? @"Apple GL" : @"Metal"];
}
- (void)play
{
    [self save];
    NSInteger g = self.view.game;
    if (self.dropin && !self.ready) { [self setUp:nil]; return; }
    if (![[NSFileManager defaultManager] fileExistsAtPath:self.gamePath]) {
        NSAlert *a = [NSAlert new]; a.messageText = @"The game files are missing";
        a.informativeText = self.dropin ? [NSString stringWithFormat:@"Expected %@.", self.gamePath] : [NSString stringWithFormat:@"Expected %@. Run install.sh again.", self.gamePath];
        [a runModal]; return;
    }
    NSString *exe = [NSBundle.mainBundle.executablePath.stringByDeletingLastPathComponent stringByAppendingPathComponent:@"hw2hd"];
    NSArray *args = g == 0 ? @[@"-dlccampaign", @"HW1Campaign.big", @"-campaign", @"HomeworldClassic", @"-moviepath", @"DataHW1Campaign"]
                           : @[@"-dlccampaign", @"HW2Campaign.big", @"-campaign", @"Ascension", @"-moviepath", @"DataHW2Campaign"];
    setenv("HW_DATA", [self.dataPath stringByAppendingPathComponent:@"userdata"].fileSystemRepresentation, 1);   /* the runtime defaults to ~/Games/HomeworldNative/userdata; with --data-dir that is the wrong folder */
    setenv("HW_FULLSCREEN", [self.display.choices[self.display.index][@"value"] boolValue] ? "1" : "0", 1);
    setenv("HW_VSYNC", [self.vsync.choices[self.vsync.index][@"value"] boolValue] ? "1" : "0", 1);
    setenv("HW_RETINA", [self.resolution.choices[self.resolution.index][@"value"] boolValue] ? "1" : "0", 1);
    setenv("HW_NOTCH", [self.notch.choices[self.notch.index][@"value"] UTF8String], 1);
    setenv("HW_GL", [self.renderer.choices[self.renderer.index][@"value"] boolValue] ? "apple" : "metal", 1);
    [self crashSession];
    if (self.libDir) setenv("DYLD_LIBRARY_PATH", self.libDir.fileSystemRepresentation, 1);   /* the downloaded app: bind the game's library */
    [self.window orderOut:nil];
    const char **argv = calloc(args.count + 4, sizeof *argv);
    argv[0] = exe.fileSystemRepresentation; argv[1] = self.gamePath.fileSystemRepresentation;
    for (NSUInteger k = 0; k < args.count; k++) argv[k + 2] = [args[k] UTF8String];
    if ([self.movies.choices[self.movies.index][@"value"] boolValue]) argv[args.count + 2] = "-noMovies";
    execv(argv[0], (char *const *)argv);
    NSAlert *a = [NSAlert new]; a.messageText = @"The game did not start"; [a runModal];
}
@end

int main(int argc, const char **argv)
{
    (void)argc; (void)argv;
    @autoreleasepool {
        NSApplication *app = [NSApplication sharedApplication];
        app.activationPolicy = NSApplicationActivationPolicyRegular;
        Launcher *l = [Launcher new]; app.delegate = l;
        [app run];
    }
    return 0;
}
