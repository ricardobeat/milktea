// Terminal entrypoint for the images example.
module images;

import milktea;

fn int main() {
	Model m;
	return milktea::@run(&m, { .alt_screen = true });
}
