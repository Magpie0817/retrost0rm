// dk_text.m : text and drawings. All text of iOS 6 (labels, strings, attributed strings, CoreText) ends in a few CoreGraphics functions that draw glyphs,
// called only by CoreText, UIFoundation and WebCore. There the colour is changed, if the view being drawn lies on something that the library
// made dark. So no text colour anywhere has to be replaced, and highlighted (white) text stays white by itself.
#include "dk.h"
#include <pthread.h>
#include <stdint.h>
#include <stdlib.h>
#include <string.h>
#include <math.h>

extern void *UIGraphicsGetCurrentContext(void);
extern CGColorRef CGContextGetFillColorAsColor(CGContextRef), CGContextGetStrokeColorAsColor(CGContextRef), CGColorRetain(CGColorRef); extern void CGContextSetFillColorWithColor(CGContextRef, CGColorRef), CGContextSetStrokeColorWithColor(CGContextRef, CGColorRef), CGColorRelease(CGColorRef);
extern int CGContextGetType(CGContextRef); extern void *CGBitmapContextGetData(CGContextRef); extern size_t CGBitmapContextGetWidth(CGContextRef), CGBitmapContextGetHeight(CGContextRef), CGBitmapContextGetBytesPerRow(CGContextRef), CGBitmapContextGetBitsPerPixel(CGContextRef); extern int CGBitmapContextGetAlphaInfo(CGContextRef);
extern void CGContextSaveGState(CGContextRef), CGContextRestoreGState(CGContextRef); extern CGRect CGContextGetClipBoundingBox(CGContextRef);
extern CGAffineTransform CGContextGetCTM(CGContextRef), CGContextGetTextMatrix(CGContextRef); extern CGRect CGContextGetPathBoundingBox(CGContextRef); extern float CGColorGetAlpha(CGColorRef); extern bool CGColorEqualToColor(CGColorRef, CGColorRef);
@interface UILabel : UIView - (UIColor *)textColor; - (UIColor *)shadowColor; - (CGSize)shadowOffset; @end
@interface UIBezierPath : NSObject - (CGRect)bounds; @end

struct draw { UIView *view; CGContextRef ctx; char web, asked, dark, own, painted, paints, turned, paper, step, press; CGColorRef was, now, edge; };     // the view being drawn on this thread. paper: 1 = dk_paper's DK_DARK, 2 = DK_NONE
static pthread_key_t g_key;
START { pthread_key_create(&g_key, 0); }

static struct draw *drawing(CGContextRef c) { struct draw *d = pthread_getspecific(g_key); return d && d->ctx == c ? d : 0; }
static BOOL dark(struct draw *d) { if (d->painted || d->paints) return d->painted; if (!d->asked) { d->asked = 1; d->dark = dk_on_dark(d->view); } return d->dark; }
static CGPoint through(CGAffineTransform m, CGPoint p) { return (CGPoint){m.a * p.x + m.c * p.y + m.tx, m.b * p.x + m.d * p.y + m.ty}; }
static uint32_t pixel(CGContextRef c, CGPoint p, int dx, int dy) {      // already drawn, dx and dy pixels right of and below p, alpha in the top byte; 0 = nothing there
    const uint32_t *px = CGContextGetType(c) == 4 && CGBitmapContextGetBitsPerPixel(c) == 32 ? CGBitmapContextGetData(c) : 0; if (!px) return 0;
    int h = (int)CGBitmapContextGetHeight(c), k = CGBitmapContextGetAlphaInfo(c); p = through(CGContextGetCTM(c), p); int x = (int)p.x + dx, y = h - 1 - (int)p.y + dy; if (x < 0 || y < 0 || x >= (int)CGBitmapContextGetWidth(c) || y >= h) return 0;
    uint32_t q = px[y * (CGBitmapContextGetBytesPerRow(c) / 4) + x]; if (k == 0 || k > 4) q = q << 8 ? q | 255u << 24 : 0; return q >> 31 ? q : 0;      // without alpha (an "opaque" label with a clear background): black = nothing
}
static BOOL light(uint32_t q) { return q && ((q >> 16 & 255) * 77 + (q >> 8 & 255) * 150 + (q & 255) * 29) >> 8 > q >> 25; }
static int under(CGContextRef c, CGPoint p, BOOL bright, const float *ground) {   // of nine pixels around p: how many are painted, are light, or have just the colour of the ground
    int n = 0; for (int i = 0; i < 9; i++) {
        uint32_t q = pixel(c, p, i % 3 * 6 - 3, 3 - i / 3 * 7); BOOL same = q != 0; for (int j = 0; ground && same && j < 3; j++) same = fabsf((q >> (16 - 8 * j) & 255) - ground[j] * 255) < 4;
        n += bright ? light(q) : same;
    }
    return n;
}
static BOOL opaque(UIView *v) { CGColorRef c = [v _backgroundCGColor]; return c && CGColorGetAlpha(c) >= .4f; }
static BOOL taken(struct draw *d, CGPoint p) { return under(d->ctx, p, d->painted || opaque(d->view), 0) > 4; }       // has this drawing put something of its own there? (only light things count on a ground that was made dark)
static int painted(struct draw *d) {                    // what a drawRect: has put over the area of its view
    CGRect b = [d->view bounds]; int any = 0, bright = 0; if (CGContextGetType(d->ctx) != 4 || CGBitmapContextGetWidth(d->ctx) > b.size.width * [[d->view layer] contentsScale] + 32) return d->paints ? d->paints : DK_NONE;     // not the view's own bitmap
    for (int i = 0; i < 16; i++) { uint32_t q = pixel(d->ctx, (CGPoint){b.origin.x + b.size.width * (i % 4 * 2 + 1) / 8, b.origin.y + b.size.height * (i / 4 * 2 + 1) / 8}, 0, 0); any += q != 0; bright += light(q); }
    if (bright > 8) return DK_KEEP; if (d->paints) return d->paints;
    return any > 8 && !opaque(d->view) ? DK_KEEP : DK_NONE;
}

