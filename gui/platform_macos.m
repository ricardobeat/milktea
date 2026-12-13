// platform_macos.m
//
// The macOS pieces of milktea's GUI that are not drawing: glyphs from
// CoreText, the window's chrome and dragging, minimise and zoom, the
// clipboard. Bound from gui/platform.c3.
#ifdef __APPLE__

#import <AppKit/AppKit.h>
#import <CoreText/CoreText.h>
#include <math.h>
#include <stdlib.h>
#include <string.h>

// The window, from gui/backend.m. This weak stand-in answers null when the
// fonts are linked without it (gui/embed.c3), which makes every window call
// here do nothing.
__attribute__((weak)) const void *mt_window(void) { return NULL; }

static NSWindow *window(void) { return (__bridge NSWindow *)mt_window(); }

// ---- fonts ------------------------------------------------------------------

typedef struct {
	CTFontRef font;
	int ascent; // device pixels, truncated as raylib's loader did
	int smooth;
} MtFont;

typedef struct {
	int w, h;     // bitmap size; 0 for a glyph with nothing to draw
	int off_x;    // bitmap left, from the pen position
	int off_y;    // bitmap top, from the top of the line
	int advance;
} MtGlyphInfo;

// A variable font can list its lightest instance first (Thin for JetBrains
// Mono, Light for SF Mono). Prefer Regular when the file offers it.
static CTFontDescriptorRef regular_face(CFArrayRef descs) {
	CFIndex count = CFArrayGetCount(descs);
	for (CFIndex i = 0; count > 1 && i < count; i++) {
		CTFontDescriptorRef desc = CFArrayGetValueAtIndex(descs, i);
		CFStringRef style = CTFontDescriptorCopyAttribute(desc, kCTFontStyleNameAttribute);
		if (!style) continue;
		bool regular = CFEqual(style, CFSTR("Regular"));
		CFRelease(style);
		if (regular) return desc;
	}
	return CFArrayGetValueAtIndex(descs, 0);
}

// A variable file can default to its lightest master. Pin the OpenType
// weight axis before resizing, preserving the other variation coordinates.
static CTFontRef regular_weight(CTFontRef font) {
	if (!font) return NULL;
	CFArrayRef axes = CTFontCopyVariationAxes(font);
	if (!axes) return font;
	for (NSDictionary *axis in (NSArray *)axes) {
		NSNumber *key = axis[(NSString *)kCTFontVariationAxisIdentifierKey];
		if (key.unsignedIntValue != 0x77676874) continue; // wght
		CGFloat lo = [axis[(NSString *)kCTFontVariationAxisMinimumValueKey] doubleValue];
		CGFloat hi = [axis[(NSString *)kCTFontVariationAxisMaximumValueKey] doubleValue];
		CTFontDescriptorRef base = CTFontCopyFontDescriptor(font);
		CTFontDescriptorRef desc = CTFontDescriptorCreateCopyWithVariation(base,
			(CFNumberRef)key, fmin(hi, fmax(lo, 400)));
		CFRelease(base);
		if (desc) {
			CTFontRef regular = CTFontCreateWithFontDescriptor(desc, CTFontGetSize(font), NULL);
			CFRelease(desc);
			if (regular) { CFRelease(font); font = regular; }
		}
		break;
	}
	CFRelease(axes);
	return font;
}

