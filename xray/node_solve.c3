module xray;

import std::math;

// Natural sizing.
// 
// A node's natural size is what it wants when nothing constrains it: for a
// leaf, whatever its Content reports; for a column, the sum of its children's
// heights and the width of its widest child; for a row, the other way around.
// 
// It is used in two places — CFIT sizing, which is what place() and center()
// produce, and draw_inline, which has to know how tall a tree is before it
// can pick a rect to solve against.
// 
// A fill child has no natural size of its own, so it contributes what its
// content needs instead of expanding. That is what makes fill degrade to
// fit-to-content in a container with no fixed size: there is no leftover
// space to divide when the container's own size came from its children.

fn sz constraint_natural(Constraint c, sz other, sz fallback) @local {
	switch (c.kind) {
		case ConstraintKind.CLEN:
		case ConstraintKind.CMIN:
			return c.value;
		case ConstraintKind.CMAX:
			return c.value < fallback ? c.value : fallback;
		case ConstraintKind.CPERCENT:
			// A percentage of an unknown total is unknowable, so fall back to
			// what the content wants.
			return fallback;
		case ConstraintKind.CFIT:
			return resolve_fit(c, other, fallback);
		default:
			return fallback;
	}
}

// natural_width is how wide this node wants to be, given the height available.
fn sz Node.natural_width(&self, sz height) {
	return constraint_natural(self.layout_constraint(true), height, self.content_width(height));
}

// natural_height is how tall this node wants to be, given the width available.
fn sz Node.natural_height(&self, sz width) {
	return constraint_natural(self.layout_constraint(false), width, self.content_height(width));
}

// frame is the space between a node's edge and what goes inside it: its
// box's border and padding, plus the padding set with with_padding.
fn Insets Node.frame(&self) {
	Box b = self.box;
	sz w = self.layout_metrics.unit_w();
	sz h = self.layout_metrics.unit_h();
	bool override = self.layout_metrics.pixels && self.decoration.has_padding;
	return {
		.top = (b.border.top.len ? h : 0) + (override ? self.decoration.pad_top
			: (self.pad_top + b.pad_top) * h),
		.right = (b.border.right.len ? w : 0) + (override ? self.decoration.pad_right
			: (self.pad_right + b.pad_right) * w),
		.bottom = (b.border.bottom.len ? h : 0) + (override ? self.decoration.pad_bottom
			: (self.pad_bottom + b.pad_bottom) * h),
		.left = (b.border.left.len ? w : 0) + (override ? self.decoration.pad_left
			: (self.pad_left + b.pad_left) * w),
	};
}

// content_width measures what is inside this node, ignoring the node's own
// width constraint.
fn sz Node.content_width(&self, sz height) {
	Insets f = self.frame();
	sz pad_x   = f.left + f.right;
	sz inner_h = height - f.top - f.bottom;
	if (inner_h < 0) inner_h = 0;

	if (self.child_count == 0) {
		sz n = 0;
		if (self.has_label()) return self.label_size(0).w + pad_x;
		if (self.content != null && &self.content.measure_width) {
			n = self.content.measure_width(inner_h / self.layout_metrics.unit_h()) * self.layout_metrics.unit_w();
		}
		return n + pad_x;
	}

	sz total = 0;
	if (self.direction == NodeDirection.ROW) {
		// Side by side: widths add up.
		for (sz i = 0; i < self.child_count; i++) {
			total += self.children[i].natural_width(inner_h);
		}
		if (self.child_count > 1) total += self.layout_gap() * (self.child_count - 1);
	} else {
		// Stacked or layered: as wide as the widest child.
		for (sz i = 0; i < self.child_count; i++) {
			sz n = self.children[i].natural_width(inner_h);
			if (n > total) total = n;
		}
	}
	return total + pad_x;
}

