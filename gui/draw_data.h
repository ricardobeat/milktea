#pragma once
#include <stdint.h>

typedef struct {
	float x, y; // device pixels
	float u, v; // atlas pixels
	uint32_t color; // RGBA8, straight alpha
} MtVertex;

enum { MT_CMD_QUADS = 0, MT_CMD_DECOR = 1, MT_CMD_CLIP = 2 };

typedef struct {
	int kind;
	int first_quad;
	int quad_count;
	int decor; // index into the decor array, for MT_CMD_DECOR
	int clip[4]; // MT_CMD_CLIP: x, y, w, h in device pixels; w <= 0 clips to the whole target
	int image; // MT_CMD_DECOR: the image the decoration samples, 0 for none
} MtCmd;

// Per-decoration parameters, as the decor fragment shader reads them: eleven
// float4s, all geometry in device pixels and colours straight RGBA 0..1.
typedef struct {
	float rect[4];   // x, y, w, h
	float misc[4];   // radius, kind (1 solid, 2 linear, 3 radial, 4 image), border width, flags (1 shadow, 2 inner)
	float c1[4];
	float c2[4];
	float bc[4];     // border colour
	float grad[4];   // linear: x1 y1 x2 y2; radial: cx cy fx fy; image: x y w h it is drawn at
	float grad2[4];  // radial: outer radius
	float sh[4];     // shadow dx dy sigma spread
	float shc[4];
	float in[4];     // inner shadow dx dy sigma spread
	float inc[4];
} MtDecor;
