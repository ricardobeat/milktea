// The node adapters live in the combined library so standalone Glaze still
// has no dependency on Xray.
module glaze;

import dye;
import xray;
import std::core::mem;

struct Rule (xray::Content) @local {
	Border border;
	bool vertical;
}

fn String Rule.render(&self, xray::Rect r) @dynamic {
	return self.border.line(self.vertical ? r.h : r.w, self.vertical);
}

fn xray::Node* rule(Border border, dye::Color color, bool vertical) @local {
	Rule* line = mem::tnew(Rule);
	*line = { .border = border, .vertical = vertical };
	xray::Node* n = xray::content_node(line);
	n.fg = color;
	return vertical ? n.width(xray::cells(1)) : n.height(xray::cells(1));
}

fn xray::Node* hline(Border border = NORMAL, dye::Color color = {}) => rule(border, color, false);
fn xray::Node* vline(Border border = NORMAL, dye::Color color = {}) => rule(border, color, true);
