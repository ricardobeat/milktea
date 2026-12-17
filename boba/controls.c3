// Small, composable controls. State belongs to the enclosing component.
// Only pass addresses that remain stable between view and event dispatch.
module boba::controls;

import milktea;
import xray;
import glaze;
import dye;
import std::core::string;

fn xray::Node* gap(sz px) @private => xray::vstack().height(xray::pixels(px, 0));

fn void toggle(void* ctx, String id, sz col, sz row) @private {
	bool* value = ctx;
	*value = !*value;
}

fn void choose(void* ctx, String id, sz col, sz row) @private {
	sz* value = ctx;
	*value = xray::event_index();
}

fn xray::Node* mark(bool circle, String title, bool on, Theme t, bool mixed = false) @private {
	xray::LayoutMetrics metrics = milktea::layout_metrics();
	xray::Node* indicator;
	if (metrics.pixels) {
		sz d = metrics.unit_h();
		float radius = circle ? (float)d / 2 : 4.0f;
		indicator = xray::zstack().width(xray::pixels(d, 1)).height(xray::cells(1))
			.decorate(xray::solid(on ? t.accent : t.well()).round(radius)
				.with_border(1, on ? t.accent : t.muted));
		if (on && circle) {
			// Equal insets keep both centers aligned even on odd-sized cells.
			sz dot = d - 2 * (d / 4);
			indicator.add(xray::vstack().width(xray::pixels(dot, 1)).height(xray::pixels(dot, 1))
				.center().decorate(xray::solid(t.ink).round(radius)));
		} else if (on) {
			indicator.add(milktea::text(mixed ? "–" : "✓", { .fg = t.ink, .bold = true }).center());
		}
	} else {
		String symbol = circle ? (on ? "◉" : "○") : mixed ? "[–]" : (on ? "[✓]" : "[ ]");
		indicator = milktea::text(symbol, { .fg = on ? t.emphasis() : t.muted }).fit_width();
	}
	return xray::hstack().fit_width().height(xray::cells(1)).with_gap(1).pointer(HAND)
		.style({ .fg = t.text }, hover: { .fg = t.emphasis() }, focus: { .fg = t.emphasis() })
		.add(indicator).add(milktea::text(title).fit_width());
}

fn xray::Node* checkbox(String title, bool* checked, Theme t = current_theme()) {
	return mark(false, title, *checked, t)
		.role(CHECKBOX).key(title).ref(checked).on_click(&toggle);
}

fn xray::Node* radio(String title, sz* choice, sz index, Theme t = current_theme()) {
	return mark(true, title, *choice == index, t)
		.role(BUTTON).key(title).ref(choice).with_index(index).on_click(&choose);
}

// Keep one per animated tab strip. The first draw snaps to the initial tab.
struct TabMotion {
	milktea::Tween left, width;
}

fn xray::Node* tabs(String[] titles, sz* choice, Theme t = current_theme(), TabMotion* motion = null) {
	xray::LayoutMetrics metrics = milktea::layout_metrics();
	bool slide = motion != null && metrics.pixels && *choice >= 0 && *choice < titles.len;
	xray::Node* row = xray::hstack().fit_height().fit_width().role(GROUP);
	foreach (i, title : titles) {
		if (i > 0) row.add(xray::vstack().width(xray::pixels(3, 1)));
		bool active = *choice == i;
		xray::Decoration shape = xray::solid();
		if (active && !slide) shape = shape.with_inner_shadow(0, -2, 0, t.accent);
		row.add(milktea::text(title).with_padding(0, 1, 0, 1)
			.style({ .fg = active ? t.emphasis() : t.muted, .bg = active && !metrics.pixels ? t.face : t.panel },
				hover: { .bg = dye::color_rgba(255,255,255,24).blend_over(t.panel) })
			.fit_width().height(xray::cells(1)).key(title).role(TAB).pointer(HAND)
			.ref(choice).with_index(i).on_click(&choose).decorate(shape.label_padding(t, 6, t.labels.compact)));
	}
	if (!slide) return row;

	// Measure the actual tab nodes and spacers, including wide glyphs.
	row.set_layout_metrics(metrics);
	sz height = row.natural_height(0);
	sz left = 0;
	sz index = *choice * 2;
	for (sz i = 0; i < index; i++) left += row.children[i].natural_width(height);
	sz width = row.children[index].natural_width(height);
	if (!motion.width.duration_ms) {
		motion.left = milktea::tween(left, 170);
		motion.width = milktea::tween(width, 170);
	} else {
		motion.left.update(left);
		motion.width.update(width);
	}
	xray::Node* line = xray::vstack().width(xray::pixels((sz)(motion.width.value() + 0.5)))
		.height(xray::pixels(2)).at((sz)(motion.left.value() + 0.5), height - 2, PX)
		.decorate(xray::solid(t.accent));
	return xray::zstack().fit_width().fit_height().add(row).add(line);
}

