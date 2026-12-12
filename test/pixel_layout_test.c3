module pixel_layout_test;

import xray;
import milktea;
import glaze;
import std::core::mem;
import std::collections::list;

fn xray::LayoutMetrics test_pixels() => xray::pixel_metrics(10, 20);

fn void test_pixel_auto_sizes_text_inside_a_styled_box() @test {
	xray::Node* text = milktea::text("abc");
	xray::Node* panel = milktea::vstack()
		.style({ .border = glaze::NORMAL, .pad_left = 1, .pad_top = 1 })
		.add(text).center();
	xray::Node* root = xray::root().add(panel);
	root.solve({ .w = 200, .h = 200 }, test_pixels());
	assert(panel.rect().w == 60 && panel.rect().h == 80);
	assert(text.rect().x == panel.rect().x + 20);
	assert(text.rect().y == panel.rect().y + 40);
	assert(text.rect().w == 30 && text.rect().h == 20);

	xray::ScreenBuffer* buf = xray::new_screen_buffer(20, 10);
	defer { buf.destroy(); mem::free(buf); }
	buf.record_paints();
	buf.paint(root);
	bool found = false;
	foreach (op : buf.paint_ops.array_view()) {
		if (op.kind == xray::PaintKind.CELL && op.cell.content[0] == 'a') {
			assert(op.col == text.rect().x && op.row == text.rect().y);
			found = true;
		}
	}
	assert(found);
}

fn void test_pixel_padding_sizes_fixed_bar_and_fill_sibling() @test {
	xray::Node* body = xray::vstack().fill(1);
	xray::Node* text = milktea::text("bar", {}).height(xray::cells(1));
	xray::Node* bar = xray::vstack().height(xray::cells(1))
		.decorate(xray::solid(xray::color_rgb(255, 0, 0)).padding(4, 4, 4, 4)).add(text);
	xray::Node* root = xray::vstack().add(body).add(bar);
	root.solve({ .w = 203, .h = 107 }, test_pixels());
	expect_rect(body.rect(), xray::new_rect(0, 0, 203, 79));
	expect_rect(bar.rect(), xray::new_rect(0, 79, 203, 28));
	expect_rect(text.rect(), xray::new_rect(4, 83, 195, 20));
	expect_rect(text.content_cell_rect(), xray::new_rect(0, 4, 19, 1));
	root.solve({ .w = 20, .h = 5 });
	expect_rect(body.rect(), xray::new_rect(0, 0, 20, 4));
	expect_rect(bar.rect(), xray::new_rect(0, 4, 20, 1));
	expect_rect(text.rect(), bar.rect());
}

fn void test_pixel_fit_asymmetric_nested_padding_and_font_metrics() @test {
	xray::Node* leaf = milktea::text("abc", {}).fit_width().fit_height()
		.decorate(xray::solid(xray::color_rgb(255, 0, 0)).padding(1, 2, 3, 4));
	xray::Node* box = xray::vstack().fit_width().fit_height().add(leaf)
		.decorate(xray::solid(xray::color_rgb(0, 0, 0)).padding(5, 6, 7, 8));
	xray::Node* root = xray::root().add(box);
	root.solve({ .w = 200, .h = 200 }, test_pixels());
	expect_rect(box.rect(), xray::new_rect(0, 0, 50, 36));
	expect_rect(leaf.rect(), xray::new_rect(8, 5, 36, 24));
	expect_rect(leaf.content_layout_rect(), xray::new_rect(12, 6, 30, 20));
	root.solve({ .w = 200, .h = 200 }, xray::pixel_metrics(7, 13));
	assert(box.rect().w == 41 && box.rect().h == 29);
	expect_rect(leaf.content_layout_rect(), xray::new_rect(12, 6, 21, 13));
}

fn void test_pixel_percentage_fill_gap_and_pinned_offsets() @test {
	xray::Node* a = xray::vstack().width(xray::percent(50));
	xray::Node* b = xray::vstack().fill(1);
	xray::Node* row = xray::hstack().with_gap(1).add(a).add(b);
	row.solve({ .w = 213, .h = 47 }, test_pixels());
	assert(a.rect().w + b.rect().w + 10 == 213);
	assert(b.rect().x == a.rect().w + 10);
	assert(a.rect().h == 47 && b.rect().h == 47);
	xray::Node* pinned = xray::vstack().at(2, 3).width(xray::cells(2)).height(xray::cells(1));
	xray::Node* root = xray::root().add(pinned);
	root.solve({ .w = 200, .h = 200 }, test_pixels());
	expect_rect(pinned.rect(), xray::new_rect(20, 60, 20, 20));
}

