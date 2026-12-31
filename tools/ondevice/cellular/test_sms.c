// test_sms.c : runs SkeuseCTSMS.c on a Mac (Apple silicon) with a real XPC connection. The test plays CommCenter and the message service:
// what CommCenter is asked for, and which of iOS 6's notifications come out of its events, is checked.
//   clang -O1 -w -fblocks -framework CoreFoundation -Dconstructor=unused test_sms.c -o t && ./t
#define dlopen test_dlopen
#define dlsym test_dlsym
#define getprogname test_getprogname
#define kCFCoreFoundationVersionNumber test_version
#define dispatch_after test_after
#include "SkeuseCTSMS.c"
#undef dlsym
#undef dispatch_after

extern void *dlsym(void *, const char *);
extern int printf(const char *, ...), usleep(unsigned);
extern void dispatch_after(uint64_t, dispatch_queue_t, void (^)(void)), dispatch_sync(dispatch_queue_t, void (^)(void));
extern const struct xpc_type _xpc_type_connection, _xpc_type_dictionary;
extern xpc_object_t xpc_connection_create(const char *, void *), xpc_endpoint_create(xpc_object_t), xpc_connection_create_from_endpoint(xpc_object_t);
extern xpc_object_t xpc_dictionary_create(void *, void *, unsigned long), xpc_get_type(xpc_object_t), xpc_retain(xpc_object_t), xpc_string_create(const char *);
extern void xpc_connection_set_event_handler(xpc_object_t, void (^)(xpc_object_t)), xpc_connection_resume(xpc_object_t), xpc_connection_cancel(xpc_object_t), xpc_release(xpc_object_t);
extern void xpc_connection_send_message(xpc_object_t, xpc_object_t), xpc_connection_set_target_queue(xpc_object_t, void *);
extern void xpc_dictionary_set_int64(xpc_object_t, const char *, int64_t), xpc_dictionary_set_bool(xpc_object_t, const char *, bool), xpc_dictionary_set_string(xpc_object_t, const char *, const char *);
extern void xpc_dictionary_set_value(xpc_object_t, const char *, xpc_object_t);
extern int64_t xpc_dictionary_get_int64(xpc_object_t, const char *);
extern const char *xpc_dictionary_get_string(xpc_object_t, const char *);
extern const CFStringRef kCFRunLoopDefaultMode;
extern int CFRunLoopRunInMode(CFStringRef, double, unsigned char);
extern void CFNotificationCenterAddObserver(void *, const void *, void (*)(void *, void *, CFStringRef, const void *, CFDictionaryRef), CFStringRef, const void *, long);
extern unsigned char CFStringGetCString(CFStringRef, char *, long, uint32_t);
extern long CFDictionaryGetCount(CFDictionaryRef);

double test_version = 793;
const char *test_getprogname(void) { return "imagent"; }
void test_after(uint64_t when, dispatch_queue_t q, void (^b)(void)) { dispatch_after(dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC / 50), q, b); }

/* --- CommCenter --- */
static xpc_object_t g_endpoint, g_peer;
static dispatch_queue_t g_side;
static int64_t g_asked[40];
static int g_asked_n, g_connections, g_wrong_name;
static void commcenter(void) {
    xpc_object_t listener = xpc_connection_create(0, g_side = dispatch_queue_create("commcenter", 0));
    xpc_connection_set_event_handler(listener, ^(xpc_object_t peer) {
        if (xpc_get_type(peer) != (void *)&_xpc_type_connection) return;
        g_peer = xpc_retain(peer); g_connections++;
        xpc_connection_set_target_queue(peer, g_side);
        xpc_connection_set_event_handler(peer, ^(xpc_object_t m) {
            if (xpc_get_type(m) != (void *)&_xpc_type_dictionary || g_asked_n == 40) return;
            g_asked[g_asked_n++] = strcmp(xpc_dictionary_get_string(m, "kRequest"), "kRegisterNotification") ? -9 : xpc_dictionary_get_int64(m, "kEvent");
        });
        xpc_connection_resume(peer);
    });
    xpc_connection_resume(listener);
    g_endpoint = xpc_endpoint_create(listener);
}
static xpc_object_t test_connect(const char *name, void *q, unsigned long long flags) {
    g_wrong_name |= strcmp(name, "com.apple.commcenter.xpc") || flags;
    xpc_object_t c = xpc_connection_create_from_endpoint(g_endpoint);
    xpc_connection_set_target_queue(c, q);
    return c;
}
/* an event as iOS 10 sends it: fields 0 none, 1 empty, 2 with a message's number, 3 the same as text, 4 and 5 the phone's number can('t) be activated */
static void event(int64_t id, int fields) {
    xpc_object_t m = xpc_dictionary_create(0, 0, 0), d = xpc_dictionary_create(0, 0, 0);
    xpc_dictionary_set_int64(m, "kNotificationEvent", id);
    if (fields == 2) xpc_dictionary_set_int64(d, "kCTMessageIdKey", 7);
    if (fields == 3) xpc_dictionary_set_string(d, "kCTMessageIdKey", "7");
    if (fields == 4 || fields == 5) xpc_dictionary_set_bool(d, "NetworkRegistrationState", fields == 4);
    if (fields) xpc_dictionary_set_value(m, "kNotificationDict", d);
    xpc_connection_send_message(g_peer, m);
    xpc_release(d); xpc_release(m);
}

