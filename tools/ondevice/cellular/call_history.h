/* The list of calls ("Recents") and the data counters (Settings > General > Usage): part of cc10_shim.c, under the
 * same license.
 *
 * iOS 6's CommCenter also kept this list: it wrote every finished call into call_history.db, told its programs the new
 * row, and changed rows for them (delete, mark as read). The programs themselves only read the file. In iOS 10 that's
 * the job of CallKit's daemon, which iOS 6 doesn't have, so calls left no trace. This writes the same rows, sends the
 * same notifications and answers the same requests as iOS 6 did. The counters of cellular data are in the same file.
 *
 * A call never waits for any of this: it runs on its own queue. Without SQLite or the file there's just no list. */
#include <time.h>
#include <net/if.h>
#include <net/if_dl.h>
#include <net/route.h>
#include <sys/socket.h>
#include <sys/sysctl.h>

#ifndef CALL_DB
#define CALL_DB "/private/var/wireless/Library/CallHistory/call_history.db"
#endif
#define CALLS_KEPT 100
#define TO_2001 978307200.0      /* seconds from 1970 to 2001, where CFAbsoluteTime starts */

typedef void (^event_handler)(xpc_t event);
extern const struct xpc_type _xpc_type_array;
extern const struct xpc_type _xpc_type_error;
extern xpc_t xpc_retain(xpc_t o);
extern xpc_t xpc_dictionary_create(const char *const *keys, xpc_t const *values, size_t n);
extern xpc_t xpc_dictionary_create_reply(xpc_t m);
extern xpc_t xpc_dictionary_get_remote_connection(xpc_t m);
extern const void *xpc_dictionary_get_data(xpc_t d, const char *k, size_t *n);
extern double xpc_dictionary_get_double(xpc_t d, const char *k);
extern uint64_t xpc_dictionary_get_uint64(xpc_t d, const char *k);
extern size_t xpc_array_get_count(xpc_t a);
extern int64_t xpc_array_get_int64(xpc_t a, size_t i);
extern const char *xpc_array_get_string(xpc_t a, size_t i);
extern xpc_t xpc_connection_copy_entitlement_value(xpc_t c, const char *name);
extern void xpc_connection_set_event_handler(xpc_t c, event_handler h);
extern dispatch_queue_t dispatch_queue_create(const char *label, void *attr);
extern void dispatch_async_f(dispatch_queue_t q, void *context, void (*f)(void *));
extern void dispatch_after_f(uint64_t when, dispatch_queue_t q, void *context, void (*f)(void *));
extern uint64_t dispatch_time(uint64_t when, int64_t ns);

static dispatch_queue_t g_list;  /* set when the list can be kept */

/* --- the file --- */
static struct {
    int (*open)(const char *, void **, int, const char *);
    int (*close)(void *);
    int (*wait)(void *, int);
    int (*prepare)(void *, const char *, int, void **, const char **);
    int (*set_int)(void *, int, int64_t);
    int (*set_double)(void *, int, double);
    int (*set_text)(void *, int, const char *, int, void (*)(void *));
    int (*step)(void *);
    int64_t (*get_int)(void *, int);
    const unsigned char *(*get_text)(void *, int);
    int (*finalize)(void *);
    int (*changes)(void *);
    int64_t (*last_row)(void *);
} sq;

static void *db_open(void) {
    void *db = 0;
    int e = sq.open(CALL_DB, &db, 2 /* read and write, don't create */, 0);
    if (!e) { sq.wait(db, 3000); return db; }
    outf("LIST can't open the file: %d\n", e);
    if (db) sq.close(db);
    return 0;
}