fn void test_pixel_bounded_fit_and_wrapping() @test {
	xray::Node* text = milktea::text("abcdefghij", { .fg = glaze::color_hex("#ffffff") }).max_width(4).fit_height()
		.decorate(xray::solid(xray::color_rgb(0, 0, 0)).padding(3, 4, 5, 6));
	xray::Node* root = xray::root().add(text);
	root.solve({ .w = 200, .h = 200 }, test_pixels());
	assert(text.rect().w == 50);
	assert(text.rect().h == 68);
	assert(text.content_cell_rect().w == 4 && text.content_cell_rect().h == 3);
}

struct Hit { sz count, col, row, entered, left; }
fn void clicked(void* ctx, String id, sz col, sz row) {
	Hit* h = (Hit*)ctx;
	h.count++;
	h.col = col;
	h.row = row;
}
fn void entered(void* ctx, String id, sz col, sz row) { ((Hit*)ctx).entered++; }
fn void left(void* ctx, String id, sz col, sz row) { ((Hit*)ctx).left++; }

fn void test_pixel_hit_boundaries_and_content_local_cells() @test {
	Hit hit;
	xray::Node* child = milktea::text("abc", {}).width(xray::cells(3)).height(xray::cells(1))
		.ref(&hit).on_click(&clicked).on_hover_in(&entered).on_hover_out(&left);
	xray::Node* root = xray::root().decorate(xray::solid(xray::color_rgb(0, 0, 0)).padding(3, 2, 1, 4)).add(child);
	root.solve({ .w = 200, .h = 100 }, test_pixels());
	vec::Vec{xray::ClickTarget} list;
	list.init(tmem);
	xray::collect_click_targets(root, &list);
	xray::ClickTarget[] targets = list.array_view();
	sz count = (sz)targets.len;
	assert(count == 1);
	xray::dispatch_click(targets[:count], 3, 3);
	assert(hit.count == 0);
	xray::dispatch_click(targets[:count], 4, 3);
	assert(hit.count == 1 && hit.col == 0 && hit.row == 0);
	xray::dispatch_click(targets[:count], 13, 22);
	assert(hit.count == 2 && hit.col == 0 && hit.row == 0);
	xray::dispatch_click(targets[:count], 14, 3);
	assert(hit.count == 3 && hit.col == 1);
	xray::dispatch_click(targets[:count], 34, 3);
	xray::dispatch_click(targets[:count], 4, 23);
	assert(hit.count == 3);
	xray::dispatch_hover(targets[:count], 4, 3, {}, 0, 3, 3);
	xray::dispatch_hover(targets[:count], 3, 3, {}, 0, 4, 3);
	assert(hit.entered == 1 && hit.left == 1);
	child.decorate(xray::solid(xray::color_rgb(0, 0, 0)).padding(1, 2, 3, 4));
	root.solve({ .w = 200, .h = 100 }, test_pixels());
	list.clear();
	xray::collect_click_targets(root, &list);
	targets = list.array_view();
	count = (sz)targets.len;
	xray::dispatch_click(targets[:count], 17, 4);
	assert(hit.col == 0 && hit.row == 0);
	xray::dispatch_click(targets[:count], 18, 4);
	assert(hit.col == 1);
}

fn void test_drag_keeps_its_pointer_until_release() @test {
	milktea::Program program;
	milktea::Program* previous = milktea::g_program;
	milktea::g_program = &program;
	defer milktea::g_program = previous;
	program.click_targets.init(tmem);

	Hit hit;
	xray::Node* row = xray::hstack()
		.add(xray::vstack().width(xray::cells(3)).ref(&hit).on_drag(&clicked).pointer(RESIZE_EW))
		.add(milktea::text("Save").pointer(HAND));
	row.solve({ .w = 100, .h = 20 }, test_pixels());
	xray::collect_click_targets(row, &program.click_targets);
	assert(milktea::pointer_at(29, 10) == RESIZE_EW);
	assert(milktea::pointer_at(30, 10) == HAND);
	assert(milktea::pointer_at(70, 10) == DEFAULT);

	milktea::dispatch_click(29, 10);
	milktea::dispatch_drag(35, 10);
	assert(hit.count == 1 && milktea::pointer_at(35, 10) == RESIZE_EW);
	milktea::end_drag();
	assert(milktea::pointer_at(35, 10) == HAND);
}

