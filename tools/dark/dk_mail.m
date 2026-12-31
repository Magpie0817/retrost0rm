// dk_mail.m : Mail, and the parts of it that Messages, Settings and other apps use (address bubbles, logos of the providers).
// Messages: one without backgrounds of its own (plain text, most of what people write by hand) is shown on a dark page; one that brings its own
// look stays as it was sent, like a web page. The header is dark for both. Text only changes its colour while it is painted (dk_text.m).
#include "dk.h"
#include <string.h>

@interface NSObject (DKPage) - (id)webView; - (id)mainFrame; - (id)DOMDocument; - (id)querySelector:(NSString *)s; - (id)getElementsByTagName:(NSString *)n; - (unsigned)length; - (id)item:(unsigned)i; - (NSString *)textContent; @end
static BOOL own_look(id doc) {
    if ([doc querySelector:@"[background],link[rel=stylesheet],[style*=background],[style*=Background],[style*=BACKGROUND],[bgcolor]:not(body),body[bgcolor]:not([bgcolor='#ffffff']):not([bgcolor='#fff']):not([bgcolor=white])"]) return YES;
    id a = [doc getElementsByTagName:@"style"]; for (unsigned i = 0, n = [a length]; i < n; i++) { const char *t = [[[a item:i] textContent] UTF8String]; if (t && strcasestr(t, "background")) return YES; }
    return NO;
}
HOOK(void, loaded, "MFMessageWebLayer", "_webthread_webView:didFinishDocumentLoadForFrame:", "v@:@@", id web, id frame) {      // before anything of it is shown
    id doc = [[web mainFrame] DOMDocument]; if (doc) dk_set_paper((UIView *)self, own_look(doc) ? DK_KEEP : DK_DARK); old_loaded(self, _cmd, web, frame);
}
static int message(UIView *v, CGColorRef *was, CGColorRef *now) { if (!dk_paper(v)) dk_set_paper(v, DK_DARK); return dk_paper_surface(v, was, now); }      // nothing loaded yet: an empty page
SURFACE_BY("MFMessageWebLayer", message) SURFACE_BY("MFSubjectWebBrowserView", message)

// A long quote above an answer is folded like paper. Open, it is made of pictures of the page on white paper; closed, of one strip that Mail makes once for all messages.
extern CFTypeID CGImageGetTypeID(void); static char k_page;
@interface UIView (DKFold) - (BOOL)isUnfolding; @end
@interface CALayer (DKFold) - (void)setContents:(id)c; @end
HOOK(void, cover, "MessageFoldView", "setCoveredRect:inView:", "v@:{CGRect}@", CGRect r, UIView *page) { 
    intptr_t dark = dk_paper(page) == DK_DARK, was = (intptr_t)objc_getAssociatedObject(self, &k_page); objc_setAssociatedObject(self, &k_page, (id)dark, OBJC_ASSOCIATION_ASSIGN); old_cover(self, _cmd, r, page);
    if (dark != was) { NSArray *a = [(UIView *)self subviews]; for (NSUInteger i = 0; i < [a count]; i++) { NSArray *b = [[a objectAtIndex:i] subviews]; for (NSUInteger j = 0; j < [b count]; j++) [[b objectAtIndex:j] setNeedsDisplay]; } }
}
HOOK(void, fold, "MessageFoldView", "_updateCoveredSnapshots", "v@:") {
    BOOL dark = objc_getAssociatedObject(self, &k_page) != 0, open = [(UIView *)self isUnfolding]; dk_sheet(dark && open); old_fold(self, _cmd); dk_sheet(NO); if (!dark || open) return;
    static CFTypeRef from; static UIImage *strip; NSArray *a = [(UIView *)self subviews];
    for (NSUInteger i = 0; i < [a count]; i++) {
        CALayer *l = [[a objectAtIndex:i] layer]; id c = [l contents]; if (!c || CFGetTypeID((CFTypeRef)c) != CGImageGetTypeID() || (strip && c == (id)[strip CGImage])) continue;
        if ((CFTypeRef)c != from) { if (from) CFRelease(from); [strip release]; from = CFRetain((CFTypeRef)c); strip = [dk_image([[[objc_getClass("UIImage") alloc] initWithCGImage:(CGImageRef)c scale:1 orientation:0] autorelease], .1215f, 1) retain]; }
        [l setContents:(id)[strip CGImage]];
    }
}

