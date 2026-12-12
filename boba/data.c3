module boba::controls;

import milktea;
import xray;
import boba @norecurse;

fn void pick_row(void* ctx, String id, sz col, sz row) @local {
	boba::Table* table = ctx;
	sz header = table.has_header ? boba::TABLE_CHROME_ROWS : 0;
	if (row < header) return;
	if (table.browsing) row = (xray::event_py() + table.scroll.shift()) / milktea::layout_metrics().unit_h();
	sz index = table.scroll_offset + row - header;
	if (index < table.row_count) table.cursor = index;
}

fn void wheel_table(void* ctx, String id, sz col, sz row) @local {
	scroll_table(ctx, milktea::scroll_event());
}

fn xray::Node* table(boba::Table* data, Theme t = DARK) {
	data.header_style = { .fg = t.muted, .bold = true };
	data.row_style = { .fg = t.text };
	data.cursor_style = { .fg = t.ink, .bg = t.accent };
	data.border = { .fg = t.edge };
	return data.scrolling_node().ref(data).focusable().role(LIST).on_click(&pick_row).on_scroll(&wheel_table).pointer(HAND).track(&data.bounds);
}

fn bool local_mouse(xray::Rect r, milktea::MouseMsg* mouse) @local {
	xray::LayoutMetrics metrics = milktea::layout_metrics();
	sz x = metrics.pixels ? mouse.px : mouse.col;
	sz y = metrics.pixels ? mouse.py : mouse.row;
	mouse.col = (x - r.x) / metrics.unit_w();
	mouse.row = (y - r.y) / metrics.unit_h();
	return r.contains(x, y);
}

fn bool update_table(boba::Table* data, milktea::Msg msg) {
	if (msg.kind == KEY && msg.key.action != KEY_RELEASE && milktea::is_focused(data)) {
		if (!data.handle_key(msg.key)) return false;
		data.browsing = false;
		return true;
	}
	if (msg.kind != MOUSE || !local_mouse(data.bounds, &msg.mouse)) return false;
	if (msg.mouse.button != MOUSE_WHEEL_UP && msg.mouse.button != MOUSE_WHEEL_DOWN) return false;
	scroll_table(data, msg.mouse);
	return true;
}

fn void scroll_table(boba::Table* data, milktea::MouseMsg mouse) @local {
	if (mouse.button != MOUSE_WHEEL_UP && mouse.button != MOUSE_WHEEL_DOWN) return;
	data.scroll.set_content(data.row_count, data.visible_rows());
	if (!data.browsing) data.scroll.scroll_to_row(data.scroll_offset);
	data.scroll.sync_row(data.scroll_offset);
	if (!data.scroll.handle(mouse)) {
		data.scroll.scroll_to_row(data.scroll_offset + (mouse.button == MOUSE_WHEEL_UP ? -1 : 1));
	}
	data.scroll_offset = data.scroll.top_row();
	data.browsing = true;
}

fn void wheel_viewport(void* ctx, String id, sz col, sz row) @local {
	boba::Viewport* view = ctx;
	view.handle_mouse_msg(milktea::scroll_event());
}

fn xray::Node* viewport(boba::Viewport* view, Theme t = DARK) {
	view.scroll.rubber_band = false;
	view.content_style.fg = t.text;
	view.track_style.fg = t.edge;
	view.thumb_style.fg = t.accent;
	return view.node().ref(view).focusable().on_scroll(&wheel_viewport).track(&view.bounds).pointer(TEXT);
}

fn bool update_viewport(boba::Viewport* view, milktea::Msg msg) {
	if (msg.kind == KEY && msg.key.action != KEY_RELEASE && milktea::is_focused(view)) return view.handle_key(msg.key);
	if (msg.kind != MOUSE) return false;
	if (!local_mouse(view.bounds, &msg.mouse) && !view.sel_active) return false;
	return view.handle_mouse_msg(msg.mouse);
}
