/*
 * Skeuse - iOS 6.1.4 on iPhone SE (1st gen, A9).
 * Copyright (C) 2026  KiwiOnGit
 *
 * This program is free software: you can redistribute it and/or modify
 * it under the terms of the GNU General Public License as published by
 * the Free Software Foundation, either version 2 of the License, or
 * (at your option) any later version.
 */

/* skeuse_xpc6launch <prog> [args]: run an iOS 10 arm64 daemon under iOS 6 launchd.
 * iOS 10 libxpc talks launchd v2 (XPC-pipe dictionaries to the bootstrap port); iOS 6 launchd only
 * speaks vproc MIG. The child gets a proxy bootstrap port (inherited across fork/exec); this parent
 * serves it with native iOS 6 bootstrap calls. */
#include <stdint.h>
#include <string.h>
#include <errno.h>
#include <pthread.h>
#include <stdio.h>
#include <stdarg.h>
#include <fcntl.h>
#include <sys/file.h>
#include <sys/stat.h>
#include <unistd.h>
#include <mach/mach.h>
#include <signal.h>

extern mach_port_t bootstrap_port;
extern kern_return_t task_set_special_port(task_t, int, mach_port_t);
extern pid_t fork(void);
extern pid_t waitpid(pid_t, int *, int);
extern int execv(const char *, char *const[]);
extern kern_return_t bootstrap_look_up(mach_port_t, const char *, mach_port_t *);
extern kern_return_t bootstrap_check_in(mach_port_t, const char *, mach_port_t *);
extern kern_return_t mach_vm_read_overwrite(task_t, uint64_t, uint64_t, uint64_t, uint64_t *);

#define LOG "/private/var/tmp/xpc6launch.log"
static mach_port_t g_proxy;
static int g_log = -1;

/* These programs run as root, mobile and _wireless, and they share the log. Everybody may write to its folder, so only a
 * plain file of that name counts: no link to some other file, which would get our lines. */
static void open_log(void) {
    struct stat s;
    g_log = open(LOG, O_WRONLY | O_CREAT | O_APPEND | O_NOFOLLOW | O_NONBLOCK, 0666);
    if (g_log < 0) return;
    if (fstat(g_log, &s) || !S_ISREG(s.st_mode) || s.st_nlink != 1) {
        close(g_log);
        g_log = -1;
        return;
    }
    fchmod(g_log, 0666);
}

static void xpc6_log(const char *fmt, ...) {
    char b[1024];
    va_list ap;
    va_start(ap, fmt);
    int n = vsnprintf(b, sizeof b, fmt, ap);
    va_end(ap);
    if (n <= 0 || g_log < 0) return;
    if (lseek(g_log, 0, SEEK_END) > 1 << 20) ftruncate(g_log, 0);   /* this program may run for months */
    (void)write(g_log, b, (size_t)n < sizeof b ? (size_t)n : sizeof b - 1);
}

static uint32_t u32(const uint8_t *p) { uint32_t v; memcpy(&v, p, 4); return v; }
static uint64_t u64(const uint8_t *p) { uint64_t v; memcpy(&v, p, 8); return v; }

#define XPC_MAGIC 0x58504321u  /* "!CPX" */

static const char *tname(uint32_t t) {
    static const char *n[] = { "?", "null", "bool", "int64", "uint64", "double", "pointer", "date", "data", "string",
                               "uuid", "fd", "shmem", "send", "array", "dict", "error", "connection", "endpoint",
                               "serializer", "pipe", "recv", "bundle", "service", "service_instance", "activity" };
    uint32_t i = t >> 12;
    return i < sizeof n / sizeof n[0] ? n[i] : "??";
}

