module counter;
import milktea;
import milktea_embed;
import glaze;
import xray;
import std::core::string;

struct Counter (milktea::Model) {
	sz count;
}

fn milktea::Cmd Counter.update(&self, milktea::Msg msg) @dynamic {
	if (msg.kind == KEY && msg.key.code == RUNE && msg.key.rune == ' ') self.count++;
	return null;
}

fn void increment(void* data, String name, sz x, sz y) {
	Counter* counter = data;
	counter.count++;
}

fn xray::Node* Counter.view(&self) @dynamic {
	glaze::Style title = glaze::style().foreground(glaze::color_hex("#b9bfe0"));
	glaze::Style button = glaze::style().foreground(glaze::color_hex("#182238"))
		.background(glaze::color_hex("#94e4cc"));
	xray::Node* panel = xray::vstack().with_gap(1).with_padding(0, 0, 0, 3);
	panel.add(milktea::text("MILKTEA   /   EMBEDDED UI", title).height(xray::cells(1)));
	panel.add(milktea::text(string::tformat("Count   %d", self.count)).height(xray::cells(1)));
	panel.add(milktea::text("   + Add one   ", button).height(xray::cells(1)).width(xray::cells(15))
		.pointer(HAND).ref(self).on_activate(&increment));
	panel.add(milktea::text("Click or press Space", title).height(xray::cells(1)));
	return xray::vstack().add(milktea::text("").height(xray::cells(2))).add(panel);
}

fn void Counter.on_destroy(&self) @dynamic => mem::free(self);

fn Surface* counter_create() @export @cname("counter_create") {
	return milktea_embed::create(mem::new(Counter), 480, 260, { .font_size = 18, .cell_w = 11, .cell_h = 24 });
}
