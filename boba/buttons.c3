module boba::controls;

import milktea;
import xray;
import glaze;
import dye;
import std::core::string;

// A press arms a button until the pointer leaves it. A release only
// activates it if the pointer has stayed over it or returned to it.
struct Button {
	bool held, armed;
}

fn bool Button.update(&self, milktea::Msg msg) {
	if (!self.held || msg.kind != MOUSE || msg.mouse.button != MOUSE_LEFT || msg.mouse.action != MOUSE_RELEASE) return false;
	bool clicked = self.armed;
	self.held = self.armed = false;
	return clicked;
}

fn void press(void* ctx, String id, sz col, sz row) @local {
	Button* b = ctx;
	b.held = b.armed = true;
}

fn void enter(void* ctx, String id, sz col, sz row) @local {
	Button* b = ctx;
	b.armed = b.held;
}

fn void leave(void* ctx, String id, sz col, sz row) @local {
	Button* b = ctx;
	b.armed = false;
}

fn xray::Decoration raised(xray::Decoration face) @local {
	return face.with_shadow(0, 1, 3, dye::color_rgba(0, 0, 0, 110));
}

fn xray::Decoration highlight(xray::Decoration face) @local {
	return face.with_inner_shadow(0, 1, 0, dye::color_rgba(255, 255, 255, 40));
}

// Joined buttons share one shadow. Only the two outside ends are rounded.
fn xray::Node* button_face(String label, milktea::Color face, milktea::Color fg,
		bool down = false, bool icon = false, bool join_left = false, bool join_right = false, Theme t = current_theme(), xray::Node* trailing = null) @private {
	if (face.kind == NONE) face = t.face;
	if (fg.kind == NONE) fg = t.text;
	milktea::Color lit = dye::color_rgba(255, 255, 255, 36).blend_over(face);
	sz pad = icon ? 9 : t.label_pad_x(t.labels.button);
	xray::Decoration d = highlight(xray::solid()).padding(t.button.top, pad, t.button.bottom, pad);
	if (down) {
		d = xray::solid(dye::color_rgba(0, 0, 0, 54).blend_over(face))
			.with_inner_shadow(0, 2, 3, dye::color_rgba(0, 0, 0, 130))
			.padding(t.button.top + 1, pad, t.button.bottom - 1, pad);
	} else if (!join_left && !join_right) {
		d = raised(d);
	}
	if (!join_left || !join_right) d = d.round(t.button.radius);
	if (down && !milktea::layout_metrics().pixels) face = lit = dye::color_rgba(0, 0, 0, 65).blend_over(face);
	xray::Node* item = milktea::text(label, { .fg = fg });
	if (trailing) {
		item = xray::hstack().with_align(ALIGN_CENTER).with_gap(1)
			.add(label.len ? item.fit_width() : null).add(trailing);
		d = d.padding(t.button.top, icon ? pad : t.label_pad_x(t.labels.compact), t.button.bottom, pad);
	}
	item.style({ .fg = fg, .bg = face }, hover: { .bg = lit }, focus: { .bg = lit },
			pressed: { .bg = dye::color_rgba(0, 0, 0, 60).blend_over(face) })
		.with_padding(0, 1, 0, 1).fit_width().height(milktea::cells(1)).pointer(HAND).decorate(t.control_face(d));
	if (join_left != join_right && milktea::layout_metrics().pixels) {
		// Fill the inside corners behind the rounded end cap.
		xray::Node* edge = xray::vstack().width(xray::pixels((sz)t.button.radius))
			.with_justify(join_left ? JUSTIFY_START : JUSTIFY_END)
			.decorate(t.control_face(highlight(xray::solid(face))));
		item = xray::zstack().fit_width().fit_height().add(edge).add(item);
	}
	return item.key(label).role(BUTTON).pointer(HAND);
}

fn xray::Node* button(String label, milktea::Color face = {}, milktea::Color fg = {}, Theme t = current_theme()) {
	return button_face(label, face, fg, t: t).id(label);
}

fn xray::Node* Button.node(&self, String label, milktea::Color face = {}, milktea::Color fg = {}, Theme t = current_theme()) {
	return button_face(label, face, fg, self.armed, t: t).id(label).ref(self).on_click(&press)
		.on_hover_in(&enter).on_hover_out(&leave);
}

fn xray::Node* icon_button(String icon, String name, Theme t = current_theme()) {
	return button_face(icon, t.face, t.text, icon: true, t: t).key(name);
}

