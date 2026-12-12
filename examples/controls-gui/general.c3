// General keeps its transient button and animation state between visits.
module controls_gui;

import milktea;
import boba::controls;
import xray;
import std::core::string;

const String[3] BUTTONS = { "Cancel", "Save", "Delete" };
const String[5] SEGMENTS = { "Dark", "Paper", "Pine", "Plum", "Neo" };
const controls::Theme[5] THEMES = { controls::DARK, controls::PAPER, controls::PINE, controls::PLUM, controls::NEO };
const String[3] SWITCHES = { "Show line numbers", "Wrap long lines", "Autosave" };

struct General {
	sz segment;
	milktea::Tween[3] switches;
	controls::Slider volume;
	String last;
}

fn void General.init(&self) {
	self.segment = 0;
	self.switches = {
		milktea::tween(1, 160, EASE_IN_OUT_QUAD),
		milktea::tween(0, 160, EASE_IN_OUT_QUAD),
		milktea::tween(1, 160, EASE_IN_OUT_QUAD),
	};
	self.volume = controls::slider(0.6);
}

fn void clicked(void* ctx, String id, sz col, sz row) @local {
	General* page = ctx;
	page.last = BUTTONS[xray::event_index()];
}

fn bool General.update(&self, milktea::Msg msg) {
	return self.volume.update(msg);
}

fn xray::Node* gap(sz points) {
	sz h = milktea::screen_height();
	sz threshold = h < 22 ? 25 : h < 28 ? 16 : 10;
	return xray::vstack().height(xray::pixels(points, points >= threshold ? 1 : 0));
}

fn xray::Node* labelled(String label, xray::Node* control) {
	controls::Theme t = controls::current_theme();
	return xray::hstack().height(milktea::cells(1))
		.add(milktea::text(label, { .fg = t.text }).fill(1))
		.add(control);
}

fn xray::Node* General.view(General* m) {
	controls::Theme t = controls::current_theme();
	xray::Node* buttons = xray::hstack().fit_height().with_gap(1)
		.add(controls::button(BUTTONS[0]).ref(m).with_index(0).on_activate(&clicked))
		.add(controls::button(BUTTONS[1], t.accent, t.ink).ref(m).with_index(1).on_activate(&clicked))
		.add(controls::button(BUTTONS[2], t.danger, t.ink).ref(m).with_index(2).on_activate(&clicked));
	xray::Decoration spacing;
	xray::Node* switches = xray::vstack().fit_height().with_gap(milktea::screen_height() >= 28 ? 1 : 0)
		.decorate(spacing.gap(12));
	foreach (i, label : SWITCHES) {
		switches.add(labelled(label, controls::toggle_switch(&m.switches[i])));
	}
	xray::Node* volume = xray::hstack().height(milktea::cells(1))
		.add(m.volume.node().id("volume").width(xray::fill(1)))
		.add(milktea::text(string::tformat("  %3d%%", m.volume.position.lerp(0, 100)), { .fg = t.muted }).fit_width());
	controls::Theme storage_theme = t;
	storage_theme.accent = t.success;
	xray::Node* storage = controls::progress(0.72, storage_theme);
	if (!milktea::layout_metrics().pixels) {
		storage = xray::hstack().height(xray::cells(1))
			.add(storage.fill(1))
			.add(milktea::text("   72%", { .fg = t.muted }).fit_width());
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
