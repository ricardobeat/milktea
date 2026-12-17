module xray;

import dye;

import std::core::mem;

// ============================================================
// Images: RGBA pixels a view shows, either as a node of their own
// (image()) or as the fill of a node's decoration (image_fill()).
//
// A window draws them as textures. A terminal draws them through
// whatever backend installed image_hooks (tgp installs kitty
// graphics), and without one as half-block cells.
// ============================================================

// ImageFit is how an image fills a box whose shape differs from its own.
enum ImageFit : char {
	COVER,   // fill the box, cropping what spills over
	CONTAIN, // fit inside the box, leaving the rest empty
	STRETCH, // fill the box exactly, distorting the image
}

struct Image {
	uint id;      // unique per run; backends key their copies on it
	uint version; // bumped by set_pixels, so backends know to refresh
	sz width;
	sz height;
	char[] rgba;  // straight alpha, width * height * 4 bytes
	uint gpu_version; // the version a window uploaded, 0 for none
}

uint g_next_image_id = 1;

// new_image copies rgba (width * height * 4 bytes, straight alpha) into a new
// image. Free it with destroy() once no view shows it.
<*
 @require rgba.len >= width * height * 4 : "rgba is smaller than width * height * 4"
*>
fn Image* new_image(char[] rgba, sz width, sz height) {
	Image* img = mem::new(Image);
	img.id = g_next_image_id++;
	img.version = 1;
	img.width = width;
	img.height = height;
	img.rgba = mem::new_array(char, width * height * 4);
	img.rgba[..] = rgba[:width * height * 4];
	return img;
}

// set_pixels replaces the image's pixels, keeping its size.
<*
 @require rgba.len >= self.width * self.height * 4 : "rgba is smaller than the image"
*>
fn void Image.set_pixels(&self, char[] rgba) {
	self.rgba[..] = rgba[:self.rgba.len];
	self.version++;
}

fn void Image.destroy(&self) {
	if (image_hooks.release) image_hooks.release(self);
	if (gpu_image_release) gpu_image_release(self);
	mem::free(self.rgba);
	mem::free(self);
}

// placement works out where the image lands in a w x h box under fit: its
// drawn size and its offset from the box's top left (negative when cropped).
fn void Image.placement(&self, ImageFit fit, float w, float h,
		float* ox, float* oy, float* dw, float* dh) {
	float iw = (float)self.width;
	float ih = (float)self.height;
	switch (fit) {
		case STRETCH:
			*dw = w;
			*dh = h;
		case COVER:
		case CONTAIN:
			float sx = w / iw;
			float sy = h / ih;
			float s = fit == COVER ? (sx > sy ? sx : sy) : (sx < sy ? sx : sy);
			*dw = iw * s;
			*dh = ih * s;
	}
	*ox = (w - *dw) / 2;
	*oy = (h - *dh) / 2;
}

// fit_into resamples the image into out, a w x h RGBA buffer, the way fit
// says: bilinear when shrinking or growing, transparent where it leaves the
// box empty.
fn void Image.fit_into(&self, char[] out, sz w, sz h, ImageFit fit,
		float zoom = 1, float pan_x = 0, float pan_y = 0) {
	float ox, oy, dw, dh;
	self.placement(fit, (float)w, (float)h, &ox, &oy, &dw, &dh);
	if (zoom > 0) {
		ox += dw * (1 - zoom) / 2 + pan_x;
		oy += dh * (1 - zoom) / 2 + pan_y;
		dw *= zoom;
		dh *= zoom;
	}
	float kx = (float)self.width / dw;
	float ky = (float)self.height / dh;
	for (sz y = 0; y < h; y++) {
		for (sz x = 0; x < w; x++) {
			char* o = &out[(y * w + x) * 4];
			float u = ((float)x + 0.5f - ox) * kx - 0.5f;
			float v = ((float)y + 0.5f - oy) * ky - 0.5f;
			if (u < -0.5f || v < -0.5f || u > (float)self.width - 0.5f || v > (float)self.height - 0.5f) {
				o[0] = o[1] = o[2] = o[3] = 0;
				continue;
			}
			self.sample(u, v, o);
		}
	}
}

fn void Image.sample(&self, float u, float v, char* o) {
	sz x0 = (sz)u;
	sz y0 = (sz)v;
	if (u < 0) x0 = -1;
	if (v < 0) y0 = -1;
	float fx = u - (float)x0;
	float fy = v - (float)y0;
	sz maxx = self.width - 1;
	sz maxy = self.height - 1;
	sz xa = x0 < 0 ? 0 : x0 > maxx ? maxx : x0;
	sz xb = x0 + 1 > maxx ? maxx : x0 + 1 < 0 ? 0 : x0 + 1;
	sz ya = y0 < 0 ? 0 : y0 > maxy ? maxy : y0;
	sz yb = y0 + 1 > maxy ? maxy : y0 + 1 < 0 ? 0 : y0 + 1;
	char* p00 = &self.rgba[(ya * self.width + xa) * 4];
	char* p10 = &self.rgba[(ya * self.width + xb) * 4];
	char* p01 = &self.rgba[(yb * self.width + xa) * 4];
	char* p11 = &self.rgba[(yb * self.width + xb) * 4];
	for (int c = 0; c < 4; c++) {
		float top = (float)p00[c] + ((float)p10[c] - (float)p00[c]) * fx;
		float bottom = (float)p01[c] + ((float)p11[c] - (float)p01[c]) * fx;
		o[c] = (char)(top + (bottom - top) * fy + 0.5f);
	}
}

