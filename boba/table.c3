module boba;

import milktea;
import xray;
import glaze;
import std::math;
import std::core::dstring;
import std::core::mem;

// Capacities for Table's fixed-size storage. The add_* guards below are
// written against these constants rather than literals: the row guard used to
// read 256 while the array held 64, so the 65th add_row wrote past the end.
const sz MAX_TABLE_COLUMNS = 16;
const sz MAX_TABLE_ROWS    = 64;

// How many rows the header and its separator take above the body.
const sz TABLE_CHROME_ROWS = 2;

// TableColumn defines a column in a table.
struct TableColumn {
	String title;
	sz width;
	xray::Constraint size;
}

// TableRow represents a row of data.
struct TableRow {
	String[8] cells;
	sz cell_count;
}

// Table is a structured data display component.
struct Table (xray::Content) {
	xray::Rect bounds; // last solved layout, for pointer events
	TableColumn[MAX_TABLE_COLUMNS] columns;
	sz col_count;
	TableRow[MAX_TABLE_ROWS] rows;
	sz row_count;
	sz cursor;
	sz scroll_offset;
	Scroller scroll;
	bool browsing; // wheel scrolling can take the selected row out of view
	sz width;
	sz height;
	sz cell_padding; // Horizontal inset per side, within each column's width.
	bool has_header;
	glaze::Style header_style;
	glaze::Style cursor_style;
	glaze::Style row_style;
	glaze::Style border;
}

// new_table creates an empty table.
fn Table new_table() {
	Table t = { };
	t.has_header = true;
	t.header_style = glaze::style().foreground(glaze::color_hex("#00d7ff")).with_bold(true);
	t.cursor_style = glaze::style().foreground(glaze::color_hex("#ff00ff")).with_bold(true);
	t.row_style = glaze::style().foreground(glaze::color_hex("#cccccc"));
	t.border = glaze::style().foreground(glaze::color_hex("#444444"));
	return t;
}

// Keep integer column widths source-compatible with the original API.
macro void Table.add_column(&self, String title, width) {
	$if $Typeof(width) == xray::Constraint:
		self.add_sized_column(title, width);
	$else
		self.add_sized_column(title, xray::cells(width));
	$endif
}

fn void Table.add_sized_column(&self, String title, xray::Constraint size) {
	if (self.col_count >= MAX_TABLE_COLUMNS) return;
	self.columns[self.col_count++] = { .title = title, .width = size.kind == CLEN ? size.value : 0, .size = size };
}

// Resolve from the space the parent actually gave us, in text columns.
fn void Table.resolve_columns(&self, sz width) {
	self.width = width;
	xray::Constraint[MAX_TABLE_COLUMNS] sizes;
	xray::Rect[MAX_TABLE_COLUMNS] slots;
	for (sz i = 0; i < self.col_count; i++) sizes[i] = self.columns[i].size;
	xray::layout_h_gap({ .w = width, .h = 1 }, sizes[:self.col_count], 1, slots[..]);
	for (sz i = 0; i < self.col_count; i++) self.columns[i].width = slots[i].w;
}

// add_row adds a row with the given cell values.
fn void Table.add_row(&self, String c0) {
	if (self.row_count >= MAX_TABLE_ROWS) return;
	TableRow r = { };
	r.cells[0] = c0;
	r.cell_count = 1;
	self.rows[self.row_count] = r;
	self.row_count++;
}

// add_row2 adds a row with 2 cells.
fn void Table.add_row2(&self, String c0, String c1) {
	if (self.row_count >= MAX_TABLE_ROWS) return;
	TableRow r = { };
	r.cells[0] = c0;
	r.cells[1] = c1;
	r.cell_count = 2;
	self.rows[self.row_count] = r;
	self.row_count++;
}

// add_row3 adds a row with 3 cells.
fn void Table.add_row3(&self, String c0, String c1, String c2) {
	if (self.row_count >= MAX_TABLE_ROWS) return;
	TableRow r = { };
	r.cells[0] = c0;
	r.cells[1] = c1;
	r.cells[2] = c2;
	r.cell_count = 3;
	self.rows[self.row_count] = r;
	self.row_count++;
}

// handle_key processes table navigation keybindings.
// Returns true if the key was consumed.
fn bool Table.handle_key(&self, milktea::KeyMsg k) {
	sz visible = self.visible_rows();

	switch (k.code) {
		case milktea::KeyCode.UP:
			if (self.cursor > 0) self.cursor--;
			return true;
		case milktea::KeyCode.DOWN:
			if (self.cursor < self.row_count - 1) self.cursor++;
			return true;
		case milktea::KeyCode.HOME:
			self.cursor = 0;
			return true;
		case milktea::KeyCode.END:
			// row_count == 0 would leave cursor at -1, which view() then
			// indexes with.
			self.cursor = self.row_count > 0 ? self.row_count - 1 : 0;
			return true;
		case milktea::KeyCode.PAGE_UP:
			self.cursor -= visible;
			if (self.cursor < 0) self.cursor = 0;
			return true;
		case milktea::KeyCode.PAGE_DOWN:
			self.cursor += visible;
			if (self.cursor >= self.row_count) self.cursor = self.row_count > 0 ? self.row_count - 1 : 0;
			return true;
		default:
			return false;
	}
}

