module theme_test;
import milktea;

struct ChartTheme { sz spacing; }
struct LegendTheme { sz columns; }

fn ChartTheme chart_theme() => milktea::theme((ChartTheme){ .spacing = 1 });

fn sz early_exit() {
	milktea::@with_theme((ChartTheme){ 5 }) {
		return chart_theme().spacing;
	};
}

fn void test_theme_scopes_are_typed_and_restore_on_return() @test {
	assert(chart_theme().spacing == 1);
	milktea::@with_theme((ChartTheme){ 3 }) {
		milktea::@with_theme((LegendTheme){ 2 }) {
			assert(milktea::theme((LegendTheme){}).columns == 2);
			assert(chart_theme().spacing == 3);
			assert(early_exit() == 5);
			assert(chart_theme().spacing == 3);
		};
		assert(milktea::theme((LegendTheme){}).columns == 0);
	};
	assert(chart_theme().spacing == 1);
}

import boba;
import boba::controls;
import xray;

fn void test_controls_and_custom_widgets_can_share_and_override_presets() @test {
	boba::Table table = boba::new_table();
	table.add_column("Title", 8);
	table.add_row("one");
	table.add_row("two");
	table.cursor = 1;
	controls::Theme custom = controls::PINE;
	custom.button.radius = 3;
	milktea::@with_theme(custom) {
		xray::Node* button = controls::button("Save");
		assert(button.box.bg.r == custom.face.r && button.decoration.radius == 3);
		assert(controls::button("Save", t: controls::PAPER).box.bg.r == controls::PAPER.face.r);
		milktea::@with_theme(controls::PLUM) {
			table.apply_theme();
			assert(table.cursor_style.bg.g == controls::PLUM.highlight().g);
		};
		table.apply_theme();
		assert(table.cursor_style.bg.g == custom.highlight().g && table.cursor == 1);
	};
	assert(controls::current_theme().face.r == controls::DARK.face.r);
}

fn void test_neo_keeps_depth_on_overlays_and_flat_control_faces() @test {
	milktea::Program p;
	milktea::Program* previous = milktea::g_program;
	milktea::g_program = &p;
	defer milktea::g_program = previous;
	p.layout_metrics = xray::pixel_metrics(8, 18);
	milktea::@with_theme(controls::NEO) {
		xray::Node* button = controls::button("Save");
		assert(button.decoration.radius >= 13 && !button.decoration.shadow && !button.decoration.inner_shadow);
		assert(controls::NEO.emphasis().r < controls::NEO.accent.r);
		assert(controls::NEO.well().r > controls::NEO.ink.r);
		controls::Toasts stack;
		stack.push("Saved", SUCCESS, 0);
		xray::Node* notice = stack.node().children[0];
		assert(notice.decoration.shadow && notice.decoration.shadow_color.a == controls::NEO.depth_shadow.a);
		assert(notice.decoration.pad_left > notice.decoration.pad_top);
		notice.solve({ .w = 200, .h = 32 }, p.layout_metrics);
		assert(notice.child_rect(0).w == 18 && notice.child_rect(2).w == 11);
	};
}

fn void test_label_spacing_is_theme_owned_and_keeps_cell_widths() @test {
	milktea::Program p;
	milktea::Program* previous = milktea::g_program;
	milktea::g_program = &p;
	defer milktea::g_program = previous;
	assert(controls::button("Save", t: controls::DARK).decoration.pad_left == 16);
	assert(controls::button("Save", t: controls::NEO).decoration.pad_left == 20);
	assert(controls::badge("Draft", controls::NEO).decoration.pad_right == 14);
	controls::Theme t = controls::NEO;
	t.labels.button = 18;
	assert(controls::button("Save", t: t).decoration.pad_right == 18);
	foreach (sz pad : { 0, 3, 12 }) {
		t.padding_x = pad;
		p.layout_metrics = xray::pixel_metrics(8, 18);
		xray::Node* button = controls::button("Save", t: t);
		xray::Node* badge = controls::badge("Draft", t);
		xray::Node* row = xray::hstack().add(button).add(badge);
		row.solve({ .w = 300, .h = 25 }, p.layout_metrics);
		assert(button.rect().w == 32 + 2 * pad && button.rect().h == 25);
		assert(badge.rect().w == 40 + 2 * pad);
		row.solve({ .w = 40, .h = 1 });
		assert(button.rect().w == 6 && badge.rect().w == 7);
	}
}
