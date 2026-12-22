// stir — milk swirling in a cup of tea.
//
// Move the mouse to stir. The arrow keys, or a click, pick another tea.
// fluid.c3 moves the milk, and this file draws it.
module stir;

import milktea;
import xray;
import std::math;

struct Tea {
	String name;
	String color;
}

const Tea[*] TEAS = {
	{ "Thai tea", "#ff6a2b" },
	{ "Strawberry", "#ff7d9c" },
	{ "Taro", "#a98bff" },
	{ "Matcha", "#8fcb3f" },
	{ "Mango", "#ffc02e" },
};
const String INK = "#1b0d08";
const String MILK = "#fffaf2";
const sz SHADES = 12; // steps between tea and milk

struct App {
	xray::ScreenBuffer* cup;
	Fluid fluid;
	sz pick;
	sz stepped_at;
	float mouse_x, mouse_y; // where the mouse was, on the current's grid
	bool stirring;
}

fn milktea::Cmd App.init(&self) @dynamic {
	self.cup = xray::new_screen_buffer(1, 1);
	self.stepped_at = milktea::frame_ms();
	return milktea::tick(milktea::FRAME_MS);
}

fn void App.on_destroy(&self) @dynamic {
	self.fluid.free();
	self.cup.destroy();
	mem::free(self.cup);
}

fn milktea::Cmd App.update(&self, milktea::Msg msg) @dynamic {
	switch (msg.kind) {
		case WINDOW_SIZE:
			self.cup.resize(msg.window_size.width, msg.window_size.height);
			self.fluid.fill(self.cup.width, self.cup.height);
		case TICK:
			sz passed = milktea::frame_ms() - self.stepped_at;
			self.stepped_at += passed;
			self.fluid.step(min(passed, 33) / 1000.0f);
			return milktea::tick(milktea::FRAME_MS);
		case MOUSE:
			self.stir(msg.mouse.col / 2.0f, msg.mouse.row);
		case KEY:
			switch (msg.key.code) {
				case LEFT:  self.pick = (self.pick + TEAS.len - 1) % TEAS.len;
				case RIGHT: self.pick = (self.pick + 1) % TEAS.len;
				case ESC:
				case CTRL_C: return milktea::quit();
				default:
			}
		default:
	}
	return null;
}

// stir pushes the tea the way the mouse moved.
fn void App.stir(&self, float x, float y) {
	if (self.stirring) {
		self.fluid.push(x, y, { (x - self.mouse_x) * 12, (y - self.mouse_y) * 12 }, radius: 3.5);
	}
	self.stirring = true;
	self.mouse_x = x;
	self.mouse_y = y;
}

fn milktea::Node* App.view(&self) @dynamic {
	bool narrow = self.cup.width < 100;
	self.draw_cup();
	return milktea::zstack()
		.add(milktea::canvas(self.cup))
		.add(milktea::hstack()
			.with_justify(JUSTIFY_END)
			.with_align(ALIGN_END)
			.with_padding(1, narrow ? 2 : 5, 2, 2)
			.add(self.menu(narrow ? 1 : 2)));
}

fn milktea::Node* App.menu(&self, sz pad) {
	milktea::Node* menu = milktea::hstack();
	foreach (i, tea : TEAS) {
		milktea::Node* item = milktea::text(tea.name)
			.style({
				.fg = color::hex(tea.color),
				.bg = color::hex(INK),
				.pad_top = 1,
				.pad_right = pad,
				.pad_bottom = 1,
				.pad_left = pad,
			}, hover: { .fg = color::hex(INK), .bg = color::hex(MILK) })
			.id(tea.name)
			.ref(self)
			.with_index(i)
			.on_click(&picked);
		if (i == self.pick) item.style({ .fg = color::hex(INK), .bg = color::hex(MILK) });
		menu.add(item);
	}
	return menu;
}

fn void picked(void* app, String name, sz col, sz row) {
	((App*)app).pick = xray::event_index();
}

// How much milk turns on each dot of two neighbouring cells. The levels are
// spread out, so an area that is part milk comes out evenly dotted.
const float[4][4] DITHER = {
	{ 0.10, 0.58, 0.22, 0.70 },
	{ 0.82, 0.34, 0.94, 0.46 },
	{ 0.28, 0.76, 0.16, 0.64 },
	{ 0.99, 0.52, 0.88, 0.40 },
};
// The bit each dot has in a braille character.
const char[2][4] BRAILLE = { { 1, 8 }, { 2, 16 }, { 4, 32 }, { 64, 128 } };

// draw_cup paints the milk. A cell whose halves differ is on an edge, and shows
// both shades with a half block. Any other cell is dots of milk on one shade.
fn void App.draw_cup(&self) {
	milktea::Color milk = color::hex(MILK);
	milktea::Color[SHADES + 1] shades;
	foreach (i, &shade : shades) *shade = color::blend_luv(color::hex(TEAS[self.pick].color), milk, i / (double)SHADES);

	for (sz row = 0; row < self.cup.height; row++) {
		for (sz col = 0; col < self.cup.width; col++) {
			char dots;
			float[2] halves;
			for (sz y = 0; y < 4; y++) {
				for (sz x = 0; x < 2; x++) {
					float level = self.fluid.milk.at[(row * 4 + y) * self.fluid.milk.w + col * 2 + x];
					halves[y / 2] += level / 4;
					if (level > DITHER[y][(col * 2 + x) % 4]) dots |= BRAILLE[y][x];
				}
			}
			sz top = shade_of(halves[0]);
			sz bottom = shade_of(halves[1]);
			xray::Style style = xray::default_style().set_bg(shades[bottom]);
			if (top != bottom) {
				self.cup.set_cell(col, row, xray::new_cell("▀", 1, style.set_fg(shades[top])));
			} else {
				char[3] glyph = { 0xe2, 0xa0 | (dots >> 6), 0x80 | (dots & 0x3f) }; // U+2800 plus the dots
				self.cup.set_cell(col, row, xray::new_cell((String)glyph[..], 1, style.set_fg(milk)));
			}
		}
	}
}

// shade_of leaves thin milk as plain tea, and thick milk as plain milk.
fn sz shade_of(float milk) => (sz)(math::clamp((milk - 0.35f) / 0.5f, 0.0f, 1.0f) * SHADES);

fn int main() {
	App app;
	return milktea::@run(&app, {
		.alt_screen = true,
		.mouse_mode = MOUSE_MODE_ALL_MOTION,
	});
}