static CTFontRef font_from(const char *spec, CGFloat size) {
	CTFontRef font = NULL;
	if (spec && spec[0]) {
		CFURLRef url = CFURLCreateFromFileSystemRepresentation(NULL, (const UInt8 *)spec, (CFIndex)strlen(spec), false);
		if (url) {
			CFArrayRef descs = CTFontManagerCreateFontDescriptorsFromURL(url);
			CFRelease(url);
			if (descs) {
				if (CFArrayGetCount(descs) > 0) {
					font = regular_weight(CTFontCreateWithFontDescriptor(regular_face(descs), size, NULL));
				}
				CFRelease(descs);
			}
		}
		// Not a file: a font name ("Menlo", "SF Mono").
		if (!font && !strchr(spec, '/')) {
			CFStringRef name = CFStringCreateWithCString(NULL, spec, kCFStringEncodingUTF8);
			if (name) {
				font = CTFontCreateWithName(name, size, NULL);
				CFStringRef family = font ? CTFontCopyFamilyName(font) : NULL;
				// Explicit face names such as HelveticaNeue-Light keep their weight.
				if (family && CFStringCompare(family, name, kCFCompareCaseInsensitive) == kCFCompareEqualTo) {
					NSDictionary *attrs = @{ (NSString *)kCTFontFamilyNameAttribute: (NSString *)family,
						(NSString *)kCTFontStyleNameAttribute: @"Regular" };
					CTFontDescriptorRef desc = CTFontDescriptorCreateWithAttributes((CFDictionaryRef)attrs);
					CTFontDescriptorRef match = CTFontDescriptorCreateMatchingFontDescriptor(desc,
						(CFSetRef)[NSSet setWithArray:attrs.allKeys]);
					CFRelease(desc);
					if (match) {
						CTFontRef regular = CTFontCreateWithFontDescriptor(match, size, NULL);
						CFRelease(match);
						if (regular) { CFRelease(font); font = regular; }
					}
					font = regular_weight(font);
				}
				if (family) CFRelease(family);
				CFRelease(name);
			}
		}
	}
	return font;
}

// mt_font_open loads a font from a file path, or by name, sized the way
// raylib's loader sized one: its ascent-to-descent span is pixel_height
// pixels. With no usable spec it falls back to the system's monospace font.
void *mt_font_open(const char *spec, float pixel_height, int smooth) {
	if (pixel_height <= 0) return NULL;
	CTFontRef probe = font_from(spec, 1000.0);
	if (!probe) probe = CTFontCreateUIFontForLanguage(kCTFontUIFontUserFixedPitch, 1000.0, NULL);
	if (!probe) return NULL;
	CGFloat span = CTFontGetAscent(probe) + CTFontGetDescent(probe);
	CTFontDescriptorRef desc = CTFontCopyFontDescriptor(probe);
	CFRelease(probe);
	if (span <= 0 || !desc) {
		if (desc) CFRelease(desc);
		return NULL;
	}
	CTFontRef font = CTFontCreateWithFontDescriptor(desc, (CGFloat)pixel_height * 1000.0 / span, NULL);
	CFRelease(desc);
	if (!font) return NULL;
	MtFont *f = calloc(1, sizeof(MtFont));
	f->font = font;
	f->ascent = (int)CTFontGetAscent(font);
	f->smooth = smooth;
	return f;
}

void mt_font_close(void *handle) {
	MtFont *f = handle;
	if (!f) return;
	CFRelease(f->font);
	free(f);
}

int mt_font_ascent(void *handle) { return handle ? ((MtFont *)handle)->ascent : 0; }

// glyph_for finds cp in font, or in the font CoreText falls back to for it.
// The font comes back retained; null when nothing installed has the
// codepoint (Last Resort's placeholder boxes are not drawn).
static CTFontRef glyph_for(CTFontRef font, uint32_t cp, CGGlyph *out) {
	UniChar chars[2];
	CFIndex n = 1;
	if (cp > 0xFFFF) {
		uint32_t v = cp - 0x10000;
		chars[0] = (UniChar)(0xD800 + (v >> 10));
		chars[1] = (UniChar)(0xDC00 + (v & 0x3FF));
		n = 2;
	} else {
		chars[0] = (UniChar)cp;
	}
	CGGlyph gl[2] = {0, 0};
	if (CTFontGetGlyphsForCharacters(font, chars, gl, n) && gl[0] != 0) {
		*out = gl[0];
		CFRetain(font);
		return font;
	}
	CFStringRef s = CFStringCreateWithCharacters(NULL, chars, n);
	if (!s) return NULL;
	CTFontRef fb = CTFontCreateForString(font, s, CFRangeMake(0, n));
	CFRelease(s);
	if (!fb) return NULL;
	CFStringRef name = CTFontCopyPostScriptName(fb);
	bool last_resort = name && CFStringCompare(name, CFSTR("LastResort"), 0) == kCFCompareEqualTo;
	if (name) CFRelease(name);
	if (last_resort || !CTFontGetGlyphsForCharacters(fb, chars, gl, n) || gl[0] == 0) {
		CFRelease(fb);
		return NULL;
	}
	*out = gl[0];
	return fb;
}

