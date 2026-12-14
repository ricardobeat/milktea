#import <Foundation/Foundation.h>
#import <CoreText/CoreText.h>
#include <math.h>
#include <stdlib.h>
#include <string.h>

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
