// GUI entrypoint for the images example (see examples/images).
module images;

import milktea;
import milktea_gui;

fn int main() {
	Model m;
	milktea_gui::run((milktea::Model)&m, {
		.title = "images (gui)",
		.cols = 90, .rows = 26,
		.cell_w = 10, .cell_h = 19,
		.font_size = 17,
	});
	return 0;
}
