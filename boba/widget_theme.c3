// Existing stateful widgets keep their style fields and original defaults.
// Apply a palette in place so changing the theme preserves user input,
// scroll positions, menu ownership and selection.
module boba;

import boba::controls;
import glaze;

fn void MenuBar.apply_theme(&self, controls::Theme t = controls::current_theme()) {
	self.bar_style = self.title_style = self.item_style = { .fg = t.text, .bg = t.panel };
	self.title_hover_style = { .bg = t.face };
	self.title_open_style = self.item_selected_style = { .fg = t.ink, .bg = t.accent };
	self.shortcut_style = { .fg = t.muted };
	self.panel_style.fg = t.text;
	self.panel_style.bg = self.panel_style.border_bg = t.panel;
	self.panel_style.border_color = t.accent;
	self.controls_style.fg = t.muted;
}

fn void Table.apply_theme(&self, controls::Theme t = controls::current_theme()) {
	self.header_style = { .fg = t.muted, .bold = true };
	self.row_style.fg = t.text;
	self.cursor_style = { .fg = t.ink, .bg = t.highlight() };
	self.border.fg = t.edge;
}

fn void Viewport.apply_theme(&self, controls::Theme t = controls::current_theme()) {
	self.content_style.fg = t.text;
	self.track_style.fg = t.edge;
	self.thumb_style.fg = t.accent;
	self.selection_style = { .fg = t.ink, .bg = t.accent };
}

fn void TextInput.apply_theme(&self, controls::Theme t = controls::current_theme()) {
	self.focused_style.fg = self.blurred_style.fg = t.text;
	self.selection.fg = t.ink;
	self.selection.bg = t.accent;
	self.placeholder_style.fg = t.muted;
}

fn void Textarea.apply_theme(&self, controls::Theme t = controls::current_theme()) {
	self.focused_style.fg = self.blurred_style.fg = t.text;
	self.selection.fg = t.ink;
	self.selection.bg = t.accent;
	self.placeholder_style.fg = self.line_number_style.fg = self.prompt_style.fg = t.muted;
	self.cursor_style = { .fg = t.ink, .bg = t.accent };
}

fn void List.apply_theme(&self, controls::Theme t = controls::current_theme()) {
	self.cursor_style.fg = self.title_style.fg = t.accent;
	self.selected_style.fg = t.success;
	self.item_style.fg = t.text;
	self.dim_style.fg = t.muted;
}

fn void FilePicker.apply_theme(&self, controls::Theme t = controls::current_theme()) {
	self.cursor_style.fg = self.dir_style.fg = self.title_style.fg = t.accent;
	self.selected_style = { .bg = t.accent, .fg = t.ink, .bold = true };
	self.hover_style = { .bg = t.face, .fg = t.text };
	self.file_style.fg = t.text;
	self.hint_style.fg = t.muted;
	self.error_style.fg = t.danger;
}

fn void Progress.apply_theme(&self, controls::Theme t = controls::current_theme()) {
	self.fill_style.fg = t.accent;
	self.empty_style.fg = t.edge;
	self.percent_style.fg = t.muted;
}

fn void Pagination.apply_theme(&self, controls::Theme t = controls::current_theme()) {
	self.active_style.fg = t.accent;
	self.inactive_style.fg = self.subtle_style.fg = t.muted;
}

fn void Help.apply_theme(&self, controls::Theme t = controls::current_theme()) {
	self.key_style.fg = t.accent;
	self.desc_style.fg = t.text;
	self.separator_style.fg = t.muted;
}

fn void Timer.apply_theme(&self, controls::Theme t = controls::current_theme()) {
	self.timer_style.fg = t.accent;
	self.paused_style.fg = self.subtle_style.fg = t.muted;
	self.done_style.fg = t.success;
}

fn void Stopwatch.apply_theme(&self, controls::Theme t = controls::current_theme()) {
	self.timer_style.fg = t.accent;
	self.paused_style.fg = self.subtle_style.fg = t.muted;
}

fn void Spinner.apply_theme(&self, controls::Theme t = controls::current_theme()) {
	self.fg = t.accent;
}

fn void Toast.apply_theme(&self, controls::Theme t = controls::current_theme()) {
	self.style.fg = t.text;
	self.style.bg = self.style.border_bg = t.panel;
	self.style.border_color = t.accent;
}

fn void KeyMap.apply_theme(&self, controls::Theme t = controls::current_theme()) {
	self.key_color = t.accent;
	self.action_color = t.text;
}
