// test_calls.c : runs the call part of cc10_shim.c on a Mac (Apple silicon), with real XPC connections and the real SQLite. The test
// plays CommCenter, the kernel's byte counters and three iOS 6 programs: call events as iOS 10 sends them go in, and what the programs get
// and the file holds is checked.
//   clang -O1 -w -Dconstructor=unused test_calls.c -lsqlite3 -o t && ./t COPY_OF_call_history.db
// (the file comes from a phone with no calls yet: /var/wireless/Library/CallHistory/call_history.db; the copy is changed)
#include <dispatch/dispatch.h>
static char g_db[1024];
#define CALL_DB g_db
#define dispatch_queue_t shim_queue_t
#define dispatch_queue_create test_queue_create
#define dispatch_async_f test_async_f
#define dispatch_after_f test_after_f
#define xpc_connection_copy_entitlement_value test_entitlement
#define sysctl test_sysctl
#define sysctlbyname test_sysctlbyname
#include "cc10_shim.c"
#undef sysctl
#undef sysctlbyname
#undef dispatch_after_f
#undef dispatch_queue_t
#undef dispatch_queue_create
#undef dispatch_async_f
#include <sqlite3.h>

extern const struct xpc_type _xpc_type_connection;
extern xpc_t xpc_connection_create(const char *name, void *queue);
extern xpc_t xpc_endpoint_create(xpc_t c);
extern xpc_t xpc_connection_create_from_endpoint(xpc_t e);
extern xpc_t xpc_connection_send_message_with_reply_sync(xpc_t c, xpc_t m);
extern void xpc_connection_resume(xpc_t c);
extern void xpc_connection_cancel(xpc_t c);
extern void xpc_array_set_string(xpc_t a, size_t i, const char *s);

void *test_queue_create(const char *l, void *a) { return (void *)dispatch_queue_create(l, 0); }
void test_async_f(void *q, void *c, void (*f)(void *)) { dispatch_async_f((dispatch_queue_t)q, c, f); }
void test_after_f(uint64_t when, void *q, void *c, void (*f)(void *)) {}      /* the test calls it itself */

/* the kernel: two other interfaces and pdp_ip0...4 */
static struct traffic g_kernel[5];
static const char *g_start = "11111111-2222-3333-4444-555555555555";
static int g_kernel_fails;
int test_sysctl(int *mib, unsigned n, void *out, size_t *size, void *in, size_t in_size) {
    static const char *const names[] = { "lo0", "pdp_ip0", "pdp_ip1", "en0", "pdp_ip2", "pdp_ip3", "pdp_ip4" };
    char b[4096];
    size_t at = 0;
    if (g_kernel_fails) return -1;
    for (int i = 0; i < 7; i++) {
        struct if_msghdr2 h;
        struct sockaddr_dl a;
        memset(&h, 0, sizeof h); memset(&a, 0, sizeof a);
        h.ifm_msglen = sizeof h + 20; h.ifm_type = RTM_IFINFO2;
        int k = !strncmp(names[i], "pdp", 3) ? names[i][6] - '0' : -1;
        h.ifm_data.ifi_ibytes = k < 0 ? 777 : g_kernel[k].in; h.ifm_data.ifi_obytes = k < 0 ? 888 : g_kernel[k].out;
        a.sdl_len = 20; a.sdl_family = AF_LINK; a.sdl_nlen = strlen(names[i]); memcpy(a.sdl_data, names[i], a.sdl_nlen);
        memcpy(b + at, &h, sizeof h); memcpy(b + at + sizeof h, &a, 20); at += h.ifm_msglen;
        struct ifa_msghdr s = { sizeof s, 5, RTM_NEWADDR };                                       /* an address, shorter */
        memcpy(b + at, &s, sizeof s); at += sizeof s;
    }
    if (out) memcpy(out, b, at);
    *size = at;
    return 0;
}
int test_sysctlbyname(const char *name, void *out, size_t *n, void *in, size_t in_size) {
    if (strcmp(name, "kern.bootsessionuuid") || *n < 37) return -1;
    strcpy(out, g_start); *n = 37;
    return 0;
}
/* functions the Mac doesn't have */
void _ZN19CBSignUtilityLogger14setLogFunctionEPFvPKcE(void *s, cb_log_fn f) {}
int SecKeyRawVerify(const void *k, uint32_t p, const uint8_t *d, size_t n, const uint8_t *s, size_t m) { return 0; }
uint32_t _ZNK8CallInfo14getLegacyFlagsEv(const void *self) { return *(const uint32_t *)self; }
void TMSetSourceTime(CFTypeRef s, double t, double e) {}
void *_TMCopyConnection(void) { return 0; }
void _TMReleaseConnection(void *c) {}
void *IPConfigurationServiceCreate(void *i, void *o) { return 0; }
void *IPConfigurationServiceCopyInformation(void *s) { return 0; }

