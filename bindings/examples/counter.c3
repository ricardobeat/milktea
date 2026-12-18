// The model every host example draws. It uses each thing a host renderer has
// to handle: glyph quads, decorations (a rounded, bordered button), a clip
// (the history list, scrolled half a row), and keys that are not text.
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
	if (msg.kind != KEY || msg.key.action == KEY_RELEASE) return null;
	switch (msg.key.code) {
		case RUNE: if (msg.key.rune == ' ') self.count++;
		case UP: case ENTER: self.count++;
		case DOWN: if (self.count > 0) self.count--;
		case BACKSPACE: self.count = 0;
		default: break;
	}
	return null;
}

fn void increment(void* data, String name, sz x, sz y) {
	Counter* counter = data;
	counter.count++;
}

fn xray::Node* Counter.view(&self) @dynamic {
	glaze::Style title = glaze::style().foreground(color::hex("#b9bfe0"));
	glaze::Style button = glaze::style().foreground(color::hex("#182238"));
	xray::Node* panel = xray::vstack().with_gap(1).with_padding(0, 0, 0, 3);
	panel.add(milktea::text("MILKTEA   /   EMBEDDED UI", title).height(xray::cells(1)));
	xray::Node* row = xray::hstack().with_gap(3).height(xray::cells(1));
	row.add(milktea::text(string::tformat("Count   %d", self.count)).width(xray::cells(12)));
	row.add(milktea::text("   + Add one   ", button).width(xray::cells(15))
		.decorate(xray::solid(color::hex("#94e4cc")).round(6).with_border(2, color::hex("#e8fff8")))
		.pointer(HAND).ref(self).on_activate(&increment));
	panel.add(row);
	// The last counts, shifted up half a row: the list clips its top and bottom rows.
	String history = string::tformat("  was %d\n  was %d\n  was %d", self.count, self.count - 1, self.count - 2);
	panel.add(milktea::text(history, title).height(xray::cells(2)).width(xray::cells(30)).scroll_shift(12));
	panel.add(milktea::text("Click, Space, Up/Down, Backspace", title).height(xray::cells(1)));
	return xray::vstack().add(milktea::text("").height(xray::cells(1))).add(panel);
}

fn void Counter.on_destroy(&self) @dynamic => mem::free(self);

fn Surface* counter_create() @export @cname("counter_create") {
	return milktea_embed::create(mem::new(Counter), 480, 260, { .font_size = 18, .cell_w = 11, .cell_h = 24 });
}