// mt_font_glyph rasterises cp into buf as one byte of coverage per pixel,
// w x h, and describes where it goes. Returns 1 when info is filled in (a
// space has w == 0 and only an advance), 0 when no font has the codepoint,
// and -n when buf is smaller than the n bytes the glyph needs.
int mt_font_glyph(void *handle, uint32_t cp, MtGlyphInfo *info, uint8_t *buf, int cap) {
	MtFont *f = handle;
	if (!f) return 0;
	memset(info, 0, sizeof(*info));
	CGGlyph g;
	CTFontRef font = glyph_for(f->font, cp, &g);
	if (!font) return 0;
	CGSize adv;
	CTFontGetAdvancesForGlyphs(font, kCTFontOrientationHorizontal, &g, &adv, 1);
	info->advance = (int)lround(adv.width);
	CGRect bb;
	CTFontGetBoundingRectsForGlyphs(font, kCTFontOrientationHorizontal, &g, &bb, 1);
	if (bb.size.width <= 0 || bb.size.height <= 0) {
		CFRelease(font);
		return 1;
	}
	// One pixel of margin round the ink, so neighbours in the atlas never meet.
	int x0 = (int)floor(bb.origin.x) - 1;
	int y0 = (int)floor(bb.origin.y) - 1;
	int w = (int)ceil(bb.origin.x + bb.size.width) + 1 - x0;
	int h = (int)ceil(bb.origin.y + bb.size.height) + 1 - y0;
	if (w * h > cap) {
		CFRelease(font);
		return -(w * h);
	}
	memset(buf, 0, (size_t)(w * h));
	CGColorSpaceRef cs = CGColorSpaceCreateDeviceGray();
	CGContextRef ctx = CGBitmapContextCreate(buf, (size_t)w, (size_t)h, 8, (size_t)w, cs, (CGBitmapInfo)kCGImageAlphaNone);
	CGColorSpaceRelease(cs);
	if (!ctx) {
		CFRelease(font);
		return 0;
	}
	CGContextSetGrayFillColor(ctx, 1.0, 1.0);
	CGContextSetShouldAntialias(ctx, true);
	CGContextSetAllowsFontSmoothing(ctx, f->smooth != 0);
	CGContextSetShouldSmoothFonts(ctx, f->smooth != 0);
	CGContextSetAllowsFontSubpixelPositioning(ctx, false);
	CGContextSetShouldSubpixelPositionFonts(ctx, false);
	CGContextSetAllowsFontSubpixelQuantization(ctx, false);
	CGPoint pos = CGPointMake((CGFloat)-x0, (CGFloat)-y0);
	CTFontDrawGlyphs(font, &g, &pos, 1, ctx);
	CGContextRelease(ctx);
	CFRelease(font);
	info->w = w;
	info->h = h;
	info->off_x = x0;
	info->off_y = f->ascent - (y0 + h);
	return 1;
}

// mt_screen_scale is the main screen's backing scale, for a screenshot run
// that has no window to ask.
float mt_screen_scale(void) {
	NSScreen *s = [NSScreen mainScreen];
	return s ? (float)s.backingScaleFactor : 2.0f;
}

// ---- window -----------------------------------------------------------------

// mt_window_setup applies the style a GUI run asked for, once the window
// exists. borderless hides the title bar and its buttons while keeping a
// titled window, so it still takes key focus, resizes and keeps the system's
// rounded corners and shadow. transparent lets the corners the frame cuts
// show the desktop through them.
void mt_window_setup(int borderless, int transparent, int min_w, int min_h) {
	NSWindow *w = window();
	if (!w) return;
	if (borderless) {
		// Not titled at all: macOS rounds and clips every titled window, title
		// bar hidden or not, so only a borderless one has the corners the
		// frame draws. It still resizes from its edges, minimises and casts a
		// shadow; backend.m lets it become the key window.
		w.styleMask = NSWindowStyleMaskBorderless | NSWindowStyleMaskResizable
			| NSWindowStyleMaskMiniaturizable;
		w.hasShadow = YES;
	}
	if (transparent) {
		w.opaque = NO;
		w.backgroundColor = [NSColor clearColor];
		w.contentView.wantsLayer = YES;
		w.contentView.layer.opaque = NO;
	}
	if (min_w > 0 && min_h > 0) w.contentMinSize = NSMakeSize(min_w, min_h);
}