/* Returns bytes consumed, 0 on error. */
static size_t dump_obj(const uint8_t *p, const uint8_t *end, int depth, const char *key) {
    if (p + 4 > end) return 0;
    uint32_t t = u32(p);
    const uint8_t *q = p + 4;
    char pre[64];
    memset(pre, ' ', sizeof pre);
    pre[depth * 2 < 60 ? depth * 2 : 60] = 0;
    switch (t) {
    case 0x1000: xpc6_log("X %s%s = null\n", pre, key); return 4;
    case 0x2000: xpc6_log("X %s%s = bool %u\n", pre, key, u32(q)); return 8;
    case 0x3000: xpc6_log("X %s%s = int64 %lld\n", pre, key, (int64_t)u64(q)); return 12;
    case 0x4000: xpc6_log("X %s%s = uint64 %llu (0x%llx)\n", pre, key, u64(q), u64(q)); return 12;
    case 0x9000: {
        uint32_t len = u32(q);
        xpc6_log("X %s%s = \"%.*s\"\n", pre, key, (int)len, (const char *)(q + 4));
        return 8 + ((len + 3) & ~3u);
    }
    case 0x8000: {
        uint32_t len = u32(q);
        xpc6_log("X %s%s = data[%u]\n", pre, key, len);
        return 8 + ((len + 3) & ~3u);
    }
    case 0xa000: xpc6_log("X %s%s = uuid\n", pre, key); return 20;
    case 0xd000: case 0x15000: case 0x12000: case 0xb000:
        xpc6_log("X %s%s = %s (descriptor)\n", pre, key, tname(t)); return 4;
    case 0xe000: case 0xf000: {
        uint32_t len = u32(q), cnt = u32(q + 4);
        xpc6_log("X %s%s = %s{%u}\n", pre, key, tname(t), cnt);
        const uint8_t *r = q + 8, *e = q + 4 + len;
        if (e > end) e = end;
        for (uint32_t i = 0; i < cnt && r < e; i++) {
            const char *k = "[]";
            if (t == 0xf000) { k = (const char *)r; r += (strnlen(k, (size_t)(e - r)) + 4) & ~3u; }
            size_t n = dump_obj(r, e, depth + 1, k);
            if (!n) return 0;
            r += n;
        }
        return 8 + len;
    }
    default:
        xpc6_log("X %s%s = type 0x%x (stop)\n", pre, key, t);
        return 0;
    }
}

/* Size of a serialized object, 0 on error. */
static size_t obj_size(const uint8_t *p, const uint8_t *end) {
    if (p + 4 > end) return 0;
    switch (u32(p)) {
    case 0x1000: case 0xd000: case 0x15000: case 0x12000: case 0xb000: return 4;
    case 0x2000: return 8;
    case 0x3000: case 0x4000: case 0x5000: case 0x6000: case 0x7000: return 12;
    case 0xa000: return 20;
    case 0x8000: case 0x9000: return p + 8 <= end ? 8 + ((u32(p + 4) + 3) & ~3u) : 0;
    case 0xe000: case 0xf000: return p + 8 <= end ? 8 + u32(p + 4) : 0;
    default: return 0;
    }
}

/* Value of key in the root dict at d (pointing at its type word), or NULL. */
static const uint8_t *dict_get(const uint8_t *d, const uint8_t *end, const char *key) {
    if (d + 12 > end || u32(d) != 0xf000) return 0;
    uint32_t cnt = u32(d + 8);
    const uint8_t *r = d + 12;
    for (uint32_t i = 0; i < cnt && r < end; i++) {
        const char *k = (const char *)r;
        size_t kl = strnlen(k, (size_t)(end - r));
        r += (kl + 4) & ~3u;
        if (!strcmp(k, key)) return r;
        size_t n = obj_size(r, end);
        if (!n) return 0;
        r += n;
    }
    return 0;
}

static uint64_t get_u64(const uint8_t *d, const uint8_t *end, const char *key) {
    const uint8_t *v = dict_get(d, end, key);
    return v && v + 12 <= end && (u32(v) == 0x4000 || u32(v) == 0x3000) ? u64(v + 4) : (uint64_t)-1;
}

