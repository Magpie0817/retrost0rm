// test_keys.c : tries key_look.h on the Mac.  cc -O1 test_keys.c -framework ImageIO -framework CoreGraphics -framework CoreFoundation -o t && ./t
//   t                                 checks with keys it draws itself
//   t key|popup|plane IN.png OUT.png ...    recolours pictures; "plane" knows the places of the keys of the English letters
#include <CoreGraphics/CoreGraphics.h>
#include <ImageIO/ImageIO.h>
#include <stdio.h>
#include <string.h>
#include "key_look.h"

static uint32_t *load(const char *f, int *w, int *h, CGContextRef *c) {
    CFURLRef u = CFURLCreateFromFileSystemRepresentation(0, (const UInt8 *)f, strlen(f), 0); CGImageSourceRef s = CGImageSourceCreateWithURL(u, 0); CGImageRef i = s ? CGImageSourceCreateImageAtIndex(s, 0, 0) : 0; CFRelease(u); if (!i) return 0;
    *w = CGImageGetWidth(i); *h = CGImageGetHeight(i); uint32_t *p = calloc(*h, *w * 4); CGColorSpaceRef rgb = CGColorSpaceCreateDeviceRGB(); *c = CGBitmapContextCreate(p, *w, *h, 8, *w * 4, rgb, 2 | 2 << 12); CGContextDrawImage(*c, CGRectMake(0, 0, *w, *h), i); return p;
}
static void save(CGContextRef c, const char *f) {
    CGImageRef i = CGBitmapContextCreateImage(c); CFURLRef u = CFURLCreateFromFileSystemRepresentation(0, (const UInt8 *)f, strlen(f), 0); CGImageDestinationRef d = CGImageDestinationCreateWithURL(u, CFSTR("public.png"), 1, 0); CGImageDestinationAddImage(d, i, 0); CGImageDestinationFinalize(d);
}
static void plane(uint32_t *p, int w, int h) {
    for (int i = 0; i < 10; i++) key_one(p, w, h, 2 + 64 * i, 22, 60, 84, 2); for (int i = 0; i < 9; i++) key_one(p, w, h, 34 + 64 * i, 130, 60, 84, 2); for (int i = 0; i < 7; i++) key_one(p, w, h, 98 + 64 * i, 238, 60, 84, 2);
}

static int bad; static uint32_t pic[60 * 84];
static void ok(int yes, const char *what) { if (!yes) { printf("WRONG: %s\n", what); bad++; } }
static void draw(int ground, int letter) {
    for (int y = 0; y < 84; y++) for (int x = 0; x < 60; x++) { int in = x >= 4 && x < 56 && y >= 6 && y < 76, on = x >= 24 && x < 36 && y >= 26 && y < 56, v = on ? letter : in ? ground - y / 6 : 14; pic[y * 60 + x] = 255u << 24 | v * 0x10101; }
}
static int at(int x, int y) { return key_y(pic[y * 60 + x]); }

int main(int n, char **v) {
    if (n > 3) {
        for (int k = 2; k + 1 < n; k += 2) { int w, h; CGContextRef c; uint32_t *p = load(v[k], &w, &h, &c); if (!p) { printf("no picture: %s\n", v[k]); continue; } if (v[1][0] == 'k') key_one(p, w, h, 0, 0, w, h, 2); else if (v[1][1] == 'o') key_popup(p, w, h, 2); else plane(p, w, h); save(c, v[k + 1]); }
        return 0;
    }
    draw(250, 0); key_one(pic, 60, 84, 0, 0, 60, 84, 2); ok(at(12, 40) < 95 && at(12, 40) > 50, "a white key gets dark"); ok(at(30, 40) > 220, "its black letter gets white"); ok(at(1, 40) < 15 && at(30, 80) < 15, "the shadow around it stays"); ok(at(8, 12) < 95 && at(50, 72) < 95, "its corners get dark, too");
    draw(140, 255); key_one(pic, 60, 84, 0, 0, 60, 84, 2); ok(at(12, 40) < 60 && at(12, 40) > 35, "a grey key gets darker"); ok(at(30, 40) > 220, "its white letter stays");
    draw(40, 255); key_one(pic, 60, 84, 0, 0, 60, 84, 2); ok(at(12, 40) == 40 - 6 && at(30, 40) == 255, "a black key stays as it is");
    draw(240, 0); key_popup(pic, 60, 84, 2); ok(at(12, 40) < 95 && at(30, 40) > 200, "the same for what pops up");
    srand(5); for (int r = 0; r < 200; r++) { int w = 1 + rand() % 90, h = 1 + rand() % 90; uint32_t *p = malloc(w * h * 4); for (int i = 0; i < w * h; i++) { uint32_t a = rand() & 255; p[i] = a << 24 | (a ? rand() % (a + 1) : 0) << 16 | (a ? rand() % (a + 1) : 0) << 8 | (a ? rand() % (a + 1) : 0); } key_one(p, w, h, rand() % 40 - 20, rand() % 40 - 20, rand() % 100, rand() % 100, 1 + (r & 1)); key_popup(p, w, h, 1 + (r & 1));
        for (int i = 0; i < w * h; i++) { uint32_t q = p[i], a = q >> 24; if ((q >> 16 & 255) > a || (q >> 8 & 255) > a || (q & 255) > a) { ok(0, "no colour is stronger than its alpha"); break; } } free(p); }
    printf(bad ? "%d wrong\n" : "all right\n", bad); return bad != 0;
}
