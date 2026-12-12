module boba::controls;

import boba @norecurse;
import xray;
import milktea;
import glaze;

fn String caret(sz x, sz y, bool blink, String under) @private {
	if (!blink) return "";
	return under.len ? under : " ";
}

fn xray::Decoration field_shape(bool focused, Theme t) @private {
	return xray::solid(t.well()).round(t.field.radius).with_border(1, focused ? t.accent : t.edge).padding(t.field.pad_y, t.field.pad_x, t.field.pad_y, t.field.pad_x);
}

fn xray::Node* field_box(xray::Node* box, bool focused, Theme t) @private {
	return box.style({ .bg = focused ? t.face : t.well() }).with_padding(0, 1, 0, 1)
		.decorate(field_shape(focused, t));
}

fn void edit_at(void* ctx, String id, sz col, sz row) @local {
	boba::TextInput* input = ctx;
	input.move_to_col(col);
	input.selection.begin(input.cursor_pos);
}

fn void drag_input(void* ctx, String id, sz col, sz row) @local {
	boba::TextInput* input = ctx;
	input.move_to_col(col);
	input.selection.end = input.cursor_pos;
}

fn xray::Node* editor(boba::TextInput* value, bool focused, Theme t) @private {
	value.focused = focused;
	value.apply_theme(t);
	value.focused_style.nowrap = value.blurred_style.nowrap = true;
	if (milktea::layout_metrics().pixels) {
		value.cursor_style.draw = &caret;
		value.cursor_style.draw_style = { .fg = t.ink, .bg = t.accent };
	}
	return value.node().ref(value).on_click(&edit_at).on_drag(&drag_input).pointer(TEXT).fill(1);
}

fn xray::Node* input(boba::TextInput* value, String prefix = "", String suffix = "", Theme t = current_theme()) {
	bool focused = milktea::is_focused(value);
	xray::Node* box = xray::hstack().height(xray::cells(1)).with_gap(1)
		.ref(value).focusable().role(TEXT_FIELD).pointer(TEXT);
	field_box(box, focused, t);
	if (prefix.len) box.add(milktea::text(prefix, { .fg = t.muted }).fit_width());
	box.add(editor(value, focused, t));
	if (suffix.len) box.add(milktea::text(suffix, { .fg = t.muted }).fit_width());
	return box;
}

fn void edit_line_at(void* ctx, String id, sz col, sz row) @local {
	boba::Textarea* area = ctx;
	sz r, c;
	area.text_pos_at(row, col, &r, &c);
	area.set_cursor(r, c);
	area.selection.begin(area.cursor_pos);
}

fn void drag_line(void* ctx, String id, sz col, sz row) @local {
	boba::Textarea* area = ctx;
	sz anchor = area.selection.anchor;
	edit_line_at(ctx, id, col, row);
	area.selection.anchor = anchor;
}

fn xray::Node* textarea(boba::Textarea* value, sz rows = 4, Theme t = current_theme()) {
	value.focused = milktea::is_focused(value);
	value.show_cursor = false;
	value.apply_theme(t);
	if (milktea::layout_metrics().pixels) {
		value.caret.draw = &caret;
		value.caret.draw_style = { .fg = t.ink, .bg = t.accent };
	}
	xray::Node* body = value.node().ref(value).pointer(TEXT).on_click(&edit_line_at).on_drag(&drag_line);
	if (!milktea::layout_metrics().pixels) {
		return field_box(xray::hstack(), value.focused, t).height(xray::cells(rows))
			.ref(value).focusable().role(TEXT_FIELD).pointer(TEXT).add(body.fill(1));
	}
	return body.height(xray::cells(rows)).focusable().decorate(field_shape(value.focused, t));
}

// The filter in a combobox shares these editing and clipboard rules.
fn bool edit_key(boba::TextInput* input, boba::Textarea* area, milktea::Msg msg) @private {
	String paste;
	if (msg.kind == PASTE) {
		paste = msg.paste;
	} else {
		if (msg.kind != KEY || msg.key.action == KEY_RELEASE) return false;
		milktea::KeyMsg k = msg.key;
		return input ? input.handle_key(k) : area.handle_key(k);
	}
	if (input) { input.handle_paste(paste); }
	else { area.handle_paste(paste); }
	return true;
}

fn bool update_input(boba::TextInput* value, milktea::Msg msg) {
	if (!milktea::is_focused(value)) return false;
	if (msg.kind == KEY && (msg.key.code == ENTER || msg.key.code == ESC)) {
		milktea::blur();
		return true;
	}
	return edit_key(value, null, msg);
}

fn bool update_textarea(boba::Textarea* value, milktea::Msg msg) {
	if (!milktea::is_focused(value)) return false;
	if (msg.kind == KEY && msg.key.code == ESC) {
		milktea::blur();
		return true;
	}
	if (!edit_key(null, value, msg)) return false;
	value.scroll_to_caret();
	return true;
}