static const char *get_str(const uint8_t *d, const uint8_t *end, const char *key) {
    const uint8_t *v = dict_get(d, end, key);
    return v && v + 8 <= end && u32(v) == 0x9000 ? (const char *)(v + 8) : 0;
}

/* Reply {"error": err[, "port": right]} where right is a send (MOVE_SEND) or receive (MOVE_RECEIVE) right. */
static void reply(mach_port_t rp, int64_t err, mach_port_t port, int recv) {
    struct __attribute__((packed, aligned(4))) {
        mach_msg_header_t h;
        mach_msg_body_t b;
        mach_msg_port_descriptor_t pd;
        uint8_t x[64];
    } m;
    memset(&m, 0, sizeof m);
    uint8_t *x = port ? m.x : (uint8_t *)&m.b;
    size_t n = 0;
#define W32(v) do { uint32_t _v = (v); memcpy(x + n, &_v, 4); n += 4; } while (0)
    W32(XPC_MAGIC); W32(5);
    W32(0xf000);
    size_t lenpos = n; W32(0);
    W32(port ? 2 : 1);
    memcpy(x + n, "error\0\0", 8); n += 8;
    W32(0x3000); memcpy(x + n, &err, 8); n += 8;
    if (port) { memcpy(x + n, "port\0\0\0", 8); n += 8; W32(recv ? 0x15000 : 0xd000); }
    uint32_t dl = (uint32_t)(n - lenpos - 4);
    memcpy(x + lenpos, &dl, 4);
#undef W32
    m.h.msgh_bits = MACH_MSGH_BITS(MACH_MSG_TYPE_MOVE_SEND_ONCE, 0) | (port ? MACH_MSGH_BITS_COMPLEX : 0);
    m.h.msgh_remote_port = rp;
    m.h.msgh_id = 0x20000000;
    if (port) {
        m.b.msgh_descriptor_count = 1;
        m.pd.name = port;
        m.pd.disposition = recv ? MACH_MSG_TYPE_MOVE_RECEIVE : MACH_MSG_TYPE_MOVE_SEND;
        m.pd.type = MACH_MSG_PORT_DESCRIPTOR;
        m.h.msgh_size = (mach_msg_size_t)(sizeof m.h + sizeof m.b + sizeof m.pd + n);
    } else {
        m.h.msgh_size = (mach_msg_size_t)(sizeof m.h + n);
    }
    kern_return_t kr = mach_msg(&m.h, MACH_SEND_MSG, m.h.msgh_size, 0, 0, MACH_MSG_TIMEOUT_NONE, 0);
    if (kr) xpc6_log("B reply send kr=0x%x\n", kr);
}

static int g_trace;

/* Missing services: some clients (IDS) retry a failed lookup in a tight loop. After a few failures
 * the answer for that name is delayed (50 ms for CommCenter, 2 s otherwise), from a helper thread, so they back off. */
#define MAXMISS 64
static struct { char name[96]; unsigned n; } g_miss[MAXMISS];
static unsigned miss_count(const char *name) {
    for (int i = 0; i < MAXMISS; i++) {
        if (!g_miss[i].name[0]) { strncpy(g_miss[i].name, name, sizeof g_miss[i].name - 1); return ++g_miss[i].n; }
        if (!strcmp(g_miss[i].name, name)) return ++g_miss[i].n;
    }
    return 0;
}
static int is_cellular, is_commcenter;  /* started as skeuse_cc_launch */
static int is_signin;                   /* started as skeuse_signin_launch, see tools/signin */

/* iOS 10 servers that run beside an iOS 6 one of the same name (different protocol): iOS 10 children
 * look up / check in the Skeuse name instead. */
