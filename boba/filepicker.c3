module boba;

import milktea;
import xray;
import glaze;
import std::io;
import std::os::posix;
import std::core::dstring;
import std::core::mem;

// FilePicker is a file browser component.
struct FilePicker (xray::Content) {
	char[64][64] names;
	sz[64] name_lens;
	bool[64] is_dirs;
	sz count;
	sz cursor;
	sz scroll;
	// Distinct from cursor (the keyboard position): the row that the user
	// clicked, kept across frames so its highlight survives until the next
	// click moves it. -1 = no row selected yet.
	sz selected;
	// Row currently under the pointer, -1 if none. The picker manages this
	// itself through each row node's on_hover_in/out hooks; the app does not
	// have to touch it.
	sz hover;
	// current_dir views dir_buf, which the picker owns: callers usually pass
	// temp strings to load_dir, and those are gone once the frame ends.
	String current_dir;
	DString dir_buf;
	String selected_name;
	sz width;
	sz height;
	glaze::Style cursor_style;
	glaze::Style selected_style;
	glaze::Style hover_style;
	glaze::Style dir_style;
	glaze::Style file_style;
	glaze::Style title_style;
	glaze::Style hint_style;
	glaze::Style error_style;
	// Row-click callback the app registers through on_row_click. Fires when
	// any visible row is pressed, with the row's name and a flag for whether
	// it is a directory. The app usually responds by loading the dir or
	// opening the file; both are single-line setters and need no col/row
	// arithmetic.
	FilePickerRowFn on_row_click_fn;
	void* on_row_click_ctx;
}

// FilePickerRowFn is what FilePicker.on_row_click takes. id is the per-call
// ctx the app registered; name is the row's filename (without the trailing
// slash, for both files and directories); is_dir reports the kind; col, row
// are the press position in cells (rarely useful — the name is the identity).
alias FilePickerRowFn = fn void(void* id, String name, bool is_dir, sz col, sz row);

// new_file_picker creates a file picker starting in the given directory.
fn FilePicker new_file_picker(String start_dir) {
	FilePicker fp = { };
	fp.current_dir = start_dir;
	fp.selected = -1;
	fp.hover = -1;
	fp.cursor_style = glaze::style().foreground(glaze::color_hex("#ff00ff")).with_bold(true);
	fp.selected_style = glaze::style().background(glaze::color_hex("#444444")).foreground(glaze::color_hex("#ffffff")).with_bold(true);
	fp.hover_style = glaze::style().background(glaze::color_hex("#2a2a2a")).foreground(glaze::color_hex("#ffffff"));
	fp.dir_style = glaze::style().foreground(glaze::color_hex("#00d7ff"));
	fp.file_style = glaze::style().foreground(glaze::color_hex("#cccccc"));
	fp.title_style = glaze::style().foreground(glaze::color_hex("#00d7ff")).with_bold(true);
	fp.hint_style = glaze::style().foreground(glaze::color_hex("#666666"));
	fp.error_style = glaze::style().foreground(glaze::color_hex("#ff0000"));
	return fp;
}

// on_row_click registers the app's handler for presses on visible rows. The
// callback fires once per click with the row's file name and a flag for
// whether it is a directory; the picker resolves "which row" internally and
// updates its own `selected` / `selected_name` fields before calling.
//
// ctx is whatever the app wants back from the callback — typically &self, the
// owning editor. The picker keeps the address; the picker itself lives for
// the duration of the app, so ctx stays valid across frames.
fn void FilePicker.on_row_click(&self, FilePickerRowFn cb, void* ctx) {
	self.on_row_click_fn = cb;
	self.on_row_click_ctx = ctx;
}

// load_dir loads the contents of a directory.
fn void FilePicker.load_dir(&self, String path) {
	self.selected_name = "";
	self.selected = -1;
	self.hover = -1;
	self.count = 0;
	self.cursor = 0;
	self.scroll = 0;
	// Copy before freeing the old buffer: `path` may be a slice of
	// current_dir itself (Backspace goes to its parent).
	DString dir = dstring::new(mem, path);
	self.dir_buf.free();
	self.dir_buf = dir;
	self.current_dir = dir.str_view();

	// The browser build has no filesystem: the listing stays empty.
	$if !$feat(MILKTEA_WEB):
	@pool() {
		DIRPtr d = posix::opendir(self.current_dir.zstr_tcopy());
		if (!d) return;
		defer posix::closedir(d);
		Posix_dirent* ent;
		while (self.count < 64 && (ent = posix::readdir(d))) {
			String name = ((ZString)&ent.name).str_view();
			// Hidden files are left out, and so is ".", which is the
			// directory already shown; ".." stays, as the way up.
			if (name.len == 0 || (name[0] == '.' && name != "..")) continue;
			if (name.len >= self.names[0].len) continue;
			sz j = name.len;
			self.names[self.count][:j] = name[:j];
			self.names[self.count][j] = 0;
			self.name_lens[self.count] = j;
			self.is_dirs[self.count] = ent.d_type == posix::DT_DIR;
			self.count++;
		}
	};
	$endif
	self.sort();
}