// ---- web views that show a page without backgrounds of its own: their white gets dark while it is painted. The page itself isn't changed, so copies and prints of it stay as they were.
static char k_paper;
void dk_set_paper(UIView *v, int surface) { objc_setAssociatedObject(v, &k_paper, (id)(intptr_t)surface, OBJC_ASSOCIATION_ASSIGN); }
int dk_paper(UIView *v) { return (int)(intptr_t)objc_getAssociatedObject(v, &k_paper); }
int dk_paper_surface(UIView *v, CGColorRef *was, CGColorRef *now) { if (dk_paper(v) != DK_DARK) return DK_LEAVE; *was = dk_rgb(255, 255, 255, 1); *now = dk_back(*was); return DK_DARK; }

// ---- which view is being drawn
enum { LAYER, TEXT, WEB };
static void draw(UIView *v, CGContextRef c, void (*go)(id, SEL, CGContextRef), id layer, SEL s, int kind) {
    struct draw d = {v, c, kind == WEB}; int paper = kind == WEB ? dk_paper(v) : 0; d.paper = paper == DK_DARK ? 1 : paper == DK_NONE ? 2 : 0; d.painted = d.paper > 1; void *up = pthread_getspecific(g_key); BOOL main = pthread_main_np(); int draws = kind ? 0 : dk_draws_itself(v); if (draws && dk_left_alone(v)) draws = 0; d.own = draws == 2;
    if (main) dk_settle(v); pthread_setspecific(g_key, &d); go(layer, s, c); pthread_setspecific(g_key, up);
    if (d.asked && kind != TEXT) dk_drawn(v, d.dark);
    if (draws && main) dk_painted(v, painted(&d), d.was, d.now);      // counts for the labels on it
    if (d.was) CGColorRelease(d.was); if (d.now) CGColorRelease(d.now);
}
HOOK(void, layer, "CALayer", "drawInContext:", "v@:^{CGContext}", CGContextRef c) {
    id v = [self delegate]; if ([v isKindOfClass:objc_getClass("UIView")]) draw(v, c, old_layer, self, _cmd, LAYER); else old_layer(self, _cmd, c);
}
@interface CALayer (DKChip) - (void)setAcceleratesDrawing:(BOOL)y; @end
static UIView *view_of(CALayer *l) { for (; l; l = [l superlayer]) if ([[l delegate] isKindOfClass:objc_getClass("UIView")]) return [l delegate]; return 0; }
HOOK(void, textlayer, "CATextLayer", "drawInContext:", "v@:^{CGContext}", CGContextRef c) { UIView *v = view_of(self); if (v) draw(v, c, old_textlayer, self, _cmd, TEXT); else old_textlayer(self, _cmd, c); }
HOOK(void, tile, "TileLayer", "drawInContext:", "v@:^{CGContext}", CGContextRef c) {      // WebKit's, for web pages, but also for text views and fields being edited
    UIView *v = view_of(self); if (v && dk_surface(v) != DK_LEAVE) draw(v, c, old_tile, self, _cmd, WEB); else old_tile(self, _cmd, c);
}
static UIView *seen_through(CALayer *l) { UIView *v = view_of(l); return v && dk_paper(v) == DK_NONE ? v : 0; }      // for parts of a page with a layer of their own
HOOK(void, part, "WebLayer", "display", "v@:") { if (seen_through((CALayer *)self)) [(CALayer *)self setAcceleratesDrawing:NO]; old_part(self, _cmd); }
HOOK(void, partdraw, "WebLayer", "drawInContext:", "v@:^{CGContext}", CGContextRef c) { UIView *v = seen_through((CALayer *)self); if (v) draw(v, c, old_partdraw, self, _cmd, WEB); else old_partdraw(self, _cmd, c); }

