module control_layout_test;
import milktea;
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
	assert(preview.child_rect(0).x == 5 && root.child_rect(0).x == 0);
	assert(milktea::dispatch_focus_key({ .code = ESC }));
	milktea::dispatch_release(6, 0);
	assert(!milktea::drag_payload().ptr && result == 6);
	milktea::dispatch_click(1, 0);
	milktea::dispatch_release(6, 0);
	assert(result == 14);
}
