module xray;

import dye;

// PaintResult is what a tree walk reports back to the caller beyond the
// pixels themselves.
struct PaintResult {
	// Where the terminal cursor belongs, if any node claimed it. When more
	// than one does, the last one painted wins — but content is expected to
	// claim it only when focused, so that should not arise.
	ContentCursor cursor;
	sz cursor_dx, cursor_dy;

	// Smallest repaint interval any node asked for, in milliseconds, or 0 if
	// none did. The runtime schedules one timer from this rather than each
	// node running its own.
	sz repaint_ms;
}

// paint walks a solved tree and draws it into buf.
//
// Children are painted after their parent and later siblings after earlier
// ones, so a zstack layers in the order things were added. Nothing clips to
// its parent's rect — only to the buffer — because a shadow is drawn at an
// offset and would otherwise be cut off by the very node casting it.
//
// The tree must already be solved against a rect inside buf.
//
// scratch is a spare buffer used only when a node blends (see Node.alpha). It
// is grown as needed and reused across nodes and frames, so callers should
// hang one off something long-lived and pass its address. Passing null
// disables blending: those nodes paint opaque.
fn PaintResult ScreenBuffer.paint(&self, Node* root, ScreenBuffer** scratch = null, sz now_ms = 0, Node* preview = null, Node* replace = null) {
	self.record_begin();
	bool images = !self.recording();
	if (images && image_hooks.begin) image_hooks.begin(self);
	defer if (images && image_hooks.end) image_hooks.end(self);
	PaintResult res;
	self.paint_metrics = root != null ? root.layout_metrics : (LayoutMetrics){};
	self.paint_seq = 0;
	self.pointer_floor = 0;
	if (self.pointer_on) self.find_pointer_floor(root, replace);
	self.paint_seq = 0;
	self.inherit_fg = {};
	self.paint_node(root, &res, scratch, replace: replace);
	// A drag preview paints last and participates in neither hit testing nor focus.
	if (preview) {
		bool pointer = self.pointer_on;
		self.pointer_on = false;
		PaintResult ignored;
		self.paint_node(preview, &ignored, scratch);
		self.pointer_on = pointer;
		res.cursor.has_cursor = false;
	}
	self.paint_dx = res.cursor_dx;
	self.paint_dy = res.cursor_dy;
	self.paint_extent = {};
	self.draw_cursor(&res, now_ms);
	self.paint_dx = 0;
	self.paint_dy = 0;
	return res;
}

// Default blink period for a drawn cursor, in milliseconds per phase.
const sz CURSOR_BLINK_MS = 500;

// draw_cursor runs a self-painting cursor's callback, last, once the grid is
// finished. It has to be last because the callback is handed the character
// already at that cell so it can show it through — which does not exist until
// everything else has painted.
//
// now_ms drives the blink. xray has no clock of its own, so the caller
// supplies one; milktea::draw passes milktea::frame_ms().
fn void ScreenBuffer.draw_cursor(&self, PaintResult* res, sz now_ms) {
	ContentCursor c = res.cursor;
	if (!c.has_cursor || c.draw == null) return;
	if (c.x < 0 || c.y < 0 || (sz)c.x >= self.width || (sz)c.y >= self.height) return;

	sz period = c.blink_ms > 0 ? c.blink_ms : CURSOR_BLINK_MS;
	bool blink = ((now_ms / period) % 2) == 0;

	Cell* cell   = self.cell_at((sz)c.x, (sz)c.y);
	String under = (cell != null && cell.content_len > 0) ? cell.content_str() : "";

	// A drawn cursor animates, so ask for a repaint on its own blink period.
	// This is set before painting and regardless of what the callback returns:
	// an empty return is the blink's off phase, and skipping the request there
	// would stop the animation until something else forced a frame.
	if (res.repaint_ms == 0 || period < res.repaint_ms) res.repaint_ms = period;

	String drawn = c.draw(c.x, c.y, blink, under);
	// An empty return means "leave the cell alone", which is how a blinking
	// cursor spends its off phase.
	if (drawn.len == 0) return;
	// overlay_char writes exactly one cell slot, so a wide glyph — an emoji,
	// a katakana character — cannot displace its neighbour.
	self.overlay_char((sz)c.x, (sz)c.y, drawn, c.draw_style);
}