// ---- web pages one sees through, on something dark (dk_web.m). Pale boxes get dark, like those of tables (dk_tables.m); boxes in other colours, gradients and pictures stay as they are, with everything that is on them.
static BOOL theirs(struct draw *d, CGPoint p) {          // is something of the page's own there, light or coloured? (what lies outside of the tile being painted goes by the nearest place in it)
    CGContextRef c = d->ctx; if (CGContextGetType(c) != 4) return NO; int n = 0, w = (int)CGBitmapContextGetWidth(c), h = (int)CGBitmapContextGetHeight(c); CGPoint q = through(CGContextGetCTM(c), p); int x = (int)q.x, y = h - 1 - (int)q.y;
    int right = x < 3 ? 3 - x : x > w - 10 ? w - 10 - x : 0, down = y < 11 ? 11 - y : y > h - 4 ? h - 4 - y : 0;
    for (int i = 0; i < 9; i++) { uint32_t k = pixel(c, p, right + i % 3 * 6 - 3, down + 3 - i / 3 * 7); int r = k >> 16 & 255, g = k >> 8 & 255, b = k & 255; n += light(k) || abs(r - g) > 40 || abs(g - b) > 40; } return n > 4;
}
static float luma(const float *v) { return .299f * v[0] + .587f * v[1] + .114f * v[2]; }
static CGColorRef on_page(struct draw *d, CGColorRef was, CGRect r, BOOL stroke) {    // what gets filled: boxes; lines and middle greys (the frames of boxes), which get quiet; bullets, like text; white symbols
    d->step = 0; float v[4], o[4], w = r.size.width, h = r.size.height, y; BOOL line = stroke || w <= 3 || h <= 3, small = w <= 12 && h <= 12, grey; CGColorRef n; if (!dk_parts(was, v)) return was;
    if ((line || small) && theirs(d, (CGPoint){r.origin.x + w / 2, r.origin.y + h / 2})) return was; y = luma(v); if (y > .9f && (stroke || (small && !line))) return was;
    grey = fmaxf(v[0], fmaxf(v[1], v[2])) - fminf(v[0], fminf(v[1], v[2])) < .15f; if (line ? grey || y > .78f : grey && !small && y > .4f && y <= .78f) return dk_rgb(92 - 46 * y, 95 - 47 * y, 104 - 52 * y, v[3]);
    if (y > .78f && (n = dk_back(was)) != was && dk_parts(n, o)) return dk_rgb(o[0] * 390, o[1] * 390, o[2] * 390, v[3]);      // white = 46,48,53
    return line || small ? dk_ink(was) : was;
}
SWAP(void, CGContextSetShadowWithColor, DK_TEXT, CGContextRef c, CGSize z, float blur, CGColorRef k) {      // to paint a sharp shadow, WebKit takes it off again, writes the text in its colour, then the real one, and sets it again
    struct draw *d = drawing(c); if (d) d->step = k ? !blur && d->step != 4 : d->step == 1 ? 2 : 0; old_CGContextSetShadowWithColor(c, z, blur, k);
}
// Pale gradients: what they have painted gets dark afterwards, in the picture itself. keep() notes what was there before, dim() turns down what is new and light.
struct area { uint32_t *was, *px; int w, h, row; };
static BOOL keep(CGContextRef c, struct area *a, CGRect r) {
    char *px = CGContextGetType(c) == 4 && CGBitmapContextGetBitsPerPixel(c) == 32 ? CGBitmapContextGetData(c) : 0; if (!px) return NO;
    int w = (int)CGBitmapContextGetWidth(c), h = (int)CGBitmapContextGetHeight(c); size_t row = CGBitmapContextGetBytesPerRow(c); float x0 = w, y0 = h, x1 = 0, y1 = 0; CGAffineTransform m = CGContextGetCTM(c);
    for (int i = 0; i < 4; i++) { CGPoint p = through(m, (CGPoint){r.origin.x + (i & 1) * r.size.width, r.origin.y + (i >> 1) * r.size.height}); x0 = fminf(x0, p.x); x1 = fmaxf(x1, p.x); y0 = fminf(y0, p.y); y1 = fmaxf(y1, p.y); }
    int l = x0 < 0 ? 0 : (int)x0, right = x1 > w ? w : (int)ceilf(x1), low = y0 < 0 ? 0 : (int)y0, up = y1 > h ? h : (int)ceilf(y1); if (l >= right || low >= up) return NO;
    a->w = right - l; a->h = up - low; a->row = (int)(row / 4); a->px = (uint32_t *)(px + (h - up) * row) + l; if (!(a->was = malloc((size_t)a->w * a->h * 4))) return NO;
    for (int y = 0; y < a->h; y++) memcpy(a->was + y * a->w, a->px + y * a->row, a->w * 4);
    return YES;
}
static void dim(CGContextRef c, struct area *a) {
    static unsigned char to[256]; if (!to[255]) for (int y = 0; y < 256; y++) { float f = y / 255.f; to[y] = f > .78f ? 26 + (f - .78f) * 100 : f * 33; }      // like on_page: white = 48; steady, so that the gradient stays one
    BOOL opaque = CGBitmapContextGetAlphaInfo(c) == 0 || CGBitmapContextGetAlphaInfo(c) > 4;
    for (int y = 0; y < a->h; y++) for (int x = 0; x < a->w; x++) {
        uint32_t *p = a->px + y * a->row + x, q = *p, o = a->was[y * a->w + x]; if (q == o || (o >> 16 & 255) > 70 || (o >> 8 & 255) > 70 || (o & 255) > 80) continue;      // on something of the page's own, such as a photo, it stays
        int k = opaque ? 255 : q >> 24, r = q >> 16 & 255, g = q >> 8 & 255, b = q & 255, l = (r * 77 + g * 150 + b * 29) >> 8, hi = r > g ? r > b ? r : b : g > b ? g : b, lo = r < g ? r < b ? r : b : g < b ? g : b; if (!k || l * 255 < k * 153 || (hi - lo) * 255 > k * 38) continue;      // only pale things
        int n = to[l * 255 / k > 255 ? 255 : l * 255 / k] * k / 255; *p = (q & 0xff000000) | r * n / l << 16 | g * n / l << 8 | (b * n / l + n / 10 > k ? k : b * n / l + n / 10);
    }
    free(a->was);
}
SWAP(void, CGContextDrawLinearGradient, DK_TEXT, CGContextRef c, void *g, CGPoint from, CGPoint to, unsigned options) {
    struct draw *d = drawing(c); struct area a; BOOL on = d && d->paper > 1 && keep(c, &a, CGContextGetClipBoundingBox(c)); old_CGContextDrawLinearGradient(c, g, from, to, options); if (on) dim(c, &a);
}
static UIImage *picture(CGImageRef i) { return [[[objc_getClass("UIImage") alloc] initWithCGImage:i scale:2 orientation:0] autorelease]; }
SWAP(void, CGContextDrawTiledImage, DK_TEXT, CGContextRef c, CGRect r, CGImageRef i) {      // bars and rows in grey
    struct draw *d = drawing(c); struct area a; BOOL on = NO; if (d && d->paper > 1 && i) { struct dk_look l = dk_look(picture(i)); on = l.colour < .1f && l.light > .6f && keep(c, &a, CGContextGetClipBoundingBox(c)); }
    old_CGContextDrawTiledImage(c, r, i); if (on) dim(c, &a);
}
extern void CGContextDrawImage(CGContextRef, CGRect, CGImageRef); extern CGContextRef CGBitmapContextCreate(void *, size_t, size_t, size_t, size_t, void *, uint32_t); extern void *CGColorSpaceCreateDeviceRGB(void); extern void CGColorSpaceRelease(void *), CGContextRelease(CGContextRef), CGContextSetInterpolationQuality(CGContextRef, int);
static BOOL drawn_ground(CGImageRef i) {                 // every column alike: a bar or a box somebody has drawn, never a photo or an icon. WebKit draws these as an ordinary picture when only a part of them changes.
    enum { W = 9, H = 32 }; uint32_t px[W * H] = {0}; void *s = CGColorSpaceCreateDeviceRGB(); CGContextRef c = CGBitmapContextCreate(px, W, H, 8, W * 4, s, 0x2002); CGColorSpaceRelease(s); if (!c) return NO;
    CGContextSetInterpolationQuality(c, 1); CGContextDrawImage(c, dk_rect(0, 0, W, H), i); CGContextRelease(c);
    for (int y = 0; y < H; y++) for (int x = 2; x < W - 1; x++) for (int j = 0; j < 32; j += 8) if (abs((int)(px[y * W + x] >> j & 255) - (int)(px[y * W + 1] >> j & 255)) > 6) return NO;
    return YES;
}
static BOOL blends_in(struct draw *d, CGRect r) {        // has the picture that was just drawn the colour of the page in all its corners? Then it's a part of the page, not a photo or an icon.
    float v[4]; CGColorRef k = dk_was(d->view); if (!k || !dk_parts(k, v)) return NO;
    for (int i = 0; i < 4; i++) { uint32_t q = pixel(d->ctx, (CGPoint){r.origin.x + (i & 1 ? r.size.width - 1.5f : 1.5f), r.origin.y + (i & 2 ? r.size.height - 1.5f : 1.5f)}, 0, 0); if (!q) return NO; for (int j = 0; j < 3; j++) if (fabsf((q >> (16 - 8 * j) & 255) - v[j] * 255) > 3) return NO; }
    return YES;
}
SWAP(void, CGContextDrawImage, DK_TEXT, CGContextRef c, CGRect r, CGImageRef i) {
    struct draw *d = drawing(c); struct area a; BOOL page = d && d->paper > 1 && i, small = r.size.width <= 60 && r.size.height <= 60;
    if (page && small && !theirs(d, (CGPoint){r.origin.x + r.size.width / 2, r.origin.y + r.size.height / 2})) i = [dk_glyph(picture(i)) CGImage];      // arrows and other symbols
    BOOL big = page && !small && keep(c, &a, r); old_CGContextDrawImage(c, r, i); if (big) { if (blends_in(d, r) || drawn_ground(i)) dim(c, &a); else free(a.was); }
}