static const char *remap(const char *n) {
    static const char *map[][2] = {
        { "com.apple.securityd", "com.skeuse.securityd10" },
        { "com.apple.fairplayd", "com.skeuse.fairplayd10" },
        { "com.apple.fairplayd.versioned", "com.skeuse.fairplayd10.versioned" },
        { "com.apple.unfreed", "com.skeuse.fairplayd10.unfreed" },
        /* The others only exist in a build with cellular. */
        { "com.apple.networkd_privileged", "com.skeuse.networkd_privileged10" },
        /* iOS 6's locationd gets refused there, and CommCenter crashes on that each time. */
        { "com.apple.commcenter.atcs.xpc", "com.skeuse.commcenter.atcs10" },
    };
    static const char *signin[][2] = {
        /* This one has a folder of its own. The one above would open iOS 6's keychain, and iOS 6 can't read it any more then. */
        { "com.apple.securityd", "com.skeuse.signin.securityd10" },
        /* iOS 6's service for accounts speaks another protocol. Nobody answers here, and the sign-in goes on without it. */
        { "com.apple.accountsd.accountmanager", "com.skeuse.signin.accountsd10" },
    };
    for (unsigned i = 0; n && is_signin && i < sizeof signin / sizeof signin[0]; i++)
        if (!strcmp(n, signin[i][0])) return signin[i][1];
    for (unsigned i = 0; n && i < (is_cellular ? sizeof map / sizeof map[0] : 4); i++)
        if (!strcmp(n, map[i][0])) return map[i][1];
    return n;
}

/* HideUntilCheckIn protects SpringBoard from synchronous calls to an
 * unready server. CommCenter also connects to itself during startup.
 * Allow its check-in to pass through the proxy while the lookup waits.
 * Bound the wait since early callers can precede initialization itself. */
static void *self_lookup(void *arg) {
    mach_port_t port = 0;
    for (int i = 0; i < 20; i++) {
        usleep(10000);
        if (!bootstrap_look_up(bootstrap_port, "com.apple.commcenter.xpc", &port)) {
            xpc6_log("B self ready after %d ticks\n", i + 1);
            reply((mach_port_t)(uintptr_t)arg, 0, port, 0);
            return 0;
        }
    }
    xpc6_log("B self unavailable\n");
    reply((mach_port_t)(uintptr_t)arg, 3, 0, 0);
    return 0;
}

static void *late_reply(void *rp) {
    if (is_commcenter) usleep(50000);
    else sleep(2);
    reply((mach_port_t)(uintptr_t)rp, 3, 0, 0);
    return 0;
}

