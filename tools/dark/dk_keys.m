// dk_keys.m : the keyboard. An app that asks for the usual one gets that of alerts, iOS 6's black one. Its keys are white and grey, so their pictures are
// recoloured here (key_look.h). They come from a cache that all programs share and that is written to the disk: only copies are changed, after they were
// taken out of it.
#include "dk.h"
#include <stdlib.h>
#include "key_look.h"

HOOK(void, keys, "UIKeyboardLayoutStar", "showKeyboardType:appearance:orientation:withShift:", "&v@:ii@c", int type, int look, id way, BOOL shift) { old_keys(self, _cmd, type, look ? look : 1, way, shift); }

@interface UIKBTree : NSObject - (NSArray *)keys; - (CGRect)paddedFrame; - (BOOL)visible; @end
@interface NSObject (DKKeys) + (BOOL)enabled; - (UIKBTree *)key; - (UIKBTree *)keyplane; - (BOOL)shouldCache; - (id)cacheKey; - (void)setContents:(id)c; @end
extern size_t CGImageGetWidth(CGImageRef), CGImageGetHeight(CGImageRef); extern CFTypeID CGImageGetTypeID(void); extern void CGImageRelease(CGImageRef), CGContextRelease(CGContextRef), CGContextDrawImage(CGContextRef, CGRect, CGImageRef);
extern void *CGColorSpaceCreateDeviceRGB(void); extern void CGColorSpaceRelease(void *); extern CGContextRef CGBitmapContextCreate(void *, size_t, size_t, size_t, size_t, void *, unsigned); extern CGImageRef CGBitmapContextCreateImage(CGContextRef);
extern CGContextRef UIGraphicsGetCurrentContext(void); extern void UIGraphicsBeginImageContextWithOptions(CGSize, BOOL, float), UIGraphicsEndImageContext(void); extern UIImage *UIGraphicsGetImageFromCurrentImageContext(void);
extern void CGContextFillRect(CGContextRef, CGRect);