typedef struct CGGradient *CGGradientRef; extern struct CGColorSpace *CGColorSpaceCreateDeviceRGB(void); extern CGGradientRef CGGradientCreateWithColorComponents(struct CGColorSpace *, const float *, const float *, size_t); static char k_shade;
HOOK(id, shade, "MessageFoldShadowView", "initWithFrame:topWhite:alpha:midWhite:alpha:bottomWhite:alpha:", "@@:{CGRect}ffffff", CGRect r, float top, float a, float mid, float b, float low, float c) {      // the light falling on a fold: three greys, almost opaque; mid < 0 = half way
    id v = old_shade(self, _cmd, r, top, a, mid, b, low, c); if (!v) return v; float y[3] = {top, mid < 0 ? (top + low) / 2 : mid, low}, w[3] = {a, b, c}, p[12], at[3] = {0, .5f, 1}; for (int i = 0; i < 3; i++) { float t = y[i] * y[i] * .1215f; p[4 * i] = t * .96f; p[4 * i + 1] = t; p[4 * i + 2] = t * 1.12f; p[4 * i + 3] = w[i]; }
    struct CGColorSpace *rgb = CGColorSpaceCreateDeviceRGB(); CGGradientRef g = CGGradientCreateWithColorComponents(rgb, p, at, 3); CFRelease(rgb); if (g) { objc_setAssociatedObject(v, &k_shade, (id)g, OBJC_ASSOCIATION_RETAIN); CFRelease(g); } return v;
}
HOOK(void, shaded, "MessageFoldShadowView", "drawRect:", "v@:{CGRect}", CGRect r) {
    static ptrdiff_t at; if (!at) { Ivar i = class_getInstanceVariable(objc_getClass("MessageFoldShadowView"), "_gradient"); if (i) at = ivar_getOffset(i); }
    UIView *v = [(UIView *)self superview]; while (v && !objc_getAssociatedObject(v, &k_page)) v = [v superview];
    void **g = (void **)((char *)self + at), *was = *g, *dark = at && v ? (void *)objc_getAssociatedObject(self, &k_shade) : 0; if (dark) *g = dark; old_shaded(self, _cmd, r); if (dark) *g = was;
}

// The banner with the message being moved.
ART_OF("MobileMail", "transferbkgnd", .34f, 1.5f) ART_OF("MobileMail", "transferborder", .34f, 1.5f) SURFACE("TransferMailboxPickerBackground", DK_DARK)

// The bubbles with names: deep blue instead of pale blue, with the symbols in them light; the same for the green and the pink ones.
TONES(name, {0, 214,228,252}, {105, 176,204,250}, {140, 128,162,224}, {170, 74,98,156}, {203, 36,52,92}, {233, 58,78,124}, {255, 66,88,136})
TONES(text, {0, 206,244,190}, {110, 150,220,110}, {140, 78,140,52}, {200, 34,74,22}, {236, 52,100,36}, {255, 60,112,42})
TONES(warn, {0, 255,180,180}, {110, 255,142,142}, {165, 158,76,80}, {206, 82,32,34}, {234, 108,50,52}, {255, 120,58,60})
TONES(pending, {0, 0,0,0}, {200, 44,46,51}, {240, 70,72,79}, {255, 80,82,90})
#define ATOM(n, by) ART_OF_BY("MessageUI", "address_atom" n, by)
ATOM("", name) ATOM("_VIP", name) ATOM("_disclosure", name) ATOM("_secure", name) ATOM("_signed", name) ATOM("_signed_secure", name) ATOM("_sms", text) ATOM("_sms_disclosure", text)
ATOM("_insecure", warn) ATOM("_unverified", warn) ATOM("_VIP_unverified", warn) ATOM("_pending", pending)
SURFACE("MFAtomBackgroundView", DK_DARK)               // draws them itself, in the "To:" line of a new message: the name lies beside it, not in it

