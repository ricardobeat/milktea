// Draws an embedded milktea surface (milktea_gui::Embed) with the host's own
// sokol_gfx, inside a render pass the host already began: a game draws its
// UI over the frame it just rendered. Metal and GLSL 330 backends.
//
//     SokolPainter painter;
//     if (ui.needs_redraw()) frame = ui.draw();
//     ... sg::begin_pass(...), the game ...
//     painter.paint(&ui, &frame, { .width = w, .height = h });
//     sg::end_pass();
//
// The pipelines take sokol's environment defaults (pixel format, depth,
// samples): paint into the swapchain pass, or one made with those formats.
module milktea_sokol;

import sokol, milktea_gui;
import std::math;
import std::collections::list;

extern fn ZString mt_shader_source(CInt metal, CInt which);

// Where a frame goes, in the pass's device pixels.
struct PaintTarget {
	int x, y;          // the surface's top left corner
	int width, height; // the pass, to put the viewport and scissor back after
	// The exponent the pass's colours take (2.2 for a linear-light target,
	// 1 for sRGB): milktea's colours are sRGB-coded.
	float gamma;
}

// Holds the GPU objects for one Embed. Keep one per surface.
struct SokolPainter {
	bool ready;
	SgShader quad_shader, decor_shader;
	SgPipeline quads, decors;
	SgSampler nearest, linear;
	SgBuffer vertices, indices;
	sz capacity; // quads
	SgImage atlas, blank;
	SgView atlas_view, blank_view;
	int atlas_w, atlas_h;
	uint atlas_version;
	List{Texture} textures;
	List{MtVertex} graded; // vertices and decorations with gamma applied
	List{MtDecor} graded_decor;
	float table_gamma;
	char[256] table;
}

struct Texture @local {
	uint id, version;
	SgImage image;
	SgView view;
}

fn SgShader make_shader(ZString vs, ZString fs, uint vs_ub, uint fs_ub) @local {
	bool metal = is_metal();
	SgShaderDesc d = { .vertex_func.source = vs, .fragment_func.source = fs };
	if (metal) {
		d.vertex_func.entry = "_main";
		d.fragment_func.entry = "_main";
	}
	d.uniform_blocks[0] = { .stage = VERTEX, .size = vs_ub };
	d.uniform_blocks[0].glsl_uniforms[0] = { .type = FLOAT4, .array_count = (ushort)(vs_ub / 16), .glsl_name = "vs_params" };
	if (fs_ub) {
		d.uniform_blocks[1] = { .stage = FRAGMENT, .size = fs_ub };
		d.uniform_blocks[1].glsl_uniforms[0] = { .type = FLOAT4, .array_count = (ushort)(fs_ub / 16), .glsl_name = "fs_params" };
	}
	d.views[0].texture = { .stage = FRAGMENT, .image_type = TYPE_2D, .sample_type = FLOAT };
	d.samplers[0] = { .stage = FRAGMENT, .sampler_type = FILTERING };
	d.texture_sampler_pairs[0] = { .stage = FRAGMENT, .view_slot = 0, .sampler_slot = 0, .glsl_name = "tex" };
	return sg::make_shader(&d);
}

fn bool is_metal() @local {
	SgBackend b = sg::query_backend();
	return b == METAL_MACOS || b == METAL_IOS || b == METAL_SIMULATOR;
}

// Premultiplied alpha over what the pass holds; formats and samples from the pass.
fn SgPipeline make_pipeline(SgShader shader) @local {
	SgPipelineDesc p = { .shader = shader, .index_type = UINT32 };
	p.layout.attrs[0].format = FLOAT2;
	p.layout.attrs[1].format = FLOAT2;
	p.layout.attrs[2].format = UBYTE4N;
	p.colors[0].blend = { .enabled = true,
		.src_factor_rgb = ONE, .dst_factor_rgb = ONE_MINUS_SRC_ALPHA,
		.src_factor_alpha = ONE, .dst_factor_alpha = ONE_MINUS_SRC_ALPHA };
	return sg::make_pipeline(&p);
}

