module xray;

import dye;

import std::math;

// Decoration is a node-level background a GUI backend paints with real vector
// graphics: rounded corners, a solid or gradient fill, a border and a drop
// shadow, all measured in points rather than cells.
//
// A terminal build ignores it entirely — the node's cells still paint their own
// background and text — so one view keeps running in both hosts; only the GUI
// has the pixels to show it. It replaces the node's own cell backgrounds, before its glyphs
// and children. Child backgrounds and later siblings paint over it.
//
// A decoration extends the node's style rather than standing beside it: a
// solid one with no colour of its own (solid()) is filled with the node's
// background as the style paints it this frame, focus and hover included,
// so the style says what colour and the decoration says what shape.
//
// Gradient geometry is normalised to the node's rect (0..1 on each axis), so
// one Decoration survives the node being laid out at a different size.
enum Symbol : char {
	CHEVRON_DOWN, CHEVRON_UP, CHEVRON_RIGHT, CHEVRON_LEFT, STAR, STAR_OUTLINE,
	CHECKMARK, CROSS, EXCLAMATION, DOT
}

fn Decoration symbol(Symbol shape, dye::Color color) => { .kind = SYMBOL, .shape = shape, .color = color };

enum DecorationKind : char {
	NONE,   // nothing to draw
	SOLID,  // color fills the whole shape
	LINEAR, // color -> color2 along (x1, y1)-(x2, y2)
	RADIAL, // color at the focal point -> color2 at the outer circle
	IMAGE,  // image fills the shape, placed as fit says
	SYMBOL, // a scalable, centered control icon
}

struct Decoration {
	// The rect the decoration applies to. Ignored on a node (the solver owns
	// the geometry); filled in by the paint traversal from the solved rect.
	Rect rect;
	bool pixel_rect;
	sz pad_top, pad_right, pad_bottom, pad_left;
	bool has_padding, has_gap, has_width, has_height;
	sz gap_px, width_px, height_px;

	DecorationKind kind;
	Symbol shape;
	dye::Color color;
	dye::Color color2;

	// IMAGE: the picture and how it fills the shape. zoom (0 = none) scales
	// the image about where fit centred it, then pan_x and pan_y move it, in
	// points: for showing part of a picture blown up, clipped to the shape.
	Image* image;
	ImageFit fit;
	float zoom;
	float pan_x;
	float pan_y;

	// Corner radius in points. 0 gives square corners.
	float radius;

	// Linear gradient endpoints, normalised to the rect.
	float x1;
	float y1;
	float x2;
	float y2;

	// Radial gradient: centre and focal point normalised to the rect, and the
	// outer radius as a fraction of the rect's shorter side (0 = half of it,
	// so the gradient reaches the nearest edge; >0 stretches past it).
	float cx;
	float cy;
	float fx;
	float fy;
	float r;

	// Border drawn inside the rect, in points.
	float border;
	dye::Color border_color;

	// Drop shadow: offset in points, blur radius in points, colour with the
	// alpha it should composite at. Blur follows CSS: the edge fades over
	// blur points either side, a Gaussian with a sigma of blur / 2. Spread
	// grows the shape before it is blurred.
	bool shadow;
	float shadow_dx;
	float shadow_dy;
	float shadow_blur;
	float shadow_spread;
	dye::Color shadow_color;

	// Inner shadow: the same, cast inward from the shape's edges and clipped
	// to it, as if the shape were a hole the light falls into. Spread pulls
	// the edge further in.
	bool inner_shadow;
	float inner_dx;
	float inner_dy;
	float inner_blur;
	float inner_spread;
	dye::Color inner_color;
}

// solid fills the shape with one colour.
// solid fills the shape with c. With no colour it fills with the node's own
// background — its style's bg, with focus and hover applied — so the
// decoration only adds the shape: solid().round(4) is the style's bg with
// rounded corners, and a hover bg recolours it.
fn Decoration solid(dye::Color c = {}) {
	Decoration d;
	d.kind = DecorationKind.SOLID;
	d.color = c;
	return d;
}