// find_pointer_floor records, in pointer_floor, the paint index of the last
// node that blocks the pointer at its position: a modal over what the pointer
// is on. It numbers nodes exactly as paint_node does, so the two agree.
fn void ScreenBuffer.find_pointer_floor(&self, Node* n, Node* replace) {
	if (replace && n == replace) n = replace.drag_slot;
	if (n == null) return;
	sz seq = self.paint_seq++;
	if (n.alpha_value == 0) return;
	if ((n.blocks_pointer || n.is_disabled) && n.computed_rect.contains(self.pointer_x, self.pointer_y)) self.pointer_floor = seq;
	for (sz i = 0; i < n.child_count; i++) self.find_pointer_floor(n.children[i], replace);
}

// hovered reports whether the pointer is over n, painted at index seq, and
// not covered there by a blocking node painted after it.
fn bool ScreenBuffer.hovered(&self, Node* n, sz seq) {
	return self.pointer_on && seq >= self.pointer_floor
		&& n.computed_rect.contains(self.pointer_x, self.pointer_y);
}

fn void ScreenBuffer.paint_node(&self, Node* n, PaintResult* res, ScreenBuffer** scratch, char parent_alpha = 255, Node* replace = null) {
	if (replace && n == replace) n = replace.drag_slot;
	if (n == null) return;
	sz seq = self.paint_seq++;
	Rect r = n.content_cell_rect();
	Rect content_area = n.content_layout_rect();
	self.paint_dx = content_area.x - r.x * n.layout_metrics.unit_w();
	self.paint_dy = content_area.y - r.y * n.layout_metrics.unit_h();
	self.paint_extent = content_area;

	if (n.repaint_ms > 0 && (res.repaint_ms == 0 || n.repaint_ms < res.repaint_ms)) {
		res.repaint_ms = n.repaint_ms;
	}

	// alpha 0 is "fully invisible": skip the node, its effects, and its
	// subtree. A fade-out's final frame reaches value exactly 0, so this is
	// what keeps that last painted frame from leaving a ghost behind. The
	// repaint request is collected above first: a fade-in's opening frame
	// also sits at alpha 0, and it must still ask for the next frame.
	char alpha = scale_opacity(n.alpha_value, parent_alpha);
	if (alpha == 0) return;
	// In the GUI, preserve the unblended surfaces until the renderer composites
	// them. The terminal blends each cell against its existing background.
	char fade = self.recording() ? alpha : 255;
	sz first = fade < 255 ? self.paint_ops.len() : 0;
	defer if (fade < 255) fade_paints(self.paint_ops.array_view()[first..], fade);
	if (fade < 255) alpha = 255;

	// The cursor is drawn after everything else (see draw_cursor), so a node
	// painted later over the cursor's cell — a menu, a dialog — has to take it
	// away, or it would show on top of whatever covers the text it sits in.
	if (res.cursor.has_cursor && n.paints() && n.covers_cell(res.cursor.x, res.cursor.y)) {
		res.cursor.has_cursor = false;
	}

	// The shadow goes down first so the content lands on top of it. A node's
	// alpha scales the shadow along with the content: they are one object, so
	// a half-faded panel casting a solid shadow would read as two.
	if (n.layer_style.shadow.enabled) {
		Rect outer = n.computed_rect;
		sz w = n.layout_metrics.unit_w();
		sz h = n.layout_metrics.unit_h();
		sz x = floor_cell(outer.x, w);
		sz y = floor_cell(outer.y, h);
		self.paint_dx = outer.x - x * w;
		self.paint_dy = outer.y - y * h;
		Shadow s = n.layer_style.shadow;
		s.opacity = scale_opacity(s.opacity, alpha);
		if (s.opacity > 0) self.render_shadow(x, y, outer.w / w, outer.h / h, s);
		self.paint_dx = content_area.x - r.x * w;
		self.paint_dy = content_area.y - r.y * h;
	}

	// The box and text colour this frame: the node's own, with its focus
	// style and then its hover style over them when they apply. The colour
	// passes down to the subtree and is put back for later siblings.
	Box box = n.box;
	if (n.layout_metrics.pixels && n.decoration.has_padding) {
		box.pad_top = box.pad_right = box.pad_bottom = box.pad_left = 0;
	}
	dye::Color parent_fg = self.inherit_fg;
	defer self.inherit_fg = parent_fg;
	if (n.fg.kind != dye::ColorKind.NONE) self.inherit_fg = n.fg;
	if (n.can_focus && n.has_focus_style() && n.has_keyboard_focus()) {
		merge_box_paint(&box, n.focus_box);
		if (n.focus_fg.kind != dye::ColorKind.NONE) self.inherit_fg = n.focus_fg;
	}
	if (!n.is_disabled && n.has_hover() && self.hovered(n, seq)) {
		merge_box_paint(&box, n.hover_box);
		if (n.hover_fg.kind != dye::ColorKind.NONE) self.inherit_fg = n.hover_fg;
	}

	StatePaint* state = n.is_disabled ? n.disabled_paint : null;
	if (!n.is_disabled && n.pressed_paint && self.pressed && self.hovered(n, seq)
		&& self.pressed.id_ptr == n.id_ptr && self.pressed.item_index == n.item_index
		&& self.pressed.rect.x == n.computed_rect.x && self.pressed.rect.y == n.computed_rect.y) state = n.pressed_paint;
	if (state) {
		merge_box_paint(&box, state.box);
		if (state.fg.kind != NONE) self.inherit_fg = state.fg;
	}
	self.record_decoration(n, box.bg);
	if (n.decoration.kind == DecorationKind.IMAGE && !self.recording() && image_hooks.decoration) {
		image_hooks.decoration(n.decoration.image, n.decoration.fit, self, r);
	}
	self.decorated_content = n.decoration.kind != DecorationKind.NONE;
	if (box_paints(box) && r.w > 0 && r.h > 0) {
		dye::Color bg = box.bg;
		if (bg.kind == dye::ColorKind.TRUECOLOR && bg.effective_alpha() < 255) {
			self.paint_translucent_box(r, box, alpha, scratch);
		} else if (box_paint_hook != null) {
			Style opaque = default_style();
			String box_string = box_paint_hook(box, r.w, r.h);
			if (alpha < 255 && scratch != null) {
				self.paint_blended(r, box_string, alpha, scratch);
			} else {
				self.render_ansi_string(r.x, r.y, box_string, opaque);
			}
		} else if (alpha < 255 && scratch != null) {
			ScreenBuffer* tmp = scratch_for(scratch, r.w, r.h);
			tmp.paint_box_native({ .w = r.w, .h = r.h }, box);
			self.blend_from(r, tmp, alpha);
		} else {
			self.paint_box_native(r, box);
		}
	}

	Insets f = n.frame();
	Rect inner_area = n.computed_rect.inset(f.left, f.top, f.right, f.bottom);
	sz uw = n.layout_metrics.unit_w();
	sz uh = n.layout_metrics.unit_h();
	Rect inner = { .x = floor_cell(inner_area.x, uw), .y = floor_cell(inner_area.y, uh),
		.w = inner_area.w / uw, .h = inner_area.h / uh };
	self.paint_dx = inner_area.x - inner.x * uw;
	self.paint_dy = inner_area.y - inner.y * uh;
	self.paint_extent = inner_area;
	if (self.recording() && n.has_label()) {
		if (inner_area.w > 0 && inner_area.h > 0) n.label_size(inner_area.w, self, inner_area);
	} else if (n.content != null && inner.w > 0 && inner.h > 0) {
		sz shifted = 0;
		sz shifted_x = 0;
		if (&n.content.paint) {
			self.content_radius = n.decoration.kind != DecorationKind.NONE ? n.decoration.radius : 0;
			n.content.paint(self, inner);
		} else if (&n.content.render) {
			sz shift = uh > 0 ? n.scroll_shift_px % uh : 0;
			sz shift_x = uw > 0 ? n.scroll_shift_x_px % uw : 0;
			if (shift_x > 0 && n.layout_metrics.pixels && self.recording()) {
				Rect bigger = inner;
				bigger.w++;
				if (shift > 0) bigger.h++;
				self.paint_string_scrolled(inner, inner_area, n.content.render(bigger), shift, shift_x,
					n.fixed_left_cols, n.fixed_right_cols, self.inherit_fg);
				shifted = shift;
				shifted_x = shift_x;
			} else if (shift > 0 && n.layout_metrics.pixels && self.recording()) {
				Rect taller = inner;
				taller.h++;
				self.paint_string_shifted(inner, inner_area, n.content.render(taller), shift, self.inherit_fg);
				shifted = shift;
			} else {
				self.paint_string(inner, n.content.render(inner), alpha, scratch, self.inherit_fg);
			}
		}

		if (&n.content.cursor) {
			ContentCursor c = n.content.cursor(inner);
			if (c.has_cursor) {
				res.cursor = c;
				res.cursor_dx = self.paint_dx - shifted_x;
				// The cursor rides with text drawn part-way into a row.
				res.cursor_dy = self.paint_dy - shifted;
			}
		}
	}

	// Inner shadow sits over the node's own content but under its children,
	// matching how a shadow inside a box darkens the box rather than what
	// is stacked on it.
	self.paint_dx = content_area.x - r.x * n.layout_metrics.unit_w();
	self.paint_dy = content_area.y - r.y * n.layout_metrics.unit_h();
	self.paint_extent = content_area;
	if (n.layer_style.inner_shadow.enabled) {
		InnerShadow is = n.layer_style.inner_shadow;
		is.opacity = scale_opacity(is.opacity, alpha);
		if (is.opacity > 0) self.render_inner_shadow(r.x, r.y, r.w, r.h, is);
	}

	self.decorated_content = false;
	for (sz i = 0; i < n.child_count; i++) {
		self.paint_node(n.children[i], res, scratch, alpha, replace);
	}
}