// ---- glyphs, and engraving: a light edge below dark letters becomes a dark edge above light ones
extern void *CGContextGetStyle(CGContextRef), *CGStyleRetain(void *), *CGStyleCreateShadowWithColor(const float *, CGColorRef); extern void CGContextSetStyle(CGContextRef, void *), CGStyleRelease(void *); extern int CGStyleGetType(void *); extern CGColorRef CGStyleGetColor(void *); extern const float *CGStyleGetData(void *);
static CGColorRef engraved(CGColorRef c) { CGColorRef w = c ? dk_line(c) : c; return w == c ? 0 : dk_rgb(0, 0, 0, CGColorGetAlpha(c) * .8f); }
struct text { CGColorRef was; void *style; };           // what to put back
extern void *CGColorGetPattern(CGColorRef); extern CGImageRef CGPatternGetImage(void *);
static CGColorRef plain(CGColorRef c) {                  // letters can have a texture as their colour, like the linen of Cydia's "Loading...": a dark one counts as its average
    void *p = CGColorGetPattern(c); CGImageRef i = p ? CGPatternGetImage(p) : 0; if (!i) return c;
    struct dk_look l = dk_look([[[objc_getClass("UIImage") alloc] initWithCGImage:i scale:1 orientation:0] autorelease]); int y = l.light * 255; return l.light < .5f && l.colour < .3f && l.alpha > .9f ? dk_rgb(y, y, y, 1) : c;
}
static BOOL g_edges; void dk_white_edges(BOOL on) { g_edges = on; }
static struct text pressed_text(CGContextRef c) {        // a label's letters in the picture they get for letterpress (see below)
    struct text t = {0, 0}; struct draw *d = pthread_getspecific(g_key); CGColorRef was = d && d->press ? CGContextGetFillColorAsColor(c) : 0, k = was ? plain(was) : 0, n = dk_ink_on(k, d && !d->painted ? d->dark : 1);
    if (n != k) { t.was = CGColorRetain(was); CGContextSetFillColorWithColor(c, n); } return t;
}
static struct text start_text(CGContextRef c, BOOL moved, float x, float y) {      // where the first glyph goes: moved = x, y from the text matrix
    struct text t = {0, 0}; struct draw *d = drawing(c); if (!d) return pressed_text(c); CGColorRef was = CGContextGetFillColorAsColor(c), n; if (!was) return t; BOOL page = d->paper > 1, edge = page && d->step == 2; if (page && (edge || d->step == 3)) d->step++;
    void *style = CGContextGetStyle(c); CGColorRef e = CGStyleGetType(style) == 1 ? engraved(CGStyleGetColor(style)) : 0; float o[4], g[4], v[4];
    BOOL white = dk_parts(was, v) && fminf(v[0], fminf(v[1], v[2])) > .9f && (page ? edge : d->web || g_edges || (d->painted && d->was && dk_parts(d->was, o) && fminf(o[0], fminf(o[1], o[2])) > .8f && dk_parts(d->now, g)));     // white on what was light: only an edge drawn as a string of its own
    CGColorRef k = plain(was), l = white ? 0 : dk_ink_on(k, 2); n = white ? dk_rgb(0, 0, 0, v[3] * .8f) : l == k ? was : l; if ((n == was && !e) || (d->edge && CGColorEqualToColor(was, d->edge)) || !dark(d) || (edge && !white)) return t;
    if (!white && (d->painted || d->dark < 2) && (n = (l = dk_ink(k)) == k ? was : l) == was && !e) return t;
    CGPoint p = {x, y}; if (moved) p = through(CGContextGetTextMatrix(c), p); if (white && g_edges ? under(c, p, NO, 0) > 4 : white && !d->web ? under(c, p, NO, g) < 5 : page ? theirs(d, p) : taken(d, p)) return t;
    if (n != was) { t.was = CGColorRetain(was); CGContextSetFillColorWithColor(c, n); }
    if (e) { float f[7]; memcpy(f, CGStyleGetData(style), sizeof f); f[2] += f[2] < 180 ? 180 : -180; void *s = CGStyleCreateShadowWithColor(f, e); t.style = CGStyleRetain(style); CGContextSetStyle(c, s); CGStyleRelease(s); }     // f[2] = direction in degrees
    return t;
}
static void end_text(CGContextRef c, struct text t) { if (t.was) { CGContextSetFillColorWithColor(c, t.was); CGColorRelease(t.was); } if (t.style) { CGContextSetStyle(c, t.style); CGStyleRelease(t.style); } }
SWAP(void, CGContextShowGlyphsWithAdvances, DK_TEXT | DK_APPS, CGContextRef c, const uint16_t *g, const CGSize *a, size_t n) { struct text t = start_text(c, YES, 0, 0); old_CGContextShowGlyphsWithAdvances(c, g, a, n); end_text(c, t); }
SWAP(void, CGContextShowGlyphsAtPositions, DK_TEXT | DK_APPS, CGContextRef c, const uint16_t *g, const CGPoint *p, size_t n) { struct text t = {0, 0}; if (n) t = start_text(c, YES, p->x, p->y); old_CGContextShowGlyphsAtPositions(c, g, p, n); end_text(c, t); }
SWAP(void, CGContextShowGlyphsAtPoint, DK_TEXT | DK_APPS, CGContextRef c, float x, float y, const uint16_t *g, size_t n) { struct text t = start_text(c, NO, x, y); old_CGContextShowGlyphsAtPoint(c, x, y, g, n); end_text(c, t); }
SWAP(void, CGContextShowTextAtPoint, DK_TEXT | DK_APPS, CGContextRef c, float x, float y, const char *s, size_t n) { struct text t = start_text(c, NO, x, y); old_CGContextShowTextAtPoint(c, x, y, s, n); end_text(c, t); }