// sort puts ".." first, then directories, then files, each by name without
// regard to case: the order a listing is read in, not the order the disk
// keeps it in.
fn void FilePicker.sort(&self) {
	for (sz i = 1; i < self.count; i++) {
		for (sz j = i; j > 0 && self.before(j, j - 1); j--) {
			char[64] name = self.names[j];
			self.names[j] = self.names[j - 1];
			self.names[j - 1] = name;
			sz len = self.name_lens[j];
			self.name_lens[j] = self.name_lens[j - 1];
			self.name_lens[j - 1] = len;
			bool dir = self.is_dirs[j];
			self.is_dirs[j] = self.is_dirs[j - 1];
			self.is_dirs[j - 1] = dir;
		}
	}
}

// before reports whether entry a sorts ahead of entry b.
fn bool FilePicker.before(&self, sz a, sz b) {
	String na = (String)self.names[a][:self.name_lens[a]];
	String nb = (String)self.names[b][:self.name_lens[b]];
	if ((na == "..") != (nb == "..")) return na == "..";
	if (self.is_dirs[a] != self.is_dirs[b]) return self.is_dirs[a];
	sz n = na.len < nb.len ? na.len : nb.len;
	for (sz i = 0; i < n; i++) {
		char ca = na[i].to_lower();
		char cb = nb[i].to_lower();
		if (ca != cb) return ca < cb;
	}
	return na.len < nb.len;
}

// clear_selection drops the row a click chose. Navigating with the arrows
// means the cursor is the current row again, and a list showing two
// highlighted rows — one the keyboard's, one the pointer's — is a list whose
// selection looks like it ignores the arrow keys.
fn void FilePicker.clear_selection(&self) {
	self.selected = -1;
	self.selected_name = "";
}

// handle_key processes file picker keybindings.
// Returns true if the key was consumed.
fn bool FilePicker.handle_key(&self, milktea::KeyMsg k) {
	switch (k.code) {
		case milktea::KeyCode.UP:
			if (self.cursor > 0) self.cursor--;
			self.clear_selection();
			return true;
		case milktea::KeyCode.DOWN:
			if (self.cursor < self.count - 1) self.cursor++;
			self.clear_selection();
			return true;
		case milktea::KeyCode.ENTER:
			if (self.cursor < self.count && self.is_dirs[self.cursor]) {
				DString new_path = dstring::temp();
				new_path.append_string(self.current_dir);
				new_path.append_char('/');
				new_path.append_string((String)self.names[self.cursor][:self.name_lens[self.cursor]]);
				self.load_dir(new_path.str_view());
			} else if (self.cursor < self.count) {
				self.selected = self.cursor;
				self.selected_name = (String)self.names[self.cursor][:self.name_lens[self.cursor]];
			}
			return true;
		case milktea::KeyCode.BACKSPACE:
		case milktea::KeyCode.LEFT:
			// Go to parent directory
			if (self.current_dir.len > 1) {
				sz last_slash = self.current_dir.len - 1;
				while (last_slash > 0 && self.current_dir[last_slash] != '/') last_slash--;
				if (last_slash > 0) {
					self.load_dir((String)self.current_dir[:last_slash]);
				} else {
					self.load_dir("/");
				}
			}
			return true;
		default:
			return false;
	}
}

// view returns the rendered file picker string.
fn String FilePicker.view(&self) {
	DString out = dstring::temp();
	out.append_string(self.title_style.render(string::tformat("Files: %s", self.current_dir)));
	out.append_char('\n');

	sz visible = self.height - 4;
	if (visible < 1) visible = 1;

	// Adjust scroll
	if (self.cursor < self.scroll) self.scroll = self.cursor;
	if (self.cursor >= self.scroll + visible) self.scroll = self.cursor - visible + 1;

	sz end = self.scroll + visible;
	if (end > self.count) end = self.count;

	for (sz i = self.scroll; i < end; i++) {
		String name   = (String)self.names[i][:self.name_lens[i]];
		String suffix = self.is_dirs[i] ? "/" : "";
		String marker = (i == self.cursor) ? "> " : "  ";

		if (i == self.cursor) {
			out.append_string(self.cursor_style.render(string::tformat("%s%s%s", marker, name, suffix)));
		} else if (self.is_dirs[i]) {
			out.append_string(self.dir_style.render(string::tformat("%s%s%s", marker, name, suffix)));
		} else {
			out.append_string(self.file_style.render(string::tformat("%s%s%s", marker, name, suffix)));
		}
		out.append_char('\n');
	}

	out.append_char('\n');
	out.append_string(self.hint_style.render("Enter: open | Backspace: parent | q: quit"));
	return out.str_view();
}

// ── layout tree ──────────────────────────────────────────────────────────────

fn String FilePicker.render(&self, xray::Rect r) @dynamic {
	self.width = r.w;
	self.height = r.h;
	return self.view();
}

