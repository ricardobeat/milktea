module controls_test;

import boba;
import boba::controls;
import xray;
import milktea;
import std::math;

fn milktea::Msg key(milktea::KeyCode code, uint rune = 0) => {
	.kind = KEY, .key = { .code = code, .rune = rune }
};

fn void test_combo_maps_filtered_results_to_original_options() @test {
	String[4] cities = { "Paris", "Porto", "London", "Lisbon" };
	controls::Select box = controls::combobox(cities[..]);
	milktea::focus(&box);
	defer milktea::blur();
	assert(box.update({ .kind = PASTE, .paste = "on" }));
	assert(box.open && box.matches().len == 2);
	box.update(key(DOWN));
	box.update(key(ENTER));
	assert(!box.open && box.selected == 3 && box.caption() == "Lisbon");
	assert(box.filter.len == 0);
	box.update(key(RUNE, 'X'));
	assert(box.open && box.matches().len == 0);
	box.update(key(ENTER));
	assert(box.selected == 3 && box.open);
	box.update(key(ESC));
	assert(!box.open && box.filter.len == 0);
	box.update({ .kind = PASTE, .paste = "PORT" });
	box.update(key(ENTER));
	assert(box.selected == 1);
}

fn void test_multi_select_keeps_independent_flags_and_scroll_position() @test {
	String[8] options = { "a", "b", "c", "d", "e", "f", "g", "h" };
	bool[8] flags;
	controls::Select list = controls::multi_select(options[..], flags[..]);
	list.expand();
	defer milktea::blur();
	list.update(key(ENTER));
	for (sz i = 0; i < 10; i++) list.update(key(DOWN));
	assert(list.cursor == 7 && list.first == 2);
	list.update(key(RUNE, ' '));
	assert(list.open && flags[0] && flags[7] && list.caption() == "a, h");
	list.update(key(ESC));
	assert(!list.open && flags[0] && flags[7]);
}

fn void test_popup_tracks_solved_trigger_and_flips_at_the_edge() @test {
	xray::Node* trigger = xray::vstack().at(6, 6).width(xray::cells(8)).height(xray::cells(1));
	xray::Node* popup = xray::vstack().height(xray::cells(3)).below(trigger, true);
	xray::Node* tree = xray::root().add(trigger).add(xray::root().add(popup));
	tree.solve({ .x = 10, .y = 4, .w = 20, .h = 8 });
	assert(popup.rect().x == 16 && popup.rect().y == 7 && popup.rect().w == 8);
	tree.solve({ .w = 200, .h = 300 }, xray::pixel_metrics(9, 18));
	assert(popup.rect().x == 54 && popup.rect().y == 126 && popup.rect().w == 72);
}

fn void test_input_and_textarea_only_edit_the_focused_instance() @test {
	boba::TextInput first = boba::new_text_input();
	boba::TextInput second = boba::new_text_input();
	boba::Textarea bio = boba::new_textarea(30, 4);
	milktea::focus(&first);
	defer milktea::blur();
	milktea::Msg paste = { .kind = PASTE, .paste = "one\ntwo" };
	assert(controls::update_input(&first, paste));
	assert(!controls::update_input(&second, paste));
	assert(!controls::update_textarea(&bio, paste));
	assert(first.text() == "one" && second.len == 0);
	milktea::focus(&bio);
	assert(controls::update_textarea(&bio, paste));
	assert(bio.text() == "one\ntwo");
	assert(controls::update_textarea(&bio, key(ESC)) && !milktea::has_focus());
}

fn void test_input_scroll_and_click_account_for_wide_text() @test {
	boba::TextInput field = boba::new_text_input();
	field.focused = true;
	field.insert_string("a界éxy");
	field.render({ .w = 4, .h = 1 });
	assert(field.first_col == 3 && field.cursor({ .w = 4, .h = 1 }).x == 3);
	field.move_to_col(1);
	assert(field.text()[:field.cursor_pos] == "a界é");
	field.handle_key(key(HOME).key);
	field.render({ .w = 4, .h = 1 });
	assert(field.first_col == 0);
}

fn void test_nested_control_instances_keep_their_own_state() @test {
	sz a, b;
	bool[2] flags;
	milktea::Program program;
	program.click_targets.init(tmem);
	xray::Node* row = xray::vstack()
		.add(controls::tabs({ "One", "Two" }, &a))
		.add(controls::tabs({ "One", "Two" }, &b))
		.add(controls::toggle_group({ "One", "Two" }, flags[..]));
	row.solve({ .w = 30, .h = 8 });
	xray::collect_click_targets(row, &program.click_targets);
	xray::ClickTarget[] hits = program.click_targets.array_view();
	xray::dispatch_click(hits, 8, 1);
	xray::dispatch_click(hits, 1, 2);
	xray::dispatch_click(hits, 8, 2);
	assert(a == 0 && b == 1 && flags[0] && flags[1]);
}