// MtChromeView is the window's content view when the window buttons sit in
// an app's own top bar: it holds sokol's view and, above it, the buttons.
// Native window buttons show their glyphs while the pointer is over any of
// them, which they learn by asking their superview _mouseInGroup:. AppKit's
// title bar answers that; this does too, tracking the buttons' strip whether
// or not the window is key, as the title bar does.
@interface MtChromeView : NSView {
	NSRect strip;
	NSTrackingArea *area;
}
- (void)setButtonStrip:(NSRect)r;
@end

@implementation MtChromeView
// AppKit asks this as each button draws, to show the symbols on all three
// while the pointer is over any of them. It is answered from where the
// pointer is now rather than from enter and exit events: an area replaced
// with the pointer already in it sends no enter, and a button can draw
// before the strip hears of the pointer at all, and either left only the
// button under the pointer lit.
- (BOOL)_mouseInGroup:(NSButton *)button {
	(void)button;
	if (!self.window || NSIsEmptyRect(strip)) return NO;
	NSPoint p = [self convertPoint:[self.window mouseLocationOutsideOfEventStream] fromView:nil];
	return NSPointInRect(p, [self stripRect]);
}
// The strip in this view's coordinates; it keeps its distance from the top
// as the window resizes.
- (NSRect)stripRect {
	NSRect r = strip;
	r.origin.y = self.bounds.size.height - strip.origin.y;
	return r;
}
- (void)redrawButtons {
	for (NSView *v in self.subviews) {
		if (![v isKindOfClass:[NSButton class]] || [v isKindOfClass:[NSPopUpButton class]]) continue;
		// Layer-backed window buttons also query _mouseInGroup: during
		// layout. A display pass alone can reuse the previous glyphs.
		[v setNeedsLayout:YES];
		[v setNeedsDisplay:YES];
	}
}
- (void)setButtonStrip:(NSRect)r {
	strip = r;
	[self updateTrackingAreas];
}
- (void)updateTrackingAreas {
	if (area) {
		[self removeTrackingArea:area];
		[area release];
		area = nil;
	}
	if (!NSIsEmptyRect(strip)) {
		area = [[NSTrackingArea alloc] initWithRect:[self stripRect]
			options:NSTrackingMouseEnteredAndExited | NSTrackingMouseMoved | NSTrackingActiveAlways
			owner:self userInfo:nil];
		[self addTrackingArea:area];
	}
	[super updateTrackingAreas];
	// The pointer may already be over the strip, which sends no enter.
	[self redrawButtons];
}
// Any move over the strip redraws all three, so moving from one button to
// the next never leaves one behind.
- (void)mouseEntered:(NSEvent *)e { (void)e; [self redrawButtons]; }
- (void)mouseMoved:(NSEvent *)e { (void)e; [self redrawButtons]; }
- (void)mouseExited:(NSEvent *)e { (void)e; [self redrawButtons]; }
@end

static NSView *field_host(NSWindow *w) {
	// sokol's view hosts its Metal layer itself, and AppKit does not lay out
	// subviews inside a layer-hosting view properly: they draw flipped and
	// away from where they take clicks. So the buttons go in a plain
	// container that holds the sokol view and sits above it.
	NSView *content = w.contentView;
	if (content.layer != nil && !content.isFlipped && content.subviews.count == 0
			&& ![content.identifier isEqualToString:@"milktea.chrome"]) {
		NSView *box = [[MtChromeView alloc] initWithFrame:content.frame];
		box.identifier = @"milktea.chrome";
		box.autoresizesSubviews = YES;
		box.wantsLayer = YES;
		[content retain];
		w.contentView = box;
		content.frame = box.bounds;
		content.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
		[box addSubview:content];
		[content release];
		[box release];
		[w makeFirstResponder:content];
		content = box;
	}
	return content;
}

