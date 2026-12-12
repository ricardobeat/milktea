module milktea;

import std::core::dstring;
import glaze;
import std::core::mem;

// A clock that moves 10ms every time the runtime reads it, so each stamp is
// distinguishable from the last.
sz g_fake_clock_ms;

fn sz fake_clock() {
	g_fake_clock_ms += 10;
	return g_fake_clock_ms;
}

struct NowModel {
	sz init_ms;
	sz[8] update_ms;
	sz updates;
	sz view_ms;
	bool steady; // frame_ms() never moved within a single call
}

fn milktea::Cmd NowModel.init(NowModel* self) @dynamic {
	self.steady = true;
	self.init_ms = frame_ms();
	return null;
}

fn milktea::Cmd NowModel.update(NowModel* self, milktea::Msg msg) @dynamic {
	sz t = frame_ms();
	if (frame_ms() != t) self.steady = false;
	if (self.updates < self.update_ms.len) self.update_ms[self.updates++] = t;
	if (msg.kind == KEY && msg.key.rune == 'q') return quit();
	return null;
}

fn milktea::Node* NowModel.view(NowModel* self) @dynamic {
	self.view_ms = frame_ms();
	if (frame_ms() != self.view_ms) self.steady = false;
	return text("");
}

fn void test_frame_ms_is_stamped_per_callback() @test {
	g_fake_clock_ms = 1000;
	NowModel m;
	DString out = dstring::temp();
	Program p = @test_program_input(&m, &out, 80, 24, "abq");
	with_clock(&p, &fake_clock);
	p.run()!!;

	assert(m.steady, "frame_ms() moved during a single callback");
	assert(m.init_ms > 1000, "init() reads the injected clock");
	assert(m.updates >= 3, "expected a, b and q to reach update()");
	for (sz i = 1; i < m.updates; i++) {
		assert(m.update_ms[i] > m.update_ms[i - 1], "each update() gets a fresh stamp");
	}
	assert(m.view_ms > m.init_ms, "view() is stamped after init()");
}

fn void test_frame_ms_outside_a_program_reads_the_live_clock() @test {
	sz before = time_ms();
	sz t = frame_ms();
	assert(t >= before && t <= time_ms());
}

// ── Tree repaints ────────────────────────────────────────────────────────────

// A drawn tree whose root animates at fps (0 = not at all).
struct RepaintModel {
	sz fps;
}

fn milktea::Cmd RepaintModel.init(RepaintModel* self) @dynamic => null;

fn milktea::Cmd RepaintModel.update(RepaintModel* self, milktea::Msg msg) @dynamic {
	if (msg.kind == KEY && msg.key.rune == 'q') return quit();
	return null;
}

fn milktea::Node* RepaintModel.view(RepaintModel* self) @dynamic {
	return root().add(text("tick")).animate(self.fps);
}

fn sz repaint_timers(Program* p) {
	sz n = 0;
	foreach (t : p.timers) {
		if (t.active && t.owner == p) n++;
	}
	return n;
}

fn void test_tree_repaint_arms_one_timer() @test {
	RepaintModel m = { .fps = 60 };
	DString out = dstring::temp();
	// Several keys render several frames; each re-arms rather than stacks.
	Program p = @test_program_input(&m, &out, 80, 24, "abcq");
	p.run()!!;
	assert(repaint_timers(&p) == 1, "got %d repaint timers", repaint_timers(&p));
}

fn void test_tree_without_repaint_arms_nothing() @test {
	RepaintModel m = { .fps = 0 };
	DString out = dstring::temp();
	Program p = @test_program_input(&m, &out, 80, 24, "abcq");
	p.run()!!;
	assert(repaint_timers(&p) == 0, "got %d repaint timers", repaint_timers(&p));
}

// ── frames_until ─────────────────────────────────────────────────────────────

// Asks for frames `ahead` ms past now (negative = already over) on starting
// and on every key, and counts the update() calls it saw.
struct FramesModel {
	sz ahead;
	sz updates;
}