fn xray::Node* joined(String[] titles, sz* choice, bool[] toggles, Theme t) @local {
	assert(choice != null || toggles.len == titles.len);
	xray::Node* row = xray::hstack().fit_height().fit_width().role(GROUP);
	if (titles.len > 1) row.decorate(t.control_face(raised(xray::solid(t.flat ? t.edge : t.ink).round(t.button.radius))));
	foreach (i, title : titles) {
		if (i > 0 && milktea::layout_metrics().pixels) row.add(xray::vstack().width(xray::pixels(1)));
		bool active = choice ? *choice == i : toggles[i];
		xray::Node* item = button_face(title, active ? t.accent : t.face, active ? t.ink : t.text,
			join_left: i > 0, join_right: i + 1 < titles.len, t: t);
		if (choice) { item.ref(choice).with_index(i).on_click(&choose); }
		else { item.ref(&toggles[i]).on_click(&toggle); }
		row.add(item);
	}
	return row;
}

fn xray::Node* button_group(String[] titles, sz* choice, Theme t = current_theme()) => joined(titles, choice, {}, t);
fn xray::Node* toggle_group(String[] titles, bool[] toggles, Theme t = current_theme()) => joined(titles, null, toggles, t);

fn void switch_clicked(void* ctx, String id, sz col, sz row) @local {
	milktea::Tween* t = ctx;
	t.update_at(1.0 - t.target, milktea::time_ms());
}

// The knob and track share a tween, including when a second click reverses it.
fn xray::Node* toggle_switch(milktea::Tween* state, Theme theme = current_theme()) {
	milktea::Tween t = *state;
	xray::LayoutMetrics metrics = milktea::layout_metrics();
	if (!metrics.pixels) {
		sz pos = t.lerp(0, 2);
		String track = pos <= 0 ? "●──" : pos >= 2 ? "━━●" : "━●─";
		String label = string::tformat("%s  %s", t.target > 0 ? " On" : "Off", track);
		return milktea::text(label).fit_width().height(xray::cells(1))
			.style({ .fg = t.lerp_color(theme.muted, theme.emphasis()) }, hover: { .fg = theme.text })
			.ref(state).on_click(&switch_clicked).pointer(HAND);
	}
	sz diameter = metrics.unit_h();
	float radius = (float)diameter / 2;
	xray::Node* knob = xray::vstack().width(xray::pixels(diameter, 2)).height(milktea::cells(1))
		.at(t.lerp(0, diameter), 0, PX)
		.decorate(theme.control_face(xray::solid(theme.flat ? theme.emphasis() : dye::color_rgb(245, 245, 250))
			.round(radius)
			.with_shadow(0.0f, 1.0f, 2.0f, dye::color_rgba(0, 0, 0, 90))));
	return xray::zstack().width(xray::pixels(2 * diameter, 4)).height(milktea::cells(1))
		.ref(state).on_click(&switch_clicked).pointer(HAND)
		.decorate(theme.control_face(xray::solid(t.lerp_color(theme.face, theme.accent))
			.round(radius)
			.with_inner_shadow(0.0f, 1.0f, 2.0f, dye::color_rgba(0, 0, 0, 80))))
		.add(knob);
}

// segmented is a recessed track with the chosen segment raised out of it.
fn xray::Node* segmented(String[] options, sz* chosen, Theme t = current_theme()) {
	if (!milktea::layout_metrics().pixels) return button_group(options, chosen, t);
	const sz INSET = 3;
	sz pad = t.label_pad_x(t.labels.wide);
	xray::Node* row = xray::hstack().fit_width().fit_height()
		.decorate(t.control_face(xray::solid(t.well())
			.round(t.button.radius + 2)
			.with_inner_shadow(0.0f, 1.0f, 3.0f, dye::color_rgba(0, 0, 0, 120))
			.padding(INSET, INSET, INSET, INSET)));
	foreach (i, label : options) {
		bool sel = i == *chosen;
		xray::Node* seg = milktea::text(label, { .fg = sel ? t.text : t.muted })
			.fit_width().height(milktea::cells(1))
			.ref(chosen).with_index(i).on_click(&choose).pointer(HAND);
		xray::Decoration face = sel
			? xray::solid(t.flat ? t.accent : t.face).round(t.button.radius)
				.with_shadow(0.0f, 1.0f, 2.0f, dye::color_rgba(0, 0, 0, 120))
				.with_inner_shadow(0.0f, 1.0f, 0.0f, dye::color_rgba(255, 255, 255, 30))
			: xray::solid(color::transparent());
		seg.decorate(t.control_face(face).padding(t.button.top - INSET, pad, t.button.bottom - INSET, pad));
		row.add(seg);
	}
	return row;
}
