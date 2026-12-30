/* skeuse_poweroff [save | keep] : makes sure that nothing is lost when the iPhone goes off, and that it really switches off.
 *
 * sync() only hands the data to the storage. That keeps it in its own memory until it's told to write it down, and iOS 10's
 * file system doesn't do that by itself: after the buttons have forced the phone off, everything since the last
 * F_FULLFSYNC of some program is gone. "save" does it for both volumes, "keep" does it again and again.
 *
 * Without a word it's the program that launchd starts when iOS is being shut down (job key ShutdownMonitor) and asks to
 * end when all others have ended. If one of them doesn't end, launchd waits for it forever: the screen is dead, but the
 * phone stays on. So after LIMIT seconds this program ends what is left and switches the phone off by itself.
 * It writes down what it waited for in LOG. The log of the shutdown before is kept as LOG.old.
 */
#include <errno.h>
#include <fcntl.h>
#include <mach/mach_time.h>
#include <poll.h>
#include <pthread.h>
#include <signal.h>
#include <stdarg.h>
#include <stdio.h>
#include <string.h>
#include <sys/mount.h>
#include <sys/reboot.h>
#include <sys/time.h>
#include <unistd.h>

#ifndef LOG
#define LOG "/private/var/log/skeuse_poweroff.log"
#define LOG_OLD LOG ".old"
#endif
#ifndef LIMIT
#define LIMIT 30        /* launchd kills a program that doesn't react after 20 seconds */
#endif
#define SYNC_VOLUME 0x80044101ul        /* FSIOC_SYNC_VOLUME */
enum { QUICK = 0x400, SHORT_INFO = 13, IN_EXIT = 4, ZOMBIE = 5, MOST = 400 };

struct short_info { uint32_t pid, parent, group, status; char name[16]; uint32_t flags, ids[6], reserved; };
extern int proc_listallpids(void *, int), proc_pidinfo(int, int, uint64_t, void *, int);
extern int reboot(int), fsctl(const char *, unsigned long, void *, unsigned);
extern unsigned notify_register_file_descriptor(const char *, int *, int, int *);

static volatile sig_atomic_t others_ended;
static int out = -1;
static uint64_t begin;

/* Hundredths of a second since the start. The clock has 24 MHz, and 234 * 1024 is about a hundredth of that. */
static unsigned passed(void) { return (unsigned)((mach_absolute_time() - begin) >> 10) / 234; }

static void say(const char *format, ...) {
    char line[1600];
    unsigned time = passed();
    int n = snprintf(line, sizeof line, "%3u.%02u  ", time / 100, time % 100);
    va_list list;
    va_start(list, format);
    n += vsnprintf(line + n, sizeof line - n - 1, format, list);
    va_end(list);
    if (n > (int)sizeof line - 2) n = sizeof line - 2;
    line[n++] = '\n';
    if (write(out, line, n) != n) return;
    fcntl(out, F_FULLFSYNC);        /* the phone may be forced off at any moment */
}

static void ended(int number) { (void)number; others_ended = 1; }

/* Everything that still runs besides the kernel, launchd and this program. */
static int left(struct short_info *list) {
    int pids[MOST], n = proc_listallpids(pids, sizeof pids), count = 0;
    for (int i = 0; i < n && i < MOST; i++) {
        if (pids[i] <= 1 || pids[i] == getpid()) continue;
        struct short_info *p = &list[count];
        if (proc_pidinfo(pids[i], SHORT_INFO, 1, p, sizeof *p) != sizeof *p) continue;
        p->name[15] = 0;
        count++;
    }
    return count;
}

static void names(const struct short_info *list, int count, char *text, int size) {
    int n = 0;
    text[0] = 0;
    for (int i = 0; i < count && n < size - 48; i++)
        n += snprintf(text + n, size - n, " %s[%u]%s", list[i].name, list[i].pid,
                      list[i].status == ZOMBIE ? "(ended)" : list[i].flags & IN_EXIT ? "(ending)" : "");
}

static int save(void) {
    static const char *const volumes[] = {"/", "/private/var"};
    int error = 0;
    for (int i = 0; i < 2; i++) {
        uint32_t wait = 2;
        if (fsctl(volumes[i], SYNC_VOLUME, &wait, 0)) sync();       /* unlike this one, sync() doesn't wait for the storage */
        int volume = open(volumes[i], O_RDONLY);
        if (volume < 0 || fcntl(volume, F_FULLFSYNC)) error = errno;
        if (volume >= 0) close(volume);
    }
    return error;
}

/* Every half minute while the iPhone is awake, and when the screen goes on or off: it may sleep before the half minute is over. */
static int keep(void) {
    struct pollfd screen = {-1, POLLIN, 0};
    int token, change;
    if (notify_register_file_descriptor("com.apple.iokit.hid.displayStatus", &screen.fd, 0, &token)) screen.fd = -1;
    for (;;) {
        if (poll(&screen, 1, 30000) > 0 && read(screen.fd, &change, sizeof change) <= 0) screen.fd = -1;
        save();
    }
}

static void *unmount_data(void *done) {
    int error = unmount("/private/var", MNT_FORCE) ? errno : 0;
    *(volatile int *)done = 1 + error;
    return NULL;
}

int main(int count_of_words, char **words) {
    static struct short_info list[MOST];
    static char text[1400], before[1400];
    if (count_of_words > 1) return !strcmp(words[1], "save") ? save() : !strcmp(words[1], "keep") ? keep() : 2;
    begin = mach_absolute_time();
    signal(SIGTERM, ended);
    signal(SIGHUP, SIG_IGN);
    rename(LOG, LOG_OLD);
    out = open(LOG, O_WRONLY | O_CREAT | O_TRUNC, 0644);
    struct timeval now = {0, 0};
    gettimeofday(&now, NULL);
    say("shutdown begun at %ld", (long)now.tv_sec);
    int error = save();
    say("everything saved (%d)", error);
    int count;
    while ((count = left(list)), !others_ended && passed() < LIMIT * 100) {
        names(list, count, text, sizeof text);
        if (strcmp(text, before)) say("%d left:%s", count, text);
        strcpy(before, text);
        usleep(200000);
    }
    names(list, count, text, sizeof text);
    say(others_ended ? "launchd is done, %d left:%s" : "launchd still waits, ending %d by force:%s", count, text);
    if (others_ended) return 0;     /* launchd switches the phone off now */

    for (int i = 0; i < count; i++) kill(list[i].pid, SIGKILL);
    usleep(1500000);
    count = left(list);
    names(list, count, text, sizeof text);
    say("%d left after that:%s", count, text);
    error = save();
    say("saved again (%d), switching off", error);
    static volatile int done;
    pthread_t thread;
    if (!pthread_create(&thread, NULL, unmount_data, (void *)&done))
        for (int i = 0; i < 40 && !done; i++) usleep(200000);
    reboot(RB_HALT | QUICK | RB_NOSYNC);        /* skips the steps that the kernel could hang in as well */
    return 1;
}