// mt_window_inline_titlebar takes the title bar away but keeps the window
// buttons, moved into the content view and centred on a row_height strip at
// the top. Returns how far the buttons reach from the window's left edge in
// points (0 when they are hidden), or -1 with no window.
int mt_window_inline_titlebar(int row_height, int hide_buttons) {
	NSWindow *w = window();
	if (!w) return -1;
	w.styleMask |= NSWindowStyleMaskFullSizeContentView;
	w.titlebarAppearsTransparent = YES;
	w.titleVisibility = NSWindowTitleHidden;
	NSView *content = field_host(w);
	// The window's own buttons stay where AppKit keeps them, hidden: AppKit
	// lays them out again with its title bar's geometry whenever it likes,
	// over anything done to them here. Standalone copies of the same native
	// buttons, which act on whatever window they are in, take their place.
	static NSButton *own[3];
	CGFloat x = 12, right = 0, top = 0, h = 0;
	for (NSWindowButton b = NSWindowCloseButton; b <= NSWindowZoomButton; b++) {
		NSButton *std = [w standardWindowButton:b];
		if (std) [std setHidden:YES];
		if (own[b] == nil) {
			own[b] = [[NSWindow standardWindowButton:b forStyleMask:w.styleMask] retain];
			if (own[b] == nil) continue;
		}
		if (own[b].superview != content) {
			[own[b] removeFromSuperview];
			[content addSubview:own[b]];
		}
		[own[b] setHidden:hide_buttons ? YES : NO];
		if (hide_buttons) continue;
		NSRect f = own[b].frame;
		// Centred on the top strip, held there as the window resizes.
		CGFloat inset = (row_height - f.size.height) / 2.0;
		own[b].frame = NSMakeRect(x, content.bounds.size.height - inset - f.size.height, f.size.width, f.size.height);
		own[b].autoresizingMask = NSViewMaxXMargin | NSViewMinYMargin;
		top = inset + f.size.height;
		if (f.size.height > h) h = f.size.height;
		x += f.size.width + 6;
		right = x - 6;
	}
	if ([content isKindOfClass:[MtChromeView class]]) {
		// The strip's y is its bottom edge's distance from the top.
		[(MtChromeView *)content setButtonStrip:hide_buttons || right == 0
			? NSZeroRect : NSMakeRect(12, top, right - 12, h)];
	}
	return (int)ceil(right);
}

// mt_window_drag hands the press now being handled to AppKit to move the
// window by. It returns once the button is up; a press that does not move
// leaves the window where it was.
void mt_window_drag(void) {
	NSWindow *w = window();
	NSEvent *e = [NSApp currentEvent];
	if (w && e && e.type == NSEventTypeLeftMouseDown) [w performWindowDragWithEvent:e];
}

void mt_window_minimize(void) { [window() miniaturize:nil]; }

// mt_window_set_on_top floats the window above other apps' windows, and
// over full-screen spaces, or puts it back among them.
void mt_window_set_on_top(int on) {
	NSWindow *w = window();
	if (!w) return;
	w.level = on ? NSFloatingWindowLevel : NSNormalWindowLevel;
	if (on) {
		w.collectionBehavior |= NSWindowCollectionBehaviorFullScreenAuxiliary;
	} else {
		w.collectionBehavior &= ~NSWindowCollectionBehaviorFullScreenAuxiliary;
	}
}
void mt_window_zoom(void) { [window() zoom:nil]; }
int mt_window_is_zoomed(void) { return window().isZoomed ? 1 : 0; }

// A window takes its own space in full screen only when it says it can.
void mt_window_toggle_fullscreen(void) {
	NSWindow *w = window();
	if (!w) return;
	w.collectionBehavior |= NSWindowCollectionBehaviorFullScreenPrimary;
	[w toggleFullScreen:nil];
}
int mt_window_is_fullscreen(void) {
	return (window().styleMask & NSWindowStyleMaskFullScreen) != 0 ? 1 : 0;
}

void mt_window_set_title(const char *title) {
	NSWindow *w = window();
	if (w && title) w.title = [NSString stringWithUTF8String:title];
}

// ---- clipboard --------------------------------------------------------------

void mt_clipboard_write(const char *text, size_t len) {
	NSPasteboard *pb = [NSPasteboard generalPasteboard];
	NSString *s = [[NSString alloc] initWithBytes:text length:len encoding:NSUTF8StringEncoding];
	if (!s) return;
	[pb clearContents];
	[pb setString:s forType:NSPasteboardTypeString];
	[s release];
}

// mt_clipboard_read returns the clipboard's text as malloc'd UTF-8 (the
// caller frees it with mt_free), or null when it holds none.
char *mt_clipboard_read(void) {
	NSString *s = [[NSPasteboard generalPasteboard] stringForType:NSPasteboardTypeString];
	if (!s) return NULL;
	const char *u = s.UTF8String;
	return u ? strdup(u) : NULL;
}

void mt_free(void *p) { free(p); }

#endif