static int g_bad, g_checks;
#define CHECK(what, ok) do { int ok_ = !!(ok); g_checks++; if (!ok_) { g_bad++; printf("WRONG  %s (line %d)\n", what, __LINE__); } } while (0)

/* --- three programs: 0 and 1 may use the phone, 2 may not --- */
struct got { int event; int64_t a[9]; char number[40]; int has_id; };
static xpc_t g_program[3], g_peer[3];
static struct got g_got[3][300];
static _Atomic int g_got_n[3], g_passed_on;
static dispatch_queue_t g_side[3];

xpc_t test_entitlement(xpc_t c, const char *name) {
    if (strcmp(name, "com.apple.CommCenter.fine-grained") || c == g_peer[2]) return 0;
    xpc_t a = xpc_array_create(0, 0);
    if (c == g_peer[0]) xpc_array_set_string(a, (size_t)-1, "voice");
    xpc_array_set_string(a, (size_t)-1, c == g_peer[0] ? "phone" : "spi");
    return a;
}
static xpc_t request(const char *rq) {
    xpc_t m = xpc_dictionary_create(0, 0, 0);
    xpc_dictionary_set_string(m, "kRequest", rq);
    return m;
}
static xpc_t ask(int p, xpc_t m) { xpc_t r = xpc_connection_send_message_with_reply_sync(g_program[p], m); xpc_release(m); return r; }
static void tell(int p, xpc_t m) { xpc_connection_send_message(g_program[p], m); xpc_release(m); }
/* everything on its way has arrived */
static void settle(void) {
    for (int p = 0; p < 3; p++) if (g_program[p]) xpc_release(ask(p, request("kNothing")));
    dispatch_sync((dispatch_queue_t)g_list, ^{});
    for (int p = 0; p < 3; p++) if (g_program[p]) { xpc_release(ask(p, request("kNothing"))); dispatch_sync(g_side[p], ^{}); }
}
static void forget(void) { settle(); for (int p = 0; p < 3; p++) g_got_n[p] = 0; }
static int count(int p, int event) { int n = 0; for (int i = 0; i < g_got_n[p]; i++) n += g_got[p][i].event == event; return n; }
static struct got *last(int p, int event) { for (int i = g_got_n[p]; i--; ) if (g_got[p][i].event == event) return &g_got[p][i]; return 0; }

static void connect_programs(void) {
    xpc_t listener = xpc_connection_create(0, 0);
    static _Atomic int next;
    my_xpc_connection_set_event_handler(listener, ^(xpc_t peer) {
        if (xpc_get_type(peer) != &_xpc_type_connection) return;
        xpc_retain(peer);
        g_peer[next++] = peer;
        my_xpc_connection_set_event_handler(peer, ^(xpc_t m) {                 /* CommCenter */
            if (xpc_get_type(m) != &_xpc_type_dictionary) return;
            if (strcmp(xpc_dictionary_get_string(m, "kRequest"), "kNothing")) g_passed_on++;
            xpc_t r = xpc_dictionary_create_reply(m);
            if (!r) return;
            xpc_dictionary_set_string(r, "from", "CommCenter");
            xpc_connection_send_message(peer, r);
            xpc_release(r);
        });
        xpc_connection_resume(peer);
    });
    xpc_connection_resume(listener);
    xpc_t e = xpc_endpoint_create(listener);
    for (int p = 0; p < 3; p++) {
        g_side[p] = dispatch_queue_create("program", 0);
        g_program[p] = xpc_connection_create_from_endpoint(e);
        extern void xpc_connection_set_target_queue(xpc_t, void *);
        xpc_connection_set_target_queue(g_program[p], (void *)g_side[p]);
        xpc_connection_set_event_handler(g_program[p], ^(xpc_t m) {
            if (xpc_get_type(m) != &_xpc_type_dictionary || !xpc_dictionary_get_bool(m, "kNotificationFlag")) return;
            struct got *g = &g_got[p][g_got_n[p]];
            size_t n = 0;
            memset(g, 0, sizeof *g);
            g->event = (int)xpc_dictionary_get_int64(m, "kEvent");
            xpc_t a = xpc_dictionary_get_value(m, "kArgs");
            for (size_t i = 0; i < xpc_array_get_count(a) && i < 9; i++) g->a[i] = xpc_array_get_int64(a, i);
            const char *s = xpc_dictionary_get_string(m, "kStr1");
            snprintf(g->number, sizeof g->number, "%s", s ? s : "-");
            g->has_id = xpc_dictionary_get_data(m, "kUuid", &n) && n == 16;
            g_got_n[p]++;
        });
        xpc_connection_resume(g_program[p]);
        xpc_release(ask(p, request("kNothing")));
    }
}