fn sz FilePicker.measure(&self, sz width) @dynamic => self.height;
fn sz FilePicker.measure_width(&self, sz height) @dynamic => self.width;

fn xray::Node* FilePicker.node(&self) => xray::content_node(self);

// ── click / hover wiring ─────────────────────────────────────────────────────
//
// The picker manages hover and selected internally: row nodes fire
// picker_row_hover_in / *_out so the picker knows which row the pointer is
// over (regardless of whether the app registered an on_row_click), and
// picker_row_clicked updates the selected index before delegating to the
// app's registered callback. The app never has to walk a target list to
// figure out which row was clicked.
//
// A click also moves the cursor, since the cursor is the keyboard's idea of
// the current row and a click is the pointer saying which row that is: leave
// it behind and the next arrow key moves the highlight away from the row the
// user just clicked, which reads as the list ignoring the keyboard.
//
// ctx for picker_row_clicked / hover_in / hover_out is a fresh PickRowCtx on
// tmem that captures &self + index, so the framework only sees a void* and
// the picker's static handler does the cast.

struct PickRowCtx {
	FilePicker* picker;
	sz index;
}

fn void picker_row_clicked(void* id, String id_str, sz col, sz row) @local {
	PickRowCtx* rc = (PickRowCtx*)id;
	FilePicker* fp = rc.picker;
	sz i = rc.index;
	if (i < 0 || i >= fp.count) return;
	fp.cursor = i;
	fp.selected = i;
	fp.selected_name = (String)fp.names[i][:fp.name_lens[i]];
	if (fp.on_row_click_fn != null) {
		fp.on_row_click_fn(fp.on_row_click_ctx,
			fp.selected_name, fp.is_dirs[i], col, row);
	}
}

fn void picker_row_hover_in(void* id, String id_str, sz col, sz row) @local {
	PickRowCtx* rc = (PickRowCtx*)id;
	rc.picker.hover = rc.index;
}

fn void picker_row_hover_out(void* id, String id_str, sz col, sz row) @local {
	PickRowCtx* rc = (PickRowCtx*)id;
	if (rc.picker.hover == rc.index) rc.picker.hover = -1;
}

// row_node builds one row as an xray node, picking the style from the row's
// relationship to cursor / selected / hover. ctx is a fresh PickRowCtx that
// the node tree keeps alive for the frame — tmem handles the cleanup.
fn xray::Node* FilePicker.row_node(&self, sz i) {
	String name = (String)self.names[i][:self.name_lens[i]];
	String suffix = self.is_dirs[i] ? "/" : "";
	glaze::Style* s;
	if (i == self.cursor) { s = &self.cursor_style; }
	else if (i == self.selected) { s = &self.selected_style; }
	else if (i == self.hover) { s = &self.hover_style; }
	else if (self.is_dirs[i]) { s = &self.dir_style; }
	else { s = &self.file_style; }
	String marker = (i == self.cursor) || (i == self.selected) ? "> " : "  ";
	String label = string::tformat("%s%s%s", marker, name, suffix);
	PickRowCtx* rc = mem::tnew(PickRowCtx);
	rc.picker = self;
	rc.index = i;
	xray::Node* n = milktea::text(label, *s).height(milktea::cells(1));
	n.id("file").key(string::tformat("%s%s", name, suffix)).role(LIST_ITEM).ref(rc)
		.on_click(&picker_row_clicked)
		.on_hover_in(&picker_row_hover_in)
		.on_hover_out(&picker_row_hover_out);
	return n;
}

// tree_node returns the picker as a real layout tree: a vstack of one node
// per visible row, each clickable and hover-aware. Apps building a sidebar
// or dialog from a FilePicker use this in their view() — the alternative,
// rendering the picker as one content node, makes the rows invisible to
// mouse hit-testing.
//
// scroll is reconciled with cursor here, the same way view() does for the
// string form, so the visible rows in the tree match the rows the terminal
// would see.
fn xray::Node* FilePicker.tree_node(&self) {
	sz visible = self.height - 4;
	if (visible < 1) visible = 1;
	if (self.cursor < self.scroll) self.scroll = self.cursor;
	if (self.cursor >= self.scroll + visible) self.scroll = self.cursor - visible + 1;
	sz end = self.scroll + visible;
	if (end > self.count) end = self.count;

	xray::Node* v = xray::vstack();
	v.add(milktea::text(string::tformat("Files: %s", self.current_dir), self.title_style)
		.height(milktea::cells(1)));
	for (sz i = self.scroll; i < end; i++) {
		v.add(self.row_node(i));
	}
	// Pad with empty rows so the picker's total height matches the rect the
	// app laid out, otherwise the next thing under it slides up when fewer
	// than `visible` rows exist.
	sz pad = visible - (end - self.scroll);
	for (sz i = 0; i < pad; i++) {
		v.add(milktea::text("", self.file_style).height(milktea::cells(1)));
	}
	v.add(milktea::text("Enter: open | Backspace: parent | q: quit", self.hint_style)
		.height(milktea::cells(1)));
	return v;
}