fn void fade_color(dye::Color* color, char alpha) @local {
	if (color.kind == TRUECOLOR) color.a = scale_alpha(*color, alpha);
}

fn void fade_paints(PaintOp[] ops, char alpha) @local {
	foreach (&op : ops) {
		switch (op.kind) {
			case LABEL:
			case CELL:
				fade_color(&op.cell.style.fg, alpha);
				fade_color(&op.cell.style.bg, alpha);
			case DECORATION:
				Decoration* d = &op.decoration;
				fade_color(&d.color, alpha);
				fade_color(&d.color2, alpha);
				fade_color(&d.border_color, alpha);
				fade_color(&d.shadow_color, alpha);
				fade_color(&d.inner_color, alpha);
			case TINT: fade_color(&op.tint, alpha);
			case CLIP:
		}
	}
}

// paint_translucent_box paints a box whose background lets what is beneath
// show through. The background is blended over both colors of every cell in
// r and the glyphs stay, so a half block keeps its shape under the tint. A
// translucent background is flat: bg_gradient does not apply.
//
// The border is drawn over the tint at the node's alpha. A border_bg puts a
// background of its own under the border cells in place of the tint, and a
// TRANSPARENT one leaves them as they were.
fn void ScreenBuffer.paint_translucent_box(&self, Rect r, Box box, char alpha, ScreenBuffer** scratch) {
	Border b = box.border;
	bool bordered = b.top.len > 0 || b.bottom.len > 0 || b.left.len > 0 || b.right.len > 0;
	// The cells inside the border, relative to r.
	sz top = b.top.len > 0 ? 1 : 0;
	sz left = b.left.len > 0 ? 1 : 0;
	sz bottom = r.h - (b.bottom.len > 0 ? 1 : 0);
	sz right = r.w - (b.right.len > 0 ? 1 : 0);

	dye::Color tint = box.bg;
	tint.a = scale_alpha(tint, alpha);
	dye::Color edge_bg = box.border_bg;
	if (edge_bg.kind == dye::ColorKind.NONE) {
		edge_bg = tint;
	} else if (edge_bg.kind == dye::ColorKind.TRUECOLOR) {
		edge_bg.a = scale_alpha(edge_bg, alpha);
	}

	for (sz y = 0; y < r.h; y++) {
		sz dy = r.y + y;
		if (dy < 0 || dy >= self.height) continue;
		for (sz x = 0; x < r.w; x++) {
			sz dx = r.x + x;
			if (dx < 0 || dx >= self.width) continue;
			bool inside = y >= top && y < bottom && x >= left && x < right;
			dye::Color c = inside ? tint : edge_bg;
			if (c.kind != dye::ColorKind.TRUECOLOR) continue;
			Cell* cell = &self.cells[dy * self.width + dx];
			cell.style.bg = c.blend_over(cell.style.bg);
			if (cell.style.fg.kind == dye::ColorKind.TRUECOLOR) cell.style.fg = c.blend_over(cell.style.fg);
		}
		self.dirty_lines[dy] = true;
	}

	if (!bordered) return;
	// The border's own background was painted above, so the glyphs go on
	// without one and keep it.
	Box edge = { .border = b, .border_color = box.border_color, .border_gradient = box.border_gradient,
		.corner_color = box.corner_color, .border_animation = box.border_animation, .anim_speed_ms = box.anim_speed_ms };

	ScreenBuffer* own = null;
	defer if (own != null) {
		own.destroy();
		mem::free(own);
	}
	ScreenBuffer* tmp = scratch_for(scratch != null ? scratch : &own, r.w, r.h);
	if (box_paint_hook != null) {
		String s = box_paint_hook(edge, r.w, r.h);
		tmp.render_ansi_string(0, 0, s, default_style());
	} else {
		tmp.paint_box_native({ .w = r.w, .h = r.h }, edge);
	}

	if (alpha < 255 && scratch != null) {
		self.blend_from(r, tmp, alpha);
		return;
	}
	for (sz y = 0; y < r.h; y++) {
		for (sz x = 0; x < r.w; x++) {
			if (y >= top && y < bottom && x >= left && x < right) continue;
			Cell c = tmp.cells[y * tmp.width + x];
			if (c.style.bg.kind == dye::ColorKind.NONE) c.style.bg = dye::color_transparent();
			self.set_cell(r.x + x, r.y + y, c);
		}
	}
}

