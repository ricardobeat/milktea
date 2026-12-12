module glaze_line_test;
import glaze;
import xray;
import milktea;

fn void test_lines_fill_the_solved_span_without_end_caps() @test {
	assert(glaze::NORMAL.line(0) == "");
	assert(glaze::THICK.line(1) == "━");
	assert(glaze::DOUBLE.line(2, true) == "║\n║");
	xray::Node* row = xray::hstack().add(glaze::vline()).add(glaze::hline().width(xray::fill(1)));
	row.solve({ .w = 6, .h = 3 });
	assert(row.child_rect(0).w == 1 && row.child_rect(0).h == 3);
	assert(row.child_rect(1).w == 5 && row.child_rect(1).h == 1);
}
