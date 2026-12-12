module boba::controls;

import milktea;
import glaze;

// Start from a preset and override only the values your component needs.
// Ink is the recessed surface and the contrasting text on accent fills.
struct Theme {
	glaze::Color text, muted, accent, ink, face, edge, panel;
	glaze::Color background, danger, success;
	ButtonStyle button;
	FieldStyle field;
	float panel_radius, popup_radius;
	sz label_gap;
}

struct ButtonStyle {
	float radius;
	sz top, bottom;
}

struct FieldStyle {
	float radius;
	sz pad_x, pad_y;
}

fn Theme current_theme() => milktea::theme(DARK);

const Theme DARK = {
	.text       = { .kind = TRUECOLOR, .r = 0xcd, .g = 0xd6, .b = 0xf4 },
	.muted      = { .kind = TRUECOLOR, .r = 0x9a, .g = 0xa2, .b = 0xbd },
	.accent     = { .kind = TRUECOLOR, .r = 0x89, .g = 0xb4, .b = 0xfa },
	.ink        = { .kind = TRUECOLOR, .r = 0x11, .g = 0x11, .b = 0x1b },
	.face       = { .kind = TRUECOLOR, .r = 0x3a, .g = 0x3a, .b = 0x52 },
	.edge       = { .kind = TRUECOLOR, .r = 0x45, .g = 0x47, .b = 0x5a },
	.panel      = { .kind = TRUECOLOR, .r = 0x27, .g = 0x27, .b = 0x3a },
	.background = { .kind = TRUECOLOR, .r = 0x1e, .g = 0x1e, .b = 0x2e },
	.danger     = { .kind = TRUECOLOR, .r = 0xf3, .g = 0x8b, .b = 0xa8 },
	.success    = { .kind = TRUECOLOR, .r = 0xa6, .g = 0xe3, .b = 0xa1 },
	.button = { .radius = 5, .top = 4, .bottom = 3 },
	.field = { .radius = 6, .pad_x = 10, .pad_y = 7 },
	.panel_radius = 8, .popup_radius = 7, .label_gap = 7,
};

const Theme PAPER = {
	.text       = { .kind = TRUECOLOR, .r = 0x25, .g = 0x2e, .b = 0x42 },
	.muted      = { .kind = TRUECOLOR, .r = 0x58, .g = 0x66, .b = 0x7c },
	.accent     = { .kind = TRUECOLOR, .r = 0x22, .g = 0x55, .b = 0xb2 },
	.ink        = { .kind = TRUECOLOR, .r = 0xff, .g = 0xff, .b = 0xff },
	.face       = { .kind = TRUECOLOR, .r = 0xe0, .g = 0xe7, .b = 0xf2 },
	.edge       = { .kind = TRUECOLOR, .r = 0xb1, .g = 0xbf, .b = 0xd4 },
	.panel      = { .kind = TRUECOLOR, .r = 0xf4, .g = 0xf7, .b = 0xfc },
	.background = { .kind = TRUECOLOR, .r = 0xe7, .g = 0xed, .b = 0xf6 },
	.danger     = { .kind = TRUECOLOR, .r = 0xb3, .g = 0x28, .b = 0x45 },
	.success    = { .kind = TRUECOLOR, .r = 0x23, .g = 0x71, .b = 0x4a },
	.button = { .radius = 4, .top = 4, .bottom = 3 },
	.field = { .radius = 5, .pad_x = 10, .pad_y = 7 },
	.panel_radius = 7, .popup_radius = 6, .label_gap = 7,
};

const Theme PINE = {
	.text       = { .kind = TRUECOLOR, .r = 0xd9, .g = 0xef, .b = 0xe8 },
	.muted      = { .kind = TRUECOLOR, .r = 0x9e, .g = 0xbe, .b = 0xb5 },
	.accent     = { .kind = TRUECOLOR, .r = 0x69, .g = 0xdf, .b = 0xb2 },
	.ink        = { .kind = TRUECOLOR, .r = 0x08, .g = 0x1e, .b = 0x1b },
	.face       = { .kind = TRUECOLOR, .r = 0x28, .g = 0x49, .b = 0x40 },
	.edge       = { .kind = TRUECOLOR, .r = 0x41, .g = 0x67, .b = 0x5f },
	.panel      = { .kind = TRUECOLOR, .r = 0x19, .g = 0x36, .b = 0x31 },
	.background = { .kind = TRUECOLOR, .r = 0x10, .g = 0x27, .b = 0x23 },
	.danger     = { .kind = TRUECOLOR, .r = 0xff, .g = 0x9d, .b = 0x86 },
	.success    = { .kind = TRUECOLOR, .r = 0xc4, .g = 0xdf, .b = 0x80 },
	.button = { .radius = 2, .top = 4, .bottom = 3 },
	.field = { .radius = 3, .pad_x = 10, .pad_y = 7 },
	.panel_radius = 5, .popup_radius = 4, .label_gap = 7,
};

const Theme PLUM = {
	.text       = { .kind = TRUECOLOR, .r = 0xf4, .g = 0xe3, .b = 0xfa },
	.muted      = { .kind = TRUECOLOR, .r = 0xc2, .g = 0xa5, .b = 0xce },
	.accent     = { .kind = TRUECOLOR, .r = 0xe3, .g = 0xa8, .b = 0xff },
	.ink        = { .kind = TRUECOLOR, .r = 0x21, .g = 0x13, .b = 0x29 },
	.face       = { .kind = TRUECOLOR, .r = 0x53, .g = 0x33, .b = 0x5c },
	.edge       = { .kind = TRUECOLOR, .r = 0x77, .g = 0x4f, .b = 0x7e },
	.panel      = { .kind = TRUECOLOR, .r = 0x37, .g = 0x23, .b = 0x3f },
	.background = { .kind = TRUECOLOR, .r = 0x29, .g = 0x18, .b = 0x32 },
	.danger     = { .kind = TRUECOLOR, .r = 0xff, .g = 0x91, .b = 0xaa },
	.success    = { .kind = TRUECOLOR, .r = 0x77, .g = 0xe3, .b = 0xcc },
	.button = { .radius = 8, .top = 4, .bottom = 3 },
	.field = { .radius = 9, .pad_x = 10, .pad_y = 7 },
	.panel_radius = 11, .popup_radius = 10, .label_gap = 7,
};
