// A compatibility OpenGL context lets this small host draw atlas quads directly.
#define GL_SILENCE_DEPRECATION
#include <GLFW/glfw3.h>
#include "demo.h"

static void motion(GLFWwindow *window, double x, double y) {
    mouse(x, y, MT_NO_BUTTON, MT_MOVE);
}

static void button(GLFWwindow *window, int key, int action, int mods) {
    if (key != GLFW_MOUSE_BUTTON_LEFT) return;
    double x, y;
    glfwGetCursorPos(window, &x, &y);
    mouse(x, y, MT_LEFT, action == GLFW_PRESS ? MT_PRESS : MT_RELEASE);
}

static void character(GLFWwindow *window, unsigned cp) {
    mt_embed_key(ui, MT_RUNE, cp, 0, MT_KEY_PRESS);
}

static void draw(void) {
    if (uploaded != frame.atlas_version) {
        glTexImage2D(GL_TEXTURE_2D, 0, GL_ALPHA, frame.atlas_width, frame.atlas_height,
                     0, GL_ALPHA, GL_UNSIGNED_BYTE, frame.atlas);
        uploaded = frame.atlas_version;
    }
    glClearColor(.09f, .12f, .2f, 1);
    glClear(GL_COLOR_BUFFER_BIT);
    glBegin(GL_QUADS);
    const int order[] = {0, 1, 3, 2};
    for (int i = 0; i < frame.command_count; i++) {
        const MtCmd *cmd = &frame.commands[i];
        if (cmd->kind != MT_CMD_QUADS) continue;
        for (int q = 0; q < cmd->quad_count; q++) {
            for (int j = 0; j < 4; j++) {
                const MtVertex *v = frame.vertices + (cmd->first_quad + q) * 4 + order[j];
                glColor4ubv((const GLubyte *)&v->color);
                glTexCoord2f(v->u / frame.atlas_width, v->v / frame.atlas_height);
                glVertex2f(v->x, v->y);
            }
        }
    }
    glEnd();
}

int main(void) {
    if (!glfwInit()) return 1;
    GLFWwindow *window = glfwCreateWindow(480, 260, "Milktea / GLFW", NULL, NULL);
    if (!window) { glfwTerminate(); return 1; }
    glfwMakeContextCurrent(window);
    glfwSetCursorPosCallback(window, motion);
    glfwSetMouseButtonCallback(window, button);
    glfwSetCharCallback(window, character);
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
        int w, h, fw, fh;
        glfwGetWindowSize(window, &w, &h);
        glfwGetFramebufferSize(window, &fw, &fh);
        if (w && h && fw && fh) {
            redraw(w, h, (float)fw / w);
            glViewport(0, 0, fw, fh);
            glLoadIdentity();
            glOrtho(0, fw, fh, 0, -1, 1);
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
