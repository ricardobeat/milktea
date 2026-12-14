#include <fontconfig/fontconfig.h>
#include <ft2build.h>
#include FT_FREETYPE_H
#include FT_MULTIPLE_MASTERS_H
#include <math.h>
#include <stdint.h>
#include <stdlib.h>
#include <string.h>
#include <strings.h>


// ---- fonts ------------------------------------------------------------------

typedef struct {
	int w, h;     // bitmap size; 0 for a glyph with nothing to draw
	int off_x;    // bitmap left, from the pen position
	int off_y;    // bitmap top, from the top of the line
	int advance;
} MtGlyphInfo;

enum { MAX_FALLBACKS = 16 };

typedef struct {
	FT_Face face;
	int ascent;  // device pixels, truncated as the macOS backend does
	FT_F26Dot6 char_size; // the size every face of this font is set to
	// Faces fontconfig found for codepoints the main face lacks, by file.
	FT_Face fallback[MAX_FALLBACKS];
	char *fallback_path[MAX_FALLBACKS];
	int fallback_index[MAX_FALLBACKS];
	int nfallback;
} MtFont;

static FT_Library g_ft;

static int ft_ready(void) {
	if (g_ft) return 1;
	if (FT_Init_FreeType(&g_ft) != 0) {
		g_ft = NULL;
		return 0;
	}
	FcInit();
	return 1;
}

// match asks fontconfig for the file of a pattern ("JetBrains Mono",
// "monospace"). With family set, a match of another family does not count:
// fontconfig always answers with something.
static char *match(const char *pattern, int *index, const char *family) {
	FcPattern *p = FcNameParse((const FcChar8 *)pattern);
	if (!p) return NULL;
	FcConfigSubstitute(NULL, p, FcMatchPattern);
	FcDefaultSubstitute(p);
	FcResult res;
	FcPattern *m = FcFontMatch(NULL, p, &res);
	FcPatternDestroy(p);
	if (!m) return NULL;
	char *path = NULL;
	FcChar8 *file = NULL, *fam = NULL;
	if (FcPatternGetString(m, FC_FILE, 0, &file) == FcResultMatch && file) {
		int ok = 1;
		if (family) {
			ok = FcPatternGetString(m, FC_FAMILY, 0, &fam) == FcResultMatch && fam
				&& strcasecmp((const char *)fam, family) == 0;
		}
		if (ok) {
			path = strdup((const char *)file);
			if (FcPatternGetInteger(m, FC_INDEX, 0, index) != FcResultMatch) *index = 0;
		}
	}
	FcPatternDestroy(m);
	return path;
}

// A raw variable file may default to a light master. Keep other axes at
// their defaults and leave explicitly named instances alone.
static void regular_weight(FT_Face face) {
	FT_MM_Var *axes;
	if (!FT_HAS_MULTIPLE_MASTERS(face) || FT_IS_NAMED_INSTANCE(face) ||
			FT_Get_MM_Var(face, &axes) != 0) return;
	for (FT_UInt i = 0; i < axes->num_axis; i++) {
		FT_Var_Axis axis = axes->axis[i];
		if (axis.tag != FT_MAKE_TAG('w', 'g', 'h', 't')) continue;
		FT_Fixed *coords = calloc(axes->num_axis, sizeof(*coords));
		if (!coords) break;
		for (FT_UInt j = 0; j < axes->num_axis; j++) coords[j] = axes->axis[j].def;
		FT_Fixed weight = 400L << 16;
		coords[i] = weight < axis.minimum ? axis.minimum : weight > axis.maximum ? axis.maximum : weight;
		FT_Set_Var_Design_Coordinates(face, axes->num_axis, coords);
		free(coords);
		break;
	}
	FT_Done_MM_Var(g_ft, axes);
}

// face_from opens spec as a font file, else as a font name; an empty spec
// is the platform's monospace font, JetBrains Mono when installed (the font
// milktea prefers on macOS too).
static FT_Face face_from(const char *spec) {
	FT_Face face = NULL;
	if (spec && spec[0]) {
		if (FT_New_Face(g_ft, spec, 0, &face) == 0) {
			regular_weight(face);
			return face;
		}
		if (strchr(spec, '/')) return NULL;
		int index = 0;
		char *path = match(spec, &index, NULL);
		if (path) {
			if (FT_New_Face(g_ft, path, index, &face) != 0) face = NULL;
			free(path);
		}
		if (face && !strchr(spec, ':')) regular_weight(face);
		return face;
	}
	int index = 0;
	char *path = match("JetBrains Mono:style=Regular", &index, "JetBrains Mono");
	if (!path) path = match("monospace", &index, NULL);
	if (path) {
		if (FT_New_Face(g_ft, path, index, &face) != 0) face = NULL;
		free(path);
	}
	return face;
}

// mt_font_open loads a font from a file path, or by name, sized so its
// ascent-to-descent span is pixel_height pixels, as on macOS. With no usable
// spec it falls back to the platform's monospace font.
void *mt_font_open(const char *spec, float pixel_height, int smooth) {
	(void)smooth;
	if (pixel_height <= 0 || !ft_ready()) return NULL;
	FT_Face face = face_from(spec);
	if (!face && spec && spec[0]) face = face_from("");
	if (!face) return NULL;
	double span = (double)face->ascender - (double)face->descender;
	if (span <= 0 || face->units_per_EM == 0) {
		FT_Done_Face(face);
		return NULL;
	}
	double scale = pixel_height / span; // pixels per font unit
	FT_F26Dot6 size = (FT_F26Dot6)lround(scale * face->units_per_EM * 64.0);
	if (FT_Set_Char_Size(face, 0, size, 72, 72) != 0) {
		FT_Done_Face(face);
		return NULL;
	}
	MtFont *f = calloc(1, sizeof(MtFont));
	f->face = face;
	f->char_size = size;
	f->ascent = (int)(face->ascender * scale);
	return f;
}

