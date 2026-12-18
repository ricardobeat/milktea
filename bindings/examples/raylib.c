// A raylib host. Glyph quads go through rlgl in one batch; decorations use
// raylib's rounded rectangles, without gradients or shadows.
#include "raylib.h"
#include "rlgl.h"
#include "demo.h"
#include <stdlib.h>
#include <string.h>

static Texture2D atlas;
static uint32_t uploaded;

// raylib has no single-channel alpha texture: widen the coverage atlas to
// gray-alpha, white with the atlas as alpha.
static void upload(void) {
    if (uploaded == frame.atlas_version) return;
    static unsigned char *pixels;
    static int capacity;
    int count = frame.atlas_width * frame.atlas_height;
    if (count > capacity) {
        unsigned char *grown = realloc(pixels, 2 * count);
        if (!grown) return;
        pixels = grown;
        capacity = count;
    }
    for (int i = 0; i < count; ++i) {
        pixels[i * 2] = 255;
        pixels[i * 2 + 1] = frame.atlas[i];
    }
    if (atlas.id && atlas.width == frame.atlas_width && atlas.height == frame.atlas_height) {
        UpdateTexture(atlas, pixels);
    } else {
        if (atlas.id) UnloadTexture(atlas);
        atlas = LoadTextureFromImage((Image){
            pixels, frame.atlas_width, frame.atlas_height, 1, PIXELFORMAT_UNCOMPRESSED_GRAY_ALPHA
        });
    }
    uploaded = frame.atlas_version;
}

static Color color(uint32_t c) {
    Color out;
    memcpy(&out, &c, sizeof out);
    return out;
}

static void quads(const MtCmd *cmd) {
    // The embed's quads go top left, top right, bottom left, bottom right;
    // rlgl wants them counter-clockwise from the top left.
    const int order[] = {0, 2, 3, 1};
    rlSetTexture(atlas.id);
    rlBegin(RL_QUADS);
    for (int q = 0; q < cmd->quad_count; ++q) {
        for (int j = 0; j < 4; ++j) {
            const MtVertex *v = frame.vertices + (cmd->first_quad + q) * 4 + order[j];
            Color c = color(v->color);
            rlColor4ub(c.r, c.g, c.b, c.a);
            rlTexCoord2f(v->u / atlas.width, v->v / atlas.height);
            rlVertex2f(v->x / scale, v->y / scale);
        }
    }
    rlEnd();
    rlSetTexture(0);
}

static void decorate(const MtDecor *d) {
    Rectangle r = { d->rect[0] / scale, d->rect[1] / scale, d->rect[2] / scale, d->rect[3] / scale };
    float shorter = r.width < r.height ? r.width : r.height;
    float roundness = shorter > 0 ? 2 * d->misc[0] / scale / shorter : 0;
    if (d->c1[3] > 0) DrawRectangleRounded(r, roundness, 8, color(rgba(d->c1)));
    if (d->misc[2] > 0 && d->bc[3] > 0)
        DrawRectangleRoundedLinesEx(r, roundness, 8, d->misc[2] / scale, color(rgba(d->bc)));
}

static void clip(const MtCmd *cmd) {
    EndScissorMode();
    if (cmd->clip[2] > 0)
        BeginScissorMode(cmd->clip[0] / scale, cmd->clip[1] / scale, cmd->clip[2] / scale, cmd->clip[3] / scale);
}

static void draw(void) {
    for (int i = 0; i < frame.command_count; ++i) {
        const MtCmd *cmd = &frame.commands[i];
        switch (cmd->kind) {
            case MT_CMD_QUADS: quads(cmd); break;
            case MT_CMD_DECOR: decorate(decoration(cmd)); break;
            case MT_CMD_CLIP: clip(cmd); break;
        }
    }
    EndScissorMode();
}

static const int keys[][2] = {
    {KEY_ENTER, MT_ENTER}, {KEY_BACKSPACE, MT_BACKSPACE}, {KEY_ESCAPE, MT_ESC}, {KEY_TAB, MT_TAB},
    {KEY_UP, MT_UP}, {KEY_DOWN, MT_DOWN}, {KEY_LEFT, MT_KEY_LEFT}, {KEY_RIGHT, MT_KEY_RIGHT},
    {KEY_HOME, MT_HOME}, {KEY_END, MT_END}, {KEY_DELETE, MT_DELETE},
    {KEY_PAGE_UP, MT_PAGE_UP}, {KEY_PAGE_DOWN, MT_PAGE_DOWN},
};

// raylib polls keys rather than sending events: ask about each one milktea knows.
static void poll_keys(void) {
    int mods = (IsKeyDown(KEY_LEFT_CONTROL) || IsKeyDown(KEY_RIGHT_CONTROL) ? MT_CTRL : 0) |
               (IsKeyDown(KEY_LEFT_ALT) || IsKeyDown(KEY_RIGHT_ALT) ? MT_ALT : 0) |
               (IsKeyDown(KEY_LEFT_SHIFT) || IsKeyDown(KEY_RIGHT_SHIFT) ? MT_SHIFT : 0) |
               (IsKeyDown(KEY_LEFT_SUPER) || IsKeyDown(KEY_RIGHT_SUPER) ? MT_SUPER : 0);
    for (size_t i = 0; i < sizeof keys / sizeof keys[0]; ++i) {
        if (IsKeyPressed(keys[i][0])) key(keys[i][1], mods, true, false);
        else if (IsKeyPressedRepeat(keys[i][0])) key(keys[i][1], mods, true, true);
        else if (IsKeyReleased(keys[i][0])) key(keys[i][1], mods, false, false);
    }
    for (int cp; (cp = GetCharPressed());) mt_embed_key(ui, MT_RUNE, cp, 0, MT_KEY_PRESS);
}

int main(void) {
    SetConfigFlags(FLAG_WINDOW_RESIZABLE | FLAG_WINDOW_HIGHDPI);
    InitWindow(480, 260, "Milktea / raylib");
    if (!IsWindowReady()) return 1;
    SetExitKey(KEY_NULL); // Escape goes to milktea
    SetTargetFPS(60);
    ui = counter_create();
    while (!WindowShouldClose()) {
        int x = GetMouseX(), y = GetMouseY();
        Vector2 delta = GetMouseDelta();
        if (delta.x || delta.y) mouse(x, y, MT_NO_BUTTON, MT_MOVE);
        if (IsMouseButtonPressed(MOUSE_BUTTON_LEFT)) mouse(x, y, MT_LEFT, MT_PRESS);
        if (IsMouseButtonReleased(MOUSE_BUTTON_LEFT)) mouse(x, y, MT_LEFT, MT_RELEASE);
        poll_keys();
        redraw(GetScreenWidth(), GetScreenHeight(), GetWindowScaleDPI().x);
        upload();
        BeginDrawing();
        ClearBackground((Color){23, 31, 51, 255});
        if (atlas.id) draw();
        EndDrawing();
    }
    if (atlas.id) UnloadTexture(atlas);
    mt_embed_destroy(ui);
    CloseWindow();
}
