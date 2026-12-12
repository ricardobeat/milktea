module menubar_test;
import milktea;
import boba;
import xray;

const int NEW = 1;
const int OPEN = 2;
const int QUIT = 3;
const int UNDO = 4;

fn boba::MenuBar bar() {
	return boba::menu_bar({
		boba::menu("File", { boba::item("New", 'n', NEW), boba::item("Open", 'o', OPEN),
			boba::separator(), boba::item("Quit", 'q', QUIT) }),
		boba::menu("Edit", { boba::item("Undo", 'z', UNDO) }),
	});
}

fn milktea::Msg key(milktea::KeyCode code, uint rune = 0, bool ctrl = false) {
	return { .kind = milktea::MsgKind.KEY, .key = { .code = code, .rune = rune, .ctrl = ctrl } };
}

fn void test_shortcut_picks_without_opening() @test {
	boba::MenuBar b = bar();
	defer b.free();
	boba::MenuEvent ev = b.update(key(RUNE, 'o', ctrl: true));
	assert(ev.kind == PICKED && ev.id == OPEN);
	assert(!b.open);
	assert(b.update(key(RUNE, 'o')).kind == NONE, "a plain key is not a shortcut");
}

fn void test_keyboard_walks_menus_and_skips_separators() @test {
	boba::MenuBar b = bar();
	defer b.free();
	assert(b.update(key(F10)).kind == CONSUMED);
	assert(b.is_active());
	b.update(key(DOWN));                 // open File
	assert(b.open && b.selected == 0 && b.item == 0);
	b.update(key(DOWN));                 // Open
	b.update(key(DOWN));                 // past the separator to Quit
	assert(b.item == 3, "the separator is skipped");
	boba::MenuEvent ev = b.update(key(ENTER));
	assert(ev.kind == PICKED && ev.id == QUIT);
	assert(!b.open && !b.is_active(), "picking lets go of the keyboard");
}

fn void test_left_right_wrap_and_esc_dismisses() @test {
	boba::MenuBar b = bar();
	defer b.free();
	b.update(key(F10));
	b.update(key(LEFT));
	assert(b.selected == 1, "left from the first title wraps to the last");
	b.update(key(ENTER));
	assert(b.open && b.selected == 1);
	assert(b.update(key(ESC)).kind == DISMISSED);
	assert(!b.open && !b.is_active());
}

// A native item is tagged with its place (menu * 1024 + item + 1), so it
// comes back as itself even when the app gave its items no ids.
fn void test_native_pick_arrives_as_menu_message() @test {
	boba::MenuBar b = bar();
	defer b.free();
	boba::MenuEvent ev = b.update({ .kind = milktea::MsgKind.MENU, .tag = 1024 + 0 + 1 });
	assert(ev.kind == PICKED && ev.id == UNDO && ev.item.label == "Undo");
	assert(b.update({ .kind = milktea::MsgKind.MENU, .tag = 99 }).kind == NONE);
	assert(b.update({ .kind = milktea::MsgKind.MENU, .tag = 3 }).kind == NONE, "a separator is not picked");
}

fn void test_native_pick_without_ids() @test {
	boba::MenuBar b = boba::menu_bar({
		boba::menu("Help", { boba::item("Topics"), boba::item("About") }),
	});
	defer b.free();
	boba::MenuEvent ev = b.update({ .kind = milktea::MsgKind.MENU, .tag = 2 });
	assert(ev.kind == PICKED && ev.item.label == "About", "got %s", ev.item.label);
}

fn void test_terminal_shortcut_label() @test {
	assert(boba::shortcut_label('n') == "Ctrl+N", "no native menus: Ctrl");
}

// ---- Viewport smooth scrolling (pixel logic, one unit per row here) ------

fn boba::Viewport viewport100() {
	boba::Viewport v = boba::new_viewport(20, 10);
	for (sz i = 0; i < 100; i++) v.add_line("line");
	v.set_content(100);
	return v;
}

fn void test_viewport_precise_scroll_moves_exactly() @test {
	boba::Viewport v = viewport100();
	defer v.free();
	v.scroll_pixels(-7, true, milktea::ScrollPhase.CHANGED);
	assert(v.offset == 7, "got %d", v.offset);
	v.scroll_pixels(3, true, milktea::ScrollPhase.CHANGED);
	assert(v.offset == 4);
}

fn void test_viewport_wheel_stays_in_content() @test {
	boba::Viewport v = viewport100();
	defer v.free();
	v.scroll_pixels(50, false, milktea::ScrollPhase.NONE);
	assert(v.offset == 0 && !v.scroll.springing);
	v.scroll_pixels(-500, false, milktea::ScrollPhase.NONE);
	assert(v.offset == 90, "the last page, got %d", v.offset);
}

