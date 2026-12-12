// Bindings for the window and GPU half of the GUI: gui/backend.m and
// gui/platform_macos.m on macOS, gui/backend_linux.c and gui/platform_linux.c
// on Linux (sokol and drawing; window, clipboard). The structs mirror the C
// ones field for field. What the painter and the glyph atlas need, with no
// window or GPU, is in gui/types.c3.
module milktea_gui @link(env::DARWIN, "Metal.framework", "QuartzCore.framework", "Cocoa.framework",
	"CoreText.framework", "CoreGraphics.framework", "CoreFoundation.framework", "ImageIO.framework");

enum MtEventType : int {
	NONE,
	KEY_DOWN,
	KEY_UP,
	CHAR,
	MOUSE_DOWN,
	MOUSE_UP,
	MOUSE_MOVE,
	MOUSE_LEAVE,
	SCROLL,
	RESIZED,
	QUIT_REQUESTED,
	FOCUSED,
	UNFOCUSED,
}

struct MtEvent {
	MtEventType type;
	int key;
	uint ch;
	int repeat;
	uint mods;
	int button;
	float x;
	float y;
	float scroll_y;
	float scroll_x;
	CInt precise;
	CInt phase;
}

const uint MOD_SHIFT = 0x1;
const uint MOD_CTRL = 0x2;
const uint MOD_ALT = 0x4;
const uint MOD_SUPER = 0x8;

alias MtVoidFn = fn void();
alias MtEventFn = fn void(MtEvent* e);

extern fn void mt_atlas_upload(char* pixels, int w, int h);
extern fn void mt_image_upload(uint id, char* rgba, int w, int h);
extern fn void mt_image_free(uint id);
extern fn void mt_render(MtVertex* verts, int nquads, MtCmd* cmds, int ncmds, MtDecor* decors,
	int fb_w, int fb_h, float* clear);
extern fn void mt_present(float radius);
extern fn void mt_commit();
extern fn int mt_write_png(ZString path);
extern fn int mt_headless_begin();
extern fn void mt_headless_end();
extern fn void mt_run(ZString title, int width, int height, MtVoidFn init, MtVoidFn frame,
	MtEventFn event, MtVoidFn cleanup);
extern fn void mt_quit();
extern fn void mt_cancel_quit();
extern fn float mt_dpi_scale();
extern fn int mt_fb_width();
extern fn int mt_fb_height();

extern fn void mt_window_setup(int borderless, int transparent, int min_w, int min_h);
extern fn int mt_window_inline_titlebar(int row_height, int hide_buttons);
extern fn void mt_window_drag();
extern fn void mt_window_minimize();
extern fn void mt_window_set_on_top(int on);
extern fn void mt_window_zoom();
extern fn int mt_window_is_zoomed();
extern fn void mt_window_toggle_fullscreen();
extern fn void mt_set_pointer(int shape);
extern fn int mt_window_is_fullscreen();
alias MtMenuPickFn = fn void(CInt id);
extern fn void mt_menu_begin(ZString app_name, MtMenuPickFn pick);
extern fn void mt_menu_add(ZString title);
extern fn void mt_menu_add_item(ZString label, uint key, CInt id);
extern fn void mt_menu_add_separator();
extern fn void mt_menu_end();
extern fn void mt_clipboard_write(char* text, usz len);
extern fn char* mt_clipboard_read();
extern fn void mt_free(void* p);

// AppKit fields are synchronized to the solved tree once per drawn frame.
alias MtFieldChange = fn void(void* ctx, ZString text, CInt index);
extern fn char* mt_open_file(ZString start);
extern fn void mt_fields_begin(MtFieldChange changed);
extern fn void mt_field_input(void* ctx, CInt x, CInt y, CInt w, CInt h, ZString value,
	ZString placeholder, CInt secure, CInt capacity, CInt light);
extern fn void mt_field_select(void* ctx, CInt x, CInt y, CInt w, CInt h,
	ZString* options, CInt count, CInt index, CInt light);
extern fn void mt_fields_end();
extern fn void mt_fields_blur();
