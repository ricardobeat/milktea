module glaze;

import dye;

// glaze styles take dye's Color. The constructors live in milktea::color
// (`color::hex(...)`); inside glaze, call dye directly.
alias Color = dye::Color;
alias ColorKind = dye::ColorKind;
