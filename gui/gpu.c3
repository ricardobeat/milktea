// The window's half of drawing a frame: what the painter holds goes to
// gui/backend.m (or backend_linux.c), with the glyph atlas and any image
// pixels the frame wants uploaded first. A host drawing milktea itself does
// this part on its own (embed.c3).
module milktea_gui;

import xray;

// atlas_upload hands the atlas to the GPU if anything was added since the
// last frame.
fn void atlas_upload() @private {
	if (!g_atlas.dirty) return;
	mt_atlas_upload(g_atlas.pixels.ptr, g_atlas.w, g_atlas.h);
	g_atlas.dirty = false;
}

fn void release_image(xray::Image* img) @private {
	mt_image_free(img.id);
}

// submit draws what the painter holds into the offscreen target.
fn void Painter.submit(&self, int fb_w, int fb_h) {
	atlas_upload();
	foreach (img : self.uploads) {
		if (!xray::gpu_image_release) xray::gpu_image_release = &release_image;
		mt_image_upload(img.id, img.rgba.ptr, (int)img.width, (int)img.height);
		img.gpu_version = img.version;
	}
	self.uploads.clear();
	float[4] clear = { 0, 0, 0, 1 };
	mt_render(self.verts.array_view().ptr, self.quads(), self.cmds.array_view().ptr, (int)self.cmds.len(),
		self.decors.array_view().ptr, fb_w, fb_h, &clear);
}
