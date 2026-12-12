module boba::controls;

import milktea;
import xray;
import glaze;
import dye;
import std::math;
import std::core::dstring;
import std::core::mem;

// Render exactly the solved span, including a one-cell track near an endpoint.
struct Rule (xray::Content) {
	bool across;
}

fn String Rule.render(&self, xray::Rect r) @dynamic {
	DString line = dstring::temp();
	sz n = self.across ? r.w : r.h;
	for (sz i = 0; i < n; i++) {
		if (i && !self.across) line.append_char('\n');
		line.append_string(self.across ? "━" : "┃");
	}
	return line.str_view();
}

fn xray::Node* cell_rule(bool across, glaze::Color color, glaze::Color hover = {}) @local {
	Rule* line = mem::tnew(Rule);
	line.across = across;
	return xray::content_node(line).style({ .fg = color }, hover: { .fg = hover });
}

const sz SCALE @local = 10000;

fn sz weight(double fraction) @local => (sz)(math::clamp(fraction, 0.0, 1.0) * SCALE + 0.5);

fn xray::Node* track(sz w, glaze::Color color, sz thickness) @local {
	if (!w) return null;
	if (!milktea::layout_metrics().pixels) {
		return cell_rule(true, color).width(xray::fill(w)).height(xray::cells(1));
	}
	return xray::vstack().width(xray::fill(w)).height(xray::pixels(thickness, 1))
		.style({ .bg = color }).decorate(xray::solid(color).round((float)thickness / 2));
}

fn xray::Node* progress(double fraction, Theme t = DARK, sz thickness = 4) {
	sz w = weight(fraction);
	return xray::hstack().height(xray::pixels(thickness, 1))
		.add(track(w, t.accent, thickness)).add(track(SCALE - w, milktea::layout_metrics().pixels ? t.ink : t.edge, thickness));
}

// A pointer press on the track eases to the new value. Grabbing the thumb
// keeps the point under the pointer fixed even when it is off-centre.
struct Slider {
	milktea::Tween position;
	xray::Rect bounds;
	sz grab;
}

fn Slider slider(double value = 0.0) => { .position = milktea::tween(math::clamp(value, 0.0, 1.0), 110) };

fn double Slider.value(&self) => self.position.value();

fn double Slider.fraction(&self, sz x) {
	sz travel = self.bounds.w - milktea::layout_metrics().unit_h();
	if (travel <= 0) return 0.0;
	return math::clamp((double)(x - self.grab) / (double)travel, 0.0, 1.0);
}

fn void press_slider(void* ctx, String id, sz col, sz row) @local {
	Slider* s = ctx;
	sz diameter = milktea::layout_metrics().unit_h();
	sz x = xray::event_px();
	sz now = milktea::time_ms();
	double v = s.position.value_at(now);
	s.grab = x - (sz)((double)(s.bounds.w - diameter) * v);
	if (s.grab >= 0 && s.grab < diameter) {
		s.position.set_at(v, now);
	} else {
		s.grab = diameter / 2;
		s.position.update_at(s.fraction(x), now);
	}
}

fn void drag_slider(void* ctx, String id, sz col, sz row) @local {
	Slider* s = ctx;
	s.position.set(s.fraction(xray::event_px()));
}

fn bool Slider.update(&self, milktea::Msg msg) {
	if (!milktea::is_focused(self) || msg.kind != KEY || msg.key.action == KEY_RELEASE) return false;
	double v = self.position.target;
	switch (msg.key.code) {
		case LEFT: v -= 0.01;
		case RIGHT: v += 0.01;
		case HOME: v = 0;
		case END: v = 1;
		default: return false;
	}
	self.position.update(math::clamp(v, 0.0, 1.0));
	return true;
}

fn xray::Node* Slider.node(&self, Theme t = DARK) {
	sz w = weight(self.value());
	sz d = milktea::layout_metrics().unit_h();
	xray::Node* thumb = xray::vstack().width(xray::pixels(d, 1)).height(xray::cells(1))
		.style({ .bg = t.text }).decorate(xray::solid(t.text).round((float)d / 2)
			.with_border(milktea::is_focused(self) ? 2 : 1, t.accent)
			.with_shadow(0, 1, 3, dye::color_rgba(0, 0, 0, 120)));
	if (!milktea::layout_metrics().pixels) {
		thumb = milktea::text("●", { .fg = t.text, .bg = milktea::is_focused(self) ? t.face : t.panel }).fit_width();
	}
	return xray::hstack().with_align(ALIGN_CENTER).height(xray::cells(1)).ref(self).focusable()
		.track(&self.bounds).on_click(&press_slider).on_drag(&drag_slider).pointer(RESIZE_EW)
		.add(track(w, t.accent, 4)).add(thumb).add(track(SCALE - w, milktea::layout_metrics().pixels ? t.ink : t.edge, 4));
}

// A split is a fraction of the available space, so resizing the window
// preserves the ratio. Drag coordinates stay relative to the original handle.
struct Split {
	double ratio, min_ratio;
	bool vertical;
	xray::Rect bounds;
	sz grab;
	double start;
}

fn Split split(double ratio = 0.5, bool vertical = false, double min_ratio = 0.1) {
	min_ratio = math::clamp(min_ratio, 0.0, 0.5);
	return { .ratio = math::clamp(ratio, min_ratio, 1.0 - min_ratio), .vertical = vertical, .min_ratio = min_ratio };
}

fn void press_handle(void* ctx, String id, sz col, sz row) @local {
	Split* s = ctx;
	s.grab = s.vertical ? xray::event_py() : xray::event_px();
	s.start = s.ratio;
}

fn void drag_handle(void* ctx, String id, sz col, sz row) @local {
	Split* s = ctx;
	sz p = s.vertical ? xray::event_py() : xray::event_px();
	sz size = (s.vertical ? s.bounds.h : s.bounds.w) - (milktea::layout_metrics().pixels ? 12 : 1);
	if (size > 0) s.ratio = math::clamp(s.start + (double)(p - s.grab) / (double)size, s.min_ratio, 1.0 - s.min_ratio);
}

fn xray::Node* Split.node(&self, xray::Node* first, xray::Node* second, Theme t = DARK) {
	sz w = weight(self.ratio);
	xray::Node* row = self.vertical ? xray::vstack() : xray::hstack();
	xray::Node* divider = xray::zstack().ref(self).id("divider")
		.on_click(&press_handle).on_drag(&drag_handle).pointer(self.vertical ? RESIZE_NS : RESIZE_EW);
	xray::Node* rule = xray::vstack().style({ .bg = t.edge }, hover: { .bg = t.accent })
		.decorate(xray::solid().round(1));
	if (!milktea::layout_metrics().pixels) {
		rule = cell_rule(self.vertical, t.muted, t.accent);
	}
	rule.pointer(self.vertical ? RESIZE_NS : RESIZE_EW);
	if (self.vertical) {
		divider.height(xray::pixels(12, 1));
		rule.height(xray::pixels(2, 1)).with_align(ALIGN_CENTER);
	} else {
		divider.width(xray::pixels(12, 1));
		rule.width(xray::pixels(2, 1)).with_justify(JUSTIFY_CENTER);
	}
	return row.track(&self.bounds).add(first.fill(w)).add(divider.add(rule)).add(second.fill(SCALE - w));
}
