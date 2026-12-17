module milktea;

import xray;
import glaze;
import std::core::mem;

// Node.style gives a node a background, a border, padding and a text colour
// from a glaze::Style — the ergonomic surface most views use. It converts
// the style to an xray::Box (the paint-only subset xray itself knows about)
// and calls xray's native Node.with_box, then sets fg/hover_fg/focus_fg,
// which are plain xray::Node fields outside the box.
//
// This lives in milktea, not xray, because xray must not depend on glaze
// (so it can be used without it — see xray::box_paint_hook). Everything it
// writes is a plain xray field, so the node stays an ordinary node, and a
// tree built this way paints correctly whether or not milktea ever runs it
// — see init_box_paint_hook below.
//
// See xray::Node.with_box for the full doc on padding accumulation, hover
// and focus semantics; this only adds fg handling on top.
fn xray::Node* xray::Node.style(&self, glaze::Style s, glaze::Style hover = {}, glaze::Style focus = {},
		glaze::Style pressed = {}, glaze::Style disabled = {}) {
	if (state_paints(pressed)) self.pressed_paint = state_paint(pressed);
	if (state_paints(disabled)) self.disabled_paint = state_paint(disabled);
	self.with_box(style_to_box(s), style_to_box(hover), style_to_box(focus));
	if (s.fg.kind != milktea::ColorKind.NONE) self.fg = s.fg;
	if (hover.fg.kind != milktea::ColorKind.NONE) self.hover_fg = hover.fg;
	if (focus.fg.kind != milktea::ColorKind.NONE) self.focus_fg = focus.fg;
	return self;
}

fn bool state_paints(glaze::Style s) @local {
	return s.fg.kind != NONE || s.bg.kind != NONE || s.border_color.kind != NONE
		|| s.border_bg.kind != NONE || s.corner_color.kind != NONE || s.bg_gradient.kind != NONE
		|| s.border_gradient.kind != NONE || s.border_animation != NONE;
}

fn xray::StatePaint* state_paint(glaze::Style s) @local {
	xray::StatePaint* paint = mem::tnew(xray::StatePaint);
	*paint = { .fg = s.fg, .box = style_to_box(s) };
	return paint;
}

// style_to_box keeps the paint-only fields of a glaze::Style as an
// xray::Box, dropping size, text-formatting and alignment fields that only
// apply to rendered text content, not a node's own box.
fn xray::Box style_to_box(glaze::Style s) @local {
	xray::Border b = {
		.top = s.border.top, .bottom = s.border.bottom, .left = s.border.left, .right = s.border.right,
		.top_left = s.border.top_left, .top_right = s.border.top_right,
		.bottom_left = s.border.bottom_left, .bottom_right = s.border.bottom_right,
	};
	return {
		.bg = s.bg,
		.bg_gradient = s.bg_gradient,
		.border = b,
		.border_color = s.border_color,
		.corner_color = s.corner_color,
		.border_bg = s.border_bg,
		.border_gradient = s.border_gradient,
		.border_animation = glaze_anim_to_box(s.border_animation),
		.anim_speed_ms = s.anim_speed_ms,
		.pad_top = s.pad_top,
		.pad_right = s.pad_right,
		.pad_bottom = s.pad_bottom,
		.pad_left = s.pad_left,
	};
}

// box_to_style is style_to_box's inverse, used by milktea_box_paint to hand
// a Box to glaze for rendering. Only the paint fields round-trip; size,
// alignment and text formatting stay at the style default, which is right
// for a box — those belong to the content painted inside it.
fn glaze::Style box_to_style(xray::Box b) @local {
	glaze::Border gb = {
		.top = b.border.top, .bottom = b.border.bottom, .left = b.border.left, .right = b.border.right,
		.top_left = b.border.top_left, .top_right = b.border.top_right,
		.bottom_left = b.border.bottom_left, .bottom_right = b.border.bottom_right,
	};
	return {
		.bg = b.bg,
		.bg_gradient = b.bg_gradient,
		.border = gb,
		.border_color = b.border_color,
		.corner_color = b.corner_color,
		.border_bg = b.border_bg,
		.border_gradient = b.border_gradient,
		.border_animation = box_anim_to_glaze(b.border_animation),
		.anim_speed_ms = b.anim_speed_ms,
		.pad_top = b.pad_top,
		.pad_right = b.pad_right,
		.pad_bottom = b.pad_bottom,
		.pad_left = b.pad_left,
	};
}

fn xray::BorderAnimation glaze_anim_to_box(glaze::BorderAnimation a) @local {
	switch (a) {
		case glaze::BorderAnimation.PULSE: return xray::BorderAnimation.PULSE;
		case glaze::BorderAnimation.RAINBOW: return xray::BorderAnimation.RAINBOW;
		case glaze::BorderAnimation.RACE: return xray::BorderAnimation.RACE;
		default: return xray::BorderAnimation.NONE;
	}
}

fn glaze::BorderAnimation box_anim_to_glaze(xray::BorderAnimation a) @local {
	switch (a) {
		case xray::BorderAnimation.PULSE: return glaze::BorderAnimation.PULSE;
		case xray::BorderAnimation.RAINBOW: return glaze::BorderAnimation.RAINBOW;
		case xray::BorderAnimation.RACE: return glaze::BorderAnimation.RACE;
		default: return glaze::BorderAnimation.NONE;
	}
}

// milktea_box_paint is the box_paint_hook milktea installs: a Box rendered
// through glaze, byte-identical to calling glaze directly on the style it
// came from. See init_box_paint_hook.
fn String milktea_box_paint(xray::Box box, sz w, sz h) @local {
	return box_to_style(box).with_width(w).with_height(h).render("");
}

// init_box_paint_hook installs milktea_box_paint as xray's box_paint_hook as
// soon as the milktea module is linked into the program — @init runs before
// main, unconditionally, for every compiled target that includes this file,
// whether or not that target ever calls milktea::@run_program. That covers
// the case this hook exists for: a test, example or tool that imports
// milktea (even only for milktea::text or milktea::vstack) and then paints
// an xray tree directly, without going through the runtime loop.
//
// Without this, xray would fall back to its own basic box painter (see
// xray::ScreenBuffer.paint_box_native) the moment a program forgot to call
// it explicitly — a silent, hard-to-notice behaviour change rather than a
// build error, which is worse than a hook that is simply always on whenever
// milktea is present.
fn void init_box_paint_hook() @init {
	xray::box_paint_hook = &milktea_box_paint;
}
