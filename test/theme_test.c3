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