// content_height measures what is inside this node, ignoring the node's own
// height constraint. A node with a width of its own is measured at that
// width, not the space around it, so wrapped text and images count the lines
// they will really take.
fn sz Node.content_height(&self, sz width) {
	Constraint cw = self.layout_constraint(true);
	switch (cw.kind) {
		case ConstraintKind.CLEN:
		case ConstraintKind.CMAX:
			if (cw.value < width) width = cw.value;
		default:
	}
	Insets f = self.frame();
	sz pad_y   = f.top + f.bottom;
	sz inner_w = width - f.left - f.right;
	if (inner_w < 0) inner_w = 0;
	if (self.wraps) return pad_y + self.flow({ .w = inner_w }, false);

	if (self.child_count == 0) {
		sz n = 0;
		if (self.has_label()) return self.label_size(inner_w).h + pad_y;
		if (self.content != null && &self.content.measure) {
			n = self.content.measure(inner_w / self.layout_metrics.unit_w()) * self.layout_metrics.unit_h();
		}
		return n + pad_y;
	}

	sz total = 0;
	if (self.direction == NodeDirection.COLUMN) {
		// Stacked: heights add up.
		for (sz i = 0; i < self.child_count; i++) {
			total += self.children[i].natural_height(inner_w);
		}
		if (self.child_count > 1) total += self.layout_gap() * (self.child_count - 1);
	} else if (self.direction == NodeDirection.ROW) {
		// Side by side: as tall as the tallest child, each measured at the
		// width the row will give it, so wrapped text counts its real lines.
		sz cc = self.child_count;
		Constraint[] cs = mem::talloc_array(Constraint, cc);
		Rect[] rs = mem::talloc_array(Rect, cc);
		for (sz i = 0; i < cc; i++) {
			cs[i] = self.children[i].layout_constraint(true);
			if (cs[i].kind == ConstraintKind.CAUTO) {
				cs[i].kind = ConstraintKind.CFIT;
				cs[i].measure = &node_measure_w;
				cs[i].ctx = self.children[i];
			}
		}
		layout_h_gap({ 0, 0, inner_w, 0 }, cs, self.layout_gap(), rs);
		for (sz i = 0; i < cc; i++) {
			sz n = self.children[i].natural_height(rs[i].w);
			if (n > total) total = n;
		}
	} else {
		// Layered: as tall as the tallest child.
		for (sz i = 0; i < self.child_count; i++) {
			sz n = self.children[i].natural_height(inner_w);
			if (n > total) total = n;
		}
	}
	return total + pad_y;
}

// MeasureFn adapters, so a CFIT constraint can point back at the node it
// belongs to. The solver passes the size available on the other axis.
fn sz node_measure_w(void* ctx, sz height) @private {
	return ((Node*)ctx).content_width(height);
}

fn sz node_measure_h(void* ctx, sz width) @private {
	return ((Node*)ctx).content_height(width);
}

// solve assigns every node in the tree a rect inside area.
fn void Node.solve(&self, Rect area, LayoutMetrics metrics = {}) {
	self.set_layout_metrics(metrics);
	self.solve_layout(area);
}

