#!/usr/bin/env python3
"""Regenerate the `examples/*` targets in project.json from the examples/ directory tree.

project.json hand-maintains ~40 near-identical `examples/*` targets, one per
directory under examples/. This script rebuilds ONLY the keys that start with
"examples/" (in their existing order, or appended in directory-sort order for
new ones), leaving every other key/target in project.json untouched.

Run via `just gen-targets`. To change an example's build config, edit the
OVERRIDES table below and re-run -- do not hand-edit the generated entries in
project.json.
"""
import json
import os

PROJECT_ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
PROJECT_JSON = os.path.join(PROJECT_ROOT, "project.json")
EXAMPLES_DIR = os.path.join(PROJECT_ROOT, "examples")

DEFAULT_C_SOURCES = []

QUICKJS_C_SOURCES = [
    "taro/taro.c",
    "vendor/quickjs/quickjs.c",
    "vendor/quickjs/cutils.c",
    "vendor/quickjs/libregexp.c",
    "vendor/quickjs/libunicode.c",
    "vendor/quickjs/dtoa.c",
]

# Per-example overrides, keyed by the target name (without "examples/"
# prefix). Anything not specified here falls back to the default: sources =
# ["milktea/**", "glaze/**", "dye/**", "examples/<name>/**"], c-sources =
# ["milktea/tty_winsize.c"], opt = "Os", strip-unused = true.
#
# Recognized keys:
#   extra_dirs   - extra top-level source dirs prepended before the example's
#                  own dir, e.g. ["xray"] -> "xray/**". "milktea", "glaze",
#                  "boba", "xray", "src" are already in the global sources, so
#                  do not list them here unless you need them explicitly for
#                  clarity (the script will not strip them if you do).
#   sources      - full explicit `sources` list, overrides everything else
#                  (used for targets with per-file sources, e.g. doom-fire)
#   c_sources    - full explicit `c-sources` list (default: tty_winsize.c only)
#   opt          - opt level (default: "Os")
#   optsize      - value for "optsize" (omitted entirely by default)
#   strip_unused - whether to set "strip-unused": true (default: True; set to
#                  False to omit the key entirely, as cursors/inputbox do)
#   linked_libraries     - value for "linked-libraries"
#   linker_search_paths  - value for "linker-search-paths"
#   dependencies         - value for "dependencies" (e.g. ["raylib6"])
# The GUI backend (gui/): sokol on Metal, and the macOS platform layer.
GUI_C_SOURCES = ["gui/backend.m", "gui/platform_macos.m"]
GUI_INCLUDE_DIRS = ["vendor/sokol"]