fn void test_slider_and_divider_capture_original_grab_offset() @test {
	milktea::Program program;
	milktea::Program* previous = milktea::g_program;
	milktea::g_program = &program;
	defer milktea::g_program = previous;
	program.click_targets.init(tmem);
	program.layout_metrics = xray::pixel_metrics(10, 20);
	controls::Slider volume = controls::slider(0.5);
	xray::Node* slider = volume.node();
	slider.solve({ .x = 10, .w = 220, .h = 20 }, program.layout_metrics);
	xray::collect_click_targets(slider, &program.click_targets);
	milktea::dispatch_click(114, 5);
	milktea::dispatch_drag(124, 5);
	assert(math::abs(volume.value() - 0.55) < 0.0001);
	milktea::dispatch_drag(400, 5);
	assert(volume.value() == 1.0);
	milktea::end_drag();

	program.click_targets.clear();
	controls::Split split = controls::split(0.5, true);
	xray::Node* panes = split.node(xray::vstack(), xray::vstack());
	panes.solve({ .w = 100, .h = 212 }, program.layout_metrics);
	xray::collect_click_targets(panes, &program.click_targets);
	assert(milktea::pointer_at(5, 106) == RESIZE_NS);
	milktea::dispatch_click(5, 106);
	milktea::dispatch_drag(5, 126);
	assert(math::abs(split.ratio - 0.6) < 0.0001);
	milktea::dispatch_drag(5, -100);
	assert(split.ratio == 0.1);
	milktea::end_drag();
}

fn void test_scroll_is_local_to_the_viewport_and_table() @test {
	boba::Viewport log = boba::new_viewport(20, 2);
	defer log.free();
	log.set_content(40);
	log.bounds = { .x = 2, .y = 4, .w = 20, .h = 2 };
	boba::Table list = boba::new_table();
	list.add_column("Title", 8);
	list.add_row("one");
	list.add_row("two");
	list.add_row("three");
	list.height = 4;
	list.bounds = { .x = 2, .y = 0, .w = 20, .h = 4 };
	milktea::Msg wheel = { .kind = MOUSE, .mouse = { .button = MOUSE_WHEEL_DOWN, .col = 4, .row = 4 } };
	assert(controls::update_viewport(&log, wheel) && log.offset == 1);
	assert(!controls::update_table(&list, wheel) && list.cursor == 0);
	wheel.mouse.row = 2;
	assert(controls::update_table(&list, wheel) && list.cursor == 0 && list.scroll_offset == 1);
	list.view();
	assert(list.scroll_offset == 1);
	assert(!controls::update_viewport(&log, wheel) && log.offset == 1);
}

fn void test_button_activates_on_release_inside() @test {
	controls::Button save;
	milktea::Program program;
	program.click_targets.init(tmem);
	xray::Node* button = save.node("Save");
	button.solve({ .w = 8, .h = 1 });
	xray::collect_click_targets(button, &program.click_targets);
	xray::ClickTarget[] hits = program.click_targets.array_view();
	milktea::Msg release = { .kind = MOUSE, .mouse = { .button = MOUSE_LEFT, .action = MOUSE_RELEASE } };
	xray::dispatch_click(hits, 2, 0);
	assert(save.held && save.armed);
	xray::dispatch_hover(hits, 9, 0, hits, hits.len, 2, 0);
	assert(!save.update(release) && !save.held);
	xray::dispatch_click(hits, 2, 0);
	xray::dispatch_hover(hits, 9, 0, hits, hits.len, 2, 0);
	xray::dispatch_hover(hits, 2, 0, hits, hits.len, 9, 0);
	assert(save.update(release) && !save.update(release));
}

fn void test_popup_option_takes_click_and_closes_without_changing_the_field_below() @test {
	String[2] options = { "One", "Two" };
	controls::Select choice = controls::select(options[..]);
	choice.expand();
	defer milktea::blur();
	bool checked;
	xray::Node* layer = milktea::root();
	xray::Node* content = xray::vstack().add(choice.node(layer))
		.add(xray::vstack().height(xray::cells(2)))
		.add(controls::checkbox("Check", &checked));
	xray::Node* root = milktea::root().add(content).add(layer);
	root.solve({ .w = 30, .h = 8 });
	milktea::Program program;
	program.click_targets.init(tmem);
	xray::collect_click_targets(root, &program.click_targets);
	xray::Rect option = layer.children[0].child_rect(1);
	assert(option.y == content.child_rect(2).y);
	xray::dispatch_click(program.click_targets.array_view(), option.x + 1, option.y);
	assert(choice.selected == 1 && !choice.open && !checked);
}

