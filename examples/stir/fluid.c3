// The fluid: tea with milk in it, after Jos Stam's "Stable Fluids".
//
// Two grids cover the cup. The coarse one holds the current, with one point
// for every two columns of a row. The fine one holds the milk, with one point
// for every dot of a braille character, so 4 dots span a point each way.
module stir;

import std::math;

alias Vec = float[<2>];

const float MILK_SHARE = 0.3;  // how much of the cup is milk
const float DRAG = 0.998;      // the speed a current keeps each step
const float SPOON = 30;        // how hard the spoons push
const float SPOON_SIZE = 0.25; // how wide they are, as a share of the cup's height
const float SWIRL = 7;         // how strongly small eddies are kept alive
const float SEPARATION = 4;    // how fast milk and tea pull apart
const sz PRESSURE_PASSES = 14;
const float DOTS = 4;          // dots of milk to a point of the current, each way

struct Field <Point> {
	Point[] at;
	sz w, h;
}

struct Fluid {
	Field{Vec} current, next_current;
	Field{float} milk, next_milk;
	Field{float} spin, pressure;
	float share; // how much of the cup is milk right now
	float time;
}

fn void Field.resize(&self, sz w, sz h) {
	self.free();
	*self = { .at = mem::new_array(Point, w * h), .w = w, .h = h };
}

fn void Field.free(&self) => mem::free(self.at);

// sample blends the four points around a position. It runs for every dot, so it
// uses min and max: math::clamp is a call into JavaScript in the browser.
fn Point Field.sample(&self, float x, float y) @inline {
	x = min(max(x, 0.0f), self.w - 1.01f);
	y = min(max(y, 0.0f), self.h - 1.01f);
	sz left = (sz)x;
	sz top = (sz)y;
	float right = x - left;
	float down = y - top;
	Point* a = &self.at[top * self.w + left];
	Point* b = a + self.w;
	return (a[0] * (1 - right) + a[1] * right) * (1 - down) + (b[0] * (1 - right) + b[1] * right) * down;
}

// @inside visits every point that isn't on the wall of the cup.
macro Field.@inside(&self; @body(sz x, sz y, sz i)) {
	for (sz y = 1; y < self.h - 1; y++) {
		for (sz x = 1; x < self.w - 1; x++) @body(x, y, y * self.w + x);
	}
}

// fill starts over at a new size, with the milk in ribbons and already moving.
fn void Fluid.fill(&self, sz cols, sz rows) {
	sz w = max(cols / 2, 3);
	sz h = max(rows, 3);
	self.current.resize(w, h);
	self.next_current.resize(w, h);
	self.spin.resize(w, h);
	self.pressure.resize(w, h);
	self.milk.resize(cols * 2, rows * 4);
	self.next_milk.resize(cols * 2, rows * 4);
	self.share = MILK_SHARE;

	for (sz y = 0; y < self.milk.h; y++) {
		for (sz x = 0; x < self.milk.w; x++) self.milk.at[y * self.milk.w + x] = ribbon(x / 70.0f, y / 70.0f);
	}
	for (float turn = 0; turn < 13; turn += 1.9) {
		self.push(w * (0.5f + 0.4f * math::cos(turn)), h * (0.5f + 0.4f * math::sin(turn * 1.7f)),
			{ -22 * math::sin(turn), 22 * math::cos(turn) }, radius: 6);
	}
}

fn void Fluid.free(&self) {
	self.current.free();
	self.next_current.free();
	self.milk.free();
	self.next_milk.free();
	self.spin.free();
	self.pressure.free();
}

// ribbon is a stripe pattern, folded over itself until it looks poured.
fn float ribbon(float x, float y) {
	for (float k = 1; k < 5; k++) {
		float folded = x + 0.8f / k * math::sin(k * 1.5f * y + k);
		y += 0.8f / k * math::sin(k * 1.5f * x + 2.1f * k);
		x = folded;
	}
	float stripe = 0.5f + 0.5f * math::sin(x * 3.1f + y * 1.6f);
	return math::clamp((stripe - 0.62f) * 4, 0.0f, 1.0f);
}

// push speeds up the current around a point, less so further away.
fn void Fluid.push(&self, float x, float y, Vec force, float radius) {
	Field{Vec}* current = &self.current;
	sz reach = (sz)(radius * 2.5f);
	for (sz row = max((sz)y - reach, 1); row <= min((sz)y + reach, current.h - 2); row++) {
		for (sz col = max((sz)x - reach, 1); col <= min((sz)x + reach, current.w - 2); col++) {
			float dx = (col - x) / radius;
			float dy = (row - y) / radius;
			current.at[row * current.w + col] += force * math::exp(-dx * dx - dy * dy);
		}
	}
}