struct CursorText (xray::Content) { bool unused; }
fn String CursorText.render(&self, xray::Rect r) @dynamic => "ab";
fn xray::ContentCursor CursorText.cursor(&self, xray::Rect r) @dynamic {
	return xray::place_cursor(r, 1, 0, { .draw = &draw_cursor, .draw_style = { .bg = xray::color_rgb(137, 180, 250) } });
}
fn String draw_cursor(sz x, sz y, bool blink, String under) => "_";

fn void test_pixel_paint_and_cursor_origins_are_not_cell_snapped() @test {
	CursorText content;
	xray::Node* child = xray::content_node(&content).width(xray::cells(2)).height(xray::cells(1));
	xray::Node* root = xray::root()
		.decorate(xray::solid(xray::color_rgb(0, 0, 0)).padding(3, 2, 1, 4)).add(child);
	root.solve({ .w = 103, .h = 61 }, test_pixels());
	xray::ScreenBuffer* buf = xray::new_screen_buffer(11, 4);
	defer { buf.destroy(); mem::free(buf); }
	buf.record_paints();
	buf.paint(root);
	xray::PaintOp[] ops = buf.paint_ops.array_view();
	assert(ops.len == 4);
	assert(ops[0].decoration.pixel_rect && ops[0].decoration.rect.w == 103);
	assert(ops[1].pixels && ops[1].col == 4 && ops[1].row == 3);
	assert(ops[2].col == 14 && ops[2].row == 3);
	assert(ops[3].col == 14 && ops[3].row == 3 && ops[3].cell.content[0] == '_');
	assert(ops[3].cell.style.bg.b == 250);
}

fn void test_pixel_padding_does_not_change_terminal_cells() @test {
	xray::Node* plain = milktea::text("hello", {}).fit_width().fit_height();
	xray::Node* decorated = milktea::text("hello", {}).fit_width().fit_height()
		.decorate(xray::solid(xray::color_rgb(255, 0, 0)).padding(7, 3, 5, 1));
	xray::Node* a = xray::root().add(plain);
	xray::Node* b = xray::root().add(decorated);
	a.solve({ .w = 10, .h = 5 });
	b.solve({ .w = 10, .h = 5 });
	expect_rect(plain.rect(), decorated.rect());
	xray::ScreenBuffer* ba = xray::new_screen_buffer(10, 5);
	xray::ScreenBuffer* bb = xray::new_screen_buffer(10, 5);
	defer { ba.destroy(); bb.destroy(); mem::free(ba); mem::free(bb); }
	ba.paint(a);
	bb.paint(b);
	for (sz i = 0; i < 50; i++) assert(ba.cells[i].eq(bb.cells[i]));
}

fn void expect_rect(xray::Rect actual, xray::Rect expected) {
	assert(actual.x == expected.x && actual.y == expected.y
		&& actual.w == expected.w && actual.h == expected.h);
}

fn sz custom_height(void* ctx, sz width) {
	*(sz*)ctx = width;
	return 2;
}

fn void test_pixel_custom_fit_retains_cell_units() @test {
	sz measured_width = -1;
	xray::Node* child = xray::vstack()
		.height(xray::measured(&custom_height, &measured_width))
		.decorate(xray::solid(xray::color_rgb(0, 0, 0)).padding(3, 4, 5, 6));
	xray::Node* root = xray::root().add(child);
	root.solve({ .w = 129, .h = 200 }, test_pixels());
	assert(measured_width == 11);
	assert(child.rect().h == 48);
	child.height(xray::fill(1));
	root.solve({ .w = 129, .h = 200 }, test_pixels());
	assert(child.rect().h == 200);
}

fn void test_pixel_partial_cell_background_reaches_box_edge() @test {
	xray::Node* root = milktea::text("", { .bg = glaze::color_hex("#204060") });
	root.solve({ .w = 23, .h = 47 }, test_pixels());
	xray::ScreenBuffer* buf = xray::new_screen_buffer(3, 3);
	defer { buf.destroy(); mem::free(buf); }
	buf.record_paints();
	buf.paint(root);
	xray::PaintOp[] ops = buf.paint_ops.array_view();
	assert(ops.len == 4);
	assert(ops[3].col == 10 && ops[3].row == 20);
	assert(ops[3].bg_w == 13 && ops[3].bg_h == 27);
}

