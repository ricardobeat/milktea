module image_test;

import xray;
import milktea;
import tgp;
import std::core::dstring;
import std::core::mem;

// ============================================================
// xray::image: fitting, the half-block fallback, and the kitty
// graphics path through tgp (captured, no real terminal).
// ============================================================

DString g_out;

fn void capture(String escape) {
	g_out.append_string(escape);
}

fn bool has(String hay, String needle) {
	if (needle.len > hay.len) return false;
	for (sz i = 0; i + needle.len <= hay.len; i++) {
		if (hay[i:needle.len] == needle) return true;
	}
	return false;
}

// A 2x2 image: red, green / blue, white.
fn xray::Image* quad() {
	char[16] px = { 255, 0, 0, 255,  0, 255, 0, 255,  0, 0, 255, 255,  255, 255, 255, 255 };
	return xray::new_image(&px, 2, 2);
}

fn xray::ScreenBuffer* paint(xray::Node* root) {
	root.solve(xray::new_rect(0, 0, 12, 6));
	xray::ScreenBuffer* sb = xray::new_screen_buffer(12, 6);
	sb.paint(root);
	return sb;
}

fn void test_contain_leaves_the_rest_clear() @test {
	xray::Image* img = quad();
	defer img.destroy();
	char[4 * 4 * 2] out;
	img.fit_into(&out, 4, 2, CONTAIN); // a square in a 2:1 box
	assert(out[3] == 0, "left margin is transparent");
	assert(out[(1) * 4 + 3] == 255, "the picture starts a quarter in");
	assert(out[(3) * 4 + 3] == 0, "right margin is transparent");
}

fn void test_cover_fills_the_box() @test {
	xray::Image* img = quad();
	defer img.destroy();
	char[4 * 4 * 2] out;
	img.fit_into(&out, 4, 2, COVER);
	for (sz i = 0; i < 8; i++) assert(out[i * 4 + 3] == 255, "every pixel is covered");
}

fn void test_image_node_keeps_its_aspect() @test {
	xray::Image* img = quad();
	defer img.destroy();
	xray::Node* n = xray::image(img);
	xray::Node* root = xray::vstack().add(n.width(xray::cells(8)));
	root.solve(xray::new_rect(0, 0, 12, 6));
	// Square pixels, cells twice as tall as wide: 8 columns, 4 rows.
	assert(n.rect().h == 4, "height follows the image's aspect, got %d", n.rect().h);
}

fn void test_half_blocks_without_a_backend() @test {
	xray::Image* img = quad();
	defer img.destroy();
	xray::ScreenBuffer* sb = paint(xray::vstack().add(xray::image(img).width(xray::cells(2)).height(xray::cells(1))));
	defer { sb.destroy(); mem::free(sb); }
	assert(sb.cell_at(0, 0).content_str() == "▀", "drawn as half blocks");
}

fn void test_tgp_draws_placeholders_and_placements() @test {
	@pool() {
		g_out = dstring::temp();
		tgp::set_sink(&capture);
		defer tgp::set_sink(null);
		tgp::set_supported_override(true);
		defer tgp::set_supported_override(false);
		milktea::g_manual_alt_screen = true;
		defer milktea::g_manual_alt_screen = false;

		tgp::Session s = tgp::new_session();
		s.enable_images();
		defer xray::image_hooks = {};
		xray::Image* img = quad();
		defer img.destroy();

		xray::Node* pic = xray::image(img).width(xray::cells(4)).height(xray::cells(2));
		xray::Node* fill = xray::vstack().width(xray::cells(6)).height(xray::cells(3))
			.decorate(xray::image_fill(img));
		xray::ScreenBuffer* sb = paint(xray::vstack().add(pic).add(fill));
		defer { sb.destroy(); mem::free(sb); }

		String out = g_out.str_view();
		assert(has(out, "\x1b_Ga=t,"), "the picture is transmitted");
		assert(has(out, ",c=4,r=2"), "its virtual placement spans the node's cells");
		assert(has(out, ",z=-1"), "the fill is placed under the text");
		assert(has(out, ",c=6,r=3"), "the fill covers its node");
		// U+10EEEE is F4 8E BB AE.
		String cell = sb.cell_at(0, 0).content_str();
		assert(cell.len >= 4 && cell[0] == 0xF4 && cell[1] == 0x8E, "the node paints placeholder cells");

		// A frame without the fill takes its placement down.
		sz before = g_out.len();
		xray::ScreenBuffer* sb2 = paint(xray::vstack().add(xray::image(img).width(xray::cells(4)).height(xray::cells(2))));
		defer { sb2.destroy(); mem::free(sb2); }
		assert(has(g_out.str_view()[before..], "a=d,d=i,"), "an unshown fill is removed");
	};
}