OVERRIDES = {
    "ai-harness": {
        "sources": ["examples/ai-harness/**"],
        "c_sources": ["examples/ai-harness/http_shim.c"],
        "optsize": "tiny",
        "linked_libraries": ["curl"],
    },
    "layers": {"extra_dirs": ["xray"]},
    "component-viewer": {"extra_dirs": ["boba", "xray"]},
    "modal": {"extra_dirs": ["xray"]},
    "paste": {"extra_dirs": ["boba", "xray"]},
    "split-editors": {"extra_dirs": ["xray"]},
    "avian-assault": {"extra_dirs": ["xray"]},
    "clock": {"extra_dirs": ["xray"]},
    "spinners": {"extra_dirs": ["tgp"]},
    "nineslice": {"extra_dirs": ["tgp"]},
    "images": {
        "sources": ["examples/images/**", "examples/lib/stb_image.c3"],
        "c_sources": ["examples/lib/stb_image_impl.c"],
    },
    "images-gui": {
        "sources": [
            "gui/**",
            "examples/images/images.c3",
            "examples/images-gui/**",
            "examples/lib/stb_image.c3",
        ],
        "c_sources": GUI_C_SOURCES + ["examples/lib/stb_image_impl.c"],
        "c_include_dirs": GUI_INCLUDE_DIRS,
    },
    "squiggle": {"extra_dirs": ["tgp"]},
    # The dialogs' rounded outlines are cut by nineslice's slicer.
    "flappybird": {
        "sources": [
            "milktea/**",
            "glaze/**",
            "dye/**",
            "xray/**",
            "tgp/**",
            "examples/nineslice/slice.c3",
            "examples/flappybird/**",
        ],
    },
    "nanobots": {"extra_dirs": ["xray"]},
    "paint": {"extra_dirs": ["xray"]},
    "spotlight": {"extra_dirs": ["xray"]},
    "minecraft": {"extra_dirs": ["boba", "xray", "taro", "src"]},
    "wolf3d": {"extra_dirs": ["boba", "xray", "taro", "src"]},
    "wolf3d-server": {
        "sources": ["examples/wolf3d-server/**"],
        "linked_libraries": ["sqlite3"],
        "linker_search_paths": ["/opt/homebrew/lib"],
    },
    "doom-fire": {
        "sources": ["examples/doom-fire/doom-fire.c3"],
    },
    "doom-fire-milktea": {
        "sources": ["examples/doom-fire/doom-fire-milktea.c3"],
    },
    "doom-fire-overlay": {
        "sources": ["examples/doom-fire/doom-fire-overlay.c3"],
    },
    "doom-fire-donut": {
        "sources": [
            "examples/lib/glb.c3",
            "examples/lib/stb_image.c3",
            "examples/doom-fire-donut/**",
            "examples/lib/stb_json.c3",
        ],
        "c_sources": ["examples/lib/stb_json_impl.c", "examples/lib/stb_image_impl.c"],
    },
    "glb-viewer": {
        "sources": [
            "examples/lib/glb.c3",
            "examples/lib/stb_image.c3",
            "examples/lib/stb_json.c3",
            "examples/glb-viewer/**",
        ],
        "c_sources": ["examples/lib/stb_json_impl.c", "examples/lib/stb_image_impl.c"],
    },
    "oiia-player": {
        "sources": [
            "examples/oiia-player/**",
            "examples/lib/stb_image.c3",
            "examples/lib/stb_json.c3",
        ],
        "c_sources": [
            "examples/lib/stb_image_impl.c",
            "examples/lib/stb_json_impl.c",
        ],
    },
    "taro": {
        "extra_dirs": ["taro"],
        "c_sources": QUICKJS_C_SOURCES,
        "linked_libraries": ["curl"],
        "strip_unused": False,
    },
    "dos-app-gui": {
        "sources": [
            "gui/**",
            "examples/dos-app/button.c3",
            "examples/dos-app/dialog.c3",
            "examples/dos-app/picker.c3",
            "examples/dos-app/theme.c3",
            "examples/dos-app-gui/**",
        ],
        "c_sources": GUI_C_SOURCES,
        "c_include_dirs": GUI_INCLUDE_DIRS,
    },
    "doom-fire-gui": {
        "extra_dirs": ["gui"],
        "c_sources": GUI_C_SOURCES,
        "c_include_dirs": GUI_INCLUDE_DIRS,
    },
    "controls": {
        "sources": [
            "examples/controls-gui/controls_gui.c3",
            "examples/controls-gui/general.c3",
            "examples/controls-gui/pages.c3",
            "examples/controls-gui/showcase.c3",
            "examples/controls/**",
        ],
    },
    "controls-gui": {
        "extra_dirs": ["gui"],
        "c_sources": GUI_C_SOURCES,
        "c_include_dirs": GUI_INCLUDE_DIRS,
    },
    "viewport-gui": {
        "extra_dirs": ["gui"],
        "c_sources": GUI_C_SOURCES,
        "c_include_dirs": GUI_INCLUDE_DIRS,
    },
}

# doom-fire's directory produces multiple targets (not a 1:1 dir->target
# mapping), so it's special-cased here instead of derived from a directory
# listing. Each variant is its own main() in module doom_fire, so they cannot
# be compiled together -- hence one target per file rather than a glob.
EXTRA_TARGETS_FROM_DOOM_FIRE_DIR = ["doom-fire-milktea", "doom-fire-overlay"]


def sources_exist(name):
    """Whether every concrete .c3 file an override names still exists.

    A target whose OVERRIDES entry lists files by hand (rather than by glob)
    outlives the files themselves: the directory can still be there while the
    one .c3 the target compiles has been deleted or renamed. Globs are left
    alone -- c3c is happy for a "dir/**" to match nothing.
    """
    explicit = OVERRIDES.get(name, {}).get("sources")
    if not explicit:
        return True
    for src in explicit:
        if "*" in src or not src.endswith(".c3"):
            continue
        if not os.path.exists(os.path.join(PROJECT_ROOT, src)):
            return False
    return True


def discover_example_names():
    """Target names that examples/ should still produce.

    Skips "lib" (a support-code dir pulled in by other targets, not a target
    of its own) and any dir with no .c3 file in it. A name whose override
    names .c3 files by hand is dropped once those files are gone, which is how
    the doom-fire directory's extra targets are checked -- their directory
    outlives them.
    """
    names = []
    for entry in sorted(os.listdir(EXAMPLES_DIR)):
        if entry == "lib":
            continue
        path = os.path.join(EXAMPLES_DIR, entry)
        if not os.path.isdir(path):
            continue
        has_c3 = any(f.endswith(".c3") for f in os.listdir(path))
        if not has_c3:
            continue
        if not sources_exist(entry):
            continue
        names.append(entry)
    names.extend(n for n in EXTRA_TARGETS_FROM_DOOM_FIRE_DIR if sources_exist(n))
    return names