/* --- CommCenter tells programs 0 and 1 about a call --- */
struct call { const char *id, *number, *name; uint32_t legacy; int64_t start, duration; int mcc; };
static double call_event(const struct call *c, int state) {
    uint32_t legacy = c->legacy | (uint32_t)state;
    xpc_t m = xpc_dictionary_create(0, 0, 0), info = xpc_dictionary_create(0, 0, 0), more = xpc_dictionary_create(0, 0, 0), p = xpc_dictionary_create(0, 0, 0);
    xpc_dictionary_set_string(info, "kCTCallSource", "test");
    xpc_dictionary_set_int64(p, "kCallStatus", state);
    xpc_dictionary_set_int64(p, "kCallFlags", my_call_flags(&legacy));
    xpc_dictionary_set_int64(p, "kCallStartTime", c->start);
    xpc_dictionary_set_int64(p, "kCallDuration", c->duration);
    xpc_dictionary_set_bool(p, "kCallDirectionMobileOriginated", !(c->legacy >> 31));
    xpc_dictionary_set_int64(p, "kMobileCountryCode", c->mcc);
    xpc_dictionary_set_string(p, "kPhoneNumber", c->number);
    xpc_dictionary_set_string(p, "kCallName", c->name);
    xpc_dictionary_set_string(p, "kUuid", c->id);
    xpc_dictionary_set_int64(p, "kExternalId", -1);
    xpc_dictionary_set_value(more, "kCTCallProcessing", p);
    xpc_dictionary_set_int64(m, "kNotificationEvent", 1);
    xpc_dictionary_set_value(m, "kNotificationDict", info);
    xpc_dictionary_set_value(m, "kNotificationAdditional", more);
    double t = clock_gettime_nsec_np(CLOCK_MONOTONIC) / 1e9;
    for (int i = 0; i < 2; i++) if (g_program[i]) my_xpc_connection_send_message(g_peer[i], m);
    t = clock_gettime_nsec_np(CLOCK_MONOTONIC) / 1e9 - t;
    xpc_release(p); xpc_release(more); xpc_release(info); xpc_release(m);
    return t;
}
static const char *new_id(void) {
    static char s[4][40];
    static unsigned n;
    char *r = s[++n % 4];
    snprintf(r, 40, "%08X-0000-4000-8000-%012X", n * 2654435761u, n);
    return r;
}

/* --- the file --- */
static char *look(const char *q) {
    static char out[4][400];
    static int n;
    char *r = out[++n % 4];
    sqlite3 *db = 0;
    sqlite3_stmt *st = 0;
    snprintf(r, 400, "?");
    if (!sqlite3_open_v2(g_db, &db, SQLITE_OPEN_READONLY, 0) && !sqlite3_prepare_v2(db, q, -1, &st, 0) && sqlite3_step(st) == SQLITE_ROW) {
        *r = 0;
        for (int i = 0; i < sqlite3_column_count(st); i++)
            snprintf(r + strlen(r), 400 - strlen(r), "%s%s", i ? "|" : "", sqlite3_column_type(st, i) == SQLITE_NULL ? "NULL" : (const char *)sqlite3_column_text(st, i));
    }
    sqlite3_finalize(st);
    sqlite3_close(db);
    return r;
}
#define IS(what, q, want) do { char *g_ = look(q); if (strcmp(g_, want)) printf("       got %s, not %s\n", g_, want); CHECK(what, !strcmp(g_, want)); } while (0)
#define LAST "SELECT address, duration, flags, id, name, country_code, network_code, read, assisted, face_time_data, originalAddress FROM call ORDER BY ROWID DESC"
#define CALLS "SELECT COUNT(*) FROM call"
#define MISSED "SELECT COUNT(*) FROM call WHERE ROWID > 0 AND (flags & (1 << 0) == 0) AND duration == 0"    /* as iOS 6 asks */
/* all, incoming, last, lifetime, outgoing */
#define TIMERS "SELECT group_concat(value, ',') FROM (SELECT value FROM _SqliteDatabaseProperties WHERE key LIKE 'timer_%' AND key != 'timer_last_reset' ORDER BY key)"