// ---- menu bar ---------------------------------------------------------------
//
// The application's menu bar: the app menu (Hide, Show All, Quit), the app's
// own menus, then the Window menu. mt_menu_begin starts a new bar,
// mt_menu_add/_item/_separator fill the app's menus in order, and
// mt_menu_end installs it. Choosing one of the app's items calls the pick
// callback with its id; Quit calls it with -1, so the app quits the way its
// own quit does.

typedef void (*MtMenuPickFn)(int id);
static MtMenuPickFn g_menu_pick;
static NSMenu *g_menu_building;
static NSMenu *g_menu_current;

@interface MtMenuTarget : NSObject
- (void)pick:(NSMenuItem *)item;
@end

@implementation MtMenuTarget
- (void)pick:(NSMenuItem *)item {
	if (g_menu_pick) g_menu_pick((int)item.tag);
}
@end

static MtMenuTarget *g_menu_target;

static NSString *menu_key(unsigned key) {
	if (key == 0 || key > 0xFFFF) return @"";
	unichar c = (unichar)key;
	if (c >= 'A' && c <= 'Z') c = (unichar)(c - 'A' + 'a'); // upper case would mean Shift
	return [NSString stringWithCharacters:&c length:1];
}

void mt_menu_begin(const char *app_name, MtMenuPickFn pick) {
	g_menu_pick = pick;
	if (g_menu_target == nil) g_menu_target = [[MtMenuTarget alloc] init];
	if (g_menu_building) [g_menu_building release];
	g_menu_building = [[NSMenu alloc] initWithTitle:@""];
	g_menu_current = nil;

	NSString *name = (app_name && app_name[0]) ? [NSString stringWithUTF8String:app_name]
		: [[NSProcessInfo processInfo] processName];
	NSMenu *app = [[NSMenu alloc] initWithTitle:name];
	[app addItemWithTitle:[@"Hide " stringByAppendingString:name] action:@selector(hide:) keyEquivalent:@"h"];
	NSMenuItem *others = [app addItemWithTitle:@"Hide Others" action:@selector(hideOtherApplications:)
		keyEquivalent:@"h"];
	others.keyEquivalentModifierMask = NSEventModifierFlagOption | NSEventModifierFlagCommand;
	[app addItemWithTitle:@"Show All" action:@selector(unhideAllApplications:) keyEquivalent:@""];
	[app addItem:[NSMenuItem separatorItem]];
	NSMenuItem *quit = [app addItemWithTitle:[@"Quit " stringByAppendingString:name]
		action:@selector(pick:) keyEquivalent:@"q"];
	quit.target = g_menu_target;
	quit.tag = -1;
	NSMenuItem *top = [[NSMenuItem alloc] init];
	top.submenu = app;
	[g_menu_building addItem:top];
	[top release];
	[app release];
}

void mt_menu_add(const char *title) {
	if (g_menu_building == nil) return;
	NSMenu *m = [[NSMenu alloc] initWithTitle:[NSString stringWithUTF8String:title]];
	NSMenuItem *top = [[NSMenuItem alloc] init];
	top.submenu = m;
	[g_menu_building addItem:top];
	[top release];
	[m release];
	g_menu_current = m;
}

void mt_menu_add_item(const char *label, unsigned key, int id) {
	if (g_menu_current == nil) return;
	NSMenuItem *it = [g_menu_current addItemWithTitle:[NSString stringWithUTF8String:label]
		action:@selector(pick:) keyEquivalent:menu_key(key)];
	it.target = g_menu_target;
	it.tag = id;
}

void mt_menu_add_separator(void) {
	if (g_menu_current) [g_menu_current addItem:[NSMenuItem separatorItem]];
}

void mt_menu_end(void) {
	if (g_menu_building == nil) return;
	NSMenu *win = [[NSMenu alloc] initWithTitle:@"Window"];
	[win addItemWithTitle:@"Minimize" action:@selector(performMiniaturize:) keyEquivalent:@"m"];
	[win addItemWithTitle:@"Zoom" action:@selector(performZoom:) keyEquivalent:@""];
	[win addItem:[NSMenuItem separatorItem]];
	[win addItemWithTitle:@"Bring All to Front" action:@selector(arrangeInFront:) keyEquivalent:@""];
	NSMenuItem *top = [[NSMenuItem alloc] init];
	top.submenu = win;
	[g_menu_building addItem:top];
	[top release];
	NSApp.mainMenu = g_menu_building;
	NSApp.windowsMenu = win;
	[win release];
	[g_menu_building release];
	g_menu_building = nil;
	g_menu_current = nil;
}

