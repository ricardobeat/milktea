// images: xray::image nodes and an image_fill decoration. In a terminal with
// kitty graphics they are real pictures (via tgp); elsewhere they fall back
// to half-block cells. The same model runs in a window (examples/images-gui).
module images;

import milktea;
import xray;
import glaze;
import tgp;
import stb_image;
import std::io;

const String PICTURE = "examples/oiia-player/oiia.png";

struct Model {
	tgp::Session gfx;
	xray::Image* pic;
}

fn xray::Image* load(String path) {
	int w, h, n;
	char* px = stb_image::stbi_load(path.zstr_tcopy(), &w, &h, &n, 4);
	if (!px) {
		char[4] grey = { 0x40, 0x40, 0x40, 0xff };
		return xray::new_image(&grey, 1, 1);
	}
	defer stb_image::stbi_image_free(px);
	return xray::new_image(px[:(sz)w * h * 4], w, h);
}

fn milktea::Cmd Model.init(&self) @dynamic {
	self.pic = load(PICTURE);
	self.gfx = tgp::new_session();
	self.gfx.enable_images();
	return null;
}

fn milktea::Cmd Model.update(&self, milktea::Msg msg) @dynamic {
	if (msg.kind == KEY) {
		if (msg.key.code == ESC || msg.key.code == CTRL_C) return milktea::quit();
		if (msg.key.code == RUNE && msg.key.rune == 'q') return milktea::quit();
	}
	return null;
}

fn milktea::Node* Model.view(&self) @dynamic {
	glaze::Style dim = glaze::style().foreground(xray::color_hex("#8b92a3"));
	glaze::Style bold = glaze::style().foreground(xray::color_hex("#ffffff")).with_bold(true);

	milktea::Node* row = milktea::hstack().with_gap(2);
	xray::ImageFit[3] fits = { COVER, CONTAIN, STRETCH };
	String[3] names = { "cover", "contain", "stretch" };
	for (int i = 0; i < 3; i++) {
		row.add(milktea::vstack().fill(1)
			.add(xray::image(self.pic, fits[i]).height(milktea::cells(10))
				.decorate(xray::solid(xray::color_hex("#1c1f27")).round(10)))
			.add(milktea::text(names[i], dim)));
	}

	// A picture behind text: the decoration fills the node, the text sits on it.
	milktea::Node* hero = milktea::vstack().height(milktea::cells(8)).with_padding(1, 2, 1, 2)
		.decorate(xray::image_fill(self.pic).round(14))
		.add(milktea::text("image_fill", bold))
		.add(milktea::text("text over a picture", bold));

	return milktea::vstack().with_padding(1, 2, 1, 2).with_gap(1)
		.add(milktea::text("xray::image  ·  q to quit", bold))
		.add(row)
		.add(hero);
}
