module xray;

import dye;

// Box is the paint half of a node's style — a background, a border and the
// padding they add — kept as plain xray values so a node can carry one
// without xray depending on glaze. See Node.with_box.
//
// Fields mirror glaze::Style's paint-only subset: a module that wants ANSI
// fidelity (milktea) converts its own Style to a Box at the boundary; see
// milktea's Node.style.
struct Box {
	dye::Color bg;
	// Second background colour. When set, the box's background is a vertical
	// gradient from bg to this, one step per row. Unset leaves bg flat.
	dye::Color bg_gradient;
	dye::Color border_color;
	dye::Color corner_color;
	// Background behind the border; unset sits the border on the box's own
	// background (see glaze::Style.border_bg for the drop-shadow case this
	// also serves).
	dye::Color border_bg;
	// Second border colour: when set, the border runs from border_color on
	// its top row to this on its bottom row.
	dye::Color border_gradient;
	Border border; // zero value = no border
	BorderAnimation border_animation; // NONE = static
	sz anim_speed_ms; // ms per full cycle (default 1000)
	sz pad_top, pad_right, pad_bottom, pad_left;
}

// BorderAnimation selects an animated border rendering mode. Mirrors
// glaze::BorderAnimation; xray itself never animates one (see box_paint_hook)
// but keeps the field so a node's box round-trips through milktea's
// Node.style unchanged.
enum BorderAnimation : char {
	NONE,
	PULSE,
	RAINBOW,
	RACE,
}

// box_paint_hook renders a Box to an ANSI string sized exactly w by h cells,
// border and padding included — the same contract as glaze's
// Style.with_width(w).with_height(h).render(""). milktea installs one (see
// milktea's init) that converts the Box to a glaze::Style and renders it, so
// output is byte-identical to a direct glaze call. Paint falls back to
// paint_box_native when none is installed, which fills the background,
// blends bg_gradient and draws the border glyphs in border_color, but does
// not run the animation or the gradient border treatment glaze supports.
alias BoxPaintFn = fn String(Box box, sz w, sz h);
BoxPaintFn box_paint_hook;

// box_paints reports whether a box paints anything: a background or a
// border. Padding alone takes space but leaves it unpainted.
fn bool box_paints(Box s) @private {
	Border b = s.border;
	return s.bg.kind != dye::ColorKind.NONE || s.bg_gradient.kind != dye::ColorKind.NONE
		|| b.top.len > 0 || b.bottom.len > 0 || b.left.len > 0 || b.right.len > 0;
}

// merge_box_paint copies the fields of s that only change how a box is
// painted, not its size, into b — those s sets.
fn void merge_box_paint(Box* b, Box s) @private {
	if (s.bg.kind != dye::ColorKind.NONE) b.bg = s.bg;
	if (s.bg_gradient.kind != dye::ColorKind.NONE) b.bg_gradient = s.bg_gradient;
	if (s.border_color.kind != dye::ColorKind.NONE) b.border_color = s.border_color;
	if (s.corner_color.kind != dye::ColorKind.NONE) b.corner_color = s.corner_color;
	if (s.border_bg.kind != dye::ColorKind.NONE) b.border_bg = s.border_bg;
	if (s.border_gradient.kind != dye::ColorKind.NONE) b.border_gradient = s.border_gradient;
	if (s.border_animation != BorderAnimation.NONE) b.border_animation = s.border_animation;
	if (s.anim_speed_ms != 0) b.anim_speed_ms = s.anim_speed_ms;
}

// paint_box_native paints box into r without going through box_paint_hook:
// the background (flat, or a vertical gradient when bg_gradient is set) and
// then the border glyphs in border_color, with corners in corner_color when
// set. It does not animate the border or blend an alpha box — a Box with a
// translucent bg goes through paint_translucent_box instead, which needs no
// ANSI string at all.
fn void ScreenBuffer.paint_box_native(&self, Rect r, Box box) {
	if (r.w <= 0 || r.h <= 0) return;

	if (box.bg_gradient.kind == dye::ColorKind.TRUECOLOR && box.bg.kind == dye::ColorKind.TRUECOLOR) {
		self.fill_gradient_v(r, box.bg, box.bg_gradient);
	} else if (box.bg.kind != dye::ColorKind.NONE) {
		for (sz row = 0; row < r.h; row++) {
			sz y = r.y + row;
			if (y < 0 || y >= self.height) continue;
			for (sz col = 0; col < r.w; col++) {
				sz x = r.x + col;
				if (x < 0 || x >= self.width) continue;
				self.cells[y * self.width + x].style.bg = box.bg;
			}
			self.dirty_lines[y] = true;
		}
	}

	Border b = box.border;
	bool bordered = b.top.len > 0 || b.bottom.len > 0 || b.left.len > 0 || b.right.len > 0;
	if (!bordered) return;

	dye::Color edge_bg = box.border_bg.kind != dye::ColorKind.NONE ? box.border_bg : dye::color_transparent();
	Style edge_style = { .fg = box.border_color, .bg = edge_bg };
	self.draw_border(r, b, edge_style);

	if (box.corner_color.kind != dye::ColorKind.NONE) {
		Style corner_style = { .fg = box.corner_color, .bg = edge_bg };
		if (b.top_left.len > 0) self.set_string(r.x, r.y, b.top_left, corner_style);
		if (b.top_right.len > 0) self.set_string(r.x + r.w - 1, r.y, b.top_right, corner_style);
		if (b.bottom_left.len > 0) self.set_string(r.x, r.y + r.h - 1, b.bottom_left, corner_style);
		if (b.bottom_right.len > 0) self.set_string(r.x + r.w - 1, r.y + r.h - 1, b.bottom_right, corner_style);
	}
}