/* One statement; types: i int64_t, d double, s text. 1: it gave a row (first column in num or text), 0: done, -1: failed. */
#define TEXT_ROOM 320
static int db_run(void *db, int64_t *num_out, char *text_out, const char *statement, const char *types, ...) {
    void *st = 0;
    va_list ap;
    int e = sq.prepare(db, statement, -1, &st, 0);
    va_start(ap, types);
    for (int i = 0; !e && types[i]; i++) {
        if (types[i] == 'i')      e = sq.set_int(st, i + 1, va_arg(ap, int64_t));
        else if (types[i] == 'd') e = sq.set_double(st, i + 1, va_arg(ap, double));
        else                      e = sq.set_text(st, i + 1, va_arg(ap, const char *), -1, (void (*)(void *))-1 /* copy it */);
    }
    va_end(ap);
    if (!e) e = sq.step(st);
    if (e == 100 && num_out) *num_out = sq.get_int(st, 0);
    if (e == 100 && text_out) {
        const char *s = (const char *)sq.get_text(st, 0);
        snprintf(text_out, TEXT_ROOM, "%s", s ? s : "");
    }
    if (st) sq.finalize(st);
    if (e == 100 || e == 101) return e == 100;
    outf("LIST \"%.24s...\" failed: %d\n", statement, e);
    return -1;
}

/* --- when a call was first heard of --- */
static struct { uint8_t id[16]; time_t at; } g_first[8];
static unsigned g_first_n;

static time_t uptime(void) {
    struct timespec t;
    return clock_gettime(CLOCK_MONOTONIC, &t) ? 0 : t.tv_sec;
}
static void call_seen(const uint8_t *id) {
    int known = 0;
    pthread_mutex_lock(&g_calls_lock);
    for (unsigned i = 0; i < 8 && !known; i++) known = g_first[i].at && !memcmp(g_first[i].id, id, 16);
    if (!known) {
        memcpy(g_first[g_first_n % 8].id, id, 16);
        g_first[g_first_n++ % 8].at = uptime();
    }
    pthread_mutex_unlock(&g_calls_lock);
}
static int64_t seconds_since_seen(const uint8_t *id) {
    int64_t s = -1;
    pthread_mutex_lock(&g_calls_lock);
    for (unsigned i = 0; i < 8; i++)
        if (g_first[i].at && !memcmp(g_first[i].id, id, 16)) s = uptime() - g_first[i].at;
    pthread_mutex_unlock(&g_calls_lock);
    return s;
}

/* --- notifications --- */
static xpc_t new_event(int event, const int64_t *a, size_t n) {
    xpc_t m = xpc_dictionary_create(0, 0, 0), args = xpc_array_create(0, 0);
    for (size_t i = 0; i < n; i++) xpc_array_set_int64(args, (size_t)-1, a[i]);
    xpc_dictionary_set_bool(m, "kNotificationFlag", 1);
    xpc_dictionary_set_int64(m, "kEvent", event);
    xpc_dictionary_set_value(m, "kArgs", args);
    xpc_release(args);
    return m;
}

static xpc_t g_programs[96];     /* connections that sent a request and are still there */
static pthread_mutex_t g_programs_lock = PTHREAD_MUTEX_INITIALIZER;

static void program_here(xpc_t c, int here) {
    int at = -1, room = -1;
    pthread_mutex_lock(&g_programs_lock);
    for (int i = 0; i < 96 && at < 0; i++) {
        if (g_programs[i] == c) at = i;
        else if (!g_programs[i] && room < 0) room = i;
    }
    if (here && at < 0 && room >= 0) g_programs[room] = xpc_retain(c);
    if (!here && at >= 0) g_programs[at] = 0;
    pthread_mutex_unlock(&g_programs_lock);
    if (!here && at >= 0) xpc_release(c);
}

static void tell_list_changed(void) {
    xpc_t all[96], m = new_event(85, 0, 0);
    int n = 0;
    pthread_mutex_lock(&g_programs_lock);
    for (int i = 0; i < 96; i++) if (g_programs[i]) all[n++] = xpc_retain(g_programs[i]);
    pthread_mutex_unlock(&g_programs_lock);
    for (int i = 0; i < n; i++) { xpc_connection_send_message(all[i], m); xpc_release(all[i]); }
    xpc_release(m);
}

/* --- a call has ended --- */
struct ended { xpc_t program, event; };
static struct { uint8_t id[16]; int64_t start, duration, row; } g_rows[8];   /* the last saved calls, only used on the queue */
static unsigned g_rows_n;

