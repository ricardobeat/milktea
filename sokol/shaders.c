// The GUI's shader sources (gui/shaders_metal.h, gui/shaders_glsl.h), for a
// host that draws milktea with its own sokol_gfx (sokol/painter.c3). Plain
// strings: nothing here includes sokol.

#define QUAD_VS METAL_QUAD_VS
#define QUAD_FS METAL_QUAD_FS
#define DECOR_FS METAL_DECOR_FS
#define COMP_VS METAL_COMP_VS
#define COMP_FS METAL_COMP_FS
#include "../gui/shaders_metal.h"
#undef QUAD_VS
#undef QUAD_FS
#undef DECOR_FS
#undef COMP_VS
#undef COMP_FS

#define QUAD_VS GLSL_QUAD_VS
#define QUAD_FS GLSL_QUAD_FS
#define DECOR_FS GLSL_DECOR_FS
#define COMP_VS GLSL_COMP_VS
#define COMP_FS GLSL_COMP_FS
#include "../gui/shaders_glsl.h"

// metal: 1 for Metal, 0 for GLSL 330. which: 0 quad vertex, 1 quad fragment,
// 2 decoration fragment.
const char *mt_shader_source(int metal, int which) {
	static const char **const sources[2][3] = {
		{ &GLSL_QUAD_VS, &GLSL_QUAD_FS, &GLSL_DECOR_FS },
		{ &METAL_QUAD_VS, &METAL_QUAD_FS, &METAL_DECOR_FS },
	};
	(void)lat_count_render; // shaders_glsl.h's stub for the Linux backend
	if (which < 0 || which > 2) return 0;
	return *sources[metal ? 1 : 0][which];
}
