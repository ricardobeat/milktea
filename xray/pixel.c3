module xray;

import dye;

import std::core::mem;
import std::math;

// ============================================================
// PixelBuffer — color grid where one pixel maps 1:1 to one
// terminal cell. The color-grid sibling of ScreenBuffer: use it
// when you want to draw pixel art or game sprites without
// managing Cell contents yourself. to_cells turns the grid into
// cells for a milktea cell view (space glyph, pixel color as the
// cell background); to_half_blocks fits two pixel rows in each
// cell instead, for square pixels.
// ============================================================

struct PixelBuffer {
	dye::Color[] pixels; // flat grid: width * height
	sz width;
	sz height;
}

// new_pixel_buffer allocates a buffer of the given dimensions and
// clears every pixel to the default (none) color.
fn PixelBuffer* new_pixel_buffer(sz width, sz height) {
	PixelBuffer* pb = mem::new(PixelBuffer);
	pb.width = width;
	pb.height = height;
	pb.pixels = mem::new_array(dye::Color, width * height);
	pb.clear(dye::color_none());
	return pb;
}

// destroy frees the pixel array.
fn void PixelBuffer.destroy(&self) {
	mem::free(self.pixels.ptr);
}

// in_bounds reports whether (col, row) lies inside the grid.
fn bool PixelBuffer.in_bounds(&self, sz col, sz row) {
	return col >= 0 && row >= 0 && col < self.width && row < self.height;
}

// clear sets every pixel to the given color.
fn void PixelBuffer.clear(&self, dye::Color c) {
	sz total = self.width * self.height;
	for (sz i = 0; i < total; i++) {
		self.pixels[i] = c;
	}
}

// set_pixel writes a pixel, ignoring out-of-bounds coordinates.
fn void PixelBuffer.set_pixel(&self, sz col, sz row, dye::Color c) {
	if (col < 0 || row < 0 || (sz)col >= self.width || (sz)row >= self.height) return;
	self.pixels[(sz)row * self.width + (sz)col] = c;
}

// get_pixel returns the pixel at (col, row), or none if out of bounds.
fn dye::Color PixelBuffer.get_pixel(&self, sz col, sz row) {
	if (col < 0 || row < 0 || (sz)col >= self.width || (sz)row >= self.height) return dye::color_none();
	return self.pixels[(sz)row * self.width + (sz)col];
}

// blend_pixel alpha-blends `c` over the pixel already at (col, row).
fn void PixelBuffer.blend_pixel(&self, sz col, sz row, dye::Color c) {
	if (col < 0 || row < 0 || (sz)col >= self.width || (sz)row >= self.height) return;
	sz idx = (sz)row * self.width + (sz)col;
	self.pixels[idx] = c.blend_over(self.pixels[idx]);
}

// _gradient_color resolves the fill color at step t of max_t: the flat
// color c when `to` is unset, otherwise a gradient interpolated toward
// `to` in the chosen space.
fn dye::Color _gradient_color(dye::Color c, dye::Color to, BlendSpace space, sz t, sz max_t) @local {
	if (to.is_none() || max_t <= 0) return c;
	return blend_gradient(c, to, space, (double)t / (double)max_t);
}

// fill_rect fills the given rect with c, or with a gradient from c (top)
// to `to` (bottom) when `to` is set. Clips to the grid.
fn void PixelBuffer.fill_rect(&self, Rect r, dye::Color c, dye::Color to = { }, BlendSpace space = BlendSpace.LUV) {
	if (r.w <= 0 || r.h <= 0) return;
	sz max_t = r.h > 1 ? r.h - 1 : 1;
	for (sz row = 0; row < r.h; row++) {
		sz abs_row = r.y + row;
		if (abs_row < 0 || (sz)abs_row >= self.height) continue;
		dye::Color col = _gradient_color(c, to, space, row, max_t);
		sz base = (sz)abs_row * self.width;
		for (sz col_i = 0; col_i < r.w; col_i++) {
			sz abs_col = r.x + col_i;
			if (abs_col < 0 || (sz)abs_col >= self.width) continue;
			self.pixels[base + (sz)abs_col] = col;
		}
	}
}

