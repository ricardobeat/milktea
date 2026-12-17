module boba::controls;

import milktea;
import xray;
import glaze;
import std::core::string;
import std::math;

enum NoticeKind : char { INFO, SUCCESS, ERROR }

struct Notice {
	char[256] message;
	sz len, until;
	NoticeKind kind;
	milktea::Tween progress;
	bool exiting, hovered;
}

struct Toasts {
	Notice[4] items;
	sz count;
	milktea::Motion motion;
	sz duration_ms;
}

fn Toasts toasts(milktea::Motion motion = milktea::fade_in(), sz duration_ms = 160) => {
	.motion = motion, .duration_ms = duration_ms
};

fn void Toasts.dismiss(&self, sz index) {
	if (index < 0 || index >= self.count) return;
	if (!self.duration_ms) {
		self.remove(index);
		return;
	}
	self.items[index].exiting = true;
	self.items[index].progress.update(0);
}

fn void Toasts.remove(&self, sz index) {
	if (index < 0 || index >= self.count) return;
	self.count--;
	for (sz i = index; i < self.count; i++) self.items[i] = self.items[i + 1];
}

fn void Toasts.push(&self, String text, NoticeKind kind = INFO, sz duration_ms = 3000) {
	if (self.count == self.items.len) self.remove(0);
	Notice* n = &self.items[self.count++];
	n.len = math::min(text.len, (sz)n.message.len);
	while (n.len && n.len < text.len && (text[n.len] & 0xc0) == 0x80) n.len--;
	n.message[:n.len] = text[:n.len];
	n.until = duration_ms > 0 ? milktea::frame_ms() + duration_ms : 0;
	n.kind = kind;
	n.exiting = false;
	n.hovered = false;
	n.progress = milktea::tween(0, self.duration_ms);
	if (self.duration_ms) n.progress.update(1);
}

fn void hover_notice(void* ctx, String id, sz x, sz y) @local {
	Toasts* stack = ctx;
	sz i = xray::event_index();
	if (i >= 0 && i < stack.count) stack.items[i].hovered = true;
}

fn void leave_notice(void* ctx, String id, sz x, sz y) @local {
	Toasts* stack = ctx;
	sz i = xray::event_index();
	if (i >= 0 && i < stack.count) stack.items[i].hovered = false;
}

fn void close_notice(void* ctx, String id, sz x, sz y) @local {
	Toasts* stack = ctx;
	stack.dismiss(xray::event_index());
}

fn xray::Node* notice_icon(xray::Symbol shape, String fallback, milktea::Color color, sz size) @local {
	if (!milktea::layout_metrics().pixels) {
		return milktea::text(fallback, { .fg = color, .bold = shape != xray::Symbol.CROSS }).fit_width();
	}
	return xray::vstack().width(xray::pixels(size)).height(xray::pixels(size))
		.decorate(xray::symbol(shape, color));
}

// Request just the next expiration. An empty stack needs no timer or node.
fn xray::Node* Toasts.node(&self, Theme t = current_theme()) {
	sz now = milktea::frame_ms();
	for (sz i = self.count; i > 0; i--) {
		Notice* n = &self.items[i - 1];
		if (!n.exiting && n.until && now >= n.until) {
			n.exiting = true;
			n.progress.update_at(0, n.until);
		}
		if (n.exiting && !n.progress.showing()) self.remove(i - 1);
	}
	if (!self.count) return null;
	xray::Node* stack = xray::vstack().place(JUSTIFY_END, ALIGN_END).with_padding(0, 2, 2, 0);
	for (sz i = 0; i < self.count; i++) {
		Notice* n = &self.items[i];
		milktea::Color color = n.kind == SUCCESS ? t.success : n.kind == ERROR ? t.danger : t.accent;
		if (i) stack.add(gap(6));
		xray::Symbol shape = n.kind == SUCCESS ? CHECKMARK : n.kind == ERROR ? EXCLAMATION : DOT;
		xray::Node* item = popup_box(xray::hstack().fit_height().with_gap(1).with_align(ALIGN_CENTER), t)
			.with_padding(0, 1, 0, 1).decorate(popup_shape(t).label_padding(t, 7, t.labels.wide).gap(10))
			.add(notice_icon(shape, n.kind == SUCCESS ? "✓" : n.kind == ERROR ? "!" : "●", color, 18))
			.add(milktea::text((String)n.message[:n.len], { .fg = t.text }).fit_width())
			.add(notice_icon(CROSS, "×", t.muted, 11).alpha(n.hovered ? 255 : 0))
			.role(STATUS).ref(self).with_index(i)
			.on_hover_in(&hover_notice).on_hover_out(&leave_notice).on_click(&close_notice).pointer(HAND);
		if (self.duration_ms) item.transition(self.motion, n.progress);
		stack.add(item.disabled(n.exiting));
		if (!n.exiting && n.until && (!stack.repaint_ms || stack.repaint_ms > n.until - now)) stack.repaint_ms = n.until - now;
	}
	return stack;
}