// scale_alpha is c's alpha dimmed by a node's alpha. It never reaches 0,
// which a Color reads as opaque.
fn char scale_alpha(dye::Color c, char alpha) @local {
	char a = (char)(((sz)c.effective_alpha() * (sz)alpha + 127) / 255);
	return a == 0 ? 1 : a;
}

// paint_string paints a rendered string over r, blended when the node is
// translucent.
//
// fg is the colour for text the string leaves uncoloured, and for text after
// a reset: the colour inherited from the tree (see Node.style).
fn void ScreenBuffer.paint_string(&self, Rect r, String s, char alpha, ScreenBuffer** scratch, dye::Color fg = {}) {
	if (s.len == 0) return;
	if (alpha < 255 && scratch != null) {
		self.paint_blended(r, s, alpha, scratch, fg);
		return;
	}
	if (!self.recording() && (r.x + r.w <= 0 || r.y + r.h <= 0)) return;
	self.render_clipped(r, s, see_through(fg));
}

// see_through is the style text starts from: no background of its own unless
// it sets one, as in CSS, so what is painted beneath shows around its glyphs;
// and fg, the colour inherited from the tree, when there is one.
fn Style see_through(dye::Color fg) @local {
	Style base = default_style().set_bg(dye::color_transparent());
	if (fg.kind != dye::ColorKind.NONE) base.fg = fg;
	return base;
}