// linear runs colour to colour2 across the shape at the given angle in degrees
// (0 = left to right, 90 = top to bottom).
fn Decoration linear(dye::Color a, dye::Color b, float angle_deg = 90.0) {
	Decoration d;
	d.kind = DecorationKind.LINEAR;
	d.color = a;
	d.color2 = b;
	float rad = angle_deg * (float)math::PI / 180.0f;
	float dx = math::cos(rad);
	float dy = math::sin(rad);
	d.x1 = 0.5f - dx * 0.5f;
	d.y1 = 0.5f - dy * 0.5f;
	d.x2 = 0.5f + dx * 0.5f;
	d.y2 = 0.5f + dy * 0.5f;
	return d;
}

// radial runs colour (at the focal point) to colour2 at the outer circle. The
// focal point is normalised to the rect, so (0.3, 0.3) gives the soft highlight
// a lit button has.
fn Decoration radial(dye::Color a, dye::Color b, float focal_x = 0.5f, float focal_y = 0.5f) {
	Decoration d;
	d.kind = DecorationKind.RADIAL;
	d.color = a;
	d.color2 = b;
	d.cx = 0.5f;
	d.cy = 0.5f;
	d.fx = focal_x;
	d.fy = focal_y;
	return d;
}

// image_fill fills the shape with img, the way CSS background-image does: a
// picture behind the node's text and children. A terminal with kitty
// graphics shows it under the cells (see xray::image_hooks); others skip it.
fn Decoration image_fill(Image* img, ImageFit fit = COVER) {
	Decoration d;
	d.kind = DecorationKind.IMAGE;
	d.image = img;
	d.fit = fit;
	return d;
}

// zoomed scales an IMAGE decoration's picture by zoom about its centre and
// moves it by pan_x, pan_y points; what leaves the shape is clipped.
fn Decoration Decoration.zoomed(self, float zoom, float pan_x, float pan_y) {
	Decoration d = self;
	d.zoom = zoom;
	d.pan_x = pan_x;
	d.pan_y = pan_y;
	return d;
}

fn Decoration Decoration.round(self, float radius) {
	Decoration d = self;
	d.radius = radius;
	return d;
}

fn Decoration Decoration.with_border(self, float width, dye::Color c) {
	Decoration d = self;
	d.border = width;
	d.border_color = c;
	return d;
}

fn Decoration Decoration.with_shadow(self, float dx, float dy, float blur, dye::Color c, float spread = 0) {
	Decoration d = self;
	d.shadow = true;
	d.shadow_dx = dx;
	d.shadow_dy = dy;
	d.shadow_blur = blur;
	d.shadow_spread = spread;
	d.shadow_color = c;
	return d;
}

fn Decoration Decoration.with_inner_shadow(self, float dx, float dy, float blur, dye::Color c, float spread = 0) {
	Decoration d = self;
	d.inner_shadow = true;
	d.inner_dx = dx;
	d.inner_dy = dy;
	d.inner_blur = blur;
	d.inner_spread = spread;
	d.inner_color = c;
	return d;
}

// Extra GUI inset in logical pixels; cell constraints size the box before it.
fn Decoration Decoration.padding(self, sz top, sz right, sz bottom, sz left) {
	self.has_padding = true;
	self.pad_top = top > 0 ? top : 0;
	self.pad_right = right > 0 ? right : 0;
	self.pad_bottom = bottom > 0 ? bottom : 0;
	self.pad_left = left > 0 ? left : 0;
	return self;
}

// Explicit dimensions are outer sizes in points. Zero is a valid override.
fn Decoration Decoration.width(self, sz points) {
	self.has_width = true;
	self.width_px = points > 0 ? points : 0;
	return self;
}

fn Decoration Decoration.height(self, sz points) {
	self.has_height = true;
	self.height_px = points > 0 ? points : 0;
	return self;
}

fn Decoration Decoration.gap(self, sz points) {
	self.has_gap = true;
	self.gap_px = points > 0 ? points : 0;
	return self;
}