fn void SokolPainter.setup(&self) {
	SgBackend b = sg::query_backend();
	assert(is_metal() || b == GLCORE, "milktea_sokol draws with Metal or GL core");
	CInt metal = is_metal() ? 1 : 0;
	ZString quad_vs = mt_shader_source(metal, 0);
	self.quad_shader = make_shader(quad_vs, mt_shader_source(metal, 1), 16, 0);
	self.decor_shader = make_shader(quad_vs, mt_shader_source(metal, 2), 16, MtDecor::size);
	self.quads = make_pipeline(self.quad_shader);
	self.decors = make_pipeline(self.decor_shader);
	self.nearest = sg::make_sampler(&&{ .min_filter = NEAREST, .mag_filter = NEAREST, .wrap_u = CLAMP_TO_EDGE, .wrap_v = CLAMP_TO_EDGE });
	self.linear = sg::make_sampler(&&{ .min_filter = LINEAR, .mag_filter = LINEAR, .wrap_u = CLAMP_TO_EDGE, .wrap_v = CLAMP_TO_EDGE });
	// What a decoration that shows no image samples: one opaque white pixel.
	char[4] white = { 255, 255, 255, 255 };
	self.blank = sg::make_image(&&{ .width = 1, .height = 1, .pixel_format = RGBA8, .data = { &white, 4 } });
	self.blank_view = sg::make_view(&&{ .texture.image = self.blank });
	self.ready = true;
}

// Index and vertex buffers for at least n quads. Vertices are written each frame.
fn void SokolPainter.reserve(&self, sz n) {
	if (n <= self.capacity) return;
	sz cap = self.capacity ?: 1024;
	while (cap < n) cap *= 2;
	if (self.vertices.id) sg::destroy_buffer(self.vertices);
	if (self.indices.id) sg::destroy_buffer(self.indices);
	self.vertices = sg::make_buffer(&&{ .size = (usz)(cap * 4 * MtVertex::size), .usage = { .vertex_buffer = true, .write_transient = true } });
	uint[] idx = mem::new_array(uint, cap * 6);
	defer mem::free(idx);
	for (sz q = 0; q < cap; q++) {
		uint base = (uint)q * 4;
		idx[q * 6 : 6] = (uint[6]){ base, base + 1, base + 2, base + 2, base + 1, base + 3 }[..];
	}
	self.indices = sg::make_buffer(&&{ .usage = { .index_buffer = true }, .data = { idx.ptr, (usz)(idx.len * uint::size) } });
	self.capacity = cap;
}

fn void replace_image(SgImage* image, SgView* view, char[] pixels, int w, int h, SgPixelFormat format) @local {
	if (image.id) {
		sg::destroy_view(*view);
		sg::destroy_image(*image);
	}
	*image = sg::make_image(&&{ .width = w, .height = h, .pixel_format = format, .data = { pixels.ptr, (usz)pixels.len } });
	*view = sg::make_view(&&{ .texture.image = *image });
}

fn void SokolPainter.upload(&self, Embed* ui, EmbedFrame* frame) {
	EmbedAtlas atlas = ui.glyphs();
	if (atlas.width > 0 && (!self.atlas.id || atlas.version != self.atlas_version)) {
		replace_image(&self.atlas, &self.atlas_view, atlas.pixels[:(sz)atlas.width * atlas.height], atlas.width, atlas.height, R8);
		self.atlas_w = atlas.width;
		self.atlas_h = atlas.height;
		self.atlas_version = atlas.version;
	}
	foreach (img : frame.uploads) {
		Texture* t = self.texture(img.id);
		if (!t) {
			self.textures.push({ .id = img.id });
			t = &self.textures[^1];
		}
		replace_image(&t.image, &t.view, img.rgba[:img.width * img.height * 4], (int)img.width, (int)img.height, RGBA8);
		t.version = img.version;
		ui.ack_upload(img.id, img.version);
	}
	frame.uploads = {};
}

fn Texture* SokolPainter.texture(&self, uint id) {
	foreach (&t : self.textures) if (t.id == id) return t;
	return null;
}

// Raise sRGB-coded colours to the target's gamma, into copies: a frame is painted again
// unchanged until the surface redraws.
fn void SokolPainter.grade(&self, EmbedFrame* frame, float gamma, MtVertex[]* vertices, MtDecor[]* decorations) {
	*vertices = frame.vertices;
	*decorations = frame.decorations;
	if (gamma == 1 || gamma <= 0) return;
	if (self.table_gamma != gamma) {
		for (int i = 0; i < 256; i++) self.table[i] = (char)math::round(math::pow(i / 255.0f, gamma) * 255);
		self.table_gamma = gamma;
	}
	self.graded.clear();
	foreach (v : frame.vertices) {
		char* c = (char*)&v.color;
		for (int i = 0; i < 3; i++) c[i] = self.table[c[i]];
		self.graded.push(v);
	}
	self.graded_decor.clear();
	foreach (d : frame.decorations) {
		foreach (c : (float[4]*[5]){ &d.c1, &d.c2, &d.bc, &d.shc, &d.inc }) {
			for (int i = 0; i < 3; i++) (*c)[i] = math::pow((*c)[i], gamma);
		}
		self.graded_decor.push(d);
	}
	*vertices = self.graded.array_view();
	*decorations = self.graded_decor.array_view();
}