fn void test_tab_motion_slides_and_resizes_then_stops() @test {
	milktea::Program program;
	milktea::Program* previous = milktea::g_program;
	milktea::g_program = &program;
	defer milktea::g_program = previous;
	program.layout_metrics = xray::pixel_metrics(9, 18);
	controls::TabMotion motion;
	String[2] labels = { "One", "Second" };
	sz selected = 0;
	controls::tabs(labels[..], &selected, motion: &motion);
	assert(!program.motion_frame && motion.width.value() == 45);
	selected = 1;
	controls::tabs(labels[..], &selected, motion: &motion);
	assert(program.motion_frame && motion.left.value() == 0);
	program.now_ms = 80;
	controls::tabs(labels[..], &selected, motion: &motion);
	assert(motion.left.value() > 0 && motion.left.value() < 48);
	assert(motion.width.value() > 45 && motion.width.value() < 72);
	program.motion_frame = false;
	program.now_ms = 200;
	controls::tabs(labels[..], &selected, motion: &motion);
	assert(!program.motion_frame && motion.left.value() == 48 && motion.width.value() == 72);
}

fn void test_control_table_insets_headers_and_rows_without_breaking_selection() @test {
	boba::Table list = boba::new_table();
	list.add_column("City", 6);
	list.add_column("Key", 5);
	list.add_row2("Rome", "A");
	controls::table(&list);
	assert(list.cursor_style.bg.g < controls::DARK.accent.g);
	String rendered = list.render({ .w = 12, .h = 3 });
	assert(rendered.contains(" City ") && rendered.contains(" Key "));
	assert(rendered.contains(" Rome   A   "));
	controls::table(&list, cell_padding: 0);
	assert(list.render({ .w = 12, .h = 3 }).contains("Rome   A    "));
}

fn void test_selected_table_row_has_one_continuous_background() @test {
	boba::Table list = boba::new_table();
	list.has_header = false;
	list.add_column("A", 3);
	list.add_column("B", 3);
	list.add_row2("one", "two");
	list.cursor_style = { .bg = controls::DARK.accent };
	String rendered = list.render({ .w = 10, .h = 1 });
	assert(rendered.contains("one two   "));
}

fn void test_viewport_scroll_keeps_the_guide_still_and_clamps_at_both_ends() @test {
	milktea::Program program;
	milktea::Program* previous = milktea::g_program;
	milktea::g_program = &program;
	defer milktea::g_program = previous;
	program.layout_metrics = xray::pixel_metrics(8, 18);
	boba::Viewport log = boba::new_viewport(20, 5);
	defer log.free();
	log.set_content(40);
	log.show_scrollbar = true;
	xray::Rect bounds = { .w = 160, .h = 90 };
	xray::Node* box = controls::viewport(&log);
	box.solve(bounds, program.layout_metrics);
	sz thumb = box.children[1].child_rect(1).h;
	log.scroll_pixels(-17.8f, true, CHANGED);
	assert(log.offset == 0 && log.scroll.shift() == 17);
	box = controls::viewport(&log);
	box.solve(bounds, program.layout_metrics);
	assert(box.children[0].scroll_shift_px == 17);
	assert(box.children[1].scroll_shift_px == 0 && box.children[1].child_rect(1).h == thumb);
	log.scroll_pixels(-0.4f, true, CHANGED);
	assert(log.offset == 1 && log.scroll.shift() == 0);
	log.scroll_pixels(-1000, true, CHANGED);
	assert(log.offset == 35 && log.scroll.pos_px == log.scroll.max_px());
	log.scroll_pixels(0, true, ENDED);
	assert(!log.scroll.springing);
	box = controls::viewport(&log);
	box.solve(bounds, program.layout_metrics);
	assert(box.children[1].child_rect(1).h == thumb);
	log.scroll_pixels(1000, true, CHANGED);
	assert(log.offset == 0 && log.scroll.pos_px == 0);
}