int main(int argc, char **argv) {
    int64_t now = time(0);
    if (argc < 2 || !realpath(argv[1], g_db)) { puts("usage: t COPY_OF_call_history.db"); return 2; }
    if (strcmp(look(CALLS), "0")) { puts("this file isn't empty"); return 2; }
    if (getenv("SHOW")) g_fd = 2;
    list_init();
    CHECK("the list can be kept", g_list);
    connect_programs();

    /* what the log leaves out */
    static const char *const line[][2] = {
        { "Own phone number: 15551234567", "Own phone number: #########67" }, { "to sip:+15551234567@ims", "to sip:+#########67@ims" },
        { "bytes = 0x98104301325476981032}", "bytes = 0x####################}" }, { "PDU (as hex str): 440a81555123456700f5", "PDU (as hex str): ####################" },
        { "bytes = 0x3581234567890123", "bytes = 0x################" }, { "be5551234567", "be########67" }, { "1234567", "#####67" },
        { "123456", 0 }, { "", 0 }, { "f", 0 }, { "call 0x1054f3a20 pid 12345 port 5496", 0 }, { "0x123456789012", 0 }, { "id E621E1F8-C36C-495A-93FC-0C247A3E6E5F", 0 },
    };
    for (unsigned i = 0; i < sizeof line / sizeof line[0]; i++) {
        char t[80];
        strcpy(t, line[i][0]);
        hide(t, strlen(t));
        CHECK(line[i][0], !strcmp(t, line[i][1] ? line[i][1] : line[i][0]));
    }

    /* activating iMessage with the phone's number: by text message from the start, at most until attempt 4 */
    static const int8_t tries[][2] = { { -1, 3 }, { 0, 3 }, { 1, 3 }, { 2, 3 }, { 3, 3 }, { 4, 4 }, { 5, 5 } };
    for (unsigned i = 0; i < sizeof tries / sizeof tries[0]; i++) {
        xpc_t q = request("kSendPhoneNumberRegistrationRequest"), o = request("kGetPhoneNumberRegistrationState");
        const char *k = "kSmsPhoneNumberRegistrationAttemptCount";
        if (tries[i][0] >= 0) { xpc_dictionary_set_int64(q, k, tries[i][0]); xpc_dictionary_set_int64(o, k, tries[i][0]); }
        xpc_dictionary_set_string(q, "kSmsToken", "token");
        CHECK("the token stays", !strcmp(xpc_string_get_string_ptr(my_xpc_dictionary_get_value(q, "kSmsToken")), "token") && xpc_dictionary_get_int64(q, k) == (tries[i][0] < 0 ? 0 : tries[i][0]));
        CHECK("which attempt", my_xpc_dictionary_get_value(q, k) && xpc_dictionary_get_int64(q, k) == tries[i][1]);
        CHECK("another request", !my_xpc_dictionary_get_value(o, k) == (tries[i][0] < 0) && (tries[i][0] < 0 || xpc_dictionary_get_int64(o, k) == tries[i][0]));
        xpc_release(q); xpc_release(o);
    }
    CHECK("nothing at all", !my_xpc_dictionary_get_value(0, "kUuid") && !my_xpc_dictionary_get_value(0, "kSmsPhoneNumberRegistrationAttemptCount"));

    /* and the answers under iOS 6's numbers, also for the second program that gets the same message */
    static const int16_t answers[][2] = { { 107, 103 }, { 115, 110 } };
    for (unsigned i = 0; i < 2; i++) {
        xpc_t e = xpc_dictionary_create(0, 0, 0), f = xpc_dictionary_create(0, 0, 0);
        xpc_dictionary_set_int64(e, "kNotificationEvent", answers[i][0]);
        xpc_dictionary_set_string(f, "n", "+15550100"); xpc_dictionary_set_value(e, "kNotificationDict", f); xpc_release(f);
        for (int again = 0; again < 3; again++) {
            event_for_ios6(e);
            CHECK("iOS 6's number", xpc_dictionary_get_int64(e, "kNotificationEvent") == answers[i][1] && !xpc_dictionary_get_value(e, "kNotificationFlag") && !xpc_dictionary_get_value(e, "kArgs"));
        }
        const char *n = xpc_dictionary_get_string(xpc_dictionary_get_value(e, "kNotificationDict"), "n");
        CHECK("what it says stays", n && !strcmp(n, "+15550100"));
        xpc_release(e);
    }

    /* the status word */
    static const uint32_t word[][2] = { { 0x000a0005, 0x00090004 }, { 0x000a0003, 0x00090002 }, { 0x00020000, 0x00010000 }, { 0x80000004, 0x80010003 },
                                        { 0x80010004, 0x80020003 }, { 0x80020004, 0x80030003 }, { 0x80030005, 0x80030004 }, { 0xc0080001, 0xc0090001 } };
    for (unsigned i = 0; i < sizeof word / sizeof word[0]; i++) CHECK("status word", my_call_flags(&word[i][0]) == word[i][1]);

    /* an outgoing call that was answered */
    struct call c = { new_id(), "+15550100", "", 0x000a0000, now - 28, 0, 310 };
    int64_t up = clock_gettime_nsec_np(CLOCK_MONOTONIC) / 1000000000;
    c.duration = up; call_event(&c, 2); call_event(&c, 3);
    c.duration = 0; call_event(&c, 0);
    g_first[0].at -= 40;                       /* as if it had started 40 s ago */
    c.duration = 28; call_event(&c, 5);
    settle();
    IS("outgoing call", LAST, "+15550100|28|5|-1||310|None|1|0|NULL|");
    IS("its time", "SELECT COUNT(*) FROM call WHERE abs(date - (strftime('%s','now') - 28)) < 3", "1");
    IS("timers", TIMERS, "60,0,60,60,60");
    for (int p = 0; p < 2; p++) {
        struct got *g = last(p, 84), *e = last(p, 1);
        CHECK("four call events and one row", count(p, 1) == 4 && count(p, 84) == 1 && g_got_n[p] == 5 && g_got[p][4].event == 84);
        CHECK("row event", g && g->a[0] == now - 28 && g->a[1] == 28 && g->a[2] == 1 && (g->a[3] & 0x8003000f) == 0x10004 && g->a[4] == -1 && g->has_id && !strcmp(g->number, "+15550100"));
        CHECK("end event", e && e->a[2] == -1 && (e->a[3] & 0xf) == 4);
    }
    CHECK("the third program isn't told", !g_got_n[2]);

    /* a missed call: iOS 10 may give the time since the phone's start as its duration */
    forget();
    struct call d = { new_id(), "+15550101", "Somebody", 0x80080000, now, 0, 310 };
    call_event(&d, 4);
    g_first[1].at -= 20;
    d.duration = up; d.start = now - up; call_event(&d, 5);
    settle();
    IS("missed call", LAST, "+15550101|0|4|-1|Somebody|310|None|0|0|NULL|");
    IS("when it began to ring", "SELECT COUNT(*) FROM call WHERE ROWID = 2 AND abs(date - (strftime('%s','now') - 20)) < 3", "1");
    IS("iOS 6 finds it", MISSED, "1");
    IS("no time added", TIMERS, "60,0,60,60,60");
    CHECK("told once each", count(0, 84) == 1 && count(1, 84) == 1 && last(0, 84)->a[2] == 2 && last(1, 84)->a[2] == 2 && last(1, 84)->a[1] == 0 && last(1, 84)->a[0] > now - 25);

    /* the same end again, then a withheld caller, one without a number, a failed call, a quote in a name, no network code */
    call_event(&d, 5); settle();
    IS("not twice", CALLS, "2");
    struct call w = { new_id(), "", "", 0x80010000, now - 100, 61, 0 };
    call_event(&w, 5); settle();
    IS("withheld", LAST, "|61|8|-1||None|None|1|0|NULL|");
    IS("incoming time", TIMERS, "180,120,120,180,60");
    struct call u = { new_id(), "", "", 0x80020000, now, 0, 310 };
    call_event(&u, 5); settle();
    IS("no number", LAST, "|0|12|-1||310|None|0|0|NULL|");
    struct call f = { new_id(), "911'); DROP TABLE call; --", "O'Neil \"x\"", 0x000a1100, now, 0, 1 };
    call_event(&f, 5); settle();
    IS("failed call, odd text", LAST, "911'); DROP TABLE call; --|0|1114117|-1|O'Neil \"x\"|001|None|1|0|NULL|");
    struct call v = { new_id(), "*86", "", 0x200a0000, now, 5, 310 };
    forget(); call_event(&v, 5);
    v.id = new_id(); v.legacy = 0x040a0000; call_event(&v, 5); settle();
    IS("voicemail and activation aren't listed", CALLS, "5");
    CHECK("but reported", count(0, 1) == 2 && !count(0, 84));

    /* reading and marking */
    forget();
    xpc_t m = request("kCallModelGetProperty"), r;
    xpc_dictionary_set_int64(m, "kCallRead", 0); xpc_dictionary_set_int64(m, "kCallRecordId", 2);
    r = ask(0, m);
    CHECK("not read yet", xpc_dictionary_get_value(r, "kCallRead") && !xpc_dictionary_get_bool(r, "kCallRead")); xpc_release(r);
    m = request("kCallHistorySetRead"); xpc_dictionary_set_int64(m, "kCallRead", 1); xpc_dictionary_set_int64(m, "kCallRecordId", 2);
    r = ask(1, m);
    CHECK("marked", xpc_dictionary_get_int64(r, "kCallHistorySetRead") == 2); xpc_release(r);
    m = request("kCallModelGetProperty"); xpc_dictionary_set_int64(m, "kCallRead", 0); xpc_dictionary_set_int64(m, "kCallRecordId", 2);
    r = ask(0, m);
    CHECK("read now", xpc_dictionary_get_bool(r, "kCallRead")); xpc_release(r);
    settle();
    CHECK("all three are told", count(0, 85) == 1 && count(1, 85) == 1 && count(2, 85) == 1);
    m = request("kCallModelGetProperty"); xpc_dictionary_set_string(m, "kOriginalPhoneNumber", ""); xpc_dictionary_set_int64(m, "kCallRecordId", 2);
    r = ask(0, m);
    CHECK("original number", xpc_dictionary_get_string(r, "kOriginalPhoneNumber") && !*xpc_dictionary_get_string(r, "kOriginalPhoneNumber")); xpc_release(r);
    IS("one unread left", "SELECT COUNT(*) FROM call WHERE read == 0", "1");
    tell(0, request("kCallHistorySetAllCallsRead")); settle();
    IS("none unread", "SELECT COUNT(*) FROM call WHERE read == 0", "0");

    /* other requests and programs without permission go to CommCenter */
    int before = g_passed_on;
    m = request("kCallModelGetProperty"); xpc_dictionary_set_int64(m, "kIsAnyCallActiveOrHeld", 0);
    r = ask(0, m); CHECK("other property", xpc_dictionary_get_string(r, "from") && g_passed_on == before + 1); xpc_release(r);
    m = request("kCallModelDeleteEntry"); xpc_dictionary_set_int64(m, "kCallRecordId", 1);
    r = ask(2, m); CHECK("no permission", xpc_dictionary_get_string(r, "from") && g_passed_on == before + 2); xpc_release(r);
    m = request("kCallModelDeleteWithTypes"); xpc_dictionary_set_int64(m, "kCallTypes", -1); tell(2, m); settle();
    IS("nothing deleted", CALLS, "5");

    /* deleting */
    forget();
    m = request("kCallModelDeleteEntry"); xpc_dictionary_set_int64(m, "kCallRecordId", 1);
    r = ask(0, m); CHECK("deleted", xpc_dictionary_get_int64(r, "kCallModelDeleteEntry") == 1); xpc_release(r);
    m = request("kCallModelDeleteEntry"); xpc_dictionary_set_int64(m, "kCallRecordId", 1);
    r = ask(0, m); CHECK("gone already", !xpc_dictionary_get_value(r, "kCallModelDeleteEntry")); xpc_release(r);
    settle();
    IS("four left", CALLS, "4");
    CHECK("told once", count(0, 85) == 1 && count(1, 85) == 1);
    m = request("kCallModelDeleteWithTypes"); xpc_dictionary_set_int64(m, "kCallTypes", 12); tell(0, m);
    m = request("kCallModelDeleteWithTypes"); xpc_dictionary_set_int64(m, "kCallTypes", 0); tell(0, m);
    m = request("kCallModelDeleteWithTypes"); tell(0, m); settle();
    IS("other kinds: nothing", CALLS, "4");
    m = request("kCallModelDeleteWithTypes"); xpc_dictionary_set_int64(m, "kCallTypes", 7);
    xpc_dictionary_set_double(m, "kDate", (double)now - 50 - 978307200.0); tell(0, m); settle();
    IS("older ones", CALLS, "3");
    m = request("kCallModelDeleteWithTypes"); xpc_dictionary_set_int64(m, "kCallTypes", -1);
    xpc_dictionary_set_double(m, "kDate", (double)time(0) + 0.5 - 978307200.0); tell(1, m); settle();
    IS("clear", CALLS, "0");
    IS("times stay", TIMERS, "180,120,120,180,60");
    tell(0, request("kCallStoreResetCallTimers")); settle();
    IS("times reset", TIMERS, "0,0,0,180,0");
    IS("when", "SELECT COUNT(*) FROM _SqliteDatabaseProperties WHERE key = 'timer_last_reset' AND abs(value - (strftime('%s','now') - 978307200)) < 3", "1");

    /* bytes: since the phone's start, after a look, after more, after a restart, with smaller counters, after a reset */
    g_kernel[0] = (struct traffic){ 5000000000ull, 7960464 }; g_kernel[1] = (struct traffic){ 18354, 18914 };
#define NOW(p, id, in_, out_) do { m = request("kPacketStatisticsByID"); xpc_dictionary_set_int64(m, "kPacketContextIdentifer", id); r = ask(p, m); \
        int64_t i_ = xpc_dictionary_get_int64(r, "kPacketDataDownlinkBytes"), o_ = xpc_dictionary_get_int64(r, "kPacketDataUplinkBytes"); \
        if (i_ != (in_) || o_ != (out_)) printf("       got %lld/%lld\n", i_, o_); CHECK("bytes now", i_ == (in_) && o_ == (out_)); xpc_release(r); } while (0)
