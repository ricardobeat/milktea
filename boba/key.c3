module boba;

import milktea;
import glaze;
import std::core::string;
import std::core::dstring;
import utf8;

// KeyBinding defines a mapping from key conditions to named actions.
struct KeyBinding {
	String key; // key string to match (e.g. "ctrl+c", "up", "enter", "q")
	String action; // named action (e.g. "quit", "select", "next")
	bool alt; // requires Alt modifier
	bool ctrl; // requires Ctrl modifier
}

// MAX_KEY_BINDINGS is how many bindings a KeyMap holds. Adding more is a bug
// in the caller, not a binding to drop.
const sz MAX_KEY_BINDINGS = 32;

// KeyMap holds a set of named key bindings.
struct KeyMap {
	KeyBinding[MAX_KEY_BINDINGS] bindings;
	glaze::Color key_color, action_color;
	sz count;
}

// new_keymap creates an empty key map.
fn KeyMap new_keymap() {
	return { };
}

// bind adds a key binding to the map.
fn void KeyMap.bind(&self, String key, String action) {
	assert(self.count < MAX_KEY_BINDINGS, "a KeyMap holds %d bindings", MAX_KEY_BINDINGS);
	if (self.count >= MAX_KEY_BINDINGS) return;
	self.bindings[self.count] = { .key = key, .action = action };
	self.count++;
}

// bind_mod adds a key binding with modifier requirements.
fn void KeyMap.bind_mod(&self, String key, String action, bool alt, bool ctrl) {
	assert(self.count < MAX_KEY_BINDINGS, "a KeyMap holds %d bindings", MAX_KEY_BINDINGS);
	if (self.count >= MAX_KEY_BINDINGS) return;
	self.bindings[self.count] = { .key = key, .action = action, .alt = alt, .ctrl = ctrl };
	self.count++;
}

// match checks a KeyMsg against all bindings and returns the action name, or "" if none match.
// Uses milktea::KeyMsg.code and milktea::KeyMsg.rune for matching.
//
// A binding without modifiers does not fire for a ctrl or alt chord: "q" is
// not "ctrl+q". The exception is a key whose name already spells the modifier
// out, since ctrl+c is a key code of its own.
fn String KeyMap.match(&self, milktea::KeyMsg k) {
	String matched = key_match_string(k);
	if (matched.len == 0) return "";

	bool key_has_ctrl = matched.len > 5 && matched[:5] == "ctrl+";
	bool key_has_alt  = matched.len > 4 && matched[:4] == "alt+";

	for (sz i = 0; i < self.count; i++) {
		KeyBinding b = self.bindings[i];
		if (matched != b.key) continue;
		if (!key_has_ctrl && b.ctrl != k.ctrl) continue;
		if (!key_has_alt && b.alt != k.alt) continue;
		return b.action;
	}
	return "";
}

// key_match_string converts a KeyMsg to a string for matching.
fn String key_match_string(milktea::KeyMsg k) {
	switch (k.code) {
		case milktea::KeyCode.CTRL_C: return "ctrl+c";
		case milktea::KeyCode.UP: return "up";
		case milktea::KeyCode.DOWN: return "down";
		case milktea::KeyCode.LEFT: return "left";
		case milktea::KeyCode.RIGHT: return "right";
		case milktea::KeyCode.PAGE_UP: return "pgup";
		case milktea::KeyCode.PAGE_DOWN: return "pgdown";
		case milktea::KeyCode.HOME: return "home";
		case milktea::KeyCode.END: return "end";
		case milktea::KeyCode.ENTER: return "enter";
		case milktea::KeyCode.ESC: return "esc";
		case milktea::KeyCode.TAB: return "tab";
		case milktea::KeyCode.BACKSPACE: return "backspace";
		case milktea::KeyCode.DELETE: return "delete";
		case milktea::KeyCode.RUNE:
			if (k.rune == ' ') return "space";
			// rune is a codepoint — encode as UTF-8 rather than %c on a single byte
			char[4] enc;
			sz n = utf8::encode(k.rune, enc[..]);
			return string::tformat("%s", (String)enc[:n]);
		default: return "";
	}
}

// has_binding returns true if any binding matches the given action.
fn bool KeyMap.has_binding(&self, String action) {
	for (sz i = 0; i < self.count; i++) {
		if (self.bindings[i].action == action) return true;
	}
	return false;
}

// view returns the bindings as a two-column string.
fn String KeyMap.view(&self) {
	DString out = dstring::temp();
	glaze::Style key_style = glaze::style().foreground(self.key_color.kind == NONE ? glaze::color_hex("#00d7ff") : self.key_color).with_bold(true);
	glaze::Style act_style = glaze::style().foreground(self.action_color.kind == NONE ? glaze::color_hex("#cccccc") : self.action_color);
	for (sz i = 0; i < self.count; i++) {
		out.append_string(string::tformat("  %-7s  ", key_style.render(self.bindings[i].key)));
		out.append_string(act_style.render(self.bindings[i].action));
		out.append_char('\n');
	}
	return out.str_view();
}

// default_help_keymap returns a common help key map.
fn KeyMap default_help_keymap() {
	KeyMap km = new_keymap();
	km.bind("q", "quit");
	km.bind("ctrl+c", "quit");
	km.bind("esc", "quit");
	km.bind("up", "up");
	km.bind("down", "down");
	km.bind("enter", "select");
	return km;
}