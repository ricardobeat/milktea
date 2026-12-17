module xray;

import dye;

// Recorded before cell compositing, so transparent backgrounds keep the
// vector surface beneath them instead of inheriting a flattened cell colour.
// CLIP limits the ops after it to the rect col, row, bg_w x bg_h (layout
// units); with bg_w 0 it lifts the limit.
enum PaintKind : char { CELL, DECORATION, TINT, CLIP, LABEL }

struct PaintOp {
	PaintKind kind;
	sz col, row;
	bool pixels;
	sz bg_w, bg_h;
	Cell cell;
	Decoration decoration;
	dye::Color tint;
	String label;
}

// The recorder is reached only through these hooks, which record_paints
// installs, so a terminal build that never records links none of it.
alias RecordBeginFn = fn void(ScreenBuffer* buf);
alias RecordCellFn = fn void(ScreenBuffer* buf, sz col, sz row, Cell cell);
alias RecordTintFn = fn void(ScreenBuffer* buf, sz col, sz row, dye::Color tint);
alias RecordDecorationFn = fn void(ScreenBuffer* buf, Node* n, dye::Color fill);
alias RecordClipFn = fn void(ScreenBuffer* buf, Rect r);

struct PaintRecorder {
	RecordBeginFn begin;
	RecordCellFn cell;
	RecordTintFn tint;
	RecordDecorationFn decoration;
	RecordClipFn clip;
}

PaintRecorder paint_recorder;

// enable_paint_recording installs the recorder. A buffer records once its
// record_paint is also set; record_paints does both.
fn void enable_paint_recording() {
	paint_recorder = { &recorder_begin, &recorder_cell, &recorder_tint, &recorder_decoration, &recorder_clip };
}

fn void ScreenBuffer.record_paints(&self, bool on = true) {
	enable_paint_recording();
	self.record_paint = on;
}

fn bool ScreenBuffer.recording(&self) @inline => self.record_paint && paint_recorder.cell != null;

fn void ScreenBuffer.record_begin(&self) @inline {
	if (self.recording()) paint_recorder.begin(self);
}

fn void ScreenBuffer.record_cell(&self, sz col, sz row, Cell cell) @inline {
	if (self.recording()) paint_recorder.cell(self, col, row, cell);
}

fn void ScreenBuffer.record_tint(&self, sz col, sz row, dye::Color tint) @inline {
	if (self.recording()) paint_recorder.tint(self, col, row, tint);
}

// fill is the node's background as it paints this frame, its style's bg
// with focus and hover applied; a solid decoration with no colour of its own
// takes it (see Node.decorate).
fn void ScreenBuffer.record_decoration(&self, Node* n, dye::Color fill) @inline {
	if (self.recording() && n.decoration.kind != DecorationKind.NONE) paint_recorder.decoration(self, n, fill);
}

// record_clip limits the ops recorded after it to r (layout units); an empty
// r lifts the limit.
fn void ScreenBuffer.record_clip(&self, Rect r) @inline {
	if (self.recording()) paint_recorder.clip(self, r);
}

fn void recorder_clip(ScreenBuffer* self, Rect r) @local {
	self.paint_ops.push({ .kind = PaintKind.CLIP, .col = r.x, .row = r.y, .bg_w = r.w, .bg_h = r.h });
}

fn void recorder_begin(ScreenBuffer* self) @local {
	if (!self.paint_ops.is_initialized()) self.paint_ops.init(mem);
	self.paint_ops.clear();
}

fn void recorder_decoration(ScreenBuffer* self, Node* n, dye::Color fill) @local {
	Decoration d = n.decoration;
	if (d.kind == DecorationKind.SOLID && d.color.kind == dye::ColorKind.NONE) {
		d.color = fill.kind == dye::ColorKind.NONE ? dye::color_transparent() : fill;
	}
	d.rect = n.computed_rect;
	d.pixel_rect = n.layout_metrics.pixels;
	self.paint_ops.push({ .kind = PaintKind.DECORATION, .decoration = d });
}

fn void recorder_cell(ScreenBuffer* self, sz col, sz row, Cell cell) @local {
	if (self.decorated_content) cell.style.bg = dye::color_transparent();
	sz w = self.paint_metrics.unit_w();
	sz h = self.paint_metrics.unit_h();
	sz x = (sz)col * w + self.paint_dx;
	sz y = (sz)row * h + self.paint_dy;
	sz bg_w = w;
	sz bg_h = h;
	// The last whole text cell carries the background into the unused pixel strip.
	if (self.paint_metrics.pixels) {
		if (x + w <= self.paint_extent.right() && x + w * 2 > self.paint_extent.right()) {
			bg_w = self.paint_extent.right() - x;
		}
		if (y + h <= self.paint_extent.bottom() && y + h * 2 > self.paint_extent.bottom()) {
			bg_h = self.paint_extent.bottom() - y;
		}
	}
	if (self.paint_metrics.pixels) {
		sz glyph_w = cell.width > 1 ? w * (sz)cell.width : w;
		sz visible_w = glyph_w > bg_w ? glyph_w : bg_w;
		if (x + visible_w <= 0 || y + bg_h <= 0
			|| x >= self.width * w || y >= self.height * h) return;
	}
	self.paint_ops.push({ .kind = PaintKind.CELL, .col = x,
		.row = y, .cell = cell, .pixels = self.paint_metrics.pixels,
		.bg_w = bg_w, .bg_h = bg_h });
}

fn void recorder_tint(ScreenBuffer* self, sz col, sz row, dye::Color tint) @local {
	self.paint_ops.push({ .kind = PaintKind.TINT, .col = col * self.paint_metrics.unit_w() + self.paint_dx,
		.row = row * self.paint_metrics.unit_h() + self.paint_dy, .tint = tint,
		.pixels = self.paint_metrics.pixels });
}
