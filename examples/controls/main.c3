module controls_gui;

import milktea;
import boba::controls;
import xray;

fn bool native_available() => false;
fn xray::Node* name_field(Native* page) => controls::input(&page.name);
fn xray::Node* city_field(Native* page) => page.region.node();

fn int main() {
	Model m = {};
	return milktea::@run(&m, {
		.alt_screen = true,
		.mouse_mode = milktea::MouseMode.MOUSE_MODE_ALL_MOTION,
	});
}