// render_clipped renders s at r, clipped to it: a string is not always the
// size it was asked to be, and one that is not would spill into its
// neighbours.
fn void ScreenBuffer.render_clipped(&self, Rect r, String s, Style base) {
	sz max_row = r.y + r.h < self.height ? r.y + r.h : self.height;
	sz max_col = r.x + r.w < self.width ? r.x + r.w : self.width;
	self.render_ansi_string(r.x, r.y, s, base, max_row, max_col);
}

// scratch_for is *s, made or grown to at least w×h, and empty: the scratch is
// shared across nodes and frames, so a previous node's content would bleed
// through.
fn ScreenBuffer* scratch_for(ScreenBuffer** s, sz w, sz h) @local {
	ScreenBuffer* tmp = *s;
	if (tmp == null) {
		tmp = *s = new_screen_buffer(w, h);
	} else if (tmp.width < w || tmp.height < h) {
		tmp.resize(tmp.width > w ? tmp.width : w, tmp.height > h ? tmp.height : h);
	}
	tmp.clear();
	return tmp;
}

// paint_string_shifted paints s, which has one row more than r, shift layout
// units higher than r, clipped to area (r in layout units): the first row
// shows in part at the top and the extra row in part at the bottom. The
// grid keeps r's rows; the extra row only goes into the paint stream, which
// is all a window draws.
fn void ScreenBuffer.paint_string_shifted(&self, Rect r, Rect area, String s, sz shift, dye::Color fg) {
	self.record_clip(area);
	sz old_dy = self.paint_dy;
	self.paint_dy -= shift;
	Style base = see_through(fg);
	self.render_clipped(r, s, base);
	// The extra row, rendered aside and recorded at the row below r.
	ScreenBuffer* tmp = new_screen_buffer(r.w, r.h + 1);
	defer {
		tmp.destroy();
		mem::free(tmp);
	}
	tmp.render_ansi_string(0, 0, s, base);
	for (sz x = 0; x < r.w; x++) self.record_scratch_cell(tmp, x, r.h, r.x + x, r.y + r.h);
	self.paint_dy = old_dy;
	self.record_clip({});
}

