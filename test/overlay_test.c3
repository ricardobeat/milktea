module milktea;
import std::core::mem;

struct PopupModel { bool open; }

fn Cmd PopupModel.init(&self) @dynamic => null;
fn Cmd PopupModel.update(&self, Msg msg) @dynamic => null;
fn Node* PopupModel.view(&self) @dynamic {
	Node* anchor = text("go").height(cells(1));
	if (self.open) {
		overlay(text("first").below(anchor));
		overlay(text("last").below(anchor));
	}
	return vstack().add(anchor).add(text("base"));
}

fn void test_view_overlays_follow_the_anchor_in_order_for_one_frame() @test {
	Program p = { .cached_ws = { .ws_col = 10, .ws_row = 4 } };
	Program* previous = g_program;
	g_program = &p;
	defer {
		g_program = previous;
		p.click_targets.free();
		p.draw_buf.destroy();
		mem::free(p.draw_buf);
	}
	PopupModel model = { .open = true };
	p.draw_model((Model)&model);
	assert(p.draw_buf.cell_at(0, 1).content_str() == "l");
	model.open = false;
	p.draw_model((Model)&model);
	assert(p.draw_buf.cell_at(0, 1).content_str() == "b");
}