/* --- iOS 6 --- */
static CFStringRef g_constants[] = { CFSTR("kCTMessageIdKey"), CFSTR("kCTMessageSentNotification"), CFSTR("kCTMessageSendErrorNotification"), CFSTR("kCTMessageSendProgressNotification"),
    CFSTR("kCTSMSMessageReceivedNotification"), CFSTR("kCTMessageReceivedNotification"), CFSTR("kCTMessageReceiveDeferredNotification") };
void *test_dlopen(const char *path, int mode) { return (void *)(strcmp(path, "/usr/lib/libSystem.B.dylib") ? 1L : 2L); }
void *test_dlsym(void *lib, const char *name) {
    char s[80];
    if (lib == (void *)1) {
        for (unsigned i = 0; i < sizeof g_constants / sizeof g_constants[0]; i++)
            if (CFStringGetCString(g_constants[i], s, sizeof s, 0x08000100) && !strcmp(s, name)) return &g_constants[i];
        return 0;
    }
    return strcmp(name, "xpc_connection_create_mach_service") ? dlsym(RTLD_DEFAULT, name) : (void *)test_connect;
}
static char g_name[80];
static int g_posts, g_fields;
static void posted(void *center, void *me, CFStringRef name, const void *object, CFDictionaryRef fields) {
    CFStringGetCString(name, g_name, sizeof g_name, 0x08000100);
    g_posts++; g_fields = fields ? CFDictionaryGetCount(fields) : -1;
}
/* until everything on its way has arrived */
static void settle(void) { for (int i = 0; i < 6; i++) { dispatch_sync(g_side, ^{}); dispatch_sync(queue, ^{}); CFRunLoopRunInMode(kCFRunLoopDefaultMode, 0.01, 0); } }

static int g_bad, g_checks;
#define CHECK(what, ok) do { g_checks++; if (!(ok)) { g_bad++; printf("WRONG  %s (line %d)\n", what, __LINE__); } } while (0)
#define ASKED(n) (g_asked_n == (n) && !memcmp(g_asked + (n) - 7, (int64_t[]){ 32, 33, 34, 24, 30, 31, 141 }, 7 * sizeof(int64_t)))

int main(void) {
    commcenter();
    CFNotificationCenterAddObserver(CFNotificationCenterGetLocalCenter(), "me", posted, 0, 0, 4);
    start();
    settle();
    CHECK("asks CommCenter for seven events", ASKED(7) && g_connections == 1 && !g_wrong_name);

    static const struct { int event, fields; const char *name; } T[] = {
        { 32, 2, "kCTMessageSentNotification" }, { 33, 2, "kCTMessageSendErrorNotification" }, { 34, 2, "kCTMessageSendProgressNotification" }, { 24, 2, "kCTSMSMessageReceivedNotification" },
        { 30, 2, "kCTMessageReceivedNotification" }, { 31, 2, "kCTMessageReceiveDeferredNotification" }, { 31, 1 }, { 31, 0 }, { 31, 3 }, { 31, 4 }, { 1, 2 }, { 136, 4 }, { 136, 2 },
        { 141, 4, "__kFTCTRegistrationStatusChangedNotification" }, { 141, 5 }, { 141, 1 }, { 141, 0 }, { 141, 2 }, { 141, 4, "__kFTCTRegistrationStatusChangedNotification" },
    };
    for (unsigned i = 0; i < sizeof T / sizeof T[0]; i++) {
        g_posts = 0; *g_name = 0;
        event(T[i].event, T[i].fields); settle();
        int ok = T[i].name ? g_posts == 1 && !strcmp(g_name, T[i].name) && g_fields == (T[i].event == 141 ? -1 : 1) : !g_posts;
        if (!ok) printf("       event %d with %d: %d notifications %s\n", T[i].event, T[i].fields, g_posts, g_name);
        CHECK("the right notification", ok);
    }

    xpc_connection_cancel(g_peer);                      /* CommCenter starts again */
    for (int i = 0; i < 40 && g_asked_n < 14; i++) { usleep(20000); settle(); }
    CHECK("asks again", ASKED(14) && g_connections == 2);
    g_posts = 0; event(141, 4); settle();
    CHECK("and hears it", g_posts == 1 && !strcmp(g_name, "__kFTCTRegistrationStatusChangedNotification"));
    printf("%s: %d checks, %d wrong\n", g_bad ? "NOT OK" : "ok", g_checks, g_bad);
    return g_bad > 0;
}