// paint_string_scrolled paints content rendered one column wider than r (and
// one row taller when dy is set) shifted dx layout units left and dy up,
// clipped to area, except for the left and right columns at the edges of
// each row, which stay in place: the gutter and scrollbar of a view that
// scrolls sideways by the pixel. The grid keeps the unshifted cells, without
// recording them, and every recorded cell comes from a scratch render.
fn void ScreenBuffer.paint_string_scrolled(&self, Rect r, Rect area, String s, sz dy, sz dx,
		sz left, sz right, dye::Color fg) {
	Style base = see_through(fg);
	sz w = r.w + 1;
	sz h = dy > 0 ? r.h + 1 : r.h;
	if (left + right > r.w) right = r.w - left;
	if (right < 0) right = 0;

	bool rec = self.record_paint;
	self.record_paint = false;
	self.render_clipped(r, s, base);
	self.record_paint = rec;

	ScreenBuffer* tmp = new_screen_buffer(w, h);
	defer {
		tmp.destroy();
		mem::free(tmp);
	}
	tmp.render_ansi_string(0, 0, s, base);

	sz uw = self.paint_metrics.unit_w();
	sz old_dx = self.paint_dx;
	sz old_dy = self.paint_dy;
	self.paint_dy -= dy;

	// The fixed columns, at their own places: the right ones sit one column
	// further out in the wider render.
	self.record_clip(area);
	for (sz y = 0; y < h; y++) {
		for (sz x = 0; x < left; x++) self.record_scratch_cell(tmp, x, y, r.x + x, r.y + y);
		for (sz x = w - right; x < w; x++) self.record_scratch_cell(tmp, x, y, r.x + x - 1, r.y + y);
	}

	// The rest, shifted and kept between them.
	Rect middle = { .x = r.x * uw + old_dx + left * uw, .y = area.y,
		.w = (r.w - left - right) * uw, .h = area.h };
	self.record_clip(middle);
	self.paint_dx -= dx;
	for (sz y = 0; y < h; y++) {
		for (sz x = left; x < w - right; x++) self.record_scratch_cell(tmp, x, y, r.x + x, r.y + y);
	}

	self.paint_dx = old_dx;
	self.paint_dy = old_dy;
	self.record_clip({});
}

// record_scratch_cell records a cell of a scratch render at col, row. A cell
// the string never reached shows what is beneath it.
fn void ScreenBuffer.record_scratch_cell(&self, ScreenBuffer* tmp, sz x, sz y, sz col, sz row) {
	Cell c = tmp.cells[y * tmp.width + x];
	if (c.style.bg.kind == dye::ColorKind.NONE) c.style.bg = dye::color_transparent();
	self.record_cell(col, row, c);
}

// scale_opacity dims an effect's opacity by a node's alpha, so shadows fade
// with the node that casts them.
//
// 255 — the opaque default — leaves the opacity untouched, and every other
// value scales proportionally, rounding to nearest so a nearly-opaque node
// does not lose its shadow to truncation. (Alpha 0 never reaches here: paint
// skips such a node's subtree entirely.)
fn char scale_opacity(char opacity, char alpha) @local {
	if (alpha == 255) return opacity;
	return (char)(((sz)opacity * (sz)alpha + 127) / 255);
}

