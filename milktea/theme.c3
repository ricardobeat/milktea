// Themes are ordinary values scoped to a view builder on the UI thread.
// A scope borrows its stack-local copy only until the block exits. Nodes
// and deferred paint callbacks must capture values, never the scope itself.
module milktea;

struct ThemeScope @private {
	typeid kind;
	void* value;
	ThemeScope* outer;
}

ThemeScope* current_theme @private;

// Different component libraries can nest scopes without agreeing on a
// common struct or registering a global key.
macro @with_theme(value; @body()) {
	ThemeScope scope = { .kind = $Typeof(value)::typeid, .value = &value, .outer = current_theme };
	current_theme = &scope;
	defer current_theme = scope.outer;
	@body();
}

fn void* find_theme(typeid kind) @private {
	for (ThemeScope* s = current_theme; s; s = s.outer) {
		if (s.kind == kind) return s.value;
	}
	return null;
}

// Look up the innermost matching type. Return a copy so callers can safely
// customize a nested component without changing its siblings.
macro theme(fallback) {
	void* found = find_theme($Typeof(fallback)::typeid);
	return found ? *($Typeof(fallback)*)found : fallback;
}