fn void test_pixel_tiny_padded_box_has_no_text_or_negative_extent() @test {
	xray::Node* leaf = milktea::text("abc", {})
		.decorate(xray::solid(xray::color_rgb(0, 0, 0)).padding(4, 4, 4, 4));
	xray::Node* root = xray::root().add(leaf);
	root.solve({ .w = 3, .h = 2 }, test_pixels());
	assert(leaf.content_cell_rect().w == 0 && leaf.content_cell_rect().h == 0);
	xray::ScreenBuffer* buf = xray::new_screen_buffer(1, 1);
	defer { buf.destroy(); mem::free(buf); }
	buf.record_paints();
	buf.paint(root);
	assert(buf.paint_ops.len() == 1);
}

fn void test_pixel_overlap_does_not_repaint_wide_neighbour_at_wrong_origin() @test {
	xray::Node* root = xray::root()
		.add(milktea::text("界", {}).width(xray::cells(2)).height(xray::cells(1)))
		.add(milktea::text("B", {}).at(1, 0).width(xray::cells(1)).height(xray::cells(1))
			.decorate(xray::solid(xray::color_rgb(0, 0, 0)).padding(0, 0, 0, 4)));
	root.solve({ .w = 100, .h = 40 }, test_pixels());
	xray::ScreenBuffer* buf = xray::new_screen_buffer(10, 2);
	defer { buf.destroy(); mem::free(buf); }
	buf.record_paints();
	buf.paint(root);
	bool found;
	foreach (op : buf.paint_ops.array_view()) {
		if (op.kind != xray::PaintKind.CELL) continue;
		assert(op.col != 4);
		if (op.cell.content_len > 0 && op.cell.content[0] == 'B') {
			assert(op.col == 14);
			found = true;
		}
	}
	assert(found);
}

fn void test_pixel_partial_offscreen_cell_is_recorded_for_framebuffer_clipping() @test {
	xray::Node* root = xray::root()
		.decorate(xray::solid(xray::color_rgb(0, 0, 0)).padding(3, 0, 0, 4))
		.add(milktea::text("ab", {}).at(-1, -1).width(xray::cells(2)).height(xray::cells(1)));
	root.solve({ .w = 100, .h = 40 }, test_pixels());
	xray::ScreenBuffer* buf = xray::new_screen_buffer(10, 2);
	defer { buf.destroy(); mem::free(buf); }
	buf.record_paints();
	buf.paint(root);
	xray::PaintOp[] ops = buf.paint_ops.array_view();
	assert(ops.len == 3);
	assert(ops[1].col == -6 && ops[1].row == -17);
	assert(ops[2].col == 4 && ops[2].row == -17);
}

fn void test_pixel_fixed_size_does_not_scale_with_font() @test {
	xray::Node* circle = xray::vstack().width(xray::pixels(14, 2))
		.height(xray::pixels(14, 1)).center();
	xray::Node* root = xray::root().add(circle);
	root.solve({ .w = 40, .h = 30 }, test_pixels());
	expect_rect(circle.rect(), xray::new_rect(13, 8, 14, 14));
	root.solve({ .w = 40, .h = 30 }, xray::pixel_metrics(5, 11));
	expect_rect(circle.rect(), xray::new_rect(13, 8, 14, 14));
	root.solve({ .w = 4, .h = 3 });
	expect_rect(circle.rect(), xray::new_rect(1, 1, 2, 1));
}

// A blocking node stops a click from reaching what is beneath it, and while
// the pointer is over it the covered nodes are not hovered: moving onto a
// modal reads as leaving the list behind it.
fn void test_block_pointer_covers_what_is_beneath() @test {
	Hit hit;
	xray::Node* under = milktea::text("row", {}).width(xray::cells(10)).height(xray::cells(1))
		.ref(&hit).on_click(&clicked).on_hover_in(&entered).on_hover_out(&left);
	xray::Node* modal = xray::root().width(xray::cells(5)).height(xray::cells(5)).at(0, 0).block_pointer();
	xray::Node* root = xray::root().add(under).add(modal);
	root.solve(xray::new_rect(0, 0, 20, 10));

	vec::Vec{xray::ClickTarget} list;
	list.init(tmem);
	xray::collect_click_targets(root, &list);
	xray::ClickTarget[] targets = list.array_view();

	// Under the modal: no click, no hover.
	xray::dispatch_click(targets, 2, 0);
	assert(hit.count == 0, "the click stops at the modal");
	xray::dispatch_hover(targets, 2, 0, {}, 0, 15, 5);
	assert(hit.entered == 0, "no hover under the modal");

	// Beside it, the row behaves as before.
	xray::dispatch_click(targets, 7, 0);
	assert(hit.count == 1, "the row still takes clicks outside the modal");
	xray::dispatch_hover(targets, 7, 0, {}, 0, 2, 0);
	assert(hit.entered == 1, "moving off the modal onto the row hovers it");
	xray::dispatch_hover(targets, 2, 0, {}, 0, 7, 0);
	assert(hit.left == 1, "moving onto the modal leaves the row");
}