static CGImageRef look(CGImageRef i, UIView *v, BOOL plane) {      // the picture of this key, or of all keys, recoloured. To be released; 0 = as it was
    size_t w = CGImageGetWidth(i), h = CGImageGetHeight(i); CGSize b = [v bounds].size; if (!w || !h || w * h > 3000000 || b.width < 1) return 0;
    int z = (int)(w / b.width + .5f); if (z < 1 || z > 3) return 0; uint32_t *p = calloc(h, w * 4); if (!p) return 0;
    void *rgb = CGColorSpaceCreateDeviceRGB(); CGContextRef c = CGBitmapContextCreate(p, w, h, 8, w * 4, rgb, 2 | 2 << 12); CGColorSpaceRelease(rgb); if (!c) { free(p); return 0; }
    CGContextDrawImage(c, dk_rect(0, 0, w, h), i);
    if (plane) {
        NSArray *a = [[(id)v keyplane] keys]; for (NSUInteger k = 0; k < [a count]; k++) { CGRect f = [(UIKBTree *)[a objectAtIndex:k] paddedFrame]; int y = f.origin.y * z + .5f, n = f.size.height * z + .5f;
            static const struct dk_tone area[] = {{0, 0,0,0}, {225, 25,26,28}, {255, 37,38,41}}; if (f.size.height > 90 && f.size.width * z > w - 2 && y >= 0 && y + n <= (int)h) dk_tones(p + y * w, (int)w * n, area, 3); else      // what is behind the emoji is one big key
            key_one(p, (int)w, (int)h, (int)(f.origin.x * z + .5f), (int)(f.origin.y * z + .5f), (int)(f.size.width * z + .5f), (int)(f.size.height * z + .5f), z); }
    } else { CGSize f = [[(id)v key] paddedFrame].size; if (fabsf(f.width - b.width) < 1.5f && fabsf(f.height - b.height) < 1.5f) key_one(p, (int)w, (int)h, 0, 0, (int)w, (int)h, z); else key_popup(p, (int)w, (int)h, z); }
    CGImageRef n = CGBitmapContextCreateImage(c); CGContextRelease(c); free(p); return n;
}
static void let_go(void *i) { CFRelease(i); }
static void dress(UIView *v, CALayer *l, BOOL plane) {             // it has just got its picture from the cache
    CGImageRef i = (CGImageRef)[l contents]; if (!i || CFGetTypeID(i) != CGImageGetTypeID()) return;
    static CFMutableDictionaryRef done; static size_t size; CFStringRef key = (CFStringRef)[(id)v cacheKey]; if (!key || CFGetTypeID(key) != CFStringGetTypeID()) key = 0; CGImageRef n = 0;
    if (key) { CGSize b = [v bounds].size; key = CFStringCreateWithFormat(0, 0, CFSTR("%@ %.0f %.0f"), key, b.width, b.height); if (done) n = (CGImageRef)CFDictionaryGetValue(done, key); }
    if (n) CFRetain(n); else if ((n = look(i, v, plane)) && key) {
        if (!done) done = CFDictionaryCreateMutable(0, 0, &kCFTypeDictionaryKeyCallBacks, &kCFTypeDictionaryValueCallBacks); if (size > 8000000) { CFDictionaryRemoveAllValues(done); size = 0; }
        CFDictionarySetValue(done, key, n); size += CGImageGetWidth(n) * CGImageGetHeight(n) * 4;
    }
    if (n) {                                                       // a new picture is saved for the cache 0.1 seconds from now, and UIKit counts on the layer to keep it until then
        CFRetain(i); dispatch_after_f(dispatch_time(0, 3000000000ll), dispatch_get_main_queue(), (void *)i, let_go); [l setContents:(id)n]; CGImageRelease(n);
    }
    if (key) CFRelease(key);
}
HOOK(void, key_show, "UIKBKeyView", "displayLayer:", "&v@:@", CALayer *l) { old_key_show(self, _cmd, l); if (l == [self layer]) dress(self, l, NO); }
HOOK(void, plane_show, "UIKBKeyplaneView", "displayLayer:", "&v@:@", CALayer *l) {
    old_plane_show(self, _cmd, l); if (l != [self layer]) return; dress(self, l, YES);
    [l setBackgroundColor:dk_rgb(15, 15, 16, 1)];                  // the black number pad lets the page shine through, which is made for alerts
}

// What isn't kept in the cache is drawn each time: the letter above a finger, the row of accents. Without a cache (on the test bench) that is everything.
static BOOL cached(id v) { return [objc_getClass("UIKeyboardCache") enabled] && [v shouldCache]; }
static void draw(UIView *v, CGRect r, BOOL plane, void (*old)(id, SEL, CGRect)) {
    CGRect b = [v bounds]; UIGraphicsBeginImageContextWithOptions(b.size, NO, 0); old(v, @selector(drawRect:), r); UIImage *i = UIGraphicsGetImageFromCurrentImageContext(); UIGraphicsEndImageContext();
    CGImageRef n = [i CGImage] ? look([i CGImage], v, plane) : 0; if (n) { i = [[[objc_getClass("UIImage") alloc] initWithCGImage:n scale:[i scale] orientation:0] autorelease]; CGImageRelease(n); }
    [i drawInRect:b];
}
HOOK(void, key_draw, "UIKBKeyView", "drawRect:", "&v@:{CGRect}", CGRect r) { if (cached(self)) old_key_draw(self, _cmd, r); else draw(self, r, NO, old_key_draw); }
HOOK(void, plane_draw, "UIKBKeyplaneView", "drawRect:", "&v@:{CGRect}", CGRect r) { if ([objc_getClass("UIKeyboardCache") enabled]) old_plane_draw(self, _cmd, r); else draw(self, r, YES, old_plane_draw); }