void mt_font_close(void *handle) {
	MtFont *f = handle;
	if (!f) return;
	for (int i = 0; i < f->nfallback; i++) {
		FT_Done_Face(f->fallback[i]);
		free(f->fallback_path[i]);
	}
	FT_Done_Face(f->face);
	free(f);
}

int mt_font_ascent(void *handle) { return handle ? ((MtFont *)handle)->ascent : 0; }

// fallback_for finds a face that has cp, through fontconfig, and keeps it
// for the next codepoint it covers. NULL when nothing installed has it.
static FT_Face fallback_for(MtFont *f, uint32_t cp, FT_UInt *glyph) {
	for (int i = 0; i < f->nfallback; i++) {
		FT_UInt gi = FT_Get_Char_Index(f->fallback[i], cp);
		if (gi) {
			*glyph = gi;
			return f->fallback[i];
		}
	}
	FcPattern *p = FcPatternCreate();
	FcCharSet *cs = FcCharSetCreate();
	FcCharSetAddChar(cs, cp);
	FcPatternAddCharSet(p, FC_CHARSET, cs);
	FcPatternAddString(p, FC_FAMILY, (const FcChar8 *)"monospace");
	FcConfigSubstitute(NULL, p, FcMatchPattern);
	FcDefaultSubstitute(p);
	FcResult res;
	FcPattern *m = FcFontMatch(NULL, p, &res);
	FcPatternDestroy(p);
	FcCharSetDestroy(cs);
	if (!m) return NULL;
	FT_Face face = NULL;
	FcChar8 *file = NULL;
	int index = 0;
	if (FcPatternGetString(m, FC_FILE, 0, &file) == FcResultMatch && file) {
		if (FcPatternGetInteger(m, FC_INDEX, 0, &index) != FcResultMatch) index = 0;
		for (int i = 0; i < f->nfallback; i++) {
			if (f->fallback_index[i] == index && strcmp(f->fallback_path[i], (const char *)file) == 0) {
				FcPatternDestroy(m);
				return NULL; // a face already tried: it does not have cp
			}
		}
		if (f->nfallback < MAX_FALLBACKS && FT_New_Face(g_ft, (const char *)file, index, &face) == 0) {
			FT_Set_Char_Size(face, 0, f->char_size, 72, 72);
			f->fallback[f->nfallback] = face;
			f->fallback_path[f->nfallback] = strdup((const char *)file);
			f->fallback_index[f->nfallback] = index;
			f->nfallback++;
		} else {
			face = NULL;
		}
	}
	FcPatternDestroy(m);
	if (!face) return NULL;
	FT_UInt gi = FT_Get_Char_Index(face, cp);
	if (!gi) return NULL;
	*glyph = gi;
	return face;
}

// mt_font_glyph rasterises cp into buf as one byte of coverage per pixel,
// w x h, and describes where it goes. Returns 1 when info is filled in (a
// space has w == 0 and only an advance), 0 when no font has the codepoint,
// and -n when buf is smaller than the n bytes the glyph needs.
int mt_font_glyph(void *handle, uint32_t cp, MtGlyphInfo *info, uint8_t *buf, int cap) {
	MtFont *f = handle;
	if (!f) return 0;
	memset(info, 0, sizeof(*info));
	FT_Face face = f->face;
	FT_UInt gi = FT_Get_Char_Index(face, cp);
	if (!gi) face = fallback_for(f, cp, &gi);
	if (!face) return 0;
	if (FT_Load_Glyph(face, gi, FT_LOAD_DEFAULT | FT_LOAD_TARGET_LIGHT) != 0) return 0;
	FT_GlyphSlot slot = face->glyph;
	info->advance = (int)lround(slot->advance.x / 64.0);
	if (slot->format != FT_GLYPH_FORMAT_BITMAP && FT_Render_Glyph(slot, FT_RENDER_MODE_NORMAL) != 0) return 0;
	FT_Bitmap *bm = &slot->bitmap;
	if (bm->width == 0 || bm->rows == 0) return 1;
	// One pixel of margin round the ink, so neighbours in the atlas never meet.
	int w = (int)bm->width + 2;
	int h = (int)bm->rows + 2;
	if (w * h > cap) return -(w * h);
	memset(buf, 0, (size_t)(w * h));
	for (int y = 0; y < (int)bm->rows; y++) {
		const uint8_t *src = bm->buffer + (ptrdiff_t)y * bm->pitch;
		uint8_t *dst = buf + (size_t)(y + 1) * (size_t)w + 1;
		if (bm->pixel_mode == FT_PIXEL_MODE_MONO) {
			for (int x = 0; x < (int)bm->width; x++) dst[x] = (src[x >> 3] & (0x80 >> (x & 7))) ? 255 : 0;
		} else {
			memcpy(dst, src, bm->width);
		}
	}
	info->w = w;
	info->h = h;
	info->off_x = slot->bitmap_left - 1;
	info->off_y = f->ascent - slot->bitmap_top - 1;
	return 1;
}

// mt_screen_scale is the scale for a screenshot run, which has no window to
// ask: MILKTEA_SCALE, else 1.
float mt_screen_scale(void) {
	const char *s = getenv("MILKTEA_SCALE");
	float v = s && s[0] ? (float)atof(s) : 1.0f;
	return v >= 1.0f ? v : 1.0f;
}