// visible_rows is how many rows fit in the table's height, leaving room for
// the header and the separator under it.
fn sz Table.visible_rows(&self) {
	sz n = self.height - (self.has_header ? TABLE_CHROME_ROWS : 0);
	return n < 1 ? 1 : n;
}

// fit_cell pads or truncates a cell to width display columns. Measuring bytes
// instead would split a multi-byte glyph and misalign every column after it.
// Truncating can stop short of the width when a wide glyph does not fit, so
// the result is padded again.
fn String fit_cell(String cell, sz width, sz padding = 0) @local {
	// Give the last available column to content before reserving padding.
	sz pad = padding > 0 && width > 2 ? math::min(padding, (width - 1) / 2) : 0;
	width -= 2 * pad;
	String s = cell;
	sz w     = glaze::string_width(s);
	if (w > width) {
		s = glaze::truncate_to_width(s, width);
		w = glaze::string_width(s);
	}
	if (!pad && w == width) return s;
	DString padded = dstring::temp();
	for (sz p = 0; p < pad; p++) padded.append_char(' ');
	padded.append_string(s);
	for (sz p = w; p < width + pad; p++) padded.append_char(' ');
	return padded.str_view();
}

// view returns the rendered table string.
fn String Table.view(&self) {
	if (self.width > 0) self.resolve_columns(self.width);
	return self.render_rows(self.visible_rows(), true);
}

fn String Table.header(&self, bool style_rule = false) {
	DString out = dstring::temp();
	if (self.has_header) {
		for (sz c = 0; c < self.col_count; c++) {
			String cell = fit_cell(self.columns[c].title, self.columns[c].width, self.cell_padding);
			out.append_string(self.header_style.render(cell));
			if (c < self.col_count - 1) out.append_char(' ');
		}
		out.append_char('\n');

		// Separator
		sz total_w = 0;
		for (sz c = 0; c < self.col_count; c++) total_w += self.columns[c].width;
		total_w += self.col_count - 1;
		String rule = glaze::NORMAL.line(total_w);
		out.append_string(style_rule ? self.border.render(rule) : rule);
		out.append_char('\n');
	}

	return out.str_view();
}

fn String Table.render_rows(&self, sz count, bool include_header) {
	sz visible = self.visible_rows();
	if (!self.browsing) {
		if (self.cursor < self.scroll_offset) self.scroll_offset = self.cursor;
		if (self.cursor >= self.scroll_offset + visible) self.scroll_offset = self.cursor - visible + 1;
	}
	if (self.scroll_offset + visible > self.row_count) self.scroll_offset = self.row_count - visible;
	if (self.scroll_offset < 0) self.scroll_offset = 0;
	DString out = dstring::temp();
	if (include_header && self.has_header) out.append_string(self.header());
	sz end = self.scroll_offset + count;
	if (end > self.row_count) end = self.row_count;

	for (sz r = self.scroll_offset; r < end; r++) {
		TableRow row       = self.rows[r];
		glaze::Style rs = (r == self.cursor) ? self.cursor_style : self.row_style;

		// Paint the selection as one run, including separators and trailing space.
		bool highlight = r == self.cursor && rs.bg.kind != NONE;
		DString line = dstring::temp();
		DString* dest = highlight ? &line : &out;
		for (sz c = 0; c < self.col_count; c++) {
			String cell = c < row.cell_count ? row.cells[c] : "";
			String fitted = fit_cell(cell, self.columns[c].width, self.cell_padding);
			dest.append_string(highlight ? fitted : rs.render(fitted));
			if (c < self.col_count - 1) dest.append_char(' ');
		}
		if (highlight) {
			String text = line.str_view();
			out.append_string(rs.render(self.width > 0 ? fit_cell(text, self.width) : text));
		}
		out.append_char('\n');
	}

	return out.str_view();
}

// ── layout tree ──────────────────────────────────────────────────────────────

fn String Table.render(&self, xray::Rect r) @dynamic {
	self.width = r.w;
	self.height = r.h;
	return self.view();
}

fn sz Table.measure(&self, sz width) @dynamic => self.height;
fn sz Table.measure_width(&self, sz height) @dynamic => self.width;

fn xray::Node* Table.node(&self) => xray::content_node(self);

// The scrolling body has a separate clip from the fixed header.
struct TableHeader (xray::Content) {
	Table* table;
}

fn String TableHeader.render(&self, xray::Rect r) @dynamic {
	self.table.resolve_columns(r.w);
	return self.table.header(style_rule: true);
}

struct TableBody (xray::Content) {
	Table* table;
	sz shift;
}

fn String TableBody.render(&self, xray::Rect r) @dynamic {
	Table* table = self.table;
	table.resolve_columns(r.w);
	table.height = r.h - (self.shift > 0 ? 1 : 0) + (table.has_header ? TABLE_CHROME_ROWS : 0);
	return table.render_rows(r.h, false);
}

fn xray::Node* Table.scrolling_node(&self) {
	TableBody* body = mem::tnew(TableBody);
	*body = { .table = self, .shift = self.browsing ? self.scroll.shift() : 0 };
	xray::Node* box = xray::vstack();
	if (self.has_header) {
		TableHeader* header = mem::tnew(TableHeader);
		header.table = self;
		box.add(xray::content_node(header).height(xray::cells(TABLE_CHROME_ROWS)));
	}
	return box.add(xray::content_node(body).fill(1).scroll_shift(body.shift));
}