UIColor *dk_edge(UIView *v, UIColor *c) {
    struct draw *d = pthread_getspecific(g_key); CGColorRef o = [c CGColor], n = o && d && d->view == v && dark(d) ? engraved(o) : o; if (!o || !d || d->view != v || !dark(d)) return c;
    d->edge = n ? n : o; return n ? dk_ui(n) : c;
}
HOOK(void, oldlabel, "UILabel", "_legacy_drawTextInRect:baselineCalculationOnly:", "v@:{CGRect}c", CGRect r, BOOL measure) {     // many labels do that
    struct draw *d = pthread_getspecific(g_key); UIColor *e = d && d->view == self && !measure ? [self shadowColor] : 0;
    if (e && !CGColorEqualToColor([e CGColor], [[self textColor] CGColor])) d->turned = dk_edge(self, e) != e;
    old_oldlabel(self, _cmd, r, measure); if (e) { d->edge = 0; d->turned = 0; }
}
static CGColorRef turned(id v) { struct draw *d = pthread_getspecific(g_key); return d && d->view == v && d->turned ? d->edge : 0; }
HOOK(UIColor *, edge, "UILabel", "shadowColor", "@@:") { CGColorRef e = turned(self); return e ? dk_ui(e) : old_edge(self, _cmd); }
HOOK(CGSize, offset, "UILabel", "shadowOffset", "{CGSize}@:") { CGSize s = old_offset(self, _cmd); return turned(self) ? (CGSize){-s.width, -s.height} : s; }

