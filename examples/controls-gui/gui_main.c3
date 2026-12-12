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
	String label_font = env::tget_var("MILKTEA_LABEL_FONT") ?? "";
	int width = milktea_gui::font_cell_width(16, label_font: label_font);
	milktea_gui::run((milktea::Model)&m, {
		.title = "controls", .label_font = label_font,
		.cols = 720 / width, .rows = 33,
		.cell_w = width, .cell_h = CELL_H,
		.font_size = 16,
		.chrome_rows = 1,
		.chrome_height = CELL_H + 2 * TITLE_PAD_Y,
	});
	return 0;
}