// ---- inline native fields ---------------------------------------------------

typedef void (*MtFieldChange)(void *, const char *, int);
static MtFieldChange field_change;

// Keep the field editor, selection and IME composition alive across redraws.
// Dropping a node from the next tree removes its control and its target.
@interface MtField : NSObject <NSTextFieldDelegate> {
@public
	NSControl *control;
	void *context;
	int capacity;
	BOOL seen;
}
@end

@implementation MtField
- (void)dealloc {
	control.target = nil;
	if ([control isKindOfClass:[NSTextField class]]) ((NSTextField *)control).delegate = nil;
	[control removeFromSuperview];
	[control release];
	[super dealloc];
}
- (void)pick:(NSPopUpButton *)sender {
	field_change(context, NULL, (int)sender.indexOfSelectedItem);
}
- (void)controlTextDidChange:(NSNotification *)note {
	NSTextField *field = note.object;
	NSTextView *editor = (NSTextView *)field.currentEditor;
	if (editor.hasMarkedText) return;
	NSString *s = field.stringValue;
	if ([s lengthOfBytesUsingEncoding:NSUTF8StringEncoding] > capacity) {
		// Trim on a UTF-8 boundary to match TextInput's fixed buffer.
		const char *bytes = s.UTF8String;
		int n = capacity;
		while (n > 0 && (bytes[n] & 0xc0) == 0x80) n--;
		s = [[[NSString alloc] initWithBytes:bytes length:n encoding:NSUTF8StringEncoding] autorelease];
		field.stringValue = s;
	}
	field_change(context, s.UTF8String, -1);
}
- (BOOL)control:(NSControl *)sender textView:(NSTextView *)editor doCommandBySelector:(SEL)action {
	if (action != @selector(cancelOperation:) && action != @selector(insertNewline:)) return NO;
	[sender.window makeFirstResponder:sender.superview.subviews.firstObject];
	return YES;
}
@end

char *mt_open_file(const char *start) {
	@autoreleasepool {
		NSOpenPanel *panel = [NSOpenPanel openPanel];
		panel.canChooseFiles = YES;
		panel.canChooseDirectories = NO;
		panel.allowsMultipleSelection = NO;
		if (start && *start) panel.directoryURL = [NSURL fileURLWithPath:[NSString stringWithUTF8String:start] isDirectory:YES];
		if ([panel runModal] != NSModalResponseOK || !panel.URL) return NULL;
		return strdup(panel.URL.fileSystemRepresentation);
	}
}

static NSMutableDictionary<NSValue *, MtField *> *native_fields;
static id field_keys;

// An embedded field may have no Edit menu to route key equivalents.
// Leave other windows, IME composition and unrelated shortcuts to AppKit.
static NSEvent *field_shortcut(NSEvent *event) {
	NSEventModifierFlags mods = event.modifierFlags;
	if (!(mods & (NSEventModifierFlagCommand | NSEventModifierFlagControl)) ||
			(mods & (NSEventModifierFlagOption | NSEventModifierFlagShift)) ||
			event.window != window()) return event;
	NSString *key = event.charactersIgnoringModifiers.lowercaseString;
	for (MtField *field in native_fields.objectEnumerator) {
		if (![field->control isKindOfClass:[NSTextField class]]) continue;
		NSTextView *editor = (NSTextView *)field->control.currentEditor;
		if (!editor || editor != event.window.firstResponder || editor.hasMarkedText) continue;
		if ([key isEqualToString:@"a"]) [editor selectAll:nil];
		else if ([key isEqualToString:@"v"]) [editor paste:nil];
		else if ([key isEqualToString:@"c"] || [key isEqualToString:@"x"]) {
			if ([field->control isKindOfClass:[NSSecureTextField class]]) return nil;
			if ([key isEqualToString:@"c"]) [editor copy:nil];
			else [editor cut:nil];
		} else return event;
		return nil;
	}
	return event;
}

void mt_fields_begin(MtFieldChange change) {
	field_change = change;
	if (!native_fields) native_fields = [[NSMutableDictionary alloc] init];
	for (MtField *field in native_fields.objectEnumerator) field->seen = NO;
}

