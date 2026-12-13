module controls_gui;

import milktea;
import milktea_gui;
import xray;
import std::os::env;

fn bool native_available() => milktea_gui::has_native_fields();
fn xray::Node* name_field(Native* page) => milktea_gui::native_input(&page.name);
fn xray::Node* city_field(Native* page) => milktea_gui::native_select(&page.region);

fn int main() {
	Model m = { };
	String font = env::tget_var("MILKTEA_UI_FONT") ?? "";
	String mono_font = env::tget_var("MILKTEA_MONO_FONT") ?? "";
	int width = milktea_gui::font_cell_width(16, font: font, mono_font: mono_font);
	milktea_gui::run((milktea::Model)&m, {
		.title = "controls", .font = font, .mono_font = mono_font,
		.cols = 720 / width, .rows = 33,
		.cell_w = width, .cell_h = CELL_H,
		.font_size = 16,
		.chrome_rows = 1,
		.chrome_height = CELL_H + 2 * TITLE_PAD_Y,
	});
	return 0;
}