/* a: start, duration, row, status word, id, as in the event. Gives the row, or 0. */
static int64_t save_call(xpc_t m, const uint8_t *id, int64_t *a) {
    uint32_t f = (uint32_t)a[3];
    int outgoing = !(f >> 31);
    const char *number = xpc_dictionary_get_string(m, "kStr1"), *name = xpc_dictionary_get_string(m, "kStr2");
    xpc_t call = sub(sub(m, "kNotificationAdditional"), "kCTCallProcessing");
    int64_t since = seconds_since_seen(id), mcc = num(call, "kMobileCountryCode"), row = 0, count = 0;
    char country[8] = "None";

    if (f & 0x24000000) return 0;                      /* activation and voicemail calls aren't listed */
    if (!mcc && call) mcc = (int64_t)xpc_dictionary_get_uint64(call, "kMobileCountryCode");
    if (mcc > 0 && mcc < 1000) snprintf(country, sizeof country, "%03d", (int)mcc);
    /* Unanswered calls have no start: iOS 10 can give the time since the phone was started as their duration. */
    if (a[1] < 0 || (since >= 0 && a[1] > since + 2)) a[1] = 0;
    if (!a[1] && since >= 0) a[0] = time(0) - since;
    if (a[0] <= 0) a[0] = time(0);

    void *db = db_open();
    if (!db) return 0;
    /* Flags: 1 outgoing, 4 number known, 8 withheld, 12 none, and why the call ended in bits 16-23. */
    int64_t flags = (f >> 14 & 0xc) | (f >> 8 & 0xff) << 16 | (uint32_t)outgoing;
    int ok = db_run(db, 0, 0, "BEGIN IMMEDIATE", "") >= 0;
    if (ok) {
        ok = db_run(db, 0, 0, "INSERT INTO call (address, date, duration, flags, id, name, country_code, network_code, read, "
                              "assisted, originalAddress) VALUES (?, ?, ?, ?, ?, ?, ?, 'None', ?, 0, '')", "siiiissi",
                    number ? number : "", a[0], a[1], flags, a[4], name ? name : "", country, (int64_t)(outgoing || a[1])) >= 0;
        if (ok) row = sq.last_row(db);
        if (ok && db_run(db, &count, 0, "SELECT COUNT(*) FROM call", "") > 0 && count > CALLS_KEPT)
            db_run(db, 0, 0, "DELETE FROM call WHERE ROWID IN (SELECT ROWID FROM call ORDER BY date ASC LIMIT ?)", "i", count - CALLS_KEPT);
        if (db_run(db, 0, 0, ok ? "COMMIT" : "ROLLBACK", "") < 0) row = 0;
    }
    sq.close(db);
    outf("LIST %s call -> row %lld\n", outgoing ? "outgoing" : a[1] ? "incoming" : "missed", (long long)row);
    return row > 0 ? row : 0;
}

static void list_ended(void *x) {
    struct ended *e = (struct ended *)x;
    xpc_t args = xpc_dictionary_get_value(e->event, "kArgs");
    size_t n = 0;
    const uint8_t *id = (const uint8_t *)xpc_dictionary_get_data(e->event, "kUuid", &n);
    int64_t a[5];
    for (size_t i = 0; i < 5; i++) a[i] = xpc_array_get_int64(args, i);
    if (id && n == 16) {
        unsigned at = 0;
        while (at < 8 && !(g_rows[at].row && !memcmp(g_rows[at].id, id, 16))) at++;
        if (at < 8) {                            /* saved when the first program was told */
            memcpy(a, &g_rows[at].start, 3 * sizeof a[0]);
        } else if ((a[2] = save_call(e->event, id, a))) {
            at = g_rows_n++ % 8;
            memcpy(g_rows[at].id, id, 16);
            memcpy(&g_rows[at].start, a, 3 * sizeof a[0]);
        }
        if (a[2]) {
            xpc_t m = new_event(84, a, 5);
            xpc_dictionary_set_data(m, "kUuid", id, 16);
            copy_str(m, "kStr1", e->event, "kStr1");
            copy_str(m, "kStr2", e->event, "kStr2");
            copy_str(m, "kLStr", e->event, "kLStr");
            xpc_connection_send_message(e->program, m);
            xpc_release(m);
        }
    }
    xpc_release(e->program);
    xpc_release(e->event);
    free(e);
}