// overlay paints an ANSI string over a w×h box at x, y, for a program that
// draws into its own buffer rather than through a tree. Opaque (alpha 255)
// replaces what is there, except for blank cells when transparent is set; any
// other alpha blends the string's colors over the screen and keeps the
// characters beneath, as a translucent layer does; 0 paints nothing.
fn void ScreenBuffer.overlay(&self, sz x, sz y, sz w, sz h, String s, char alpha = 255, bool transparent = false) {
	if (alpha == 0 || w <= 0 || h <= 0) return;
	ScreenBuffer* scratch = null;
	defer if (scratch != null) {
		scratch.destroy();
		mem::free(scratch);
	}
	if (alpha == 255) {
		self.blit_ansi(x, y, w, h, s, transparent, &scratch);
		return;
	}
	self.paint_blended({ .x = x, .y = y, .w = w, .h = h }, s, alpha, &scratch);
}

// paint_blended renders content into a scratch buffer and blends its colors
// over what is already at r, leaving the underlying characters in place.
// That is what makes a translucent panel dim the screen behind it instead of
// erasing it.
fn void ScreenBuffer.paint_blended(&self, Rect r, String content, char alpha, ScreenBuffer** scratch, dye::Color fg = {}) {
	ScreenBuffer* tmp = scratch_for(scratch, r.w, r.h);
	Style base = default_style();
	if (fg.kind != dye::ColorKind.NONE) base.fg = fg;
	tmp.render_ansi_string(0, 0, content, base);
	self.blend_from(r, tmp, alpha);
}

// blend_from blends tmp's cells (already painted at 0,0, r.w by r.h) over
// what is already at r, leaving the underlying characters in place. Shared
// by paint_blended, whose tmp comes from rendering an ANSI string, and
// paint_box_native's alpha path, whose tmp comes from painting a Box
// directly.
fn void ScreenBuffer.blend_from(&self, Rect r, ScreenBuffer* tmp, char alpha) {
	for (sz cy = 0; cy < (sz)r.h; cy++) {
		for (sz cx = 0; cx < (sz)r.w; cx++) {
			sz dx = (sz)r.x + cx;
			sz dy = (sz)r.y + cy;
			// sz is signed: a node scrolled off the top or left gives
			// negative coordinates that would index before the buffer.
			if (dx < 0 || dy < 0 || dx >= self.width || dy >= self.height) continue;

			Cell src = tmp.cells[cy * tmp.width + cx];
			src.style.bg.a = alpha;
			src.style.fg.a = alpha;
			Cell* dst = &self.cells[dy * self.width + dx];

			if (src.style.bg.kind == dye::ColorKind.TRUECOLOR) {
				self.record_tint((sz)dx, (sz)dy, src.style.bg);
				dst.style.bg = src.style.bg.blend_over(dst.style.bg);
			}
			if (src.style.fg.kind == dye::ColorKind.TRUECOLOR) {
				dst.style.fg = src.style.fg.blend_over(dst.style.fg);
			}
			self.dirty_lines[dy] = true;
		}
	}
}
// paints reports whether a node puts anything on screen of its own, as
// opposed to only laying out its children.
fn bool Node.paints(&self) {
	return self.content != null || self.has_box() || self.decoration.kind != DecorationKind.NONE;
}

// covers_cell reports whether any part of the node's solved rect falls in the
// grid cell (cx, cy). In a GUI the rect is in pixels and need not be aligned
// to the grid, so a partial overlap counts.
fn bool Node.covers_cell(&self, sz cx, sz cy) {
	Rect r = self.computed_rect;
	sz uw = self.layout_metrics.unit_w();
	sz uh = self.layout_metrics.unit_h();
	sz x0 = floor_cell(r.x, uw);
	sz y0 = floor_cell(r.y, uh);
	sz x1 = -floor_cell(-(r.x + r.w), uw);
	sz y1 = -floor_cell(-(r.y + r.h), uh);
	return cx >= x0 && cx < x1 && cy >= y0 && cy < y1;
}