// ---- Backends ---------------------------------------------------------------

// A terminal backend that can show real images installs these (tgp does,
// with Session.enable_images). Every hook is optional.
//   paint       draws an image() node into r, in cells; false falls back to
//               half-block cells
//   decoration  shows an image_fill() decoration under the cells of r
//   begin, end  bracket every paint(), for backends that reconcile what is
//               on screen once a frame is done
//   release     forgets an image that is being destroyed
alias ImagePaintFn = fn bool(Image* img, ImageFit fit, ScreenBuffer* dst, Rect r);
alias ImageDecorationFn = fn void(Image* img, ImageFit fit, ScreenBuffer* dst, Rect r);
alias ImageFrameFn = fn void(ScreenBuffer* dst);
alias ImageReleaseFn = fn void(Image* img);

struct ImageHooks {
	ImagePaintFn paint;
	ImageDecorationFn decoration;
	ImageFrameFn begin;
	ImageFrameFn end;
	ImageReleaseFn release;
}

ImageHooks image_hooks;

// gpu_image_release is the window's: it drops the texture of a destroyed image.
ImageReleaseFn gpu_image_release;

// ---- The image node ---------------------------------------------------------

struct ImageView (Content) {
	Image* img;
	ImageFit fit;
	float zoom; // see Decoration.zoomed; 0 for none
	float pan_x;
	float pan_y;
}

// image puts img in the tree. With no size of its own the node keeps the
// image's aspect ratio: as tall as the width it is given calls for. Round its
// corners, give it a border or a shadow with decorate(): a window clips the
// image to the decoration's radius.
fn Node* image(Image* img, ImageFit fit = COVER) {
	ImageView* v = mem::tnew(ImageView);
	*v = { .img = img, .fit = fit };
	return content_node_typed(v, "image").role(Role.IMAGE);
}

// image_zoomed is image() blown up: placed as fit says, then scaled by zoom
// about its centre and moved by pan_x, pan_y layout units, clipped to the node.
// A transformed terminal image uses the half-block sampler.
fn Node* image_zoomed(Image* img, ImageFit fit, float zoom, float pan_x, float pan_y) {
	ImageView* v = mem::tnew(ImageView);
	*v = { .img = img, .fit = fit, .zoom = zoom, .pan_x = pan_x, .pan_y = pan_y };
	return content_node_typed(v, "image").role(Role.IMAGE);
}

// A cell is taken as twice as tall as it is wide, as half blocks draw it.
fn sz ImageView.measure(&self, sz width) @dynamic {
	if (self.img.width <= 0) return 0;
	return (width * self.img.height + self.img.width) / (self.img.width * 2);
}

fn sz ImageView.measure_width(&self, sz height) @dynamic {
	if (self.img.height <= 0) return 0;
	return (height * 2 * self.img.width + self.img.height / 2) / self.img.height;
}

fn void ImageView.paint(&self, ScreenBuffer* dst, Rect r) @dynamic {
	if (dst.recording()) {
		Decoration d = image_fill(self.img, self.fit).round(dst.content_radius).zoomed(self.zoom, self.pan_x, self.pan_y);
		d.rect = dst.paint_extent;
		d.pixel_rect = dst.paint_metrics.pixels;
		dst.paint_ops.push({ .kind = PaintKind.DECORATION, .decoration = d });
		return;
	}
	if (self.zoom > 0 && (self.zoom != 1 || self.pan_x != 0 || self.pan_y != 0)) {
		paint_half_blocks(self.img, self.fit, dst, r, self.zoom, self.pan_x, self.pan_y * 2);
		return;
	}
	if (image_hooks.paint && image_hooks.paint(self.img, self.fit, dst, r)) return;
	paint_half_blocks(self.img, self.fit, dst, r);
}

// paint_half_blocks draws img into r with one half-block cell per two pixels.
fn void paint_half_blocks(Image* img, ImageFit fit, ScreenBuffer* dst, Rect r,
		float zoom = 1, float pan_x = 0, float pan_y = 0) {
	if (r.w <= 0 || r.h <= 0) return;
	sz w = r.w;
	sz h = r.h * 2;
	char[] px = mem::new_array(char, w * h * 4);
	defer mem::free(px);
	img.fit_into(px, w, h, fit, zoom, pan_x, pan_y);
	for (sz row = 0; row < r.h; row++) {
		for (sz col = 0; col < w; col++) {
			char* t = &px[(row * 2 * w + col) * 4];
			char* b = &px[((row * 2 + 1) * w + col) * 4];
			dye::Color top = t[3] < 128 ? dye::color_none() : dye::color_rgb(t[0], t[1], t[2]);
			dye::Color bottom = b[3] < 128 ? dye::color_none() : dye::color_rgb(b[0], b[1], b[2]);
			if (t[3] < 128 && b[3] < 128) continue;
			dst.put_raw_cell(r.x + col, r.y + row, half_block(top, bottom));
		}
	}
}
