// Optional C ABI. A C3 application can expose a factory returning create(model).
module milktea_embed;
import milktea_gui;
import milktea;
import xray;

struct Surface {
	Embed ui;
	EmbedBuilder builder;
	void* data;
	EmbedFrame frame;
}

struct Frame {
	MtVertex* vertices;
	MtCmd* commands;
	MtDecor* decorations;
	char* atlas;
	sz vertex_count, command_count, decoration_count, upload_count;
	int width, height, atlas_width, atlas_height;
	uint atlas_version;
	sz repaint_ms;
}

fn Surface* create(milktea::Model model, sz w, sz h, EmbedOptions opts = {}) {
	Surface* s = mem::new(Surface);
	s.ui.init(opts);
	s.ui.resize(w, h);
	s.ui.attach(model);
	return s;
}

fn Surface* mt_embed_create(EmbedBuilder builder, void* data) @export @cname("mt_embed_create") {
	if (!builder) return null;
	Surface* s = mem::new(Surface);
	s.builder = builder;
	s.data = data;
	s.ui.init();
	return s;
}

fn void mt_embed_destroy(Surface* s) @export @cname("mt_embed_destroy") {
	if (!s) return;
	s.ui.free();
	mem::free(s);
}

fn void mt_embed_resize(Surface* s, int w, int h, float scale) @export @cname("mt_embed_resize") {
	s.ui.resize(w, h, scale);
}

fn bool mt_embed_dirty(Surface* s) @export @cname("mt_embed_dirty") => s.ui.needs_redraw();
fn bool mt_embed_quit(Surface* s) @export @cname("mt_embed_quit") => s.ui.quit;
fn void mt_embed_invalidate(Surface* s) @export @cname("mt_embed_invalidate") { s.ui.dirty = true; }
fn int mt_embed_pointer(Surface* s) @export @cname("mt_embed_pointer") => (int)s.ui.pointer();
fn bool mt_embed_wants_text(Surface* s) @export @cname("mt_embed_wants_text") => s.ui.wants_text();
fn void mt_embed_reset_textures(Surface* s) @export @cname("mt_embed_reset_textures") => s.ui.reset_textures();
fn void mt_embed_ack(Surface* s, uint id, uint version) @export @cname("mt_embed_ack") => s.ui.ack_upload(id, version);
fn void mt_embed_forget(Surface* s, uint id) @export @cname("mt_embed_forget") => s.ui.forget_upload(id);

fn bool mt_embed_draw(Surface* s, Frame* out) @export @cname("mt_embed_draw") {
	s.frame = s.ui.draw(s.builder, s.data);
	EmbedFrame f = s.frame;
	EmbedAtlas a = s.ui.glyphs();
	*out = { f.vertices.ptr, f.commands.ptr, f.decorations.ptr, a.pixels.ptr,
		f.vertices.len, f.commands.len, f.decorations.len, f.uploads.len,
		f.width, f.height, a.width, a.height, a.version, f.repaint_ms };
	return f.width > 0 && f.height > 0;
}

fn char* mt_embed_image(Surface* s, sz index, uint* id, uint* version, int* width, int* height) @export @cname("mt_embed_image") {
	if (index < 0 || index >= s.frame.uploads.len) return null;
	xray::Image* img = s.frame.uploads[index];
	*id = img.id;
	*version = img.version;
	*width = (int)img.width;
	*height = (int)img.height;
	return img.rgba.ptr;
}

fn bool mt_embed_mouse(Surface* s, int x, int y, int button, int action, float dx, float dy, int mods) @export @cname("mt_embed_mouse") {
	if (button < 0 || button > 5 || action < 0 || action > 3) return false;
	return s.ui.event({ .kind = MOUSE, .mouse = {
		.px = x, .py = y, .action = (milktea::MouseAction)action, .button = (milktea::MouseButton)button,
		.scroll_dx = dx, .scroll_dy = dy, .ctrl = (mods & 1) != 0, .alt = (mods & 2) != 0, .shift = (mods & 4) != 0,
	} });
}

fn bool mt_embed_key(Surface* s, int code, uint rune, int mods, int action) @export @cname("mt_embed_key") {
	if (code < 0 || code > (int)milktea::KeyCode.CTRL_C || action < 0 || action > 2) return false;
	return s.ui.event({ .kind = KEY, .key = {
		.code = (milktea::KeyCode)code, .rune = rune, .action = (milktea::KeyAction)action,
		.ctrl = (mods & 1) != 0, .alt = (mods & 2) != 0, .shift = (mods & 4) != 0, .super = (mods & 8) != 0,
	} });
}

fn bool mt_embed_text(Surface* s, ZString text) @export @cname("mt_embed_text") => s.ui.text_input(text.str_view());
fn bool mt_embed_focus(Surface* s, bool focused) @export @cname("mt_embed_focus") {
	return s.ui.event({ .kind = focused ? milktea::MsgKind.FOCUS : milktea::MsgKind.BLUR });
}

// Minimal tree primitives for a C-only builder. Strings can live on the C stack.
fn xray::Node* mt_embed_text_node(ZString text) @export @cname("mt_embed_text_node") => milktea::text(text.str_view().tcopy());
fn xray::Node* mt_embed_stack(bool horizontal) @export @cname("mt_embed_stack") => horizontal ? xray::hstack() : xray::vstack();
fn void mt_embed_add(xray::Node* parent, xray::Node* child) @export @cname("mt_embed_add") { parent.add(child); }

alias Click = fn void(void* data);
struct Action {
	Click click;
	void* data;
}

fn void activate(void* data, String name, sz x, sz y) @local {
	Action* action = data;
	action.click(action.data);
}

fn void mt_embed_action(xray::Node* node, Action* action) @export @cname("mt_embed_action") {
	node.ref(action).on_activate(&activate).pointer(HAND);
}
