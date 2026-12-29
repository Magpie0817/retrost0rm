// test_launch.c : tries launch_look.h on the Mac.  cc -O1 test_launch.c -framework ImageIO -framework CoreGraphics -framework CoreFoundation -o t && ./t
//   t                      checks with pictures it draws itself: nothing light may be left, letters must stay readable, colours and dark pages must stay
//   t ID IN.png OUT.png ... the launch picture of app ID as the Home Screen would show it
#include <CoreGraphics/CoreGraphics.h>
#include <ImageIO/ImageIO.h>
#include <stdio.h>
#include <sys/time.h>
#include "launch_look.h"

static uint32_t *load(const char *f, int *w, int *h, CGContextRef *c) {
    CFURLRef u = CFURLCreateFromFileSystemRepresentation(0, (const UInt8 *)f, strlen(f), 0); CGImageSourceRef s = CGImageSourceCreateWithURL(u, 0); CGImageRef i = s ? CGImageSourceCreateImageAtIndex(s, 0, 0) : 0; CFRelease(u); if (!i) return 0;
    *w = CGImageGetWidth(i); *h = CGImageGetHeight(i); uint32_t *p = calloc(*h, *w * 4); CGColorSpaceRef rgb = CGColorSpaceCreateDeviceRGB(); *c = CGBitmapContextCreate(p, *w, *h, 8, *w * 4, rgb, 2 | 2 << 12); CGContextDrawImage(*c, CGRectMake(0, 0, *w, *h), i); return p;
}
static void save(CGContextRef c, const char *f) {
    CGImageRef i = CGBitmapContextCreateImage(c); CFURLRef u = CFURLCreateFromFileSystemRepresentation(0, (const UInt8 *)f, strlen(f), 0); CGImageDestinationRef d = CGImageDestinationCreateWithURL(u, CFSTR("public.png"), 1, 0); CGImageDestinationAddImage(d, i, 0); CGImageDestinationFinalize(d);
}
static double now(void) { struct timeval t; gettimeofday(&t, 0); return t.tv_sec * 1e3 + t.tv_usec / 1e3; }

static int bad; static uint32_t pic[640 * 1136];
static void ok(int yes, const char *what) { if (!yes) { printf("WRONG: %s\n", what); bad++; } }
static void fill(uint32_t c, int x, int y, int w, int h) { for (int j = y; j < y + h; j++) for (int i = x; i < x + w; i++) pic[j * 640 + i] = 255u << 24 | c; }
static int at(int x, int y) { return launch_y(pic[y * 640 + x]); }
static int lightest(int y, int h) { int m = 0; for (int i = y * 640; i < (y + h) * 640; i++) if (launch_y(pic[i]) > m) m = launch_y(pic[i]); return m; }
static void blue(int y) { for (int i = 0; i < 88; i++) fill((184 - i) << 16 | (198 - i) << 8 | (217 - i * 3 / 4), 0, y + i, 640, 1); }

int main(int n, char **v) {
    if (n > 3) {
        for (int k = 2; k + 1 < n; k += 2) { int w, h; CGContextRef c; uint32_t *p = load(v[k], &w, &h, &c); if (!p) { printf("no picture: %s\n", v[k]); continue; } double t = now(); launch_look(p, w, h, launch_kind(v[1])); printf("%s %dx%d %.1f ms\n", v[1], w, h, now() - t); save(c, v[k + 1]); }
        return 0;
    }
    fill(0xffffff, 0, 0, 640, 1096); launch_look(pic, 640, 1096, 0); ok(lightest(0, 1096) < 45, "a white page gets dark"); ok(at(300, 500) > 20, "but not black");
    fill(0xffffff, 0, 0, 640, 1096); blue(0); launch_look(pic, 640, 1096, 0); ok(at(9, 60) < 20 && at(9, 10) > 60 && at(9, 10) < 100, "a blue bar becomes the black one"); ok(lightest(3, 1093) < 100, "nothing light below it");
    fill(0xffffff, 0, 0, 640, 1096); fill(0, 0, 0, 640, 88); launch_look(pic, 640, 1096, 0); ok(lightest(0, 88) < 2, "a black bar stays black up to its edge");
    fill(0xffffff, 0, 0, 640, 1096); fill(0x202020, 300, 500, 8, 40); fill(0x202020, 290, 500, 30, 8); launch_look(pic, 640, 1096, 0); ok(at(304, 520) > 180, "dark letters on a light page get light");
    fill(0xffffff, 0, 0, 640, 1096); fill(0xd02020, 200, 400, 200, 200); launch_look(pic, 640, 1096, 0); ok(pic[500 * 640 + 300] == 0xffd02020, "colours stay");
    fill(0x101010, 0, 0, 640, 1096); fill(0xf0f0f0, 300, 500, 8, 40); launch_look(pic, 640, 1096, 0); ok(at(100, 100) == 0x10, "a dark page stays");
    srand(7); for (int r = 0; r < 60; r++) { static const int size[][2] = {{640, 1096}, {640, 1136}, {640, 960}, {640, 920}, {320, 480}, {320, 460}, {1136, 600}, {960, 640}, {100, 70}, {64, 64}, {63, 64}, {1, 1}}; const int *z = size[r % 12]; uint32_t *p = malloc(z[0] * z[1] * 4); for (int i = 0; i < z[0] * z[1]; i++) p[i] = 255u << 24 | (r & 16 ? (uint32_t)rand() & 0xffffff : (uint32_t)(i / z[0] * 255 / z[1]) * 0x10101u); launch_look(p, z[0], z[1], r % 5); for (int i = 0; i < z[0] * z[1]; i++) if (p[i] >> 24 != 255) { ok(0, "stays opaque"); break; } free(p); }
    printf(bad ? "%d wrong\n" : "all right\n", bad); return bad != 0;
}