/* After every message to a program: was it the end of a call? */
static void call_ended(xpc_t c, xpc_t m) {
    if (!g_list || !c || !m || xpc_get_type(m) != &_xpc_type_dictionary) return;
    if (xpc_dictionary_get_int64(m, "kNotificationEvent") != 1 || xpc_dictionary_get_int64(m, "kEvent") != 1) return;
    xpc_t args = xpc_dictionary_get_value(m, "kArgs");
    if (!args || xpc_get_type(args) != &_xpc_type_array || xpc_array_get_count(args) < 5) return;
    if ((xpc_array_get_int64(args, 3) & 0xf) != 4) return;
    struct ended *e = (struct ended *)malloc(sizeof *e);
    if (!e) return;
    e->program = xpc_retain(c);
    e->event = xpc_retain(m);
    dispatch_async_f(g_list, e, list_ended);
}

/* --- data counters ---
 * Settings adds up a table of all finished connections (in KB, one row per connection id) and the current connection.
 * iOS 6 wrote a row when a connection ended, iOS 10 has counters of its own. The kernel counts the bytes of each
 * interface since the phone was started. What came since the last look is added to the table every ten minutes, and what
 * came after that is given as "the current connection". What was seen last is kept in the file too, with the id of this
 * start of the phone: so nothing is counted twice, and only the last minutes before the phone is restarted can be missing.
 *
 * "Tether Data" is the connection CommCenter names for tethering, as in iOS 6. Some networks also use it for MMS and
 * voicemail, so it can be a little more than 0 without any tethering. */
#define CONNECTIONS 5            /* pdp_ip0 (internet) ... pdp_ip4 */
struct traffic { uint64_t in, out; };

static int kernel_traffic(struct traffic t[CONNECTIONS]) {
    int mib[6] = { CTL_NET, PF_ROUTE, 0, 0, NET_RT_IFLIST2, 0 };
    size_t n = 0;
    char *b = 0;
    memset(t, 0, CONNECTIONS * sizeof t[0]);
    if (sysctl(mib, 6, 0, &n, 0, 0) || !(b = (char *)malloc(n += 2048))) return 0;
    if (sysctl(mib, 6, b, &n, 0, 0)) { free(b); return 0; }
    for (size_t at = 0; at + sizeof(struct if_msghdr2) + 16 <= n; ) {
        struct if_msghdr2 h;
        struct sockaddr_dl a;
        memcpy(&h, b + at, sizeof h);
        memcpy(&a, b + at + sizeof h, 16);
        if (h.ifm_msglen < 4) break;
        int i = h.ifm_type == RTM_IFINFO2 && a.sdl_family == AF_LINK && a.sdl_nlen == 7 && !memcmp(a.sdl_data, "pdp_ip", 6) ? a.sdl_data[6] - '0' : -1;
        if (i >= 0 && i < CONNECTIONS) { t[i].in = h.ifm_data.ifi_ibytes; t[i].out = h.ifm_data.ifi_obytes; }
        at += h.ifm_msglen;
    }
    free(b);
    return 1;
}

static void this_start(char id[40]) {
    size_t n = 39;
    memset(id, 0, 40);
    if (sysctlbyname("kern.bootsessionuuid", id, &n, 0, 0) || !id[0]) strcpy(id, "-");
}