fn milktea::Cmd FramesModel.init(FramesModel* self) @dynamic {
	frames_until(frame_ms() + self.ahead);
	return null;
}

fn milktea::Cmd FramesModel.update(FramesModel* self, milktea::Msg msg) @dynamic {
	self.updates++;
	if (msg.kind == KEY && msg.key.rune == 'q') return quit();
	if (msg.kind == KEY) frames_until(frame_ms() + self.ahead);
	return null;
}

fn milktea::Node* FramesModel.view(FramesModel* self) @dynamic => text("");

fn void test_frames_until_arms_one_repaint_timer() @test {
	FramesModel m = { .ahead = 1000 };
	DString out = dstring::temp();
	Program p = @test_program_input(&m, &out, 80, 24, "abcq");
	p.run()!!;
	assert(repaint_timers(&p) == 1, "got %d repaint timers", repaint_timers(&p));
}

fn void test_frames_until_in_the_past_arms_nothing() @test {
	FramesModel m = { .ahead = -1 };
	DString out = dstring::temp();
	Program p = @test_program_input(&m, &out, 80, 24, "abcq");
	p.run()!!;
	assert(repaint_timers(&p) == 0, "got %d repaint timers", repaint_timers(&p));
}

// Repaints are not messages: frames run out without update() hearing of them.
fn void test_repaints_do_not_reach_update() @test {
	FramesModel m = { .ahead = 60 };
	DString out = dstring::temp();
	Program p = @test_program_input(&m, &out, 80, 24, "a");
	p.run()!!;
	assert(repaint_timers(&p) == 0, "frames stopped after the deadline");
	// The window size and the key; none of the repaints in between.
	assert(m.updates == 2, "update() saw %d messages", m.updates);
}

fn void test_frames_until_outside_a_program_is_ignored() @test {
	frames_until(frame_ms() + 1000); // must not crash with no program running
}

// A nested view and its state survive a page switch. Only the active
// page should keep the repaint timer alive, even mid-transition.
struct AnimatedPage {
	Tween opacity;
	Spring slide;
	bool hidden;
	bool use_spring;
}

fn Cmd AnimatedPage.init(&self) @dynamic {
	self.opacity = tween(0, 1000);
	self.slide = spring(0, spring_smooth());
	self.opacity.update(1);
	self.slide.update(20);
	return null;
}

fn Cmd AnimatedPage.update(&self, Msg msg) @dynamic {
	if (msg.kind != KEY) return null;
	if (msg.key.rune == 'q') return quit();
	self.hidden = msg.key.rune == 'h';
	// Reading the state outside view must not keep the timer alive.
	(void)self.slide.value();
	return null;
}

fn Node* AnimatedPage.child(&self) {
	if (self.use_spring) return text("slide").offset((sz)self.slide.value(), 0);
	return text("fade").transition(fade_in(), self.opacity);
}

fn Node* AnimatedPage.view(&self) @dynamic {
	return root().add(self.hidden ? null : self.child());
}

fn void test_only_active_children_request_animation_frames() @test {
	foreach (bool spring_page : { false, true }) {
		g_fake_clock_ms = 1000;
		AnimatedPage m = { .use_spring = spring_page };
		Program p = { .cached_ws = { .ws_col = 80, .ws_row = 24 }, .clock = &fake_clock };
		Program* previous = g_program;
		g_program = &p;
		defer {
			g_program = previous;
			p.click_targets.free();
			if (p.draw_scratch) { p.draw_scratch.destroy(); mem::free(p.draw_scratch); }
			p.draw_buf.destroy();
			mem::free(p.draw_buf);
		}
		p.stamp_now();
		m.init();
		foreach (char key : "shs") {
			m.update({ .kind = KEY, .key = { .code = RUNE, .rune = key } });
			View v = p.draw_model((Model)&m);
			p.schedule_repaint(v.repaint_ms);
			assert(repaint_timers(&p) == (m.hidden ? 0 : 1));
		}
		g_fake_clock_ms += 2000;
		p.schedule_repaint(p.draw_model((Model)&m).repaint_ms);
		assert(repaint_timers(&p) == 0);
	}
}