fn void test_viewport_overscroll_resists_and_springs_back() @test {
	boba::Viewport v = viewport100();
	defer v.free();
	v.scroll_pixels(2, true, milktea::ScrollPhase.CHANGED);
	assert(v.offset < 0, "pulled past the start");
	assert(v.scroll.pos_px > -2, "with resistance");
	v.scroll_pixels(0, true, milktea::ScrollPhase.ENDED);
	assert(v.scroll.springing, "lifting the fingers past an end springs back");
}

// A smooth wheel sends points but no gesture, so nothing would spring it
// back: it stays within the content.
fn void test_viewport_smooth_wheel_stays_in_content() @test {
	boba::Viewport v = viewport100();
	defer v.free();
	v.scroll_pixels(5, true, milktea::ScrollPhase.NONE);
	assert(v.offset == 0 && v.scroll.pos_px == 0 && !v.scroll.springing);
	v.scroll_pixels(-5000, true, milktea::ScrollPhase.NONE);
	assert(v.offset == 90, "the last page, got %d", v.offset);
}

// Momentum after the fingers lift must not undo the spring back from an end.
fn void test_viewport_momentum_does_not_undo_spring() @test {
	boba::Viewport v = viewport100();
	defer v.free();
	v.scroll_pixels(2, true, milktea::ScrollPhase.CHANGED);
	v.scroll_pixels(0, true, milktea::ScrollPhase.ENDED);
	assert(v.scroll.springing);
	float at = v.scroll.pos_px;
	v.scroll_pixels(3, true, milktea::ScrollPhase.MOMENTUM);
	v.scroll_pixels(2, true, milktea::ScrollPhase.MOMENTUM);
	assert(v.scroll.springing && v.scroll.pos_px == at, "momentum is dropped while springing");
	v.scroll_pixels(0, true, milktea::ScrollPhase.MOMENTUM_ENDED);
	v.scroll_pixels(-1, true, milktea::ScrollPhase.BEGAN);
	assert(!v.scroll.springing, "a new touch takes over");
}

// A flick that coasts past an end bounces at once rather than after the
// momentum runs out.
fn void test_viewport_momentum_past_end_bounces() @test {
	boba::Viewport v = viewport100();
	defer v.free();
	v.scroll_pixels(-1, true, milktea::ScrollPhase.ENDED);
	v.scroll_pixels(3, true, milktea::ScrollPhase.MOMENTUM);
	assert(v.scroll.springing, "out of bounds under momentum springs");
}

sz native_count @local;
fn void count_native(milktea::NativeMenu[] menus) @local { native_count = menus.len; }

fn void test_system_only_titles_fall_back_without_a_native_menu_hook() @test {
	boba::MenuBar b = bar().with_titles_with_native(false);
	defer b.free();
	milktea::install_window_hooks({ .set_native_menus = &count_native });
	defer milktea::install_window_hooks({});
	native_count = 0;
	xray::Node* native = b.node();
	assert(native_count == 2 && native.child_count == 1, "only the draggable spacer remains");
	assert(b.update(key(F10)).kind == NONE);
	assert(b.update({ .kind = MENU, .tag = 2 }).id == OPEN);
	milktea::install_window_hooks({});
	assert(b.node().child_count == 3, "the two in-window titles are available again");
	assert(b.update(key(F10)).kind == CONSUMED);
}

fn void hovered_under_menu(void* ctx, String id, sz x, sz y) {
	*(bool*)ctx = true;
}

fn void test_menu_blocks_hover_only_inside_panel() @test {
	boba::MenuBar b = bar();
	defer b.free();
	b.update(key(F10));
	b.update(key(DOWN));
	bool hovered;
	xray::Node* tree = xray::root()
		.add(xray::vstack().ref(&hovered).on_hover_in(&hovered_under_menu))
		.add(b.dropdown());
	tree.solve({ .w = 60, .h = 20 });
	milktea::Program p;
	p.click_targets.init(tmem);
	xray::collect_click_targets(tree, &p.click_targets);
	xray::ClickTarget[] targets = p.click_targets.array_view();
	xray::dispatch_hover(targets, 2, 2, targets, targets.len, -1, -1);
	assert(!hovered);
	xray::dispatch_hover(targets, 40, 2, targets, targets.len, 2, 2);
	assert(hovered);
}

fn void test_dropdown_follows_padded_menu_titles() @test {
	milktea::Program p = { .layout_metrics = xray::pixel_metrics(8, 18) };
	milktea::Program* old = milktea::g_program;
	milktea::g_program = &p;
	defer milktea::g_program = old;
	boba::MenuBar b = bar();
	defer b.free();
	b.title_shape = xray::solid().padding(0, 5, 0, 3);
	b.selected = 1;
	b.open = true;
	xray::Node* titles = b.node();
	xray::Node* popup = b.dropdown();
	titles.solve({ .w = 600, .h = 18 }, p.layout_metrics);
	popup.solve({ .w = 600, .h = 300 }, p.layout_metrics);
	assert(titles.child_rect(1).x == 40 && popup.child_rect(0).x == titles.child_rect(1).x);
}