fn void test_table_scroll_preserves_selection_and_clips_only_the_body() @test {
	milktea::Program program;
	milktea::Program* previous = milktea::g_program;
	milktea::g_program = &program;
	defer milktea::g_program = previous;
	program.layout_metrics = xray::pixel_metrics(8, 18);
	boba::Table list = boba::new_table();
	list.add_column("Header", 8);
	for (sz i = 0; i < 10; i++) list.add_row("row");
	list.height = 5;
	list.bounds = { .w = 160, .h = 90 };
	milktea::Msg wheel = { .kind = MOUSE, .mouse = {
		.button = MOUSE_WHEEL_DOWN, .px = 8, .py = 48, .scroll_dy = -25, .scroll_precise = true,
	} };
	assert(controls::update_table(&list, wheel));
	xray::Node* box = controls::table(&list);
	box.solve(list.bounds, program.layout_metrics);
	assert(list.cursor == 0 && list.scroll_offset == 1);
	assert(box.children[0].scroll_shift_px == 0 && box.children[1].scroll_shift_px == 7);
	milktea::focus(&list);
	defer milktea::blur();
	assert(controls::update_table(&list, key(DOWN)));
	assert(list.cursor == 1 && !list.browsing);
}

fn void test_select_wheel_scroll_leaves_the_keyboard_choice_alone() @test {
	String[8] options = { "a", "b", "c", "d", "e", "f", "g", "h" };
	controls::Select choice = controls::select(options[..]);
	choice.expand();
	defer milktea::blur();
	for (sz i = 0; i < 5; i++) choice.update({ .kind = MOUSE, .mouse = { .button = MOUSE_WHEEL_DOWN } });
	assert(choice.first == 2 && choice.cursor == 0 && choice.selected == 0);
}

fn void test_single_label_controls_pad_horizontally() @test {
	milktea::Program p;
	milktea::Program* previous = milktea::g_program;
	milktea::g_program = &p;
	defer milktea::g_program = previous;
	p.layout_metrics = xray::pixel_metrics(8, 18);
	sz choice;
	controls::OtpInput code = controls::otp_input();
	xray::Node*[*] items = {
		controls::button("Save"), controls::badge("Draft"), controls::shortcut("Esc"),
		controls::tabs({ "Table" }, &choice).children[0],
		controls::segmented({ "Dark" }, &choice).children[0], code.node().children[0]
	};
	foreach (item : items) {
		xray::Decoration d = item.decoration;
		assert(d.pad_left == d.pad_right && d.pad_left > d.pad_top && d.pad_left > d.pad_bottom);
	}
}

fn void test_joined_buttons_share_the_standalone_button_height() @test {
	milktea::Program program;
	milktea::Program* previous = milktea::g_program;
	milktea::g_program = &program;
	defer milktea::g_program = previous;
	program.layout_metrics = xray::pixel_metrics(8, 18);
	controls::Button save;
	sz choice;
	bool[3] toggles;
	String[3] labels = { "One", "Two", "Three" };
	xray::Node* single = save.node("One");
	xray::Node* group = controls::button_group(labels[..], &choice);
	xray::Node* multi = controls::toggle_group(labels[..], toggles[..]);
	xray::vstack().add(single).add(group).add(multi).solve({ .w = 400, .h = 120 }, program.layout_metrics);
	assert(single.decoration.pad_top == 4 && single.decoration.pad_bottom == 3);
	assert(single.rect().h == 25 && group.rect().h == 25 && multi.rect().h == 25);
	assert(group.child_rect(0).w == single.rect().w && group.child_rect(1).w == 1);
	assert(group.children[2].decoration.radius == 0 && multi.children[2].decoration.radius == 0);
}

fn void test_terminal_dividers_cover_the_entire_drag_target() @test {
	xray::ScreenBuffer* screen = xray::new_screen_buffer(17, 7);
	defer { screen.destroy(); mem::free(screen); }
	for (sz i = 0; i < 2; i++) {
		controls::Split split = controls::split(vertical: i == 0);
		xray::Node* root = split.node(xray::vstack(), xray::vstack());
		root.solve({ .w = 17, .h = 7 });
		screen.clear();
		screen.paint(root);
		xray::Rect handle = root.child_rect(1);
		assert(handle.w == (split.vertical ? 17 : 1));
		assert(handle.h == (split.vertical ? 1 : 7));
		for (sz y = handle.y; y < handle.y + handle.h; y++) {
			for (sz x = handle.x; x < handle.x + handle.w; x++) {
				assert(screen.cell_at(x, y).content_str() == (split.vertical ? "━" : "┃"));
			}
		}
	}
}

