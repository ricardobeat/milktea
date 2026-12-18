# Run from the repository root with make -C bindings
OUT := ../build/embed
LIBS := --libdir ../lib --lib milktea_embed --lib milktea
CPPFLAGS += -I. -I../gui -I../vendor/sokol
ifeq ($(shell uname),Darwin)
  BASE := -framework Foundation -framework CoreFoundation -framework CoreText -framework CoreGraphics
  GL := -framework OpenGL
  SOKOL := -framework Cocoa -framework QuartzCore -framework Metal -framework MetalKit
  LANGFLAG := -x objective-c
else
  BASE := $(shell pkg-config --libs freetype2 fontconfig) -lm -pthread -ldl
  GL := -lGL
  SOKOL := -lX11 -lXi -lXcursor -lGL
endif

# GLFW and raylib build when pkg-config finds them, so test checks every
# host this machine can build.
HOSTS := sokol $(shell pkg-config --exists glfw3 && echo glfw) $(shell pkg-config --exists raylib && echo raylib)

.PHONY: all test examples sokol glfw raylib FORCE
all: $(OUT)/milktea.a
examples: $(HOSTS)

$(OUT):
	mkdir -p $@

$(OUT)/milktea.a: FORCE | $(OUT)
	c3c static-lib embed.c3 $(LIBS) -o $(OUT)/milktea

$(OUT)/counter.a: FORCE | $(OUT)
	c3c static-lib embed.c3 examples/counter.c3 $(LIBS) -o $(OUT)/counter

test: $(OUT)/milktea.a examples
	c3c compile-run ../test/embed_test.c3 -D EMBED_TEST $(LIBS) -o $(OUT)/embed_test
	$(CC) $(CPPFLAGS) ../test/embed_host.c $< $(BASE) -o $(OUT)/embed_host
	$(OUT)/embed_host

sokol: $(OUT)/counter.a
	$(CC) $(CPPFLAGS) $(LANGFLAG) examples/sokol.c -x none $< $(SOKOL) $(BASE) -o $(OUT)/$@

glfw: $(OUT)/counter.a
	$(CC) $(CPPFLAGS) examples/glfw.c $< $(shell pkg-config --cflags --libs glfw3) $(GL) $(BASE) -o $(OUT)/$@

raylib: $(OUT)/counter.a
	$(CC) $(CPPFLAGS) examples/raylib.c $< $(shell pkg-config --cflags --libs raylib) $(BASE) -o $(OUT)/$@