static void *proxy_thread(void *arg) {
    (void)arg;
    uint8_t buf[16384];
    for (;;) {
        mach_msg_header_t *h = (mach_msg_header_t *)buf;
        memset(buf, 0, 64);
        /* Without MACH_RCV_LARGE the kernel throws away what doesn't fit. With it, the message would stay first in line for ever. */
        kern_return_t kr = mach_msg(h, MACH_RCV_MSG, 0, sizeof buf - 8, g_proxy, MACH_MSG_TIMEOUT_NONE, MACH_PORT_NULL);
        if (kr) { xpc6_log("B rcv kr=0x%x\n", kr); continue; }
        const uint8_t *p = buf + sizeof(mach_msg_header_t);
        if (h->msgh_bits & MACH_MSGH_BITS_COMPLEX) {
            uint32_t nd = u32(p);
            p += 4;
            for (uint32_t i = 0; i < nd; i++) p += (p[11] == MACH_MSG_PORT_DESCRIPTOR) ? 12 : 16;
        }
        const uint8_t *end = buf + h->msgh_size;
        buf[h->msgh_size] = 0;
        if (h->msgh_id != 0x10000000 || p + 8 > end || u32(p) != XPC_MAGIC) {
            xpc6_log("B non-xpc msg id=0x%x size=%u (dropped)\n", h->msgh_id, h->msgh_size);
            mach_msg_destroy(h);
            continue;
        }
        const uint8_t *d = p + 8;
        if (g_trace) dump_obj(d, end, 1, "root");
        uint64_t sub = get_u64(d, end, "subsystem"), rt = get_u64(d, end, "routine");
        const char *name = remap(get_str(d, end, "name"));
        mach_port_t rp = h->msgh_remote_port;
        h->msgh_remote_port = 0;  /* consumed by reply() */
        mach_port_t port = 0;
        if (name && ((sub == 5 && rt == 207) || (sub == 3 && rt == 0x324))) {
            kr = bootstrap_look_up(bootstrap_port, name, &port);
            unsigned miss = kr ? miss_count(name) : 0;
            if (miss <= 8 || miss % 1000 == 0) xpc6_log("B look_up %s -> %d%s\n", name, kr, miss > 8 ? " (delayed)" : "");
            pthread_t lt;
            if (is_commcenter && kr == 1102 /* BOOTSTRAP_UNKNOWN_SERVICE */ &&
                !strcmp(name, "com.apple.commcenter.xpc") &&
                !pthread_create(&lt, 0, self_lookup, (void *)(uintptr_t)rp)) pthread_detach(lt);
            else if (miss > 8 && pthread_create(&lt, 0, late_reply, (void *)(uintptr_t)rp) == 0) pthread_detach(lt);
            else reply(rp, kr ? 3 /* ESRCH */ : 0, kr ? 0 : port, 0);
        } else if (name && ((sub == 5 && (rt == 205 || rt == 206)) || (sub == 3 && rt == 0x325))) {
            kr = bootstrap_check_in(bootstrap_port, name, &port);
            xpc6_log("B check_in %s -> %d\n", name, kr);
            reply(rp, kr ? 3 : 0, kr ? 0 : port, 1);
        } else {
            xpc6_log("B unhandled subsystem=%lld routine=%lld name=%s -> ENOTSUP\n", (long long)sub, (long long)rt, name ? name : "-");
            if (!g_trace) dump_obj(d, end, 1, "root");
            reply(rp, 45 /* ENOTSUP */, 0, 0);
        }
        mach_msg_destroy(h);
    }
    return 0;
}

/* iOS 6's crash reporter can't read a 64-bit program. It crashes itself, launchd starts it again after 10 seconds, and
 * only after the second time does the program end that crashed: 11 seconds without a modem, for example. So the kernel
 * reports the crash of the child here, this program notes the place, and the child ends at once. */
static mach_port_t g_crash;

static int read64(task_t task, uint64_t from, void *to, size_t size) {
    uint64_t got = 0;
    return !mach_vm_read_overwrite(task, from, size, (uintptr_t)to, &got) && got == size;
}

/* A code address as "library+offset". dyld keeps the list of what it has loaded: address, path, date. */
static void name_place(task_t task, const char *what, uint64_t place) {
    static struct { uint64_t base, path, date; } images[1024];
    static uint32_t count;
    static int known;
    if (!known) {
        struct { uint64_t address, size; int32_t format; } where;   /* struct task_dyld_info */
        mach_msg_type_number_t words = sizeof where / 4;
        struct { uint32_t version, count; uint64_t list; } all;     /* the start of struct dyld_all_image_infos */
        known = 1;
        if (!task_info(task, 17 /* TASK_DYLD_INFO */, (task_info_t)&where, &words) && read64(task, where.address, &all, sizeof all)) {
            count = all.count < 1024 ? all.count : 1024;
            if (!read64(task, all.list, images, count * sizeof images[0])) count = 0;
        }
    }
    uint32_t best = count;
    for (uint32_t i = 0; i < count; i++)
        if (images[i].base <= place && (best == count || images[i].base > images[best].base)) best = i;
    char path[256] = "?";
    uint64_t base = best < count ? images[best].base : 0;
    for (size_t n = sizeof path; best < count && n >= 32 && !read64(task, images[best].path, path, n); n /= 2) {}
    path[sizeof path - 1] = 0;
    const char *name = strrchr(path, '/');
    xpc6_log("C %s 0x%llx %s+0x%llx\n", what, place, name ? name + 1 : path, place - base);
}