fn void test_terminal_overlays_cover_underlying_text_and_cast_shadows() @test {
	xray::ScreenBuffer* screen = xray::new_screen_buffer(30, 8);
	defer { screen.destroy(); mem::free(screen); }
	for (sz i = 0; i < 2; i++) {
		bool open = true;
		xray::Node* layer = milktea::root();
		xray::Node* trigger = controls::icon_button("…", "More");
		xray::Node* anchor = i == 0 ? controls::tooltip(layer, &open, trigger, "Hint")
			: controls::popover(layer, &open, trigger, milktea::text("More"));
		xray::Node* root = milktea::root().add(milktea::text("under\nunder\nunder\nunder"))
			.add(xray::vstack().add(anchor)).add(layer);
		root.solve({ .w = 30, .h = 8 });
		screen.clear();
		screen.paint(root);
		xray::Node* box = layer.children[0];
		xray::Rect r = box.rect();
		assert(box.layer_style.shadow.enabled);
		assert(screen.cell_at(r.x, r.y).content_str() == "╭");
		xray::Cell* pad = screen.cell_at(r.x + 1, r.y + 1);
		assert(pad.style.bg.kind == TRUECOLOR && pad.style.bg.r == controls::DARK.face.r);
		assert(pad.content_str() == " " || !pad.content_str().len);
	}
}

fn void test_flexible_columns_share_the_solved_width_across_resizes() @test {
	boba::Table table = boba::new_table();
	table.add_column("City", xray::fill(1));
	table.add_column("Notes", xray::fill(2));
	table.add_column("Size", 4);
	table.add_row3("Rome", "One", "1");
	xray::Node* box = table.scrolling_node();
	foreach (sz width : { 36, 21 }) {
		box.solve({ .w = width, .h = 5 });
		box.children[0].content.render(box.child_rect(0));
		assert(table.columns[0].width == (width - 6) / 3);
		box.children[1].content.render(box.child_rect(1));
		assert(table.columns[1].width == (width - 6) * 2 / 3);
		assert(table.columns[2].width == 4);
	}
}

fn void test_otp_paste_and_replace() @test {
	controls::OtpInput code = controls::otp_input(4);
	milktea::focus(&code);
	defer milktea::blur();
	code.update({ .kind = PASTE, .paste = " 00-125" });
	assert(code.complete() && code.text() == "0012");
	code.update(key(LEFT));
	code.update(key(RUNE, '9'));
	assert(code.text() == "0019");
	code.update(key(BACKSPACE));
	assert(!code.complete() && code.text() == "001");
}

fn void test_tag_gap_survives_wrapping() @test {
	milktea::Program p;
	milktea::Program* previous = milktea::g_program;
	milktea::g_program = &p;
	defer milktea::g_program = previous;
	p.layout_metrics = xray::pixel_metrics(8, 18);
	controls::TagsInput tags = controls::tags_input();
	tags.add("red");
	tags.add("blue");
	tags.add("green");
	xray::Node* form = tags.node();
	form.solve({ .w = 190, .h = 150 }, p.layout_metrics);
	xray::Node* chips = form.children[0];
	xray::Rect first = chips.child_rect(0);
	assert(chips.child_rect(1).x == first.x + first.w + 8);
	assert(chips.child_rect(2).y == first.y + first.h + 8);
	assert(form.child_rect(1).y == chips.child_rect(2).y + chips.child_rect(2).h + 8);
}

fn void test_tags_commit_and_backspace() @test {
	controls::TagsInput tags = controls::tags_input();
	milktea::focus(&tags.draft);
	defer milktea::blur();
	assert(tags.add("  red ") && !tags.add("red"));
	tags.update({ .kind = PASTE, .paste = "blue" });
	tags.update(key(ENTER));
	assert(tags.count == 2 && tags.tag(1) == "blue");
	tags.remove(0);
	assert(tags.tag(0) == "blue");
	tags.update(key(BACKSPACE));
	assert(tags.count == 0);
}

fn void test_range_handles_cannot_cross() @test {
	controls::RangeSlider range = controls::range_slider(0.25, 0.75);
	milktea::focus(&range);
	defer milktea::blur();
	range.update(key(END));
	assert(range.low == 0.75);
	range.update(key(UP));
	range.update(key(HOME));
	assert(range.high == range.low);
	range.update(key(END));
	assert(range.high == 1 && range.low == 0.75);
}

fn void test_dialog_focus_and_result() @test {
	controls::Dialog dialog;
	sz trigger;
	milktea::focus(&trigger);
	defer milktea::blur();
	dialog.show();
	assert(!milktea::is_focused(&trigger));
	dialog.update(key(ESC));
	assert(milktea::is_focused(&trigger) && dialog.take() == CANCELLED);
	dialog.show();
	dialog.update(key(ENTER));
	assert(dialog.take() == ACCEPTED && dialog.take() == PENDING);
}

