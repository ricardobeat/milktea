module dos_app;

import milktea;
import glaze;
import xray;

// A raised DOS-style button: a colored face with a hard shadow down its right
// edge and along its bottom.
//
// The shadow is a border made of half-block characters, so it is half a cell
// thick rather than a full one — ▌ down the right, ▀ along the bottom, ▘ at
// the corner where they meet. Drawing it as a border means glaze sizes and
// colors it, and the button itself is just a styled string.
const glaze::Border BUTTON_SHADOW = {
	.right = "▌",
	.bottom = "▀",
	.bottom_right = "▘",
};

// Two spaces of padding on each side of the label.
const sz BUTTON_PAD = 2;

struct Button (xray::Content) {
	String label;
	// The face changes with focus; the shadow never does.
	milktea::Color face;
	milktea::Color focused_face;
	milktea::Color text;
	milktea::Color shadow;
	// What the button sits on. The shadow is drawn with half-block characters,
	// so the half of each cell it does not cover shows this through — which is
	// what keeps the shadow from carrying the button's own face color.
	milktea::Color surface;
}

fn Button new_button(String label) {
	return { .label = label };
}

// themed gives this button the active theme's colors. A button is rebuilt each
// frame from model state, so it takes its palette at that point rather than
// storing one that a theme change would leave stale.
fn Button Button.themed(self, Theme* th) {
	Button b = self;
	b.face = th.dim;
	b.focused_face = th.accent;
	b.text = th.ink;
	b.shadow = th.shadow;
	b.surface = th.panel;
	return b;
}

fn glaze::Style Button.style(&self) {
	return {
		.fg = self.text,
		.bg = self.face,
		.border = BUTTON_SHADOW,
		.border_color = self.shadow,
		.border_bg = self.surface,
		.pad_left = BUTTON_PAD,
		.pad_right = BUTTON_PAD,
	};
}

fn String Button.view(&self) => self.style().render(self.label);

// focus_node is the button as a focusable node identified by id. The face, shadow
// and padding are the node's box and the label takes its colour from it, so
// focus only has to swap the face (see xray::Node.style's focus).
fn xray::Node* Button.focus_node(&self, void* id) {
	return milktea::text(self.label)
		.style(self.style(), focus: { .bg = self.focused_face })
		.width(milktea::cells(self.measure_width(2)))
		.height(milktea::cells(2))
		.ref(id)
		.key(self.label.trim()).role(BUTTON)
		.focusable();
}

// The face is one row; the shadow along the bottom adds another.
fn sz Button.measure(&self, sz width) @dynamic => 2;

// The label, its padding, and the shadow down the right edge.
fn sz Button.measure_width(&self, sz height) @dynamic {
	return glaze::string_width(self.label) + BUTTON_PAD * 2 + 1;
}

fn String Button.render(&self, xray::Rect r) @dynamic => self.view();

fn xray::Node* Button.node(&self) => xray::content_node(self);
