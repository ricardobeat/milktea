// What the painter, the glyph atlas and embed.c3 share with the C half: the
// draw data a frame is made of, and the platform's fonts (gui/platform_macos.m,
// gui/platform_linux.c). Nothing here needs a window or a GPU, so a host that
// draws milktea itself (gui/embed.c3) builds with this and not gui/backend.c3.
// The structs mirror the C ones in gui/render_common.h field for field.
module milktea_gui @link(env::DARWIN, "Cocoa.framework", "CoreText.framework", "CoreGraphics.framework",
	"CoreFoundation.framework");

struct MtVertex {
	float x;
	float y;
	float u;
	float v;
	uint color; // RGBA8 in memory order, straight alpha
}

const int CMD_QUADS = 0;
const int CMD_DECOR = 1;
const int CMD_CLIP = 2;

struct MtCmd {
	int kind;
	int first_quad;
	int quad_count;
	int decor;
	int[4] clip; // CMD_CLIP: device pixels; w <= 0 is the whole target
	int image; // CMD_DECOR: id of the image the decoration samples, 0 for none
}

struct MtDecor {
	float[4] rect;
	float[4] misc;
	float[4] c1;
	float[4] c2;
	float[4] bc;
	float[4] grad;
	float[4] grad2;
	float[4] sh;
	float[4] shc;
	float[4] inner;
	float[4] inc;
}

struct MtGlyphInfo {
	int w;
	int h;
	int off_x;
	int off_y;
	int advance;
}

extern fn void* mt_font_open(ZString spec, float pixel_height, int smooth);
extern fn void mt_font_close(void* font);
extern fn int mt_font_ascent(void* font);
extern fn int mt_font_glyph(void* font, uint cp, MtGlyphInfo* info, char* buf, int cap);
extern fn float mt_screen_scale();