fn void test_toast_hover_and_message_click() @test {
	controls::Toasts stack;
	stack.push("First", duration_ms: 0);
	stack.push("Saved", duration_ms: 0);
	milktea::Program program;
	program.click_targets.init(tmem);
	xray::Node* item = stack.node().children[2];
	item.solve({ .w = 20, .h = 3 });
	xray::collect_click_targets(item, &program.click_targets);
	xray::ClickTarget[] hits = program.click_targets.array_view();
	xray::Rect label = item.child_rect(1);
	assert(item.children[2].alpha_value == 0);
	xray::dispatch_hover(hits, label.x, label.y, hits, hits.len, -1, -1);
	assert(stack.node().children[2].children[2].alpha_value == 255);
	assert(!stack.items[0].hovered);
	xray::dispatch_hover(hits, -1, -1, hits, hits.len, label.x, label.y);
	assert(stack.node().children[2].children[2].alpha_value == 0);
	xray::dispatch_click(hits, label.x, label.y);
	assert(stack.count == 1 && stack.items[0].message[0] == 'F');
}

fn void test_toast_deadlines_and_eviction() @test {
	controls::Toasts stack;
	stack.push("First", duration_ms: 0);
	stack.push("Second");
	assert(stack.node().repaint_ms > 0);
	stack.items[1].until = 1;
	assert(stack.node().repaint_ms == 0 && stack.count == 1);
	for (sz i = 0; i < 5; i++) stack.push("Saved", SUCCESS);
	assert(stack.count == 4 && stack.items[0].kind == SUCCESS);
}

fn void test_file_input_owns_choice_across_cancel() @test {
	controls::FileInput file = controls::file_input();
	defer file.free();
	file.dialog.show();
	file.picker.count = 1;
	file.picker.names[0][:4] = "file"[..];
	file.picker.name_lens[0] = 4;
	file.update(key(ENTER));
	assert(file.path() == "./file" && !file.dialog.open);
	file.dialog.show();
	file.update(key(ESC));
	assert(file.path() == "./file");
}

fn void test_action_menu_navigation_and_palette() @test {
	bool flag;
	controls::Action[2] nested = { { .label = "Print", .id = 4 }, { .label = "Hidden", .id = 5, .disabled = true } };
	controls::Action[4] actions = {
		{ .label = "New", .id = 1, .disabled = true },
		{ .label = "Export", .children = nested[..] },
		{ .separator = true },
		{ .label = "Pin", .id = 3, .checked = &flag },
	};
	controls::ActionMenu menu = controls::action_menu(actions[..]);
	menu.show();
	assert(menu.levels[0].cursor == 1);
	menu.update(key(RIGHT));
	assert(menu.depth == 1);
	menu.update(key(LEFT));
	menu.update(key(DOWN));
	menu.update(key(ENTER));
	assert(flag && menu.take() == 3 && menu.take() == -1 && !menu.popup.open);
	controls::ActionMenu palette = controls::command_palette(actions[..]);
	palette.show();
	palette.update({ .kind = PASTE, .paste = "PrT" });
	assert(palette.rows().len == 1);
	palette.update(key(ENTER));
	assert(palette.take() == 4 && !palette.popup.open);
	palette.show();
	palette.update({ .kind = PASTE, .paste = "zzz" });
	palette.update(key(ENTER));
	assert(palette.popup.open && palette.take() == -1);
	palette.update(key(ESC));
}

fn String count_rendered(void* ctx, sz index) {
	*(sz*)ctx += 1;
	return "Line";
}

fn void test_virtual_list_only_formats_the_visible_slice() @test {
	sz calls;
	controls::VirtualList list = controls::virtual_list(1000000, &count_rendered, &calls);
	list.render({ .w = 20, .h = 8 });
	assert(calls == 8);
	list.scroll.scroll_to_row(34000);
	list.render({ .w = 20, .h = 8 });
	assert(calls == 16 && list.cursor == 0);
	list.move_to(list.count);
	assert(list.cursor == 999999 && list.scroll.top_row() == 999992);
	list.count = 0;
	assert(list.render({ .w = 20, .h = 8 }) == "");
}