fn xray::Node* badge(String value, Theme t = current_theme()) {
	return milktea::text(value, { .fg = t.emphasis(), .bg = t.face, .bold = true })
		.with_padding(0, 1, 0, 1).fit_width().height(xray::cells(1)).decorate(xray::solid().round(16).label_padding(t, 2, t.labels.regular));
}

fn xray::Node* avatar(String initials, Theme t = current_theme()) {
	if (!milktea::layout_metrics().pixels) {
		return milktea::text(string::tformat(" %s ", initials), { .fg = t.ink, .bg = t.accent, .bold = true })
			.fit_width().height(xray::cells(1)).role(IMAGE);
	}
	sz d = 2 * milktea::layout_metrics().unit_h();
	return xray::zstack().width(xray::pixels(d, 4)).height(xray::cells(2)).role(IMAGE)
		.decorate(xray::solid(t.accent).round((float)d / 2))
		.add(milktea::text(initials, { .fg = t.ink, .bold = true }).center());
}

fn xray::Node* chat_bubble(String message, bool outgoing = false, Theme t = current_theme()) {
	xray::Node* bubble = milktea::text(message, { .fg = outgoing ? t.ink : t.text,
			.bg = outgoing ? t.accent : t.face })
		.fit_width().fit_height().decorate(xray::solid().round(t.flat ? t.panel_radius : 12).label_padding(t, 9, t.labels.wide));
	xray::Node* row = xray::hstack().fit_height().with_justify(outgoing ? JUSTIFY_END : JUSTIFY_START);
	if (milktea::layout_metrics().pixels) return row.add(bubble);
	bubble.with_padding(0, 1, 0, 1);
	xray::Node* tail = milktea::text(outgoing ? "▶" : "◀", { .fg = outgoing ? t.accent : t.face }).fit_width();
	return outgoing ? row.add(bubble).add(tail) : row.add(tail).add(bubble);
}

fn void focus_field(void* ctx, String id, sz col, sz row) @local => milktea::focus(ctx);

// A form label can forward a click to a focusable field.
fn xray::Node* label(String title, xray::Node* field, Theme t = current_theme()) {
	xray::Node* caption = milktea::text(title, { .fg = milktea::layout_metrics().pixels ? t.muted : t.emphasis(), .bold = true }).height(xray::cells(1));
	if (field.can_focus && field.id_ptr) caption.ref(field.id_ptr).on_click(&focus_field).pointer(HAND);
	return xray::vstack().fit_height().add(caption).add(gap(t.label_gap)).add(field);
}

// Overlays are ordinary children of a zstack added after the main content.
// The stack and anchor live only for this frame. Only the bool survives it.
fn xray::Decoration popup_shape(Theme t) @private {
	return xray::solid(t.panel).round(t.popup_radius).with_border(1, t.edge)
		.with_shadow(0, 5, 14, t.shadow_color(110)).padding(6, 6, 6, 6);
}

fn xray::Node* popup_box(xray::Node* box, Theme t, bool list = false) @private {
	if (milktea::layout_metrics().pixels) return box.decorate(list ? popup_shape(t) : popup_shape(t).label_padding(t, 6, t.labels.regular));
	// List rows carry their own padding and highlight all the way to the frame.
	milktea::Color bg = list ? t.panel : t.face;
	sz pad = list ? 0 : 1;
	return box.style({ .fg = t.text, .bg = bg, .border = glaze::ROUNDED,
			.border_color = t.accent, .border_bg = bg, .pad_left = pad, .pad_right = pad })
		.shadow(milktea::shadow(1, 1, t.flat ? 35 : 145, half_blocks: true));
}

fn void show(void* ctx, String id, sz col, sz row) @local { *(bool*)ctx = true; }
fn void hide(void* ctx, String id, sz col, sz row) @local { *(bool*)ctx = false; }

fn xray::Node* tooltip(xray::Node* layer, bool* visible, xray::Node* trigger, String hint, Theme t = current_theme()) {
	xray::Node* box = xray::hstack().fit_width().fit_height().ref(visible)
		.on_hover_in(&show).on_hover_out(&hide).add(trigger);
	if (*visible) milktea::overlay(popup_box(milktea::text(hint, { .fg = t.text }), t).below(box), layer);
	return box;
}

fn xray::Node* popover(xray::Node* layer, bool* open, xray::Node* trigger, xray::Node* content, Theme t = current_theme()) {
	xray::Node* box = xray::hstack().fit_width().fit_height().ref(open).on_click(&toggle).pointer(HAND).add(trigger);
	if (*open) milktea::overlay(popup_box(xray::vstack(), t).ref(open).on_click_outside(&hide).block_pointer()
		.add(content).below(box), layer);
	return box;
}