/* What came since the last look; now: the kernel's counters */
static int new_traffic(void *db, struct traffic now[CONNECTIONS], struct traffic fresh[CONNECTIONS]) {
    char seen[TEXT_ROOM] = "", id[40], *s = seen;
    if (!kernel_traffic(now)) return 0;
    memcpy(fresh, now, CONNECTIONS * sizeof now[0]);
    this_start(id);
    if (db_run(db, 0, seen, "SELECT value FROM _SqliteDatabaseProperties WHERE key = 'skeuse_data_seen'", "") < 0) return 0;
    if (strncmp(seen, id, strlen(id)) || seen[strlen(id)] != ' ') return 1;     /* the counters began at 0 */
    s += strlen(id);
    for (int i = 0; i < CONNECTIONS; i++) {
        struct traffic old = { strtoull(s, &s, 10), 0 };
        old.out = strtoull(s, &s, 10);
        if (now[i].in >= old.in && now[i].out >= old.out) { fresh[i].in -= old.in; fresh[i].out -= old.out; }
    }
    return 1;
}
static int set_seen(void *db, const struct traffic now[CONNECTIONS]) {
    char s[TEXT_ROOM];
    this_start(s);
    for (int i = 0; i < CONNECTIONS; i++) {
        size_t n = strlen(s);
        snprintf(s + n, sizeof s - n, " %llu %llu", (unsigned long long)now[i].in, (unsigned long long)now[i].out);
    }
    return db_run(db, 0, 0, "INSERT OR REPLACE INTO _SqliteDatabaseProperties (key, value) VALUES ('skeuse_data_seen', ?)", "s", s) >= 0;
}

static int save_traffic(void *db, int reset) {
    struct traffic now[CONNECTIONS], fresh[CONNECTIONS];
    int ok, any = reset;
    char when[40];
    if (!new_traffic(db, now, fresh)) return 0;
    for (int i = 0; i < CONNECTIONS; i++) any |= fresh[i].in || fresh[i].out;
    if (!any) return 1;
    ok = db_run(db, 0, 0, "BEGIN IMMEDIATE", "") >= 0;
    if (!ok) return 0;
    for (int i = 0; i < CONNECTIONS && ok; i++) {
        double in = (double)fresh[i].in / 1024, out = (double)fresh[i].out / 1024;
        if (in > 0 || out > 0)
            ok = db_run(db, 0, 0, "UPDATE data SET bytes_sent = bytes_sent + ?, bytes_last_sent = ?, bytes_lifetime_sent = bytes_lifetime_sent + ?, "
                                  "bytes_rcvd = bytes_rcvd + ?, bytes_last_rcvd = ?, bytes_lifetime_rcvd = bytes_lifetime_rcvd + ? WHERE pdp_ip = ?",
                        "ddddddi", out, out, out, in, in, in, (int64_t)i) >= 0;
    }
    if (ok && reset) {
        snprintf(when, sizeof when, "%f", (double)time(0) - TO_2001);
        ok = db_run(db, 0, 0, "UPDATE data SET bytes_sent = 0.0, bytes_last_sent = 0.0, bytes_rcvd = 0.0, bytes_last_rcvd = 0.0", "") >= 0 &&
             db_run(db, 0, 0, "UPDATE _SqliteDatabaseProperties SET value = ? WHERE key = 'data_last_reset'", "s", when) >= 0;
    }
    ok = ok && set_seen(db, now);
    return db_run(db, 0, 0, ok ? "COMMIT" : "ROLLBACK", "") >= 0 && ok;
}

static void save_traffic_regularly(void *x) {
    void *db = db_open();
    (void)x;
    if (db) { save_traffic(db, 0); sq.close(db); }
    dispatch_after_f(dispatch_time(0, 600 * 1000000000LL), g_list, 0, save_traffic_regularly);
}

/* --- requests of iOS 6's programs --- */
enum { DELETE_ROW, SET_READ, ALL_READ, DELETE_TYPES, RESET_TIMERS, RESET_DATA, DATA_NOW, PROPERTY, REQUESTS };
static int which_request(const char *rq) {
    static const char *const names[REQUESTS] = { "kCallModelDeleteEntry", "kCallHistorySetRead", "kCallHistorySetAllCallsRead",
        "kCallModelDeleteWithTypes", "kCallStoreResetCallTimers", "kCallStoreResetDataCounters", "kPacketStatisticsByID", "kCallModelGetProperty" };
    int n = 0;
    while (n < REQUESTS && strcmp(rq, names[n])) n++;
    return n;
}

