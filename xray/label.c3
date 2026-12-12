module xray;

import utf8;
import std::math;

fn bool Node.has_label(&self) => self.layout_metrics.pixels && self.layout_metrics.label_advance && self.label_text.len > 0;

// Measurement and recording share line breaks. The backend supplies advances
// in logical points. Only the final width rounds up to a layout coordinate.
fn Rect Node.label_size(&self, sz width, ScreenBuffer* dst = null, Rect area = {}) {
	String s = self.label_text;
	sz height = self.layout_metrics.unit_h();
	Rect size;
	sz start;
	while (start <= s.len) {
		if (dst && size.h + height > area.h) break;
		sz end = start;
		sz space = -1;
		double pen, at_space;
		while (end < s.len && s[end] != '\n') {
			uint cp;
			sz bytes = utf8::decode(s[end..], &cp);
			if (bytes <= 0) bytes = 1;
			double next = pen + self.layout_metrics.label_advance(cp);
			if (cp == ' ') { space = end; at_space = pen; }
			if (width > 0 && next > width) break;
			pen = next;
			end += bytes;
		}
		sz resume = end + 1;
		if (end < s.len && s[end] != '\n') {
			if (self.label_nowrap) {
				while (resume < s.len && s[resume] != '\n') resume++;
				resume++;
			} else if (space > start) {
				end = space;
				resume = space + 1;
				pen = at_space;
			} else if (end > start) {
				resume = end;
			} else {
				// Skip a single glyph wider than the entire box without splitting UTF-8.
				while (resume < s.len && (s[resume] & 0xc0) == 0x80) resume++;
				if (resume == s.len) resume++;
			}
		}
		if (dst && end > start) {
			dst.paint_ops.push({ .kind = LABEL, .pixels = true, .col = area.x, .row = area.y + size.h,
				.label = s[start:end - start], .cell = { .style = { .fg = dst.inherit_fg } } });
		}
		size.w = math::max(size.w, (sz)math::ceil(pen));
		size.h += height;
		start = resume;
	}
	return size;
}
