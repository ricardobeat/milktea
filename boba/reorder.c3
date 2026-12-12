module boba::controls;

import milktea;
import xray;
import glaze;
import dye;
import std::math;

alias MoveFn = fn void(void* ctx, sz from, sz to);

// A column of equal-height rows. Only the preview order changes during
// dragging. The owner performs one move on release.
struct ReorderList {
	void* ctx;
	MoveFn move;
	xray::Rect bounds;
	sz count, gap;
}

fn ReorderList reorder_list(void* ctx, MoveFn move) => { .ctx = ctx, .move = move };

fn sz ReorderList.slot_at(&self, milktea::DragInfo drag) {
	if (self.count <= 1 || self.bounds.h <= 0) return 0;
	sz step = (self.bounds.h + self.gap) / self.count;
	if (step <= 0) return drag.index;
	sz y = drag.y - self.bounds.y - (drag.press_y - drag.bounds.y);
	return math::clamp((y + step / 2) / step, 0, self.count - 1);
}

fn void place_row(void* ctx, any payload, sz x, sz y) @local {
	ReorderList* list = ctx;
	milktea::DragInfo drag = milktea::drag_info();
	if (payload.type != ReorderList || payload.ptr != ctx || drag.index >= list.count) return;
	sz to = list.slot_at(drag);
	if (to != drag.index) list.move(list.ctx, drag.index, to);
}

fn xray::Node* insertion_slot(Theme t) @local {
	if (!milktea::layout_metrics().pixels) {
		return xray::hstack().style({ .bg = t.background })
			.add(milktea::text(" ▸ ", { .fg = t.muted }).fit_width())
			.add(glaze::hline(glaze::NORMAL, t.edge).fill(1));
	}
	return xray::vstack().decorate(t.control_face(xray::solid(t.background).round(t.button.radius)
		.with_border(1, t.edge).with_inner_shadow(0, 1, 3, dye::color_rgba(0, 0, 0, 48))));
}

fn xray::Node* ReorderList.node(&self, xray::Node*[] rows, sz gap_px = 8, Theme t = current_theme()) {
	self.count = rows.len;
	self.gap = milktea::layout_metrics().pixels ? gap_px : 0;
	xray::Decoration spacing;
	xray::Node* column = xray::vstack().fit_height().track(&self.bounds)
		.ref(self).on_drop(&place_row).decorate(spacing.gap(gap_px));
	milktea::DragInfo drag = milktea::drag_info();
	bool moving = milktea::drag_payload().ptr == self && drag.index < rows.len;
	sz slot = moving && milktea::drop_hovered(self) ? self.slot_at(drag) : drag.index;
	for (sz i = 0; i < rows.len; i++) {
		sz index = i;
		if (i == slot) { index = drag.index; }
		else if (i >= drag.index && i < slot) { index++; }
		else if (i <= drag.index && i > slot) { index--; }
		xray::Node* row = rows[index];
		row.ref(self).with_index(index).drag_source(self);
		if (moving && index == drag.index) row.drag_placeholder(insertion_slot(t));
		column.add(row);
	}
	return column;
}
