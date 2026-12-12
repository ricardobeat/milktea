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