static void *crash_thread(void *arg) {
    (void)arg;
    for (;;) {
#pragma pack(push, 4)
        struct {
            mach_msg_header_t h;
            mach_msg_body_t body;
            mach_msg_port_descriptor_t thread, task;
            NDR_record_t ndr;
            int32_t type;
            uint32_t codes;
            int64_t code[2];
            uint8_t rest[128];
        } m;
        struct { mach_msg_header_t h; NDR_record_t ndr; kern_return_t result; } answer;
#pragma pack(pop)
        memset(&m, 0, sizeof m);
        if (mach_msg(&m.h, MACH_RCV_MSG, 0, sizeof m, g_crash, MACH_MSG_TIMEOUT_NONE, MACH_PORT_NULL)) continue;
        if (m.h.msgh_id == 2405 /* mach_exception_raise */ && m.h.msgh_bits & MACH_MSGH_BITS_COMPLEX && m.body.msgh_descriptor_count == 2) {
            struct { uint64_t x[29], fp, lr, sp, pc; uint32_t flags, more; } cpu;
            mach_msg_type_number_t words = sizeof cpu / 4;
            uint64_t frame[2];
            xpc6_log("C crash %d: code=0x%llx address=0x%llx\n", m.type, m.code[0], m.code[1]);
            memset(&cpu, 0, sizeof cpu);
            if (!thread_get_state(m.thread.name, 6 /* ARM_THREAD_STATE64 */, (thread_state_t)&cpu, &words)) {
                name_place(m.task.name, "at", cpu.pc);
                name_place(m.task.name, "lr", cpu.lr);
                for (int i = 0; i < 16 && read64(m.task.name, cpu.fp, frame, sizeof frame) && frame[0] > cpu.fp; i++) {
                    name_place(m.task.name, "<-", frame[1]);
                    cpu.fp = frame[0];
                }
            }
        }
        memset(&answer, 0, sizeof answer);
        answer.h.msgh_bits = MACH_MSGH_BITS(MACH_MSGH_BITS_REMOTE(m.h.msgh_bits), 0);
        answer.h.msgh_size = sizeof answer;
        answer.h.msgh_remote_port = m.h.msgh_remote_port;
        answer.h.msgh_id = m.h.msgh_id + 100;
        answer.ndr = NDR_record;
        answer.result = KERN_SUCCESS;
        m.h.msgh_remote_port = 0;
        if (mach_msg(&answer.h, MACH_SEND_MSG, sizeof answer, 0, 0, MACH_MSG_TIMEOUT_NONE, 0)) xpc6_log("C no answer sent\n");
        mach_msg_destroy(&m.h);
    }
    return 0;
}

static pid_t g_child;
/* launchd stops the job: stop the child too. After 20 seconds launchd would only end this program, and the child would
 * keep its service. When iOS is shut down, launchd waits for that for ever and the iPhone doesn't switch off. */
static void fwd(int sig) {
    if (g_child <= 0) return;
    kill(g_child, sig == SIGALRM ? SIGKILL : sig);
    if (sig == SIGTERM) alarm(is_commcenter ? 15 : 3);
}

/* A sign-in needs iOS 10's services for a minute. Ten minutes after the last one they end, and launchd starts them again
 * for the next. While somebody signs in, the library in tools/signin has this file locked. */
static void *end_unused(void *arg) {
    (void)arg;
    for (int minutes = 0; minutes < 10; minutes++) {
        sleep(60);
        int file = open("/private/var/mobile/Library/Caches/com.skeuse.signin.lock", O_RDONLY | O_NOFOLLOW);
        if (file < 0) continue;
        if (flock(file, LOCK_SH | LOCK_NB)) minutes = -1;
        close(file);
    }
    xpc6_log("B unused, ends\n");
    fwd(SIGTERM);
    return 0;
}

