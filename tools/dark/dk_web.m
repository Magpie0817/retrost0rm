// dk_web.m : web pages without paper of their own (a UIWebView one can see through, such as Cydia's pages) on something that was made dark. The page isn't
// changed, only what WebKit paints: light boxes get dark, and each piece of text goes by what is really below it. dk_text.m does that; it has to read the
// picture for it, which it can't while the graphics chip paints it. So the tiles of these pages, and only of these, are painted by the processor.
#include "dk.h"

@interface NSObject (DKTiles) - (void)removeAllTiles; - (BOOL)tilesOpaque; - (void)setNeedsDisplay; @end
extern void WebThreadLock(void);
enum { WANTED = 1, PLAIN = 2 }; static char k_way;       // of the page's window in WebKit: WebKit wants the graphics chip | not for this page
static int way(id w) { return (int)(intptr_t)objc_getAssociatedObject(w, &k_way); }
static void set_way(id w, int s) { objc_setAssociatedObject(w, &k_way, (id)(intptr_t)s, OBJC_ASSOCIATION_ASSIGN); }
HOOK(void, chip, "WAKWindow", "setAcceleratedDrawingEnabled:", "v@:c", BOOL y) { int s = way(self) & PLAIN; set_way(self, s | (y ? WANTED : 0)); old_chip(self, _cmd, y && !s); }

BOOL dk_is_page(UIView *v) {                             // the page of a UIWebView; text views, fields being edited and Mail have pages, too, with rules of their own
    static Class page, web; if (!page) { page = objc_getClass("UIWebBrowserView"); web = objc_getClass("UIWebView"); }
    return page && [v isKindOfClass:page] && [[[v superview] superview] isKindOfClass:web];
}
static void redraw(CALayer *l, int deep) {               // parts of the page with a layer of their own
    NSArray *a = [l sublayers]; Class c = objc_getClass("WebLayer"); if ([l isKindOfClass:c]) [l setNeedsDisplay];
    for (NSUInteger i = 0; deep < 20 && i < [a count]; i++) redraw([a objectAtIndex:i], deep + 1);
}
void dk_page_ground(UIView *v, BOOL dark) {              // on the main thread, whenever something around the page has changed
    if (dark == (dk_paper(v) == DK_NONE)) return;
    static Ivar i; if (!i) i = class_getInstanceVariable(objc_getClass("UIWebTiledView"), "_wakWindow"); id w = i ? object_getIvar(v, i) : 0; if (!w || !old_chip) return;
    WebThreadLock(); dk_set_paper(v, dark ? DK_NONE : DK_AUTO); int s = way(w); set_way(w, dark ? s | PLAIN : s & ~PLAIN); old_chip(w, @selector(setAcceleratedDrawingEnabled:), !dark && s & WANTED);
    [v removeAllTiles]; [v setNeedsLayout]; redraw([v layer], 0);      // a tile keeps the way it was made for
}
HOOK(void, clear, "UIWebTiledView", "setTilesOpaque:", "v@:c", BOOL y) { BOOL other = [self tilesOpaque] != y; old_clear(self, _cmd, y); if (other && [(UIView *)self window]) dk_refresh((UIView *)self); }