static MtField *field_for(void *ctx, Class kind, int x, int y, int w, int h, int light) {
	NSValue *key = [NSValue valueWithPointer:ctx];
	MtField *entry = native_fields[key];
	NSView *host = field_host(window());
	NSRect rect = NSMakeRect(x, host.isFlipped ? y : NSHeight(host.bounds) - y - h, w, h);
	if (!entry || entry->control.class != kind) {
		entry = [[MtField alloc] init];
		entry->context = ctx;
		if (kind == [NSPopUpButton class]) {
			NSPopUpButton *popup = [[NSPopUpButton alloc] initWithFrame:rect pullsDown:NO];
			popup.target = entry;
			popup.action = @selector(pick:);
			entry->control = popup;
		} else {
			NSTextField *input = [[kind alloc] initWithFrame:rect];
			input.delegate = entry;
			input.usesSingleLineMode = YES;
			input.bezelStyle = NSTextFieldRoundedBezel;
			entry->control = input;
		}
		[host addSubview:entry->control];
		native_fields[key] = entry;
		[entry release];
	}
	entry->seen = YES;
	NSAppearanceName name = light ? NSAppearanceNameAqua : NSAppearanceNameDarkAqua;
	if (![entry->control.appearance.name isEqualToString:name]) {
		entry->control.appearance = [NSAppearance appearanceNamed:name];
		entry->control.needsDisplay = YES;
	}
	// A tall NSTextField keeps its text at the top of its bezel. Center the
	// native bezel itself in the layout slot, keeping AppKit's text insets.
	if ([entry->control isKindOfClass:[NSTextField class]]) {
		CGFloat preferred = ceil(entry->control.intrinsicContentSize.height);
		if (preferred > 0 && preferred < h) {
			rect.origin.y += floor((h - preferred) / 2);
			rect.size.height = preferred;
		}
	}
	if (!NSEqualRects(entry->control.frame, rect)) entry->control.frame = rect;
	return entry;
}

void mt_field_input(void *ctx, int x, int y, int w, int h, const char *value,
		const char *placeholder, int secure, int capacity, int light) {
	MtField *entry = field_for(ctx, secure ? [NSSecureTextField class] : [NSTextField class], x, y, w, h, light);
	entry->capacity = capacity;
	NSTextField *input = (NSTextField *)entry->control;
	input.placeholderString = [NSString stringWithUTF8String:placeholder];
	NSString *s = [NSString stringWithUTF8String:value];
	if (!input.currentEditor && ![input.stringValue isEqualToString:s]) input.stringValue = s;
}

void mt_field_select(void *ctx, int x, int y, int w, int h, const char **options, int count, int index, int light) {
	MtField *entry = field_for(ctx, [NSPopUpButton class], x, y, w, h, light);
	NSPopUpButton *popup = (NSPopUpButton *)entry->control;
	popup.bezelStyle = NSBezelStyleRounded;
	popup.bordered = YES;
	while (popup.numberOfItems > count) [popup removeItemAtIndex:popup.numberOfItems - 1];
	for (int i = 0; i < count; i++) {
		NSString *title = [NSString stringWithUTF8String:options[i]];
		if (i >= popup.numberOfItems) {
			[popup.menu addItemWithTitle:title action:NULL keyEquivalent:@""];
		} else if (![[popup itemTitleAtIndex:i] isEqualToString:title]) {
			[popup itemAtIndex:i].title = title;
		}
	}
	[popup selectItemAtIndex:index >= 0 && index < count ? index : -1];
}

void mt_fields_blur(void) {
	NSWindow *w = window();
	[w makeFirstResponder:w.contentView.subviews.firstObject];
}

void mt_fields_end(void) {
	for (NSValue *key in native_fields.allKeys) {
		MtField *field = native_fields[key];
		if (field->seen) continue;
		if (field->control.currentEditor || field->control.window.firstResponder == field->control) mt_fields_blur();
		[field->control removeFromSuperview];
		[native_fields removeObjectForKey:key];
	}
	if (native_fields.count && !field_keys) {
		field_keys = [NSEvent addLocalMonitorForEventsMatchingMask:NSEventMaskKeyDown
			handler:^NSEvent *(NSEvent *event) { return field_shortcut(event); }];
	} else if (!native_fields.count && field_keys) {
		[NSEvent removeMonitor:field_keys];
		field_keys = nil;
	}
}
