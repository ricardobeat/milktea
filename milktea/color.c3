module milktea::color;

import dye;

// Short names for dye's colors: `import milktea;` then `color::hex("#00d7ff")`.
// The type stays dye::Color (also reachable as glaze::Color and xray::Color).

alias Color = dye::Color;
alias Kind = dye::ColorKind;

alias none = dye::color_none;
alias transparent = dye::color_transparent;
alias ansi = dye::color_ansi;
alias ansi256 = dye::color_256;
alias rgb = dye::color_rgb;
alias rgba = dye::color_rgba;
alias hex = dye::color_hex;

alias hsl = dye::hsl;
alias hcl = dye::hcl;
alias blend_hsl = dye::blend_hsl;
alias blend_hcl = dye::blend_hcl;
alias blend_luv = dye::blend_luv;
alias ramp = dye::color_ramp;
