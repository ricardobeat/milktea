// General keeps its transient button and animation state between visits.
module controls_gui;

import milktea;
import boba::controls;
import xray;
import std::core::string;

const String[3] BUTTONS = { "Cancel", "Save", "Delete" };
const String[3] SEGMENTS = { "Light", "Dark", "Auto" };
const String[3] SWITCHES = { "Show line numbers", "Wrap long lines", "Autosave" };

struct General {
	sz segment;
	milktea::Tween[3] switches;
	controls::Slider volume;
	controls::Button[3] buttons;
	String last;
}

fn void General.init(&self) {
	self.segment = 1;
	self.switches = {
		milktea::tween(1, 160, EASE_IN_OUT_QUAD),
		milktea::tween(0, 160, EASE_IN_OUT_QUAD),
		milktea::tween(1, 160, EASE_IN_OUT_QUAD),
	};
	self.volume = controls::slider(0.6);
}

fn bool General.update(&self, milktea::Msg msg) {
	foreach (i, &button : self.buttons) {
		if (button.update(msg)) self.last = BUTTONS[i];
	}
	return self.volume.update(msg);
}

fn xray::Node* gap(sz points) {
	sz h = milktea::screen_height();
	sz threshold = h < 22 ? 25 : h < 28 ? 16 : 10;
	return xray::vstack().height(xray::pixels(points, points >= threshold ? 1 : 0));
}

fn xray::Node* labelled(String label, xray::Node* control) {
	return xray::hstack().height(milktea::cells(1))
		.add(milktea::text(label, { .fg = TEXT }).fill(1))
		.add(control);
}

fn xray::Node* General.view(General* m) {
	xray::Node* buttons = xray::hstack().fit_height().with_gap(1)
		.add(m.buttons[0].node(BUTTONS[0], FACE, TEXT))
		.add(m.buttons[1].node(BUTTONS[1], ACCENT, INK))
		.add(m.buttons[2].node(BUTTONS[2], DANGER, INK));
	xray::Decoration spacing;
	xray::Node* switches = xray::vstack().fit_height().with_gap(milktea::screen_height() >= 28 ? 1 : 0)
		.decorate(spacing.gap(12));
	foreach (i, label : SWITCHES) {
		switches.add(labelled(label, controls::toggle_switch(&m.switches[i])));
	}
	xray::Node* volume = xray::hstack().height(milktea::cells(1))
		.add(m.volume.node().id("volume").width(xray::fill(1)))
		.add(milktea::text(string::tformat("  %3d%%", m.volume.position.lerp(0, 100)), { .fg = DIM }).fit_width());
	xray::Node* storage;
	if (milktea::layout_metrics().pixels) {
		storage = controls::progress(0.72);
	} else {
		controls::Theme green = controls::DARK;
		green.accent = { .kind = TRUECOLOR, .r = 166, .g = 227, .b = 161 };
		storage = xray::hstack().height(xray::cells(1))
			.add(controls::progress(0.72, green).fill(1))
			.add(milktea::text("   72%", { .fg = DIM }).fit_width());
	}
	return xray::vstack().fill(1)
		.add(controls::label("BUTTONS", buttons))
		.add(gap(SECTION_GAP))
		.add(controls::label("SWITCHES", switches))
		.add(gap(SECTION_GAP))
		.add(controls::label("THEME", controls::segmented(SEGMENTS[..], &m.segment)))
		.add(gap(SECTION_GAP))
		.add(controls::label("VOLUME", volume))
		.add(gap(SECTION_GAP))
		.add(controls::label("STORAGE", storage));
}