int main(int argc, char **argv) {
    /* per-daemon containers of iOS 10 children (container10_shim, fairplay10_shim); children run as mobile/root */
    mkdir("/private/var/skeuse", 0755);
    mkdir("/private/var/skeuse/containers", 0777);
    chmod("/private/var/skeuse/containers", 0777);
    if (argc < 2) return 64;
    is_cellular = !strcmp(argv[0], "/usr/libexec/skeuse_cc_launch");
    is_commcenter = is_cellular && !strcmp(argv[1], "/usr/libexec/skeuse_commcenter10");
    is_signin = !strcmp(argv[0], "skeuse_signin_launch");
    open_log();
    if (g_log >= 0 && lseek(g_log, 0, SEEK_END) > 256 * 1024 && !rename(LOG, LOG ".old")) {
        close(g_log);
        open_log();
    }
    g_trace = access("/private/var/tmp/xpc6_trace", F_OK) == 0;
    if (mach_port_allocate(mach_task_self(), MACH_PORT_RIGHT_RECEIVE, &g_proxy)) return 70;
    mach_port_insert_right(mach_task_self(), g_proxy, g_proxy, MACH_MSG_TYPE_MAKE_SEND);
    mach_port_t real = bootstrap_port;
    task_set_special_port(mach_task_self(), TASK_BOOTSTRAP_PORT, g_proxy);
    /* The child keeps this one too, and this program gets its own back. */
    exception_mask_t crash_mask = EXC_MASK_CRASH;
    mach_port_t crash_port = 0;
    exception_behavior_t crash_behavior = 0;
    thread_state_flavor_t crash_flavor = 0;
    mach_msg_type_number_t crash_count = 1;
    if (!mach_port_allocate(mach_task_self(), MACH_PORT_RIGHT_RECEIVE, &g_crash)) {
        mach_port_insert_right(mach_task_self(), g_crash, g_crash, MACH_MSG_TYPE_MAKE_SEND);
        task_get_exception_ports(mach_task_self(), EXC_MASK_CRASH, &crash_mask, &crash_count, &crash_port, &crash_behavior, &crash_flavor);
        task_set_exception_ports(mach_task_self(), EXC_MASK_CRASH, g_crash, (exception_behavior_t)(EXCEPTION_DEFAULT | MACH_EXCEPTION_CODES), 0);
    }
    pid_t pid = fork();
    if (pid == 0) {
        execv(argv[1], argv + 1);
        _exit(127);
    }
    if (pid < 0) return 71;   /* no memory or no room for another program: launchd tries again */
    g_child = pid;
    signal(SIGTERM, fwd);
    signal(SIGALRM, fwd);
    signal(SIGINT, fwd);
    signal(SIGHUP, fwd);
    task_set_special_port(mach_task_self(), TASK_BOOTSTRAP_PORT, real);
    if (g_crash) task_set_exception_ports(mach_task_self(), EXC_MASK_CRASH, crash_port, crash_port ? crash_behavior : EXCEPTION_DEFAULT, crash_flavor);
    xpc6_log("B launched %s pid=%d proxy=0x%x real=0x%x\n", argv[1], pid, g_proxy, real);
    pthread_t th;
    pthread_create(&th, 0, proxy_thread, 0);
    if (g_crash) pthread_create(&th, 0, crash_thread, 0);
    if (is_signin) pthread_create(&th, 0, end_unused, 0);
    int st = 0;
    while (waitpid(pid, &st, 0) < 0 && errno == EINTR) {}
    xpc6_log("B child %d exited: status=0x%x (signal %d)\n", pid, st, st & 0x7f);
    return (st & 0x7f) ? 128 + (st & 0x7f) : (st >> 8) & 0xff;
}