fn void Node.solve_layout(&self, Rect area) {
	self.computed_rect = area;
	if (self.bounds_out != null) *self.bounds_out = area;

	if (self.child_count == 0) return;

	Insets f = self.frame();
	Rect inner = area.inset(f.left, f.top, f.right, f.bottom);

	// A stack gives each child the full inner rect, subject to that child's
	// own constraints and its own justify/align — which is how a centered
	// modal ends up sized to its content in the middle of the screen.
	if (self.wraps) { self.flow(inner, true); return; }
	if (self.direction == NodeDirection.STACK) {
		for (sz i = 0; i < self.child_count; i++) {
			self.children[i].solve_layout(self.stack_child_rect(inner, self.children[i]));
		}
		return;
	}

	bool row = self.direction == NodeDirection.ROW;
	sz cc   = self.child_count;

	Constraint[] constraints = mem::talloc_array(Constraint, cc);
	Rect[] child_rects = mem::talloc_array(Rect, cc);

	// The main axis belongs to the parent, so it picks which of each child's
	// two constraints applies along it. A child with no size of its own is as
	// big as its content along it.
	for (sz i = 0; i < cc; i++) {
		Node* child = self.children[i];
		constraints[i] = child.layout_constraint(row);
		if (constraints[i].kind == ConstraintKind.CAUTO) {
			constraints[i].kind = ConstraintKind.CFIT;
			constraints[i].measure = row ? &node_measure_w : &node_measure_h;
			constraints[i].ctx = child;
		}
	}

	if (row) {
		layout_h_gap(inner, constraints[0:cc], self.layout_gap(), child_rects[0:cc]);
	} else {
		layout_v_gap(inner, constraints[0:cc], self.layout_gap(), child_rects[0:cc]);
	}

	// Main-axis justification: shift the solved rects within whatever space
	// the children did not claim.
	sz content_size = 0;
	for (sz i = 0; i < cc; i++) {
		content_size += row ? child_rects[i].w : child_rects[i].h;
	}
	if (cc > 1) content_size += self.layout_gap() * (cc - 1);

	sz spare = (row ? inner.w : inner.h) - content_size;
	if (spare < 0) spare = 0;

	for (sz i = 0; i < cc; i++) {
		sz offset = justify_offset(self.justify, spare, i, cc);
		if (row) {
			child_rects[i].x += offset;
		} else {
			child_rects[i].y += offset;
		}
	}

	// Cross-axis alignment and sizing.
	sz cross_total  = row ? inner.h : inner.w;
	sz cross_origin = row ? inner.y : inner.x;

	for (sz i = 0; i < cc; i++) {
		Node* child = self.children[i];
		Constraint cross = child.layout_constraint(!row);
		sz main_size = row ? child_rects[i].w : child_rects[i].h;

		// With no cross size of its own a child stretches, as in CSS; under
		// any other alignment it is as big as its content instead.
		if (cross.kind == ConstraintKind.CAUTO) {
			if (self.align == AlignItems.ALIGN_STRETCH) {
				cross = fill(1);
			} else {
				cross = row ? measured(&node_measure_h, child) : measured(&node_measure_w, child);
			}
		}

		// ALIGN_STRETCH means "fill the cross axis", but a child that asked
		// for a specific cross size still gets it — otherwise .with_width(30)
		// inside a vstack would be silently ignored, since stretch is the
		// default alignment.
		sz size = cross_total;
		if (self.align != AlignItems.ALIGN_STRETCH || cross.kind != ConstraintKind.CFILL) {
			size = resolve_axis(cross, cross_total, main_size);
		}
		if (size > cross_total) size = cross_total;
		if (size < 0) size = 0;

		sz pos = cross_origin + align_offset(self.align, cross_total - size);

		if (row) {
			child_rects[i].y = pos;
			child_rects[i].h = size;
		} else {
			child_rects[i].x = pos;
			child_rects[i].w = size;
		}
	}

	// offset() displaces a child from where the row/column put it, after both
	// axes are settled, so an animated child does not disturb its siblings'
	// positions the way changing its size would. The shift is in cells.
	for (sz i = 0; i < cc; i++) {
		child_rects[i].x += (sz)math::round(self.children[i].shift_x * (double)self.layout_metrics.unit_w());
		child_rects[i].y += (sz)math::round(self.children[i].shift_y * (double)self.layout_metrics.unit_h());
	}

	for (sz i = 0; i < cc; i++) {
		self.children[i].solve_layout(child_rects[i]);
	}
}

