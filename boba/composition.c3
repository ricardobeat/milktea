module boba::controls;

import milktea;
import boba @norecurse;
import xray;
import glaze;
import std::core::string;

fn xray::Node* spacer(sz weight = 1) => xray::vstack().fill(weight);

fn xray::Node* separator(bool vertical = false, Theme t = current_theme()) {
	if (milktea::layout_metrics().pixels) {
		xray::Node* line = xray::vstack().decorate(xray::solid(t.edge));
		return vertical ? line.width(xray::pixels(1)) : line.height(xray::pixels(1));
	}
	return vertical ? glaze::vline(glaze::NORMAL, t.edge) : glaze::hline(glaze::NORMAL, t.edge);
}

fn xray::Node* shortcut(String keys, Theme t = current_theme()) {
	return milktea::text(string::tformat(" %s ", keys), { .fg = t.text, .bg = t.face, .nowrap = true })
		.fit_width().height(xray::cells(1))
		.decorate(xray::solid().round(t.button.radius).with_border(1, t.edge).padding(2, 0, 2, 0));
}

// Match the primary modifier used by the platform menu.
fn bool shortcut_pressed(milktea::Msg msg, uint rune) {
	if (msg.kind != KEY || msg.key.action != KEY_PRESS || msg.key.code != RUNE) return false;
	milktea::KeyMsg key = msg.key;
	return (key.ctrl || key.super) && !key.alt && !key.shift && key.rune == rune;
}

fn xray::Node* keycap(uint rune, Theme t = current_theme()) => shortcut(boba::shortcut_label(rune), t);

fn xray::Node* status_bar(xray::Node* left, xray::Node* right = null, Theme t = current_theme()) {
	xray::Node* row = xray::hstack().role(STATUS).height(xray::cells(1)).with_gap(1)
		.style({ .fg = t.muted, .bg = t.panel }).with_padding(0, 2, 0, 2)
		.decorate(xray::solid().with_inner_shadow(0, 1, 0, t.edge).padding(5, 16, 5, 16))
		.add(left.fill(1));
	if (right) row.add(right.fit_width());
	return row;
}

fn xray::Node* fieldset(String title, xray::Node* fields, Theme t = current_theme()) {
	xray::Node* group = xray::vstack().role(GROUP).fit_height().key(title)
		.add(milktea::text(title, { .fg = t.accent, .bold = true }).height(xray::cells(1)))
		.add(fields);
	if (!milktea::layout_metrics().pixels) {
		return group.style({ .border = glaze::ROUNDED, .border_color = t.edge }).with_padding(0, 1, 0, 1);
	}
	return group.decorate(xray::solid(t.panel).round(t.panel_radius).with_border(1, t.edge)
		.padding(12, 14, 14, 14).gap(10));
}

enum CheckState : char { UNCHECKED, MIXED, CHECKED }

fn void cycle_check(void* ctx, String id, sz col, sz row) @local {
	CheckState* state = ctx;
	*state = *state == CHECKED ? UNCHECKED : CHECKED;
}

// MIXED is derived by the parent when only some children are selected.
fn xray::Node* tri_checkbox(String title, CheckState* value, Theme t = current_theme()) {
	return mark(false, title, *value != UNCHECKED, t, *value == MIXED)
		.role(CHECKBOX).key(title).ref(value).on_activate(&cycle_check);
}

// Group state is derived from the child flags on each draw.
struct CheckGroup {
	bool[] flags;
}

fn CheckState CheckGroup.state(&self) {
	sz n = 0;
	foreach (checked : self.flags) if (checked) n++;
	return n == 0 ? UNCHECKED : n == self.flags.len ? CHECKED : MIXED;
}

fn void check_all(void* ctx, String id, sz x, sz y) @local {
	CheckGroup* group = ctx;
	group.flags[..] = group.state() != CHECKED;
}

fn xray::Node* CheckGroup.node(&self, String title, Theme t = current_theme()) {
	CheckState state = self.state();
	return mark(false, title, state != UNCHECKED, t, state == MIXED)
		.role(CHECKBOX).key(title).ref(self).on_activate(&check_all).disabled(!self.flags.len);
}

fn xray::Node* chevron(xray::Symbol direction, glaze::Color color) @private {
	return xray::vstack().width(xray::pixels(14)).height(xray::pixels(14)).decorate(xray::symbol(direction, color));
}

fn xray::Node* rating(sz* value, sz maximum = 5, Theme t = current_theme()) {
	xray::Node* row = xray::hstack().role(GROUP).fit_width().fit_height();
	for (sz i = 1; i <= maximum; i++) {
		xray::Node* star = milktea::text(i <= *value ? " ★ " : " ☆ ").fit_width().height(xray::cells(1));
		if (milktea::layout_metrics().pixels) {
			star = xray::zstack().width(xray::pixels(28)).height(xray::pixels(24)).decorate(xray::solid().round(t.button.radius))
				.add(xray::vstack().width(xray::pixels(20)).height(xray::pixels(20)).center()
					.decorate(xray::symbol(i <= *value ? STAR : STAR_OUTLINE, i <= *value ? t.accent : t.muted)));
		}
		row.add(star.style({ .fg = i <= *value ? t.accent : t.muted }, hover: { .bg = t.face }, focus: { .bg = t.face })
			.ref(value).with_index(i).pointer(HAND).role(BUTTON)
			.on_activate(&choose));
	}
	return row;
}
