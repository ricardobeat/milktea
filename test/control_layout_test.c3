module control_layout_test;
import milktea;
import boba::controls;
import xray;

fn void test_wrap_and_pointer_placement() @test {
	xray::Node* row = xray::wrap().add(milktea::text("One")).add(milktea::text("Two")).add(milktea::text("Three"));
	assert(row.natural_height(7) == 2);
	row.solve({ .w = 70, .h = 60 }, xray::pixel_metrics(10, 20));
	assert(row.child_rect(1).x == 40 && row.child_rect(2).y == 20);
	xray::Node* popup = milktea::text("Menu").at_point(49, 18);
	xray::root().add(popup).solve({ 5, 2, 45, 16 });
	assert(popup.rect().x == 46 && popup.rect().y == 17);
}

struct Parcel { sz value; }

fn void context(void* ctx, String id, sz x, sz y) {
	*(sz*)ctx = x;
}

fn void receive(void* ctx, any payload, sz x, sz y) {
	switch (payload.type) {
		case Parcel: *(sz*)ctx = ((Parcel*)payload.ptr).value + x;
		default:
	}
}

fn void test_context_and_drop_use_topmost_target() @test {
	milktea::Program p;
	milktea::Program* old = milktea::g_program;
	milktea::g_program = &p;
	defer milktea::g_program = old;
	p.click_targets.init(tmem);
	Parcel payload = { 12 };
	sz result;
	xray::Node* root = xray::hstack()
		.add(milktea::text("drag").drag_source(&payload))
		.add(milktea::text("drop").ref(&result).on_context(&context).on_drop(&receive));
	root.solve({ .w = 8, .h = 1 });
	xray::collect_click_targets(root, &p.click_targets);
	milktea::dispatch_context(6, 0);
	assert(result == 6);
	assert(milktea::pointer_at(1, 0) == GRAB);
	milktea::dispatch_click(1, 0);
	assert(milktea::dispatch_drag(6, 0));
	assert(milktea::drag_payload().ptr == &payload && milktea::drop_hovered(&result));
	assert(milktea::pointer_at(6, 0) == GRABBING && milktea::pointer_at(10, 0) == NOT_ALLOWED);
	xray::Node* preview = p.preview_node(root, { .w = 16, .h = 5 });
	assert(preview.rect().x == 5 && root.child_rect(0).x == 0);
	assert(milktea::dispatch_focus_key({ .code = ESC }));
	milktea::dispatch_release(6, 0);
	assert(!milktea::drag_payload().ptr && result == 6);
	milktea::dispatch_click(1, 0);
	milktea::dispatch_release(6, 0);
	assert(result == 14);
}

fn void test_shared_payload_previews_the_pressed_handle() @test {
	milktea::Program p;
	milktea::Program* old = milktea::g_program;
	milktea::g_program = &p;
	defer milktea::g_program = old;
	p.click_targets.init(tmem);
	Parcel payload;
	xray::Node* root = xray::hstack()
		.add(milktea::text("One").id("first").drag_source(&payload))
		.add(milktea::text("Two").id("second").drag_source(&payload));
	root.solve({ .w = 6, .h = 1 });
	xray::collect_click_targets(root, &p.click_targets);
	milktea::dispatch_click(4, 0);
	assert(milktea::dispatch_drag(5, 1));
	xray::Node* preview = p.preview_node(root, { .w = 16, .h = 5 });
	assert(preview.id_str == "second");
	milktea::dispatch_release(5, 1);
}

struct Move { sz calls, from, to; }

fn void moved(void* ctx, sz from, sz to) {
	Move* move = ctx;
	move.calls++;
	move.from = from;
	move.to = to;
}

fn void test_reorder_preview_keeps_solved_geometry_and_commits_on_release() @test {
	milktea::Program p;
	milktea::Program* old = milktea::g_program;
	milktea::g_program = &p;
	defer milktea::g_program = old;
	p.layout_metrics = xray::pixel_metrics(8, 16);
	p.click_targets.init(tmem);
	Move move;
	controls::ReorderList order = controls::reorder_list(&move, &moved);
	xray::Rect bounds;
	xray::Node*[3] rows;
	for (sz i = 0; i < rows.len; i++) {
		rows[i] = xray::hstack().height(xray::cells(1))
			.decorate(xray::solid().padding(8, 8, 8, 8))
			.add(milktea::text("Label")).add(milktea::text("Value"));
	}
	rows[0].track(&bounds);
	xray::Rect area = { .w = 300, .h = 112 };
	xray::Node* root = order.node(rows[..]);
	root.solve(area, p.layout_metrics);
	xray::collect_click_targets(root, &p.click_targets);
	milktea::dispatch_click(4, 10);
	assert(milktea::dispatch_drag(5, 90));
	root = order.node(rows[..]);
	root.solve(area, p.layout_metrics);
	p.click_targets.clear();
	xray::collect_click_targets(root, &p.click_targets);
	xray::Node* source;
	xray::Node* preview = p.preview_node(root, { .w = 400, .h = 200 }, &source);
	assert(source == rows[0] && root.children[0] == rows[1] && root.children[1] == rows[2]);
	assert(bounds.y == 80 && source.drag_slot.rect().y == 80 && source.drag_slot.rect().h == 32);
	assert(preview.rect().w == 300 && preview.rect().h == 32 && preview.rect().y == 86);
	assert(preview.child_count == 2 && preview.child_rect(1).y == source.child_rect(1).y + 6);
	assert(move.calls == 0);
	milktea::dispatch_release(5, 90);
	assert(move.calls == 1 && move.from == 0 && move.to == 2);
}
