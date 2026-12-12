module milktea;

import xray;
import dye;
import std::math;
import std::core::mem;

// These describe the current gesture without retaining frame-local nodes.
fn any drag_payload() {
	if (g_program && g_program.previewing) return g_program.drag_target.payload;
	return {};
}

struct DragInfo {
	sz x, y, press_x, press_y, index;
	xray::Rect bounds;
}

fn DragInfo drag_info() {
	Program* p = g_program;
	if (!p || !p.previewing) return {};
	return { p.drag_x, p.drag_y, p.press_x, p.press_y, p.drag_target.item_index, p.drag_target.rect };
}

fn bool drop_hovered(void* id, sz index = 0) {
	if (!g_program || !g_program.previewing) return false;
	xray::ClickTarget* target = xray::drop_target(g_program.click_targets.array_view(), g_program.drag_x, g_program.drag_y);
	return target && target.id_ptr == id && target.item_index == index;
}

fn Node* find_source(Node* n, xray::ClickTarget* target) @local {
	// Match the captured identity even if multiple handles share a payload.
	if (n.drag_payload.ptr == target.payload.ptr && n.id_ptr == target.id_ptr
			&& n.id_str == target.id_str && n.item_index == target.item_index) {
		if (n.id_ptr || n.id_str.len || (n.rect().x == target.rect.x && n.rect().y == target.rect.y)) return n;
	}
	for (sz i = 0; i < n.child_count; i++) {
		Node* found = find_source(n.children[i], target);
		if (found) return found;
	}
	return null;
}

// A fresh visual copy can move without overwriting the source's tracked bounds.
fn Node* preview_copy(Node* n, sz dx, sz dy) @local {
	Node* copy = mem::tnew(Node);
	*copy = *n;
	copy.bounds_out = null;
	copy.computed_rect.x += dx;
	copy.computed_rect.y += dy;
	copy.children = mem::talloc_array(Node*, n.child_count);
	for (sz i = 0; i < n.child_count; i++) copy.children[i] = preview_copy(n.children[i], dx, dy);
	return copy;
}

fn Node* Program.preview_node(&self, Node* root, xray::Rect area, Node** replace = null) {
	Node* source = find_source(root, &self.drag_target);
	if (!source) return null;
	if (replace && source.drag_slot) {
		source.drag_slot.solve(source.rect(), self.layout_metrics);
		*replace = source;
	}
	if (source.drag_preview) {
		sz x = self.drag_x + self.layout_metrics.unit_w();
		sz y = self.drag_y + self.layout_metrics.unit_h();
		Node* layer = xray::zstack().add(source.drag_preview.at_point(x, y));
		layer.solve(area, self.layout_metrics);
		return layer;
	}
	// Translate the solved subtree. Re-solving its outer dimensions as
	// constraints would add its frame and padding a second time.
	xray::Rect r = source.rect();
	sz x = self.drag_target.rect.x + self.drag_x - self.press_x;
	sz y = self.drag_target.rect.y + self.drag_y - self.press_y;
	x += self.layout_metrics.pixels ? 10 : 0;
	y += self.layout_metrics.pixels ? 6 : 1;
	x = math::clamp(x, area.x, area.x + math::max((sz)0, area.w - r.w));
	y = math::clamp(y, area.y, area.y + math::max((sz)0, area.h - r.h));
	Node* preview = preview_copy(source, x - r.x, y - r.y);
	if (self.layout_metrics.pixels) {
		preview.decoration = preview.decoration.with_shadow(0, 5, 14, dye::color_rgba(0, 0, 0, 130));
	} else {
		preview.shadow(xray::shadow(1, 1, 120, half_blocks: true));
	}
	return preview;
}