def build_target(name):
    override = OVERRIDES.get(name, {})

    if "sources" in override:
        sources = override["sources"]
    else:
        extra_dirs = override.get("extra_dirs", [])
        sources = [f"{d}/**" for d in extra_dirs]
        sources.append(f"examples/{name}/**")

    target = {
        "type": "executable",
        "sources": sources,
        "opt": override.get("opt", "Os"),
    }
    # Only emit c-sources when the target adds C files beyond the default
    # `milktea/tty_winsize.c` (which is declared at the top of project.json
    # and inherited by every target). Targets whose c-sources list is exactly
    # the default omit the key to avoid duplication.
    c_sources = override.get("c_sources", DEFAULT_C_SOURCES)
    if c_sources != DEFAULT_C_SOURCES:
        target["c-sources"] = c_sources
    if "optsize" in override:
        target["optsize"] = override["optsize"]
    if override.get("strip_unused", True):
        target["strip-unused"] = True
    if "linked_libraries" in override:
        target["linked-libraries"] = override["linked_libraries"]
    if "linker_search_paths" in override:
        target["linker-search-paths"] = override["linker_search_paths"]
    if "c_include_dirs" in override:
        target["c-include-dirs"] = override["c_include_dirs"]
    if "cflags" in override:
        target["cflags"] = override["cflags"]
    if "dependencies" in override:
        target["dependencies"] = override["dependencies"]
    return target


def dump_target_block(key, target):
    """Render one "examples/<name>": {...} target entry text, 4-space indent
    for the key line and 6-space indent for its fields (matching the style
    of the hand-written entries in project.json), with scalar arrays kept
    inline on a single line.
    """
    lines = [f'    {json.dumps(key)}: {{']
    field_lines = []
    for k, v in target.items():
        if isinstance(v, list):
            rendered = "[" + ", ".join(json.dumps(x) for x in v) + "]"
        else:
            rendered = json.dumps(v)
        field_lines.append(f'      {json.dumps(k)}: {rendered}')
    lines.append(",\n".join(field_lines))
    lines.append("    }")
    return "\n".join(lines)


def main():
    with open(PROJECT_JSON) as f:
        text = f.read()
    data = json.loads(text)

    existing_targets = data["targets"]
    existing_example_keys = [k for k in existing_targets if k.startswith("examples/")]
    existing_example_names = {k[len("examples/") :] for k in existing_example_keys}

    discovered = discover_example_names()
    new_names = [n for n in discovered if n not in existing_example_names]
    if new_names:
        print(
            "gen_targets: found examples/ directories with no existing target "
            "(adding them, please review): " + ", ".join(sorted(new_names))
        )

    # Drop targets whose example is gone. Without this an entry outlives the
    # code it builds and `c3c build` fails on a directory that is not there.
    stale_names = [n for n in existing_example_names if n not in set(discovered)]
    if stale_names:
        print(
            "gen_targets: dropping targets whose examples/ sources are gone: "
            + ", ".join(sorted(stale_names))
        )

    # Preserve existing order for surviving targets; append any newly
    # discovered ones (sorted) at the end of the examples run.
    ordered_names = [
        k[len("examples/") :]
        for k in existing_example_keys
        if k[len("examples/") :] not in set(stale_names)
    ]
    ordered_names.extend(sorted(new_names))

    if not existing_example_keys:
        raise SystemExit("gen_targets: no existing 'examples/*' targets found in project.json")

    # Locate the contiguous block of "examples/..." target entries in the
    # raw text so every other key/target is left byte-for-byte untouched.
    first_key = existing_example_keys[0]
    last_key = existing_example_keys[-1]

    first_marker = f'    {json.dumps(first_key)}: {{'
    first_idx = text.index(first_marker)

    last_marker = f'    {json.dumps(last_key)}: {{'
    last_marker_idx = text.rindex(last_marker)
    # Find the end of that target's block: the matching "\n    }," or "\n    }"
    # right before the next top-level key (4-space indent) or the closing
    # "targets" brace (2-space indent).
    tail_search_start = last_marker_idx + len(last_marker)
    end_idx = None
    for terminator in ("\n    },\n", "\n    }\n"):
        pos = text.find(terminator, tail_search_start)
        if pos != -1 and (end_idx is None or pos < end_idx):
            end_idx = pos
    if end_idx is None:
        raise SystemExit("gen_targets: could not find end of last examples/ target block")
    block_end = end_idx + len("\n    }")  # exclude trailing comma/newline

    new_blocks = [dump_target_block(f"examples/{name}", build_target(name)) for name in ordered_names]
    replacement = ",\n".join(new_blocks)

    new_text = text[:first_idx] + replacement + text[block_end:]

    with open(PROJECT_JSON, "w") as f:
        f.write(new_text)

    # Sanity check: result must still be valid JSON equivalent to the intent.
    json.loads(new_text)


if __name__ == "__main__":
    main()