fn void test_decoration_overrides_only_explicit_dimensions_in_pixels() @test {
	xray::Node* row = xray::hstack().width(xray::cells(14)).height(xray::cells(4))
		.with_gap(2).with_padding(1, 1, 1, 1).style({ .pad_left = 1 })
		.decorate(xray::solid().padding(0, 3, 0, 2).gap(0).width(55).height(20))
		.add(xray::vstack().width(xray::cells(1))).add(xray::vstack().fill(1));
	xray::Node* root = xray::root().add(row);
	root.solve({ .w = 200, .h = 100 }, test_pixels());
	expect_rect(row.rect(), xray::new_rect(0, 0, 55, 20));
	expect_rect(row.child_rect(1), xray::new_rect(12, 0, 40, 20));
	root.solve({ .w = 30, .h = 10 });
	expect_rect(row.child_rect(1), xray::new_rect(5, 1, 8, 2));
	row.decorate(xray::solid().width(0));
	root.solve({ .w = 200, .h = 100 }, test_pixels());
	assert(row.rect().w == 0 && row.rect().h == 80 && row.layout_gap() == 20);
}

fn void test_fractional_transition_moves_and_fades_descendants() @test {
	xray::Node* label = milktea::text("A", { .fg = xray::color_rgb(100, 145, 210) });
	xray::Node* panel = xray::vstack().add(label).decorate(xray::solid(xray::color_rgb(40, 50, 60)));
	panel.transition(milktea::slide_up(1).fade(), milktea::tween(0.5, 120));
	xray::Node* root = xray::root().add(panel);
	root.solve({ .w = 80, .h = 60 }, test_pixels());
	assert(panel.rect().y == 10);
	xray::ScreenBuffer* buf = xray::new_screen_buffer(8, 3);
	defer { buf.destroy(); mem::free(buf); }
	buf.record_paints();
	buf.paint(root);
	xray::PaintOp[] ops = buf.paint_ops.array_view();
	assert(ops[0].decoration.color.a == 128);
	assert(ops[1].cell.style.fg.a == 128);
}

fn double label_width(uint cp) => cp == 'i' ? 3.5 : 10.0;

fn void test_proportional_labels_preserve_grid_units() @test {
	xray::LayoutMetrics metrics = test_pixels();
	metrics.label_advance = &label_width;
	xray::Node* narrow = milktea::text("iii").fit_width();
	xray::Node* wide = milktea::text("WWW").fit_width();
	xray::Node* fixed = milktea::text("iii").width(xray::cells(4));
	xray::Node* row = xray::hstack().with_gap(1).add(narrow).add(wide).add(fixed);
	row.solve({ .w = 160, .h = 20 }, metrics);
	assert(narrow.rect().w == 11 && wide.rect().w == 30);
	assert(wide.rect().x == 21 && fixed.rect().w == 40);
	xray::Node* wrapped = milktea::text("Wi Wi");
	wrapped.solve({ .w = 20, .h = 40 }, metrics);
	assert(wrapped.natural_height(20) == 40);
	xray::ScreenBuffer* buf = xray::new_screen_buffer(16, 2);
	defer { buf.destroy(); mem::free(buf); }
	buf.record_paints();
	buf.paint(wrapped);
	xray::PaintOp[] ops = buf.paint_ops.array_view();
	assert(ops.len == 2 && ops[0].label == "Wi" && ops[1].label == "Wi" && ops[1].row == 20);
	row.solve({ .w = 30, .h = 1 });
	assert(narrow.rect().w == 3 && wide.rect().w == 3 && fixed.rect().w == 4);
}