fn void test_tree_guides_follow_visible_siblings() @test {
	controls::Branch[6] items = {
		{ "root", 0, true }, { "src", 1, true }, { "a", 2, false }, { "b", 2, false },
		{ "test", 1, false }, { "c", 2, false }
	};
	controls::TreeView tree = controls::tree_view(items[..]);
	defer tree.free();
	tree.node();
	assert(tree.list.row(&tree, 1) == "├─⊟ src");
	assert(tree.list.row(&tree, 2) == "│ ├── a");
	assert(tree.list.row(&tree, 3) == "│ └── b");
	assert(tree.list.row(&tree, 4) == "└─⊞ test");
	tree.list.pick(&tree, 1);
	assert(tree.list.row(&tree, 1) == "├─⊞ src");
	tree.list.pick(&tree, 2);
	assert(tree.list.row(&tree, 3) == "  └── c");
}

fn void test_tree_navigation_preserves_nested_expansion() @test {
	controls::Branch[4] branches = { { "root", 0, false }, { "src", 1, true }, { "main.c3", 2, false }, { "test", 0, false } };
	controls::TreeView tree = controls::tree_view(branches[..]);
	defer tree.free();
	milktea::focus(&tree.list);
	defer milktea::blur();
	assert(tree.list.count == 2);
	tree.update(key(RIGHT));
	assert(tree.list.count == 4);
	tree.update(key(RIGHT));
	tree.update(key(RIGHT));
	assert(tree.selected() == 2);
	tree.update(key(LEFT));
	tree.update(key(LEFT));
	assert(tree.selected() == 1 && tree.list.count == 3);
	tree.update(key(DOWN));
	assert(tree.selected() == 3);
}

fn void test_code_block_tracks_lines_and_no_selection() @test {
	controls::CodeBlock code = controls::code_block("a\nb\nc");
	defer code.free();
	code.node();
	assert(code.lines.len == 3 && code.lines[1] == "b");
	assert(code.list.read_only && code.list.render({ .w = 12, .h = 2 }).contains("a"));
}

fn void test_image_view_zoom_pan_and_reset() @test {
	char[8] pixels = { 255, 0, 0, 255, 0, 255, 0, 255 };
	xray::Image* image = xray::new_image(&pixels, 2, 1);
	defer image.destroy();
	controls::ImageView view = controls::image_view(image);
	view.bounds = { .w = 100, .h = 25 };
	view.zoom_at(2, 75, 12.5f);
	assert(view.x == -25 && view.y == 0);
	view.reset();
	view.fit = STRETCH;
	view.bounds = { .w = 2, .h = 1 };
	view.magnify(2);
	view.pan(8, 0);
	assert(view.x == 1);
	char[8] result;
	image.fit_into(&result, 2, 1, STRETCH, view.zoom, view.x, view.y);
	assert(result[4] > result[5]);
	view.reset();
	assert(view.x == 0 && view.zoom == 1);
}

fn void test_dialog_default_enter_and_keyboard_focus() @test {
	controls::Dialog dialog;
	dialog.show();
	xray::Node* layer = xray::zstack();
	dialog.present("Confirm", milktea::text("Continue?").fit_height(), layer: layer);
	layer.solve({ .w = 70, .h = 20 });
	xray::g_focus_runtime.update(layer);
	defer xray::g_focus_runtime.free();
	assert(!milktea::dispatch_focus_key({ .code = ENTER }));
	assert(dialog.update(key(ENTER)) && dialog.take() == ACCEPTED);
}

fn void test_check_group_is_derived_from_children() @test {
	bool[3] enabled = { true, false, false };
	controls::CheckGroup group = { .flags = enabled[..] };
	assert(group.state() == MIXED);
	xray::Node* all = group.node("All");
	all.solve({ .w = 20, .h = 1 });
	xray::g_focus_runtime.update(all);
	defer xray::g_focus_runtime.free();
	milktea::focus(&group);
	assert(milktea::dispatch_focus_key({ .code = ENTER }));
	assert(group.state() == CHECKED && enabled[1] && enabled[2]);
	assert(milktea::dispatch_focus_key({ .code = ENTER }));
	assert(group.state() == UNCHECKED);
}

fn void test_tag_enter_goes_to_editor_instead_of_first_chip() @test {
	controls::TagsInput tags = controls::tags_input();
	tags.add("Keep");
	milktea::focus(&tags.draft);
	defer xray::g_focus_runtime.free();
	xray::Node* row = tags.node();
	row.solve({ .w = 40, .h = 6 });
	xray::g_focus_runtime.update(row);
	tags.update({ .kind = PASTE, .paste = "New" });
	assert(!milktea::dispatch_focus_key({ .code = ENTER }));
	tags.update(key(ENTER));
	assert(tags.count == 2 && tags.tag(0) == "Keep" && tags.tag(1) == "New");
}

