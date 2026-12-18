// A GLFW host with a compatibility OpenGL context: small enough to read in
// one go. A real host would stream the vertices into a buffer instead of
// using glBegin, and draw decorations with the shader sokol_gfx uses.
#define GL_SILENCE_DEPRECATION
#include <GLFW/glfw3.h>
#include "demo.h"

static uint32_t uploaded;
static int fb_height;

static void motion(GLFWwindow *window, double x, double y) {
    mouse(x, y, MT_NO_BUTTON, MT_MOVE);
}

static void button(GLFWwindow *window, int b, int action, int mods) {
    if (b != GLFW_MOUSE_BUTTON_LEFT) return;
    double x, y;
    glfwGetCursorPos(window, &x, &y);
    mouse(x, y, MT_LEFT, action == GLFW_PRESS ? MT_PRESS : MT_RELEASE);
}

static void character(GLFWwindow *window, unsigned cp) {
    mt_embed_key(ui, MT_RUNE, cp, 0, MT_KEY_PRESS);
}

static int keycode(int k) {
    switch (k) {
        case GLFW_KEY_ENTER: return MT_ENTER;
        case GLFW_KEY_BACKSPACE: return MT_BACKSPACE;
        case GLFW_KEY_ESCAPE: return MT_ESC;
        case GLFW_KEY_TAB: return MT_TAB;
        case GLFW_KEY_UP: return MT_UP;
        case GLFW_KEY_DOWN: return MT_DOWN;
        case GLFW_KEY_LEFT: return MT_KEY_LEFT;
        case GLFW_KEY_RIGHT: return MT_KEY_RIGHT;
        case GLFW_KEY_HOME: return MT_HOME;
        case GLFW_KEY_END: return MT_END;
        case GLFW_KEY_DELETE: return MT_DELETE;
        case GLFW_KEY_PAGE_UP: return MT_PAGE_UP;
        case GLFW_KEY_PAGE_DOWN: return MT_PAGE_DOWN;
        default: return MT_KEY_NONE;
    }
}

static void keyboard(GLFWwindow *window, int k, int scancode, int action, int m) {
    int mods = (m & GLFW_MOD_CONTROL ? MT_CTRL : 0) | (m & GLFW_MOD_ALT ? MT_ALT : 0) |
               (m & GLFW_MOD_SHIFT ? MT_SHIFT : 0) | (m & GLFW_MOD_SUPER ? MT_SUPER : 0);
    key(keycode(k), mods, action != GLFW_RELEASE, action == GLFW_REPEAT);
}

static void rect(float x, float y, float w, float h, uint32_t color) {
    glDisable(GL_TEXTURE_2D);
    glColor4ubv((const GLubyte *)&color);
    glRectf(x, y, x + w, y + h);
    glEnable(GL_TEXTURE_2D);
}

// Decorations drawn flat: the fill, then the border as four strips.
// Corners stay square and shadows are left out.
static void decorate(const MtDecor *d) {
    const float *r = d->rect, b = d->misc[2];
    if (d->c1[3] > 0) rect(r[0], r[1], r[2], r[3], rgba(d->c1));
    if (b > 0 && d->bc[3] > 0) {
        uint32_t c = rgba(d->bc);
        rect(r[0], r[1], r[2], b, c);
        rect(r[0], r[1] + r[3] - b, r[2], b, c);
        rect(r[0], r[1], b, r[3], c);
        rect(r[0] + r[2] - b, r[1], b, r[3], c);
    }
}

static void quads(const MtCmd *cmd) {
    const int order[] = {0, 1, 3, 2};
    glBegin(GL_QUADS);
    for (int q = 0; q < cmd->quad_count; q++) {
        for (int j = 0; j < 4; j++) {
            const MtVertex *v = frame.vertices + (cmd->first_quad + q) * 4 + order[j];
            glColor4ubv((const GLubyte *)&v->color);
            glTexCoord2f(v->u / frame.atlas_width, v->v / frame.atlas_height);
            glVertex2f(v->x, v->y);
        }
    }
    glEnd();
}

static void draw(void) {
    if (uploaded != frame.atlas_version) {
        glTexImage2D(GL_TEXTURE_2D, 0, GL_ALPHA, frame.atlas_width, frame.atlas_height,
                     0, GL_ALPHA, GL_UNSIGNED_BYTE, frame.atlas);
        uploaded = frame.atlas_version;
    }
    glClearColor(.09f, .12f, .2f, 1);
    glClear(GL_COLOR_BUFFER_BIT);
    for (int i = 0; i < frame.command_count; i++) {
        const MtCmd *cmd = &frame.commands[i];
        switch (cmd->kind) {
            case MT_CMD_QUADS: quads(cmd); break;
            case MT_CMD_DECOR: decorate(decoration(cmd)); break;
            case MT_CMD_CLIP:
                // Clip rects count from the top; GL's scissor from the bottom.
                if (cmd->clip[2] > 0) {
                    glEnable(GL_SCISSOR_TEST);
                    glScissor(cmd->clip[0], fb_height - cmd->clip[1] - cmd->clip[3], cmd->clip[2], cmd->clip[3]);
                } else {
                    glDisable(GL_SCISSOR_TEST);
                }
                break;
        }
    }
    glDisable(GL_SCISSOR_TEST);
}

int main(void) {
    if (!glfwInit()) return 1;
    GLFWwindow *window = glfwCreateWindow(480, 260, "Milktea / GLFW", NULL, NULL);
    if (!window) { glfwTerminate(); return 1; }
    glfwMakeContextCurrent(window);
    glfwSetCursorPosCallback(window, motion);
    glfwSetMouseButtonCallback(window, button);
    glfwSetCharCallback(window, character);
    glfwSetKeyCallback(window, keyboard);
    ui = counter_create();
    GLuint texture;
    glGenTextures(1, &texture);
    glBindTexture(GL_TEXTURE_2D, texture);
    glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_MIN_FILTER, GL_NEAREST);
    glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_MAG_FILTER, GL_NEAREST);
    glEnable(GL_TEXTURE_2D);
    glEnable(GL_BLEND);
    glBlendFunc(GL_SRC_ALPHA, GL_ONE_MINUS_SRC_ALPHA);
    while (!glfwWindowShouldClose(window)) {
        int w, h, fw;
        glfwGetWindowSize(window, &w, &h);
        glfwGetFramebufferSize(window, &fw, &fb_height);
        if (w && h && fw && fb_height) {
            redraw(w, h, (float)fw / w);
            glViewport(0, 0, fw, fb_height);
            glLoadIdentity();
            glOrtho(0, fw, fb_height, 0, -1, 1);
            draw();
            glfwSwapBuffers(window);
        }
        if (frame.repaint_ms) glfwWaitEventsTimeout(frame.repaint_ms / 1000.0);
        else glfwWaitEvents();
    }
    glDeleteTextures(1, &texture);
    mt_embed_destroy(ui);
    glfwDestroyWindow(window);
    glfwTerminate();
}