// The microphone that takes the place of the keys.
HOOK(void, mic_back, "UIKeyboardDicationBackgroundGradientView", "drawRect:", "&v@:{CGRect}", CGRect r) { old_mic_back(self, _cmd, r); [dk_ui(dk_rgb(0, 0, 0, .78f)) setFill]; CGContextFillRect(UIGraphicsGetCurrentContext(), [self bounds]); }
HOOK(UIImage *, mic_done, "UIDictationView", "endpointButtonImageWithRect:pressed:", "&@@:{CGRect}c", CGRect r, BOOL down) { return dk_image(old_mic_done(self, _cmd, r, down), 1, down ? 1.6f : 2.4f); }

// The correction offered below a word: a white bubble with a light blue edge, blue letters and a grey cross. The blue tint over the word itself is dark enough.
static void offer_px(uint32_t *p, int w, int h) {
    for (int i = 0; i < w * h; i++) {
        float a = p[i] >> 24, r = p[i] >> 16 & 255, b = p[i] & 255, k = a ? 1 - r / a : 1; if (a < 250 && k > .4f) continue;
        BOOL grey = b - r < a * .05f; if (grey) k *= 2; if (k > 1) k = 1; static const float ground[3] = {60, 62, 67}, ink[2][3] = {{118, 180, 255}, {235, 236, 240}}; uint32_t q = (uint32_t)a;
        for (int c = 0; c < 3; c++) q = q << 8 | (uint32_t)((ground[c] + (ink[grey][c] - ground[c]) * k) * a / 255 + .5f); p[i] = q;
    }
}
HOOK(void, offer, "UIAutocorrectTextView", "drawRect:", "&v@:{CGRect}", CGRect r) {
    CGRect b = [self bounds]; UIGraphicsBeginImageContextWithOptions(b.size, NO, 0); old_offer(self, _cmd, r); UIImage *i = UIGraphicsGetImageFromCurrentImageContext(); UIGraphicsEndImageContext();
    if (i) [dk_redrawn(i, offer_px) drawInRect:b];
}

// The emoji keyboard makes more pictures itself: the categories below, the lines between them, the dots of the pages and the field behind an emoji under a finger.
static void tab_px(uint32_t *p, int w, int h) {
    static const struct dk_tone t[] = {{0, 214,217,222}, {84, 200,203,209}, {178, 36,37,41}, {236, 60,62,67}, {246, 20,21,23}, {255, 14,15,17}}; int top = 0;
    while (top < 3 && top < h && (p[top * w] >> 8 & 255) < 150) top++;                 // the edge above, dark in the usual one, too
    dk_tones(p, w * h, t, sizeof t / sizeof *t); for (int k = 0; k < top * w; k++) p[k] = 0xff080809;
}
static UIImage *tab(UIImage *i) { return dk_redrawn(i, tab_px); }
TONES(tab_line, {0, 0,0,0}, {135, 12,13,15}, {190, 22,23,26}, {255, 40,42,46})
TONES(dot, {0, 150,152,158}, {255, 150,152,158})
TONES(dot_now, {0, 232,234,238}, {255, 232,234,238})
TONES(held, {0, 0,0,0}, {150, 52,54,59}, {195, 78,80,87}, {255, 46,47,52})
#define EMOJI(name, sel, how) HOOK(UIImage *, name, "UIKeyboardEmojiGraphics", sel, "&@@:@", id x) { return how(old_##name(self, _cmd, x)); }
HOOK(UIImage *, emoji_tab, "UIKeyboardEmojiGraphics", "categoryWithSymbol:pressed:", "&@@:@@", NSString *s, NSNumber *down) { UIImage *i = old_emoji_tab(self, _cmd, s, down); return [down boolValue] ? i : tab(i); }
HOOK(UIImage *, emoji_held, "UIKeyboardEmojiGraphics", "emojiPressedGenerator:rect:", "&@@:@{CGRect}", id x, CGRect r) { return held(old_emoji_held(self, _cmd, x, r)); }
EMOJI(emoji_line, "dividerGenerator:", tab_line)
EMOJI(emoji_end, "darkDividerGenerator:", tab_line)
EMOJI(emoji_dot, "pageIndicatorGenerator:", dot)
EMOJI(emoji_dot_now, "pageIndicatorCurrentGenerator:", dot_now)
