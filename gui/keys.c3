module milktea_gui;

import milktea;

// Keys from a sokol or GLFW window (sokol's key codes and modifier bits are
// GLFW's) as milktea messages. The window backend and embedding hosts share
// them: see Embed.event.

// Modifier bits, as sokol_app's (SAPP_MODIFIER_*).
const uint MOD_SHIFT = 0x1;
const uint MOD_CTRL = 0x2;
const uint MOD_ALT = 0x4;
const uint MOD_SUPER = 0x8;

faultdef NO_KEY;

// sokol's key codes are GLFW's.
const int KEY_SPACE = 32;
const int KEY_0 = 48;
const int KEY_MINUS = 45;
const int KEY_EQUAL = 61;
const int KEY_A = 65;
const int KEY_Z = 90;
const int KEY_ESCAPE = 256;
const int KEY_ENTER = 257;
const int KEY_TAB = 258;
const int KEY_BACKSPACE = 259;
const int KEY_INSERT = 260;
const int KEY_DELETE = 261;
const int KEY_RIGHT = 262;
const int KEY_LEFT = 263;
const int KEY_DOWN = 264;
const int KEY_UP = 265;
const int KEY_PAGE_UP = 266;
const int KEY_PAGE_DOWN = 267;
const int KEY_HOME = 268;
const int KEY_END = 269;
const int KEY_F1 = 290;
const int KEY_F12 = 301;
const int KEY_KP_0 = 320;
const int KEY_KP_SUBTRACT = 333;
const int KEY_KP_ADD = 334;
const int KEY_KP_ENTER = 335;

const milktea::KeyCode[12] FKEYS = {
	F1, F2, F3, F4, F5, F6, F7, F8, F9, F10, F11, F12,
};

// translate_key maps a key press to a KeyMsg, or NO_KEY for one milktea has
// no code for. Letters normally arrive as text (CHAR events), which keeps
// typing right for every keyboard layout. With ctrl or super held they make
// no text, so they are made here as the RUNE the terminal path emits:
// lowercase, the modifier set, and plain ctrl+c narrowed to CTRL_C.
fn milktea::KeyMsg? translate_key(int key, uint mods) {
	milktea::KeyMsg k = {
		.ctrl = (mods & MOD_CTRL) != 0,
		.alt = (mods & MOD_ALT) != 0,
		.shift = (mods & MOD_SHIFT) != 0,
		.super = (mods & MOD_SUPER) != 0,
	};
	switch (key) {
		case KEY_ENTER:
		case KEY_KP_ENTER: k.code = ENTER;
		case KEY_BACKSPACE: k.code = BACKSPACE;
		case KEY_ESCAPE: k.code = ESC;
		case KEY_TAB: k.code = TAB;
		case KEY_UP: k.code = UP;
		case KEY_DOWN: k.code = DOWN;
		case KEY_LEFT: k.code = LEFT;
		case KEY_RIGHT: k.code = RIGHT;
		case KEY_HOME: k.code = HOME;
		case KEY_END: k.code = END;
		case KEY_DELETE: k.code = DELETE;
		case KEY_INSERT: k.code = INSERT;
		case KEY_PAGE_UP: k.code = PAGE_UP;
		case KEY_PAGE_DOWN: k.code = PAGE_DOWN;
		default:
			if (key >= KEY_F1 && key <= KEY_F12) {
				k.code = FKEYS[key - KEY_F1];
				return k;
			}
			if (!k.ctrl && !k.super) return NO_KEY~;
			// The punctuation an app is likeliest to want a chord on. Keypad
			// and main row give the same rune, the way a terminal does.
			uint punct = 0;
			switch (key) {
				case KEY_MINUS:
				case KEY_KP_SUBTRACT: punct = '-';
				case KEY_EQUAL:
				case KEY_KP_ADD: punct = '=';
				case KEY_0:
				case KEY_KP_0: punct = '0';
				case KEY_SPACE: punct = ' ';
				default:
			}
			if (punct != 0) {
				k.code = RUNE;
				k.rune = punct;
				return k;
			}
			if (key >= KEY_A && key <= KEY_Z) {
				uint lower = (uint)(key - KEY_A) + 'a';
				if (lower == 'c' && k.ctrl && !k.alt && !k.shift && !k.super) {
					k.code = CTRL_C;
					return k;
				}
				k.code = RUNE;
				k.rune = lower;
				return k;
			}
			return NO_KEY~;
	}
	return k;
}

// translate_char maps typed text to a RUNE key, or NO_KEY for text the key
// press already made (ctrl and super chords) and control characters.
fn milktea::KeyMsg? translate_char(uint ch, uint mods) {
	if ((mods & (MOD_CTRL | MOD_SUPER)) != 0) return NO_KEY~;
	if (ch < 32 || ch == 127) return NO_KEY~;
	// Shift is already in the character ('A' against 'a'); reporting it
	// again would make every capital look modified.
	return { .code = RUNE, .rune = ch, .alt = (mods & MOD_ALT) != 0 };
}
