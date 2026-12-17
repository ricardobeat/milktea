module xray;

import dye;

// xray takes dye's Color. The constructors live in milktea::color
// (`color::rgb(...)`); inside xray, call dye directly.
alias Color = dye::Color;
alias ColorKind = dye::ColorKind;
alias ColorProfile = dye::ColorProfile;

const Color TRANSPARENT = { .kind = ColorKind.TRANSPARENT };

alias palette_256 = dye::palette_256;
alias downsample_truecolor_to_256 = dye::downsample_truecolor_to_256;
alias downsample_256_to_ansi = dye::downsample_256_to_ansi;
alias downsample_truecolor_to_ansi = dye::downsample_truecolor_to_ansi;

alias BlendSpace = dye::BlendSpace;
alias blend_gradient = dye::blend_gradient;