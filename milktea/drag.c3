module milktea;

import xray;
import std::core::mem;

// These describe the current gesture without retaining frame-local nodes.
fn any drag_payload() {
	if (g_program && g_program.previewing) return g_program.drag_target.payload;
	return {};
}

fn bool drop_hovered(void* id, sz index = 0) {
	if (!g_program || !g_program.previewing) return false;
	xray::ClickTarget* target = xray::drop_target(g_program.click_targets.array_view(), g_program.drag_x, g_program.drag_y);
	return target && target.id_ptr == id && target.item_index == index;
}

fn Node* find_source(Node* n, xray::ClickTarget* target) @local {
	if (n.drag_payload.ptr == target.payload.ptr && n.id_ptr == target.id_ptr && n.item_index == target.item_index) return n;
	for (sz i = 0; i < n.child_count; i++) {
		Node* found = find_source(n.children[i], target);
		if (found) return found;
	}
	return null;
}

// A fresh visual copy can move without overwriting the source's tracked bounds.
fn Node* preview_copy(Node* n) @local {
	Node* copy = mem::tnew(Node);
	*copy = *n;
	copy.bounds_out = null;
	copy.children = mem::talloc_array(Node*, n.child_count);
	for (sz i = 0; i < n.child_count; i++) copy.children[i] = preview_copy(n.children[i]);
	return copy;
}

fn Node* Program.preview_node(&self, Node* root, xray::Rect area) {
	Node* source = find_source(root, &self.drag_target);
	if (!source) return null;
	Node* preview = source.drag_preview;
	sz x = self.drag_x + self.layout_metrics.unit_w();
	sz y = self.drag_y + self.layout_metrics.unit_h();
	if (!preview) {
		preview = preview_copy(source);
		preview.width(xray::pixels(source.rect().w, source.rect().w))
			.height(xray::pixels(source.rect().h, source.rect().h));
		x = self.drag_x - (self.press_x - self.drag_target.rect.x);
		if (!self.layout_metrics.pixels) preview.shadow(xray::shadow(1, 1, 120));
	}
	Node* layer = xray::zstack().add(preview.at_point(x, y));
	layer.solve(area, self.layout_metrics);
	return layer;
}