// step moves the fluid forward by `dt` seconds.
fn void Fluid.step(&self, float dt) {
	self.time += dt;
	self.turn_spoons(dt);
	self.keep_eddies(dt);
	self.carry_current(dt);
	self.even_out();
	self.carry_milk(dt);
}

// Two slow spoons wander opposite sides of the cup and push opposite ways, so
// the tea keeps turning and never comes to rest.
fn void Fluid.turn_spoons(&self, float dt) {
	Field{Vec}* cup = &self.current;
	float x = 0.4f * math::cos(self.time * 0.31f);
	float y = 0.38f * math::sin(self.time * 0.47f);
	Vec force = { -SPOON * dt * math::sin(self.time * 0.31f), SPOON * dt * math::cos(self.time * 0.47f) };
	self.push(cup.w * (0.5f + x), cup.h * (0.5f + y), force, radius: cup.h * SPOON_SIZE);
	self.push(cup.w * (0.5f - x), cup.h * (0.5f - y), -force, radius: cup.h * SPOON_SIZE);
}

// keep_eddies gives back the small eddies that a coarse grid smooths away.
// Each point is pushed around the strongest spin nearby (vorticity confinement).
fn void Fluid.keep_eddies(&self, float dt) {
	Vec[] current = self.current.at;
	float[] spin = self.spin.at;
	sz w = self.current.w;
	self.current.@inside(; sz x, sz y, sz i) {
		spin[i] = (current[i + 1].y - current[i - 1].y - current[i + w].x + current[i - w].x) / 2;
	};
	self.current.@inside(; sz x, sz y, sz i) {
		float dx = math::abs(spin[i + 1]) - math::abs(spin[i - 1]);
		float dy = math::abs(spin[i + w]) - math::abs(spin[i - w]);
		Vec around = { dy, -dx };
		current[i] += around * (SWIRL * dt * spin[i] / (math::sqrt(dx * dx + dy * dy) + 0.001f));
	};
}

// The current carries itself along. Each point takes the speed of the tea that
// arrives there, found by looking back along the way it came.
fn void Fluid.carry_current(&self, float dt) {
	self.current.@inside(; sz x, sz y, sz i) {
		Vec moved = self.current.at[i] * dt;
		self.next_current.at[i] = self.current.sample(x - moved.x, y - moved.y) * DRAG;
	};
	@swap(self.current, self.next_current);
}

// even_out finds the pressure where tea piles up, and lets it push back: a
// liquid can't be squeezed.
fn void Fluid.even_out(&self) {
	Vec[] current = self.current.at;
	float[] pressure = self.pressure.at;
	sz w = self.current.w;
	for (sz pass = 0; pass < PRESSURE_PASSES; pass++) {
		self.current.@inside(; sz x, sz y, sz i) {
			float inflow = (current[i - 1].x - current[i + 1].x + current[i - w].y - current[i + w].y) / 2;
			pressure[i] = (pressure[i - 1] + pressure[i + 1] + pressure[i - w] + pressure[i + w] + inflow) / 4;
		};
	}
	self.current.@inside(; sz x, sz y, sz i) {
		Vec slope = { pressure[i + 1] - pressure[i - 1], pressure[i + w] - pressure[i - w] };
		current[i] -= slope / 2;
	};
}

// The current carries the milk. Milk and tea also pull apart, or the ribbons
// would fade into one colour. A spot with more milk than `tipping` turns to
// milk and one with less turns to tea, so moving it holds the share steady.
fn void Fluid.carry_milk(&self, float dt) {
	float tipping = math::clamp(0.5f + (self.share - MILK_SHARE) * 3, 0.1f, 0.9f);
	float total = 0;
	for (sz y = 0; y < self.milk.h; y++) {
		for (sz x = 0; x < self.milk.w; x++) {
			Vec moved = self.current.sample(x / DOTS, y / DOTS) * (dt * DOTS);
			float milk = self.milk.sample(x - moved.x, y - moved.y);
			milk += dt * SEPARATION * milk * (1 - milk) * (milk - tipping);
			self.next_milk.at[y * self.milk.w + x] = milk;
			total += milk;
		}
	}
	self.share = total / self.milk.at.len;
	@swap(self.milk, self.next_milk);
}