#define LOOK() dispatch_sync((dispatch_queue_t)g_list, ^{ save_traffic_regularly(0); })
#define DATA(id) "SELECT printf('%.2f %.2f %.2f %.2f %.2f %.2f', bytes_rcvd, bytes_sent, bytes_last_rcvd, bytes_last_sent, bytes_lifetime_rcvd, bytes_lifetime_sent) FROM data WHERE pdp_ip = " #id
    NOW(0, 0, 5000000000ll, 7960464); NOW(1, 1, 18354, 18914); NOW(0, 4, 0, 0);
    IS("nothing saved by asking", DATA(0), "0.00 0.00 0.00 0.00 0.00 0.00");
    LOOK(); NOW(0, 0, 0, 0);
    IS("since the start", DATA(0), "4882812.50 7773.89 4882812.50 7773.89 4882812.50 7773.89");
    IS("other connection", DATA(1), "17.92 18.47 17.92 18.47 17.92 18.47");
    g_kernel[0].in += 2048; g_kernel[0].out += 1024; NOW(0, 0, 2048, 1024);
    LOOK(); LOOK(); NOW(0, 0, 0, 0);
    IS("more", DATA(0), "4882814.50 7774.89 2.00 1.00 4882814.50 7774.89");
    g_start = "99999999-2222-3333-4444-555555555555"; g_kernel[0] = (struct traffic){ 5000000000ull + 9000, 9000000 }; g_kernel[1] = (struct traffic){ 0, 0 };
    NOW(0, 0, 5000009000ll, 9000000);
    g_kernel[0] = (struct traffic){ 3072, 1024 }; NOW(0, 0, 3072, 1024); LOOK();
    IS("after a restart of the phone", DATA(0), "4882817.50 7775.89 3.00 1.00 4882817.50 7775.89");
    g_kernel[0] = (struct traffic){ 1024, 512 }; NOW(0, 0, 1024, 512); LOOK();
    IS("counters began again", DATA(0), "4882818.50 7776.39 1.00 0.50 4882818.50 7776.39");
    g_kernel[0].in += 1024; tell(0, request("kCallStoreResetDataCounters")); settle(); NOW(0, 0, 0, 0);
    IS("reset", DATA(0), "0.00 0.00 0.00 0.00 4882819.50 7776.39");
    IS("when", "SELECT COUNT(*) FROM _SqliteDatabaseProperties WHERE key = 'data_last_reset' AND abs(value - (strftime('%s','now') - 978307200)) < 3", "1");
    g_kernel[0].in += 512; g_kernel_fails = 1;
    m = request("kPacketStatisticsByID"); xpc_dictionary_set_int64(m, "kPacketContextIdentifer", 0); r = ask(0, m);
    CHECK("no counters, no answer", !xpc_dictionary_get_value(r, "kPacketDataUplinkBytes") && !xpc_dictionary_get_string(r, "from")); xpc_release(r);
    LOOK(); g_kernel_fails = 0; NOW(0, 0, 512, 0);
    m = request("kPacketStatisticsByID"); xpc_dictionary_set_int64(m, "kPacketContextIdentifer", 7); r = ask(0, m);
    CHECK("unknown connection goes to CommCenter", xpc_dictionary_get_string(r, "from")); xpc_release(r);
    m = request("kPacketStatisticsByID"); xpc_dictionary_set_int64(m, "kPacketContextIdentifer", 0); r = ask(2, m);
    CHECK("no permission", xpc_dictionary_get_string(r, "from")); xpc_release(r);
    IS("one note", "SELECT COUNT(*) FROM _SqliteDatabaseProperties WHERE key LIKE 'skeuse%'", "1");

    /* 105 calls, two programs each */
    forget();
    for (int i = 0; i < 105; i++) {
        char n[20];
        snprintf(n, sizeof n, "+1555%04d", i);
        struct call x = { new_id(), n, "", i & 1 ? 0x80000000 : 0x000a0000, now - 1000 + i, 1, 310 };
        call_event(&x, 5);
    }
    settle();
    IS("the newest 100 stay", "SELECT COUNT(*), min(address), max(address) FROM call", "100|+15550005|+15550104");
    CHECK("each was told", count(0, 84) == 105 && count(1, 84) == 105);

    /* another program holds the file for a second: the call isn't held up, the row still comes */
    sqlite3 *lock = 0;
    sqlite3_open(g_db, &lock);
    sqlite3_exec(lock, "BEGIN EXCLUSIVE", 0, 0, 0);
    struct call b = { new_id(), "+15550200", "", 0x000a0000, now, 3, 310 };
    double t = call_event(&b, 5);
    CHECK("a call never waits", t < 0.05);
    usleep(1000000);
    sqlite3_exec(lock, "COMMIT", 0, 0, 0); sqlite3_close(lock);
    settle();
    IS("saved afterwards", "SELECT address FROM call ORDER BY ROWID DESC", "+15550200");

    /* a program goes away */
    forget();
    xpc_connection_cancel(g_program[1]); g_program[1] = 0; usleep(200000);
    int here = 0;
    for (int i = 0; i < 96; i++) here += g_programs[i] != 0;
    CHECK("two programs left", here == 2);
    tell(0, request("kCallHistorySetAllCallsRead")); settle();
    CHECK("the others are told", count(0, 85) == 1 && count(2, 85) == 1);

    /* no file: no list, everything else goes on */
    forget();
    strcat(g_db, ".gone");
    struct call z = { new_id(), "+15550300", "", 0x000a0000, now, 3, 310 };
    call_event(&z, 5);
    m = request("kCallModelDeleteEntry"); xpc_dictionary_set_int64(m, "kCallRecordId", 5);
    r = ask(0, m); CHECK("still answers", xpc_get_type(r) == &_xpc_type_dictionary && !xpc_dictionary_get_value(r, "kCallModelDeleteEntry")); xpc_release(r);
    settle();
    CHECK("the end is still reported", count(0, 1) == 1 && !count(0, 84) && access(g_db, F_OK));

    printf("%s: %d checks, %d wrong\n", g_bad ? "FAILED" : "ok", g_checks, g_bad);
    return g_bad != 0;
}
