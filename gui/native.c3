module milktea_gui;

import boba;
import boba::controls;
import xray;
import milktea;
import std::core::mem;
import std::core::string;

// A descriptor lives for a single layout pass. AppKit keeps only the
// model address as identity, never a pointer into the temporary tree.
struct NativeField @private {
	NativeField* next;
	CInt light;
	xray::Rect bounds;
	boba::TextInput* input;
	controls::Select* select;
}

NativeField* fields @local;
bool had_fields @local;

fn bool has_native_fields() => env::DARWIN && !g.headless && !g.cells && milktea::g_program == &g.prog;

fn xray::Node* field_slot(boba::TextInput* input, controls::Select* select, controls::Theme t) @local {
	NativeField* f = mem::tnew(NativeField);
	*f = { .next = fields, .input = input, .select = select };
	f.light = 299 * (int)t.panel.r + 587 * (int)t.panel.g + 114 * (int)t.panel.b > 128000 ? 1 : 0;
	fields = f;
	return xray::vstack().height(xray::pixels(30, 1)).track(&f.bounds).role(input ? TEXT_FIELD : BUTTON);
}

fn xray::Node* native_input(boba::TextInput* input, controls::Theme t = controls::current_theme()) {
	if (!has_native_fields()) return controls::input(input, t: t);
	return field_slot(input, null, t);
}

fn xray::Node* native_select(controls::Select* select, xray::Node* layer = null, controls::Theme t = controls::current_theme()) {
	if (!has_native_fields() || select.checked.len || select.filterable) return select.node(layer, t);
	return field_slot(null, select, t);
}

fn void field_changed(void* ctx, ZString text, CInt index) @local {
	if (text) {
		boba::TextInput* input = ctx;
		input.clear();
		input.insert_string(text.str_view());
	} else {
		controls::Select* select = ctx;
		select.pick(index);
	}
	milktea::blur();
	milktea::request_redraw();
}

fn void sync_fields() @private {
	$if env::DARWIN:
		if (!fields && !had_fields) return;
		mt_fields_begin(&field_changed);
		had_fields = false;
		while (fields) {
			NativeField* f = fields;
			fields = f.next;
			xray::Rect r = f.bounds;
			if (r.w <= 0 || r.h <= 0) continue;
			had_fields = true;
			if (f.input) {
				mt_field_input(f.input, (CInt)r.x, (CInt)r.y, (CInt)r.w, (CInt)r.h,
					f.input.text().zstr_tcopy(), f.input.placeholder.zstr_tcopy(), f.input.is_password ? 1 : 0,
					(CInt)f.input.buf.len - 1, f.light);
			} else {
				ZString[] names = mem::talloc_array(ZString, f.select.options.len);
				foreach (i, title : f.select.options) names[i] = title.zstr_tcopy();
				mt_field_select(f.select, (CInt)r.x, (CInt)r.y, (CInt)r.w, (CInt)r.h,
					names.ptr, (CInt)names.len, (CInt)f.select.selected, f.light);
			}
		}
		mt_fields_end();
	$endif
}

fn void blur_fields() @private {
	$if env::DARWIN:
		if (had_fields) mt_fields_blur();
	$endif
}