// ---- letterpress: some labels (Photos' shared albums, the names of lists in Reminders, the windows for a tweet) draw their letters into a picture of its own. UIKit then adds
// a shadow inside of them, light edges all around and a white one below, which would shine on something dark. There only a dark edge above is left, as with everything engraved.
@interface NSObject (DKPress) + (id)old2xLetterpressStyle; - (BOOL)drawsLetterpress; - (id)copy; - (UIColor *)embossHighlightColor; - (void)setEmbossHighlightColor:(id)c; - (UIColor *)outerShadowColor; - (void)setOuterShadowColor:(id)c; - (CGSize)outerShadowOffset; - (void)setOuterShadowOffset:(CGSize)z; - (void)setInnerShadowColor:(id)c; - (void)setInnerOpacity:(float)y; @end
HOOK(id, press, "UILabel", "letterpressStyle", "@@:") {
    id s = old_press(self, _cmd); struct draw *d = pthread_getspecific(g_key); if (!d || d->view != self || !(s || [self drawsLetterpress]) || !dark(d)) return s;
    s = [[(s ? s : [objc_getClass("_UIGraphicsLetterpressStyle") old2xLetterpressStyle]) copy] autorelease]; CGColorRef e = engraved([[s outerShadowColor] CGColor]); CGSize z = [s outerShadowOffset]; d->press = 1;
    if (e) { [s setOuterShadowColor:dk_ui(e)]; [s setOuterShadowOffset:(CGSize){-z.width, -z.height}]; } if (engraved([[s embossHighlightColor] CGColor])) [s setEmbossHighlightColor:0];
    [s setInnerShadowColor:dk_ui(dk_rgb(0, 0, 0, .25f))]; [s setInnerOpacity:1]; return s;       // made for dark letters: light ones would get dim
}