// fill_ellipse fills a solid ellipse centred at (cx, cy) with the given
// radii, or with a gradient from c at the centre toward `to` at the rim
// when `to` is set. Clips to the grid.
fn void PixelBuffer.fill_ellipse(&self, sz cx, sz cy, sz rx, sz ry, dye::Color c, dye::Color to = { }, BlendSpace space = BlendSpace.LUV) {
	if (rx <= 0 || ry <= 0) return;
	bool grad = !to.is_none();
	sz x0 = cx - rx;
	if (x0 < 0) x0 = 0;
	sz y0 = cy - ry;
	if (y0 < 0) y0 = 0;
	sz x1 = cx + rx;
	if (x1 >= (sz)self.width) x1 = (sz)self.width - 1;
	sz y1 = cy + ry;
	if (y1 >= (sz)self.height) y1 = (sz)self.height - 1;
	for (sz y = y0; y <= y1; y++) {
		float fdy = ((float)y - (float)cy) / (float)ry;
		sz base = (sz)y * self.width;
		for (sz x = x0; x <= x1; x++) {
			float fdx = ((float)x - (float)cx) / (float)rx;
			float t = math::sqrt(fdx * fdx + fdy * fdy);
			if (!grad && t > 1.0f) continue;
			if (t > 1.0f) t = 1.0f;
			if (grad) {
				self.pixels[base + (sz)x] = blend_gradient(c, to, space, (double)t);
			} else {
				self.pixels[base + (sz)x] = c;
			}
		}
	}
}

// draw_line walks a line from (x0, y0) to (x1, y1), writing one pixel
// per step; with `to` set the color interpolates from c at the start to
// `to` at the end.
fn void PixelBuffer.draw_line(&self, sz x0, sz y0, sz x1, sz y1, dye::Color c, dye::Color to = { }, BlendSpace space = BlendSpace.LUV) {
	sz dx = x1 - x0;
	sz dy = y1 - y0;
	sz steps = dx < 0 ? -dx : dx;
	sz dy_abs = dy < 0 ? -dy : dy;
	if (steps < dy_abs) steps = dy_abs;
	if (steps < 1) steps = 1;
	for (sz i = 0; i <= steps; i++) {
		dye::Color col = _gradient_color(c, to, space, i, steps);
		self.set_pixel(x0 + (dx * i) / steps, y0 + (dy * i) / steps, col);
	}
}

// to_cells writes the grid into a flat cell array 1:1: each pixel
// becomes one cell whose background is the pixel color and whose
// content is a space. `grid_width` is the cell grid's row stride;
// rows beyond the buffer or the array are skipped.
fn void PixelBuffer.to_cells(&self, Cell[] cells, sz grid_width, Style base_style) {
	if (grid_width == 0 || cells.len == 0) return;
	sz w = self.width < grid_width ? self.width : grid_width;
	sz h = self.height;
	sz rows_fit = cells.len / grid_width;
	if (h > rows_fit) h = rows_fit;

	for (sz row = 0; row < h; row++) {
		sz src_base = row * self.width;
		sz dst_base = row * grid_width;
		for (sz col = 0; col < w; col++) {
			Cell c = empty_cell();
			c.style = base_style.set_bg(self.pixels[src_base + col]);
			cells[dst_base + col] = c;
		}
	}
}

// half_block is a '▀' cell showing two pixels stacked: top in the upper half,
// bottom in the lower. A terminal cell is about twice as tall as it is wide,
// so each half is roughly square.
fn Cell half_block(dye::Color top, dye::Color bottom) {
	Cell c;
	c.content[0] = 0xe2; // '▀' (U+2580) in UTF-8
	c.content[1] = 0x96;
	c.content[2] = 0x80;
	c.content_len = 3;
	c.width = 1;
	c.style = default_style().set_fg(top).set_bg(bottom);
	return c;
}

// to_half_blocks draws the buffer into dst with half_block cells, two pixel
// rows to a cell row, from dst's top left. Whatever does not fit is left out;
// an odd last pixel row fills the top half of its cell over an empty bottom.
fn void PixelBuffer.to_half_blocks(&self, ScreenBuffer* dst) {
	sz w = self.width < dst.width ? self.width : dst.width;
	sz h = (self.height + 1) / 2;
	if (h > dst.height) h = dst.height;

	for (sz row = 0; row < h; row++) {
		Cell* out = &dst.cells[row * dst.width];
		dye::Color* top = &self.pixels[row * 2 * self.width];
		bool has_bottom = row * 2 + 1 < self.height;
		for (sz col = 0; col < w; col++) {
			out[col] = half_block(top[col], has_bottom ? top[col + self.width] : dye::color_none());
		}
		dst.dirty_lines[row] = true;
	}
}