static int delete_types(void *db, xpc_t m) {
    static const struct { int types; const char *are; } kinds[] = { { 3, "(flags & 48) = 0" }, { 4, "(flags & 16) != 0" }, { 8, "(flags & 32) != 0" } };
    int64_t types = xpc_dictionary_get_int64(m, "kCallTypes");
    int dated = xpc_dictionary_get_value(m, "kDate") != 0;
    char s[200];
    const char *or = "";
    int n = snprintf(s, sizeof s, "DELETE FROM call WHERE %s(", dated ? "(date < ?) AND " : "");
    for (unsigned i = 0; i < 3; i++)
        if (types & kinds[i].types) { n += snprintf(s + n, sizeof s - (size_t)n, "%s%s", or, kinds[i].are); or = " OR "; }
    if (!*or) return 0;
    snprintf(s + n, sizeof s - (size_t)n, ")");
    return (dated ? db_run(db, 0, 0, s, "d", xpc_dictionary_get_double(m, "kDate") + TO_2001) : db_run(db, 0, 0, s, "")) >= 0;
}

static void list_request(void *x) {
    xpc_t m = x, reply = xpc_dictionary_create_reply(m);
    const char *rq = xpc_dictionary_get_string(m, "kRequest");
    int64_t row = xpc_dictionary_get_int64(m, "kCallRecordId"), is_read = 0;
    int changed = 0, what = which_request(rq);
    char text[TEXT_ROOM] = "", now[40];
    void *db = db_open();
    if (db) switch (what) {
        case DELETE_ROW:
        case SET_READ:
            changed = (what == DELETE_ROW ? db_run(db, 0, 0, "DELETE FROM call WHERE ROWID = ?", "i", row)
                       : db_run(db, 0, 0, "UPDATE call SET read = ? WHERE ROWID = ?", "ii",
                                (int64_t)(xpc_dictionary_get_int64(m, "kCallRead") != 0), row)) >= 0 && sq.changes(db) > 0;
            if (changed && reply) xpc_dictionary_set_int64(reply, rq, row);
            break;
        case ALL_READ:
            changed = db_run(db, 0, 0, "UPDATE call SET read = 1", "") >= 0;
            break;
        case DELETE_TYPES:
            changed = delete_types(db, m);
            break;
        case RESET_TIMERS:
            snprintf(now, sizeof now, "%f", (double)time(0) - TO_2001);
            db_run(db, 0, 0, "UPDATE _SqliteDatabaseProperties SET value = '0' WHERE key IN "
                             "('timer_last', 'timer_outgoing', 'timer_incoming', 'timer_all')", "");
            db_run(db, 0, 0, "UPDATE _SqliteDatabaseProperties SET value = ? WHERE key = 'timer_last_reset'", "s", now);
            break;
        case RESET_DATA:
            save_traffic(db, 1);
            break;
        case DATA_NOW: {
            struct traffic t[CONNECTIONS], fresh[CONNECTIONS];
            if (!reply || !new_traffic(db, t, fresh)) break;
            row = xpc_dictionary_get_int64(m, "kPacketContextIdentifer");
            xpc_dictionary_set_int64(reply, "kPacketDataUplinkPackets", 0);
            xpc_dictionary_set_int64(reply, "kPacketDataUplinkBytes", (int64_t)fresh[row].out);
            xpc_dictionary_set_int64(reply, "kPacketDataDownlinkPackets", 0);
            xpc_dictionary_set_int64(reply, "kPacketDataDownlinkBytes", (int64_t)fresh[row].in);
            break;
        }
        case PROPERTY:
            if (!reply) break;
            if (xpc_dictionary_get_value(m, "kCallRead")) {
                db_run(db, &is_read, 0, "SELECT read FROM call WHERE ROWID = ?", "i", row);
                xpc_dictionary_set_bool(reply, "kCallRead", is_read != 0);
            } else if (db_run(db, 0, text, "SELECT originalAddress FROM call WHERE ROWID = ?", "i", row) > 0) {
                xpc_dictionary_set_string(reply, "kOriginalPhoneNumber", text);
            }
            break;
    }
    if (db) sq.close(db);
    if (reply) {
        xpc_connection_send_message(xpc_dictionary_get_remote_connection(m), reply);
        xpc_release(reply);
    }
    outf("LIST %s -> %d\n", rq, changed);
    if (changed) tell_list_changed();
    xpc_release(m);
}

