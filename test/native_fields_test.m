// Standalone AppKit test. Run on macOS from the repository root.
// clang test/native_fields_test.m gui/platform_macos.m -framework Cocoa -framework CoreText -framework CoreGraphics -o out/native-fields-test
// ./out/native-fields-test
#import <AppKit/AppKit.h>
#include <assert.h>
#include <string.h>

static NSWindow *win;
const void *mt_window(void) { return win; }

void mt_fields_begin(void (*)(void *, const char *, int));
void mt_field_input(void *, int, int, int, int, const char *, const char *, int, int);
void mt_field_select(void *, int, int, int, int, const char **, int, int);
void mt_fields_end(void);

static int option = -1;
static char text[8];
static void changed(void *ctx, const char *s, int i) {
	if (s) {
		assert(ctx == text && strlen(s) < sizeof(text));
		strcpy(text, s);
	} else {
		assert(ctx == &option);
		option = i;
	}
}

int main(void) {
	@autoreleasepool {
		[NSApplication sharedApplication];
		win = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 500, 500)
			styleMask:NSWindowStyleMaskTitled backing:NSBackingStoreBuffered defer:NO];
		win.contentView.wantsLayer = YES;
		const char *names[] = { "North", "South", "West" };
		mt_fields_begin(changed);
		mt_field_input(text, 20, 45, 250, 30, "Alice", "Name", 0, 7);
		mt_field_select(&option, 20, 95, 250, 30, names, 3, 1);
		mt_fields_end();

		NSView *box = win.contentView;
		assert(box.subviews.count == 3);
		NSTextField *input = box.subviews[1];
		NSPopUpButton *select = box.subviews[2];
		assert([input.stringValue isEqualToString:@"Alice"] && fabs(NSMidY(input.frame) - 440) <= 0.5);
		assert(NSHeight(input.frame) == ceil(input.intrinsicContentSize.height));
		assert(select.indexOfSelectedItem == 1 && [select.title isEqualToString:@"South"]);
		[select selectItemAtIndex:2];
		[select sendAction:select.action to:select.target];
		assert(option == 2);

		// Seven bytes would cut the last character in half.
		input.stringValue = @"café!é";
		[input.delegate controlTextDidChange:[NSNotification
			notificationWithName:NSControlTextDidChangeNotification object:input]];
		assert(strcmp(text, "café!") == 0);

		mt_fields_begin(changed);
		mt_field_input(text, 25, 30, 200, 30, "Bob", "Name", 0, 7);
		mt_fields_end();
		assert(box.subviews.count == 2 && box.subviews[1] == input);
		assert([input.stringValue isEqualToString:@"Bob"] && fabs(NSMidY(input.frame) - 455) <= 0.5);
		mt_fields_begin(changed);
		mt_fields_end();
		assert(box.subviews.count == 1);
		[win release];
		puts("AppKit field checks passed");
	}
}
