module boba::controls;

import milktea;
import glaze;
import dye;
import xray;

// Start from a preset and override only the values your component needs.
// Ink is the contrast color on accent fills and the default recessed surface.
struct Theme {
	milktea::Color text, muted, accent, ink, face, edge, panel;
	milktea::Color background, danger, success;
	ButtonStyle button;
	FieldStyle field;
	float panel_radius, popup_radius;
	sz label_gap;
	// Optional overrides for light surfaces with pastel accents.
	milktea::Color recessed, accent_text, depth_shadow;
	bool flat;
	// Absolute points per side. -1 uses the preset's per-control widths.
	sz padding_x;
	LabelPadding labels;
}

fn milktea::Color Theme.well(self) => self.recessed.kind != NONE ? self.recessed : self.ink;
fn milktea::Color Theme.emphasis(self) => self.accent_text.kind != NONE ? self.accent_text : self.accent;

fn milktea::Color Theme.shadow_color(self, char opacity) {
	return self.depth_shadow.kind != NONE ? self.depth_shadow : dye::color_rgba(0, 0, 0, opacity);
}

// Flat controls keep their shape and state fills. Overlays can still cast a shadow.
fn xray::Decoration Theme.control_face(self, xray::Decoration shape) {
	if (self.flat) shape.shadow = shape.inner_shadow = false;
	return shape;
}

struct LabelPadding {
	sz button, wide, regular, compact, row, title;
}

const LabelPadding STANDARD_LABELS = {
	.button = 16, .wide = 14, .regular = 10, .compact = 9, .row = 8, .title = 0,
};

fn sz Theme.label_pad_x(self, sz preset) => self.padding_x < 0 ? preset : self.padding_x;

fn xray::Decoration xray::Decoration.label_padding(self, Theme t, sz vertical, sz horizontal) {
	sz pad = t.label_pad_x(horizontal);
	return self.padding(vertical, pad, vertical, pad);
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

// Resolve the highlight against the panel before ANSI rendering so both
// backends use the same softer version of the active button color.
fn milktea::Color Theme.highlight(self) {
	milktea::Color fill = self.accent;
	fill.a = (char)((int)fill.effective_alpha() * 4 / 5);
	return fill.blend_over(self.panel);
}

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
	.padding_x = -1, .labels = STANDARD_LABELS,
};

const Theme PAPER = {
	.text       = { .kind = TRUECOLOR, .r = 0x29, .g = 0x2e, .b = 0x37 },
	.muted      = { .kind = TRUECOLOR, .r = 0x55, .g = 0x5e, .b = 0x6b },
	.accent     = { .kind = TRUECOLOR, .r = 0x36, .g = 0x5d, .b = 0x9b },
	.ink        = { .kind = TRUECOLOR, .r = 0xf3, .g = 0xf4, .b = 0xf5 },
	.face       = { .kind = TRUECOLOR, .r = 0xd8, .g = 0xdc, .b = 0xe1 },
	.edge       = { .kind = TRUECOLOR, .r = 0xad, .g = 0xb4, .b = 0xbe },
	.panel      = { .kind = TRUECOLOR, .r = 0xe8, .g = 0xea, .b = 0xed },
	.background = { .kind = TRUECOLOR, .r = 0xd9, .g = 0xdd, .b = 0xe1 },
	.danger     = { .kind = TRUECOLOR, .r = 0xb3, .g = 0x28, .b = 0x45 },
	.success    = { .kind = TRUECOLOR, .r = 0x23, .g = 0x71, .b = 0x4a },
	.button = { .radius = 4, .top = 4, .bottom = 3 },
	.field = { .radius = 5, .pad_x = 10, .pad_y = 7 },
	.panel_radius = 7, .popup_radius = 6, .label_gap = 7,
	.padding_x = -1, .labels = STANDARD_LABELS,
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
	.padding_x = -1, .labels = STANDARD_LABELS,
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
	.padding_x = -1, .labels = STANDARD_LABELS,
};

const Theme NEO = {
	.text       = { .kind = TRUECOLOR, .r = 0x34, .g = 0x2e, .b = 0x50 },
	.muted      = { .kind = TRUECOLOR, .r = 0x68, .g = 0x61, .b = 0x82 },
	.accent     = { .kind = TRUECOLOR, .r = 0xb9, .g = 0xae, .b = 0xff },
	.ink        = { .kind = TRUECOLOR, .r = 0x2a, .g = 0x20, .b = 0x47 },
	.face       = { .kind = TRUECOLOR, .r = 0xdc, .g = 0xe7, .b = 0xff },
	.edge       = { .kind = TRUECOLOR, .r = 0xde, .g = 0xda, .b = 0xf0 },
	.panel      = { .kind = TRUECOLOR, .r = 0xfc, .g = 0xfb, .b = 0xff },
	.background = { .kind = TRUECOLOR, .r = 0xee, .g = 0xea, .b = 0xfb },
	.danger     = { .kind = TRUECOLOR, .r = 0xff, .g = 0xbb, .b = 0xb0 },
	.success    = { .kind = TRUECOLOR, .r = 0x72, .g = 0xd7, .b = 0xba },
	.button = { .radius = 16, .top = 4, .bottom = 3 },
	.field = { .radius = 18, .pad_x = 14, .pad_y = 7 },
	.panel_radius = 20, .popup_radius = 18, .label_gap = 7,
	.recessed = { .kind = TRUECOLOR, .r = 0xf1, .g = 0xee, .b = 0xfa },
	.accent_text = { .kind = TRUECOLOR, .r = 0x60, .g = 0x47, .b = 0xa2 },
	.depth_shadow = { .kind = TRUECOLOR, .r = 0x44, .g = 0x2c, .b = 0x84, .a = 32 },
	.flat = true, .padding_x = -1,
	.labels = { .button = 20, .wide = 18, .regular = 14, .compact = 13, .row = 12, .title = 4 },
};