/* Only programs that may use the phone, as for iOS 10's own requests. */
static int may_change_list(xpc_t c) {
    xpc_t may = c ? xpc_connection_copy_entitlement_value(c, "com.apple.CommCenter.fine-grained") : 0;
    int ok = 0;
    if (may && xpc_get_type(may) == &_xpc_type_array)
        for (size_t i = 0, n = xpc_array_get_count(may); i < n && !ok; i++) {
            const char *s = xpc_array_get_string(may, i);
            ok = s && (!strcmp(s, "spi") || !strcmp(s, "phone"));
        }
    if (may) xpc_release(may);
    return ok;
}

/* CommCenter doesn't know these requests, and only one answer to a message is possible: take them out before it. */
static int take_request(xpc_t m, const char *rq) {
    int what = which_request(rq);
    if (what == REQUESTS) return 0;
    if (what == PROPERTY && !xpc_dictionary_get_value(m, "kCallRead") && !xpc_dictionary_get_value(m, "kOriginalPhoneNumber")) return 0;
    if (what == DATA_NOW && (uint64_t)xpc_dictionary_get_int64(m, "kPacketContextIdentifer") >= CONNECTIONS) return 0;
    if (!may_change_list(xpc_dictionary_get_remote_connection(m))) return 0;
    dispatch_async_f(g_list, xpc_retain(m), list_request);
    return 1;
}

static void my_xpc_connection_set_event_handler(xpc_t c, event_handler h) {
    if (!g_list || !h) { xpc_connection_set_event_handler(c, h); return; }
    xpc_connection_set_event_handler(c, ^(xpc_t m) {
        const struct xpc_type *t = xpc_get_type(m);
        const char *rq = t == &_xpc_type_dictionary ? xpc_dictionary_get_string(m, "kRequest") : 0;
        if (rq) {
            program_here(c, 1);
            if (take_request(m, rq)) return;
        }
        h(m);
        if (t == &_xpc_type_error) program_here(c, 0);
    });
}
DYLD_INTERPOSE(my_xpc_connection_set_event_handler, xpc_connection_set_event_handler)

static void list_init(void) {
    const struct { const char *name; void *to; } need[] = {
        { "sqlite3_open_v2", &sq.open }, { "sqlite3_close", &sq.close }, { "sqlite3_busy_timeout", &sq.wait },
        { "sqlite3_prepare_v2", &sq.prepare }, { "sqlite3_bind_int64", &sq.set_int }, { "sqlite3_bind_double", &sq.set_double },
        { "sqlite3_bind_text", &sq.set_text }, { "sqlite3_step", &sq.step }, { "sqlite3_column_int64", &sq.get_int },
        { "sqlite3_column_text", &sq.get_text }, { "sqlite3_finalize", &sq.finalize }, { "sqlite3_changes", &sq.changes },
        { "sqlite3_last_insert_rowid", &sq.last_row },
    };
    int ok = 1;
    for (unsigned i = 0; i < sizeof need / sizeof need[0]; i++) {
        void *f = dlsym(RTLD_DEFAULT, need[i].name);
        memcpy(need[i].to, &f, sizeof f);
        if (!f) ok = 0;
    }
    if (ok) g_list = dispatch_queue_create("com.skeuse.call-history", 0);
    if (g_list) dispatch_after_f(dispatch_time(0, 60 * 1000000000LL), g_list, 0, save_traffic_regularly);
    outf("--- list of calls -> %d\n", g_list != 0);
}