// Attachments: a box with a thin outline, drawn by a plug-in of the page. The outlines are black with little strength, made for white.
TONES(box_line, {0, 228,232,242}, {255, 228,232,242})
OWN_DRAWING("MailAttachmentPlugin")
#define OUTLINE(n) ART_OF_ON_DARK_BY("MailAttachmentPlugin", n, box_line)
OUTLINE("externoutline") OUTLINE("externoutlinelarge") OUTLINE("externoutlinepressed") OUTLINE("externoutlinepressedlarge") OUTLINE("externoutlinenochevron") OUTLINE("externoutlinenochevronpressed")
OUTLINE("downloadcutout") OUTLINE("downloadcutoutlarge") OUTLINE("downloadcutoutpressed") OUTLINE("downloadcutoutpressedlarge")

// Locks and seals: dark with a light edge below, made for light bars.
TONES(lock, {0, 170,184,204}, {110, 186,200,218}, {190, 60,64,72}, {255, 10,11,13})
TONES(unlocked, {0, 244,104,104}, {90, 250,128,128}, {190, 80,30,30}, {255, 16,8,8})
#define LOCKS(of) ART_OF_BY(of, "contact-header-secure", lock) ART_OF_BY(of, "contact-header-signed", lock)
LOCKS("MessageUI") LOCKS("MobileMail") ART_OF_BY("MessageUI", "secure", lock) ART_OF_BY("MessageUI", "secure-landscape", lock) ART_OF_BY("MessageUI", "not-secure", unlocked) ART_OF_BY("MessageUI", "not-secure-landscape", unlocked)

// The logos of the providers, here and in Settings: black and grey letters get light, everything with a colour of its own stays.
static void letters(uint32_t *p, int w, int h, int from) {
    for (int i = 0; i < w * h; i++) {
        int a = p[i] >> 24, r = p[i] >> 16 & 255, g = p[i] >> 8 & 255, b = p[i] & 255, top = r > g ? r > b ? r : b : g > b ? g : b, low = r < g ? r < b ? r : b : g < b ? g : b; if (!a || i % w < from) continue;
        int y = (r * 77 + g * 150 + b * 29) / a; if ((top - low) * 255 / a > 40 || y >= 36000 / 256) continue;
        y = (238 - y * 5 / 9) * a / 255; p[i] = (uint32_t)a << 24 | y << 16 | y << 8 | y;
    }
}
static void all_px(uint32_t *p, int w, int h) { letters(p, w, h, 0); }
static void right_px(uint32_t *p, int w, int h) { letters(p, w, h, w * 3 / 10); }      // iCloud: not the icon at the left
static UIImage *logo(UIImage *i) { return dk_redrawn(i, all_px); }
static UIImage *cloud(UIImage *i) { return dk_redrawn(i, right_px); }
TONES(purple, {0, 178,98,206}, {40, 178,98,206}, {255, 232,204,242})
TONES(steel, {0, 140,152,176}, {90, 150,163,188}, {160, 60,64,72}, {255, 10,11,13})
ART_OF_BY("ActiveSyncSettings", "exchange", logo) ART_OF_BY("HotmailSettings", "hotmail", logo) ART_OF_BY("AppleAccountSettings", "icloud", cloud) ART_OF_BY("AppleAccountSettings", "mobileme", logo) ART_OF_BY("AppleAccountSettings", "logo", steel)
ART_OF_BY("MobileMailSettings", "aol", logo) ART_OF_BY("MobileMailSettings", "126", logo) ART_OF_BY("MobileMailSettings", "163", logo) ART_OF_BY("MobileMailSettings", "mobileme", logo) ART_OF_BY("MobileMailSettings", "yahoo", purple)