<*
 Draw frame, as Embed.draw last returned it, into the open render pass. Call
 it every frame the pass is drawn, with the same frame until ui needs a new one.
 Images the frame shows are uploaded here, and acknowledged to ui.
*>
fn void SokolPainter.paint(&self, Embed* ui, EmbedFrame* frame, PaintTarget to) {
	if (!self.ready) self.setup();
	self.upload(ui, frame);
	sz quads = frame.vertices.len / 4;
	if (!quads || frame.width < 1 || frame.height < 1) return;
	MtVertex[] vertices;
	MtDecor[] decorations;
	self.grade(frame, to.gamma ?: 1.0f, &vertices, &decorations);
	self.reserve(quads);
	sg::write_buffer_transient(&&{
		.src.data = { vertices.ptr, (usz)(vertices.len * MtVertex::size) },
		.dst.buffer = self.vertices,
		.size = (usz)(vertices.len * MtVertex::size),
	});
	sg::apply_viewport(to.x, to.y, frame.width, frame.height, true);
	sg::apply_scissor_rect(to.x, to.y, frame.width, frame.height, true);
	// Texture coordinates arrive in atlas pixels; the shader divides by its size.
	float[4] size = { frame.width, frame.height, self.atlas_w, self.atlas_h };
	int bound = -1; // 0 quads, 1 decorations
	int bound_image = -1;
	foreach (c : frame.commands) {
		if (c.kind == milktea_gui::CMD_CLIP) {
			if (c.clip[2] > 0 && c.clip[3] > 0) {
				sg::apply_scissor_rect(to.x + c.clip[0], to.y + c.clip[1], c.clip[2], c.clip[3], true);
			} else {
				sg::apply_scissor_rect(to.x, to.y, frame.width, frame.height, true);
			}
			continue;
		}
		if (c.quad_count < 1) continue;
		if (c.kind == milktea_gui::CMD_QUADS) {
			if (!self.atlas.id) continue;
			if (bound != 0) {
				sg::apply_pipeline(self.quads);
				SgBindings b = { .index_buffer = self.indices };
				b.vertex_buffers[0] = self.vertices;
				b.views[0] = self.atlas_view;
				b.samplers[0] = self.nearest;
				sg::apply_bindings(&b);
				sg::apply_uniforms(0, &&{ &size, float[4]::size });
				bound = 0;
			}
		} else {
			if (bound != 1) {
				sg::apply_pipeline(self.decors);
				sg::apply_uniforms(0, &&{ &size, float[4]::size });
				bound = 1;
				bound_image = -1;
			}
			if (bound_image != c.image) {
				Texture* t = c.image ? self.texture((uint)c.image) : null;
				SgBindings b = { .index_buffer = self.indices };
				b.vertex_buffers[0] = self.vertices;
				b.views[0] = t ? t.view : self.blank_view;
				b.samplers[0] = self.linear;
				sg::apply_bindings(&b);
				bound_image = c.image;
			}
			sg::apply_uniforms(1, &&{ &decorations[c.decor], MtDecor::size });
		}
		sg::draw(c.first_quad * 6, c.quad_count * 6, 1);
	}
	if (to.width > 0 && to.height > 0) {
		sg::apply_viewport(0, 0, to.width, to.height, true);
		sg::apply_scissor_rect(0, 0, to.width, to.height, true);
	}
}

fn void SokolPainter.free(&self) {
	if (!self.ready) return;
	foreach (t : self.textures) {
		sg::destroy_view(t.view);
		sg::destroy_image(t.image);
	}
	self.textures.free();
	self.graded.free();
	self.graded_decor.free();
	if (self.atlas.id) {
		sg::destroy_view(self.atlas_view);
		sg::destroy_image(self.atlas);
	}
	sg::destroy_view(self.blank_view);
	sg::destroy_image(self.blank);
	if (self.vertices.id) sg::destroy_buffer(self.vertices);
	if (self.indices.id) sg::destroy_buffer(self.indices);
	sg::destroy_sampler(self.nearest);
	sg::destroy_sampler(self.linear);
	sg::destroy_pipeline(self.quads);
	sg::destroy_pipeline(self.decors);
	sg::destroy_shader(self.quad_shader);
	sg::destroy_shader(self.decor_shader);
	*self = {};
}