// stack_child_rect sizes and places one child of a zstack inside area. A
// child that fills gets the whole rect; one with a real constraint on either
// axis gets that size, positioned by its own justify (horizontally) and align
// (vertically) — which is what place() sets both of.
fn Rect Node.stack_child_rect(&self, Rect area, Node* child) {
	sz w = child.anchor && child.match_anchor_width
		? child.anchor.computed_rect.w : resolve_axis(child.layout_constraint(true), area.w, area.h);
	if (w > area.w) w = area.w;
	if (w < 0) w = 0;
	// Height is measured at the width just settled on, not the area's:
	// content that wraps is taller in a narrower box.
	sz h = resolve_axis(child.layout_constraint(false), area.h, w);
	if (h > area.h) h = area.h;
	if (h < 0) h = 0;

	// A pinned child names its own offset; everything else is placed by its
	// justify and align within the space it did not fill.
	sz x = child.pinned
		? child.offset_x * (child.pinned_px ? 1 : self.layout_metrics.unit_w())
		: justify_offset(child.justify, area.w - w, 0, 1);
	sz y = child.pinned
		? child.offset_y * (child.pinned_px ? 1 : self.layout_metrics.unit_h())
		: align_offset(child.align, area.h - h);

	if (child.keep_inside) {
		x -= area.x;
		y -= area.y;
		if (x > area.w - w) x = area.w - w;
		if (y > area.h - h) y = area.h - h;
		if (x < 0) x = 0;
		if (y < 0) y = 0;
	}
	if (child.anchor) {
		Rect a = child.anchor.computed_rect;
		x = a.x - area.x;
		if (x + w > area.w) x = area.w - w;
		if (x < 0) x = 0;
		sz above = a.y - area.y;
		y = above + a.h;
		if (y + h > area.h && above > area.h - y) y = above - h;
		if (y + h > area.h) y = area.h - h;
		if (y < 0) y = 0;
	}

	// offset() displaces the child from wherever it landed, pinned or placed,
	// without having resized it. The shift is in cells.
	x += (sz)math::round(child.shift_x * (double)self.layout_metrics.unit_w());
	y += (sz)math::round(child.shift_y * (double)self.layout_metrics.unit_h());

	// A child with a shape of its own shrinks on one axis to keep it, and is
	// centred on that axis.
	if (child.aspect_w > 0 && child.aspect_h > 0 && w > 0 && h > 0) {
		if (w * child.aspect_h > h * child.aspect_w) {
			sz fw = h * child.aspect_w / child.aspect_h;
			x += (w - fw) / 2;
			w = fw;
		} else {
			sz fh = w * child.aspect_h / child.aspect_w;
			y += (h - fh) / 2;
			h = fh;
		}
	}

	return { .x = area.x + x, .y = area.y + y, .w = w, .h = h };
}

// resolve_axis turns one constraint into a size. avail is the space on this
// axis, other the space on the perpendicular one, which CFIT measures against.
fn sz resolve_axis(Constraint c, sz avail, sz other) @local {
	switch (c.kind) {
		case ConstraintKind.CLEN:
		case ConstraintKind.CMIN:
			return c.value;
		case ConstraintKind.CMAX:
			return c.value < avail ? c.value : avail;
		case ConstraintKind.CPERCENT:
			return avail * c.value / 100;
		case ConstraintKind.CFIT:
			return resolve_fit(c, other, avail);
		default:
			return avail;
	}
}

fn sz justify_offset(JustifyContent j, sz spare, sz i, sz n) @local {
	if (spare < 0) spare = 0;
	switch (j) {
		case JustifyContent.JUSTIFY_END:
			return spare;
		case JustifyContent.JUSTIFY_CENTER:
			return spare / 2;
		case JustifyContent.JUSTIFY_SPACE_BETWEEN:
			return n > 1 ? spare * i / (n - 1) : 0;
		case JustifyContent.JUSTIFY_SPACE_AROUND:
			return spare * (2 * i + 1) / (2 * n);
		case JustifyContent.JUSTIFY_SPACE_EVENLY:
			return spare * (i + 1) / (n + 1);
		default:
			return 0;
	}
}

fn sz align_offset(AlignItems a, sz spare) @local {
	if (spare < 0) spare = 0;
	switch (a) {
		case AlignItems.ALIGN_CENTER:
			return spare / 2;
		case AlignItems.ALIGN_END:
			return spare;
		default:
			return 0;
	}
}
// Measurement and placement share the same line breaks.
fn sz Node.flow(&self, Rect area, bool place) {
	// A pixel gap applies between items and lines, just as in a stack.
	sz row_gap = self.layout_metrics.pixels && self.decoration.has_gap
		? self.decoration.gap_px : self.line_gap * self.layout_metrics.unit_h();
	sz x, y, line;
	for (sz i = 0; i < self.child_count; i++) {
		Node* child = self.children[i];
		sz w = child.natural_width(0);
		if (w > area.w) w = area.w;
		if (x > 0 && x + w > area.w) {
			x = 0;
			y += line + row_gap;
			line = 0;
		}
		sz h = child.natural_height(w);
		if (place) {
			sz height = h;
			if (y + height > area.h) height = y < area.h ? area.h - y : 0;
			child.solve_layout({ area.x + x, area.y + y, w, height });
		}
		if (h > line) line = h;
		x += w + self.layout_gap();
	}
	return y + line;
}
