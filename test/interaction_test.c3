module milktea;
import xray;
import std::core::mem;

struct ActionProbe {
	sz activations, releases, local_x, offset, delta;
	bool disabled;
}

fn void activate_probe(void* ctx, String id, sz x, sz y) @local {
	ActionProbe* probe = ctx;
	probe.activations++;
}

fn void drag_probe(void* ctx, String id, sz x, sz y) @local {
	ActionProbe* probe = ctx;
	probe.delta = xray::drag_dx();
	probe.local_x = x;
}

fn void release_probe(void* ctx, String id, sz x, sz y) @local {
	ActionProbe* probe = ctx;
	probe.releases++;
	probe.local_x = x;
}

fn void scroll_probe(void* ctx, String id, sz x, sz y) @local {
	ActionProbe* probe = ctx;
	probe.local_x = x;
	assert(scroll_event().col == x && scroll_event().scroll_dy == 7.5f);
}

fn Cmd ActionProbe.init(&self) @dynamic => null;
fn Cmd ActionProbe.update(&self, Msg msg) @dynamic => null;
fn Node* ActionProbe.view(&self) @dynamic {
	return root().add(text("Go").at(2 + self.offset, 1).ref(self).id("go").on_activate(&activate_probe)
		.on_drag(&drag_probe)
		.on_scroll(&scroll_probe).on_release(&release_probe).disabled(self.disabled)
		.style({}, pressed: { .bg = xray::color_rgb(9,8,7) }, disabled: { .bg = xray::color_rgb(5,4,3) }));
}

fn void test_activation_release_disabled_and_scroll() @test {
	Program p = { .cached_ws = { .ws_col = 10, .ws_row = 4 } };
	Program* previous = g_program;
	g_program = &p;
	defer {
		g_program = previous;
		xray::g_focus_runtime.free();
		p.click_targets.free();
		p.draw_buf.destroy();
		mem::free(p.draw_buf);
	}
	ActionProbe m;
	p.draw_model((Model)&m);
	dispatch_hover(2, 1);
	dispatch_click(2, 1);
	p.draw_model((Model)&m);
	assert(p.draw_buf.cell_at(2, 1).style.bg.r == 9);
	dispatch_release(8, 1);
	assert(!m.activations && m.releases == 1 && m.local_x == 6);
	dispatch_click(2, 1);
	dispatch_release(3, 1);
	assert(m.activations == 1 && m.releases == 2);
	assert(dispatch_focus_key({ .code = ENTER }));
	assert(dispatch_focus_key({ .code = RUNE, .rune = ' ' }));
	assert(m.activations == 3);
	assert(dispatch_scroll({ .col = 3, .row = 1, .button = MOUSE_WHEEL_UP, .scroll_dy = 7.5f }));
	assert(m.local_x == 1);
	dispatch_click(2, 1);
	m.offset = 2;
	p.draw_model((Model)&m);
	assert(dispatch_drag(5, 1));
	assert(m.delta == 3 && m.local_x == 3);
	m.disabled = true;
	p.draw_model((Model)&m);
	assert(p.draw_buf.cell_at(4, 1).style.bg.r == 5);
	assert(!dispatch_drag(5, 1));
	dispatch_release(4, 1);
	assert(!dispatch_focus_key({ .code = ENTER }) && m.activations == 3);
	assert(!dispatch_scroll({ .col = 4, .row = 1, .button = MOUSE_WHEEL_UP }));
}