// ---- apps that draw a view themselves (drawRect:): their light ground gets dark; what they draw dark on it gets light
static BOOL g_sheet; void dk_sheet(BOOL on) { g_sheet = on; }
static CGColorRef start_own(CGContextRef c, CGRect r, BOOL stroke) {
    struct draw *d = drawing(c); if (!d) {              // in a picture the app makes
        CGColorRef o = g_sheet && !stroke && pthread_main_np() ? CGContextGetFillColorAsColor(c) : 0, m = o ? dk_back(o) : 0; if (m == o) return 0; CGColorRetain(o); CGContextSetFillColorWithColor(c, m); return o;
    }
    CGColorRef was = stroke ? CGContextGetStrokeColorAsColor(c) : CGContextGetFillColorAsColor(c), n = was; CGRect b = [d->view bounds]; float w = r.size.width, h = r.size.height, thin = w < h ? w : h; if (!was) return 0;
    if (d->paper > 1) n = on_page(d, was, r, stroke); else if (d->paper) {     // its ground; bullets like text; rules and borders, where greys turn around: a light one is meant to be faint
        float v[4]; if (!stroke && thin > 3 && CGColorGetAlpha(was) > .9f && (n = dk_back(was)) != was) d->painted = 1;
        else if (!d->painted) return 0;
        else if (thin > 3 || !dk_parts(was, v) || fmaxf(v[0], fmaxf(v[1], v[2])) - fminf(v[0], fminf(v[1], v[2])) > .15f) n = dk_ink(was);
        else { float y = 224 - 158 * v[1]; n = dk_rgb(y, y * 1.01f, y * 1.04f, v[3]); }
    } else if (!d->own) { BOOL dot = d->web && w <= 12 && h <= 12; if ((thin > 3 && !dot) || (n = dk_ink(was)) == was || !dark(d)) return 0; }       // underlines and the like
    else if (!stroke && thin > 2 && w * h >= b.size.width * b.size.height * .5f) {
        n = dk_back(was); BOOL full = CGColorGetAlpha(was) >= .5f;
        if (full) { d->painted = n != was; d->paints = n != was ? DK_DARK : DK_KEEP; if (d->was) CGColorRelease(d->was); if (d->now) CGColorRelease(d->now); d->was = CGColorRetain(was); d->now = CGColorRetain(n); }
    } else if ((n = thin <= 1.5f && !stroke ? dk_line(was) : dk_shape(was)) != was && (!dark(d) || taken(d, (CGPoint){r.origin.x + w / 2, r.origin.y + h / 2}))) n = was;
    if (n == was) return 0;
    CGColorRetain(was); if (stroke) CGContextSetStrokeColorWithColor(c, n); else CGContextSetFillColorWithColor(c, n); return was;
}
static void end_own(CGContextRef c, CGColorRef was, BOOL stroke) { if (was) { if (stroke) CGContextSetStrokeColorWithColor(c, was); else CGContextSetFillColorWithColor(c, was); CGColorRelease(was); } }
#define OWN(c, rect, stroke, call) CGContextRef x = c; CGColorRef o = start_own(x, rect, stroke); call; end_own(x, o, stroke)
SWAP(void, UIRectFill, DK_APPS, CGRect r) { OWN(UIGraphicsGetCurrentContext(), r, NO, old_UIRectFill(r)); }
SWAP(void, UIRectFillUsingBlendMode, DK_APPS, CGRect r, int m) { OWN(UIGraphicsGetCurrentContext(), r, NO, old_UIRectFillUsingBlendMode(r, m)); }
SWAP(void, CGContextFillRect, DK_APPS | DK_TEXT, CGContextRef c, CGRect r) { OWN(c, r, NO, old_CGContextFillRect(c, r)); }
SWAP(void, CGContextFillRects, DK_APPS | DK_TEXT, CGContextRef c, const CGRect *r, size_t n) { for (size_t i = 0; i < n; i++) new_CGContextFillRect(c, r[i]); }
SWAP(void, CGContextFillEllipseInRect, DK_APPS | DK_TEXT, CGContextRef c, CGRect r) { OWN(c, r, NO, old_CGContextFillEllipseInRect(c, r)); }
SWAP(void, CGContextStrokeEllipseInRect, DK_APPS | DK_TEXT, CGContextRef c, CGRect r) { OWN(c, r, YES, old_CGContextStrokeEllipseInRect(c, r)); }
SWAP(void, CGContextStrokeRect, DK_APPS | DK_TEXT, CGContextRef c, CGRect r) { OWN(c, r, YES, old_CGContextStrokeRect(c, r)); }
SWAP(void, CGContextStrokeRectWithWidth, DK_APPS | DK_TEXT, CGContextRef c, CGRect r, float w) { OWN(c, r, YES, old_CGContextStrokeRectWithWidth(c, r, w)); }
SWAP(void, CGContextFillPath, DK_APPS | DK_TEXT, CGContextRef c) { OWN(c, CGContextGetPathBoundingBox(c), NO, old_CGContextFillPath(c)); }
SWAP(void, CGContextEOFillPath, DK_APPS | DK_TEXT, CGContextRef c) { OWN(c, CGContextGetPathBoundingBox(c), NO, old_CGContextEOFillPath(c)); }
SWAP(void, CGContextStrokePath, DK_APPS | DK_TEXT, CGContextRef c) { OWN(c, CGContextGetPathBoundingBox(c), YES, old_CGContextStrokePath(c)); }
SWAP(void, CGContextStrokeLineSegments, DK_APPS | DK_TEXT, CGContextRef c, const CGPoint *p, size_t n) { OWN(c, dk_rect(p->x, p->y, 0, 0), YES, old_CGContextStrokeLineSegments(c, p, n)); }
SWAP(void, CGContextDrawPath, DK_APPS | DK_TEXT, CGContextRef c, int mode) {
    CGRect r = CGContextGetPathBoundingBox(c); CGColorRef f = mode != 2 ? start_own(c, r, NO) : 0, s = mode > 1 ? start_own(c, r, YES) : 0; old_CGContextDrawPath(c, mode); end_own(c, f, NO); end_own(c, s, YES);
}
HOOK(void, fill, "UIBezierPath", "fill", "v@:") { OWN(UIGraphicsGetCurrentContext(), [self bounds], NO, old_fill(self, _cmd)); }
HOOK(void, stroke, "UIBezierPath", "stroke", "v@:") { OWN(UIGraphicsGetCurrentContext(), [self bounds], YES, old_stroke(self, _cmd)); }
HOOK(void, fillmode, "UIBezierPath", "fillWithBlendMode:alpha:", "v@:if", int m, float a) { OWN(UIGraphicsGetCurrentContext(), [self bounds], NO, old_fillmode(self, _cmd, m, a)); }
HOOK(void, strokemode, "UIBezierPath", "strokeWithBlendMode:alpha:", "v@:if", int m, float a) { OWN(UIGraphicsGetCurrentContext(), [self bounds], YES, old_strokemode(self, _cmd, m, a)); }
HOOK(void, icon, "UIImage", "drawInRect:blendMode:alpha:", "v@:{CGRect}if", CGRect r, int m, float a) {
    struct draw *d = pthread_getspecific(g_key); UIImage *i = d && d->own && d->ctx == UIGraphicsGetCurrentContext() ? dk_glyph((UIImage *)self) : (UIImage *)self;
    if (i != self && (!dark(d) || taken(d, (CGPoint){r.origin.x + r.size.width / 2, r.origin.y + r.size.height / 2}))) i = (UIImage *)self;
    old_icon(i, _cmd, r, m, a);
}
SWAP(void, CGContextDrawPDFPage, DK_APPS, CGContextRef c, void *page) {      // draws dark on the paper it finds: that has to be the app's again
    struct draw *d = drawing(c); if (d && d->painted) { CGContextSaveGState(c); CGContextSetFillColorWithColor(c, d->was); old_CGContextFillRect(c, CGContextGetClipBoundingBox(c)); CGContextRestoreGState(c); d->painted = 0; d->paints = DK_KEEP; }
    old_CGContextDrawPDFPage(c, page);
}