fn String mock_open_file(String start) @local => start == "docs" ? "docs/file.c3" : "";

fn void test_optional_native_file_picker() @test {
	milktea::install_window_hooks({ .open_file = &mock_open_file });
	defer milktea::install_window_hooks({});
	controls::FileInput file = controls::file_input("docs", native: true);
	defer file.free();
	file.show();
	assert(file.path() == "docs/file.c3" && file.dialog.take() == ACCEPTED);
	file.picker.current_dir = ".";
	file.show();
	assert(file.path() == "docs/file.c3" && file.dialog.take() == CANCELLED);
}

String copied;
fn void capture_copy(String value) @local { copied = value.tcopy(); }
fn String? test_paste() @local => "from clipboard";

fn void test_shared_selection_and_clipboard_commands() @test {
	milktea::ClipboardWriteFn old_write = milktea::clipboard_writer;
	milktea::ClipboardReadFn old_read = milktea::clipboard_reader;
	milktea::use_clipboard(&capture_copy, &test_paste);
	defer milktea::use_clipboard(old_write, old_read);
	boba::TextInput input = boba::new_text_input();
	input.handle_paste("café");
	input.handle_key({ .code = LEFT, .shift = true });
	assert(input.selection.text(input.text()) == "é");
	input.handle_key({ .code = CTRL_C });
	assert(copied == "é");
	input.handle_key({ .code = RUNE, .rune = 'x', .super = true });
	assert(input.text() == "caf");
	input.handle_key({ .code = RUNE, .rune = 'a', .ctrl = true });
	input.handle_key({ .code = RUNE, .rune = 'v', .super = true });
	assert(input.text() == "from clipboard");
	input.handle_key({ .code = LEFT, .ctrl = true, .shift = true });
	assert(input.selection.text(input.text()) == "clipboard");
	input.handle_key({ .code = BACKSPACE });
	assert(input.text() == "from ");
	boba::Textarea area = boba::new_textarea(32, 4);
	area.handle_paste("Hello\nWorld");
	area.handle_key({ .code = RUNE, .rune = 'a', .super = true });
	area.handle_key({ .code = RUNE, .rune = 'c', .super = true });
	assert(copied == "Hello\nWorld");
	area.handle_key({ .code = RUNE, .rune = 'x' });
	assert(area.text() == "x" && area.cursor_row == 0 && area.cursor_col == 1);
}

fn void test_code_selection_uses_source_offsets_not_line_numbers() @test {
	controls::CodeBlock code = controls::code_block("left\n\tαβ right");
	defer code.free();
	code.node();
	code.selection.anchor = code.offset_at(1, 12);
	code.selection.end = code.offset_at(0, 8);
	assert(code.selected_text() == "ft\n\tαβ");
	milktea::focus(&code.list);
	defer milktea::blur();
	assert(code.update({ .kind = KEY, .key = { .code = RUNE, .rune = 'a', .super = true } }));
	assert(code.selected_text() == code.source);
}

fn void test_optional_dialog_and_notice_transitions_settle() @test {
	milktea::Program p = { .now_ms = 1000 };
	milktea::Program* old = milktea::g_program;
	milktea::g_program = &p;
	defer milktea::g_program = old;
	controls::Dialog modal = controls::dialog(milktea::slide_down(1).fade(), 120);
	controls::Toasts stack = controls::toasts(milktea::slide_up(1).fade(), 120);
	modal.show();
	stack.push("Saved", SUCCESS, 800);
	assert(!p.motion_frame);
	p.now_ms += 60;
	xray::Node* layer = xray::zstack();
	modal.present("Save", milktea::text("Save?"), layer: layer);
	assert(layer.count() == 1 && p.motion_frame);
	assert(layer.children[0].children[0].shift_y < 0);
	assert(stack.node() != null);
	p.now_ms = 1400;
	p.motion_frame = false;
	assert(stack.node().repaint_ms == 400 && !p.motion_frame);
	modal.finish();
	assert(!modal.open && modal.showing());
	p.now_ms += 60;
	layer = xray::zstack();
	modal.present("Save", milktea::text("Save?"), layer: layer);
	assert(layer.children[0].children[0].shift_y < 0);
	p.now_ms = 1850;
	assert(!modal.showing() && stack.node() && stack.items[0].exiting);
	p.now_ms = 2000;
	p.motion_frame = false;
	assert(stack.node() == null && !p.motion_frame);
}
