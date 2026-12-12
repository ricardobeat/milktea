module glaze;

import std::core::dstring;

// Repeat a border edge over an exact span. A separator uses no corner cells.
fn String Border.line(self, sz length, bool vertical = false) {
	DString out = dstring::temp();
	for (sz i = 0; i < length; i++) {
		if (vertical && i > 0) out.append_char('\n');
		out.append_string(vertical ? self.left : self.top);
	}
	return out.str_view();
}
