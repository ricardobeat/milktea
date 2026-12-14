#include "raylib.h"
#include "demo.h"
#include <stdlib.h>
#include <string.h>

static Texture2D atlas;

static void upload(void) {
    if (uploaded == frame.atlas_version) return;
    int count = frame.atlas_width * frame.atlas_height;
    unsigned char *pixels = malloc(2 * count);
    if (!pixels) return;
    for (int i = 0; i < count; ++i) {
        pixels[i * 2] = 255;
        pixels[i * 2 + 1] = frame.atlas[i];
    }
    Texture2D next = LoadTextureFromImage((Image){
        pixels, frame.atlas_width, frame.atlas_height, 1, PIXELFORMAT_UNCOMPRESSED_GRAY_ALPHA
    });
    free(pixels);
    if (!next.id) return;
    if (atlas.id) UnloadTexture(atlas);
    atlas = next;
    uploaded = frame.atlas_version;
}

static void draw(void) {
    for (int i = 0; i < frame.command_count; ++i) {
        const MtCmd *cmd = &frame.commands[i];
        if (cmd->kind != MT_CMD_QUADS) continue;
        for (int q = 0; q < cmd->quad_count; ++q) {
            const MtVertex *v = frame.vertices + (cmd->first_quad + q) * 4;
            Rectangle src = { v->u, v->v, v[3].u - v->u, v[3].v - v->v };
            Rectangle dst = { v->x / scale, v->y / scale,
                              (v[3].x - v->x) / scale, (v[3].y - v->y) / scale };
            Color tint;
            memcpy(&tint, &v->color, sizeof tint);
            if (src.width == 0) DrawRectangleRec(dst, tint);
            else DrawTexturePro(atlas, src, dst, (Vector2){0}, 0, tint);
        }
    }
}

int main(void) {
    SetConfigFlags(FLAG_WINDOW_RESIZABLE | FLAG_WINDOW_HIGHDPI);
    InitWindow(480, 260, "Milktea / raylib");
    SetTargetFPS(60);
    ui = counter_create();
    while (!WindowShouldClose()) {
        int x = GetMouseX(), y = GetMouseY();
        Vector2 delta = GetMouseDelta();
        if (delta.x || delta.y) mouse(x, y, MT_NO_BUTTON, MT_MOVE);
        if (IsMouseButtonPressed(MOUSE_BUTTON_LEFT)) mouse(x, y, MT_LEFT, MT_PRESS);
        if (IsMouseButtonReleased(MOUSE_BUTTON_LEFT)) mouse(x, y, MT_LEFT, MT_RELEASE);
        for (int cp; (cp = GetCharPressed());) mt_embed_key(ui, MT_RUNE, cp, 0, MT_KEY_PRESS);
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
