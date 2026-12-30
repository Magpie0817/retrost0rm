/* The rules of skeuse_pairing.c, with stand-ins for the phone and for the person in front of it. A second takes 20 ms here.
 * And whether the calls where it steps in are where they should be in the given lockdownd.
 * xcrun clang tools/pairing/test_pairing.c -framework CoreFoundation -o /tmp/test_pairing && /tmp/test_pairing LOCKDOWND */
#include <CoreFoundation/CFNotificationCenter.h>
#include <CoreFoundation/CFNumber.h>
#include <CoreFoundation/CFPropertyList.h>
#include <fcntl.h>
#include <pthread.h>
#include <stdio.h>
#include <sys/time.h>
#include <unistd.h>

enum { SECOND = 20000 };  /* in microseconds */
static const char *setup_file = "/nowhere";
static double now_is = 1000;
static int test_open(const char *path, int flags) { (void)path; return open(setup_file, flags); }
static CFAbsoluteTime test_now(void) { return now_is; }
static int test_wait(pthread_cond_t *condition, pthread_mutex_t *mutex, const struct timespec *end) {
    struct timeval now;
    gettimeofday(&now, NULL);
    long long nanoseconds = now.tv_usec * 1000LL + (end->tv_sec - now.tv_sec) * SECOND * 1000LL;
    struct timespec soon = {now.tv_sec + nanoseconds / 1000000000, nanoseconds % 1000000000};
    return pthread_cond_timedwait(condition, mutex, &soon);
}
#define CFUserNotificationCreate box_create
#define CFUserNotificationReceiveResponse box_receive
#define CFUserNotificationCancel box_cancel
#define CFAbsoluteTimeGetCurrent test_now
#define pthread_cond_timedwait test_wait
#define open test_open
#include "skeuse_pairing.c"
#undef open

enum { NOBODY = -1, GONE = 3 };
static int chip, unlocked_once, failed;
static volatile int button, after, boxes, cancelled, seconds;
int MKBGetDeviceLockState(CFDictionaryRef options) { (void)options; return 0; }
int MKBDeviceUnlockedSinceBoot(void) { return unlocked_once; }
int skeuse_sep_lock_state(void) { return chip; }
Box box_create(CFAllocatorRef allocator, CFTimeInterval timeout, CFOptionFlags flags, SInt32 *error, CFDictionaryRef texts) {
    (void)allocator, (void)timeout, (void)flags, (void)error;
    boxes++;
    seconds = 0;
    return (Box)CFRetain(texts);
}
SInt32 box_receive(Box box, CFTimeInterval timeout, CFOptionFlags *answer) {
    (void)box, (void)timeout;
    usleep(SECOND);
    if (button == NOBODY || ++seconds < after) return -1;
    *answer = (CFOptionFlags)button;
    return 0;
}
SInt32 box_cancel(Box box) { (void)box; cancelled++; return 0; }

static void check(int line, const char *wanted) {
    CFStringRef reason = pairing_refused();
    char text[64] = "paired";
    if (reason) CFStringGetCString(reason, text, sizeof text, kCFStringEncodingUTF8);
    if (strcmp(text, wanted)) failed++, printf("line %d: %s instead of %s\n", line, text, wanted);
}
static void check_count(int line, int count, int wanted) {
    if (count != wanted) failed++, printf("line %d: %d instead of %d\n", line, count, wanted);
}
#define ASK(wanted) check(__LINE__, wanted)
#define COUNT(count, wanted) check_count(__LINE__, count, wanted)
static void until(const volatile int *count, int wanted) {
    for (int i = 0; i < 5000 && *count != wanted; i++) usleep(1000);
}
static void person(int state, int presses, int second) {  /* a computer is plugged in anew */
    cable(false);
    usleep(4 * SECOND);
    cable(true);
    chip = state, button = presses, after = second, boxes = cancelled = 0;
}
static void *one_of_many(void *paired) {
    if (!pairing_refused()) __sync_fetch_and_add((int *)paired, 1);
    return NULL;
}
static const char *write_setup(const char *text) {
    static char path[] = "/tmp/pairing.XXXXXX";
    static int file = -1;
    if (file < 0) file = mkstemp(path);
    if (ftruncate(file, 0) || pwrite(file, text, strlen(text), 0) != (ssize_t)strlen(text)) failed++;
    return path;
}

int main(int count, char **argument) {
    int lockdownd = count == 2 ? open(argument[1], O_RDONLY) : -1;
    for (int i = 0; i < CALLS; i++) {
        uint8_t code[sizeof CALL[i].code] = {0};
        pread(lockdownd, code, sizeof code, CALL[i].address - 0x1000);
        if (memcmp(code, CALL[i].code, sizeof code))
            return printf("%s has something else at %#x\n", count == 2 ? argument[1] : "no lockdownd", CALL[i].address), 1;
    }

    static const int closed[] = {1, 2, 4, -1};
    for (int i = 0; i < 4; i++) {
        person(closed[i], TRUST, 1);
        ASK("PasswordProtected");
        COUNT(boxes, 0);
    }

    person(UNLOCKED, TRUST, 2);
    ASK("paired");
    ASK("paired");
    COUNT(boxes, 1);
    now_is += TRUST_LASTS;
    ASK("paired");
    COUNT(boxes, 2);
    now_is -= 5;  /* somebody set the clock */
    ASK("paired");
    COUNT(boxes, 3);
    cable(false);
    button = DONT_TRUST;
    ASK("UserDeniedPairing");
    COUNT(boxes, 4);

    person(NO_PASSCODE, DONT_TRUST, 2);
    ASK("UserDeniedPairing");
    button = TRUST;
    ASK("UserDeniedPairing");
    COUNT(boxes, 1);
    now_is += REFUSAL_LASTS;
    ASK("paired");
    COUNT(boxes, 2);

    /* nobody is there */
    person(UNLOCKED, NOBODY, 0);
    ASK("PairingDialogResponsePending");
    ASK("PairingDialogResponsePending");
    COUNT(boxes, 1);
    button = TRUST, after = 1;
    ASK("paired");
    COUNT(boxes, 1);
    person(UNLOCKED, NOBODY, 0);
    ASK("PairingDialogResponsePending");
    until(&cancelled, 1);
    COUNT(cancelled, 1);
    usleep(4 * SECOND);
    button = DONT_TRUST, after = 1;
    ASK("UserDeniedPairing");
    COUNT(boxes, 2);

    /* the box goes away by itself, for example because the phone is locked */
    person(UNLOCKED, GONE, 2);
    ASK("UserDeniedPairing");
    button = TRUST;
    ASK("paired");
    COUNT(boxes, 2);

    /* the cable is pulled while the question is there: it goes away, and "Trust" doesn't count any more */
    int paired = 0;
    pthread_t thread[8];
    for (int late = 0; late < 2; late++) {
        person(UNLOCKED, NOBODY, 0);
        pthread_create(thread, NULL, one_of_many, &paired);
        until(&boxes, 1);
        cable(false);
        if (late) button = TRUST, after = 1;
        else until(&cancelled, 1);
        if (!late) COUNT(cancelled, 1);
        pthread_join(*thread, NULL);
        usleep(4 * SECOND);
        COUNT(paired, 0);
        COUNT(verdict == NONE, 1);
    }

    /* many requests at once */
    person(UNLOCKED, NOBODY, 0);
    for (int i = 0; i < 8; i++) pthread_create(thread + i, NULL, one_of_many, &paired);
    until(&waiting, MOST_WAITING);
    COUNT(waiting, MOST_WAITING);
    button = TRUST, after = 1;
    for (int i = 0; i < 8; i++) pthread_join(thread[i], NULL);
    COUNT(paired, MOST_WAITING);
    COUNT(boxes, 1);

    /* the first setup */
    setup_file = write_setup("<plist version=\"1.0\"><dict><key>SetupDone</key><false/></dict></plist>");
    person(NO_PASSCODE, DONT_TRUST, 1);
    ASK("paired");
    COUNT(boxes, 0);
    chip = UNLOCKED;
    ASK("UserDeniedPairing");
    static const char *const done[] = {"<plist version=\"1.0\"><dict><key>SetupDone</key><true/></dict></plist>",
                                       "<plist version=\"1.0\"><dict/></plist>", "<plist version=\"1.0\"><array/></plist>", "?", ""};
    for (int i = 0; i < 5; i++) {
        write_setup(done[i]);
        person(NO_PASSCODE, DONT_TRUST, 1);
        ASK("UserDeniedPairing");
        COUNT(boxes, 1);
    }
    unlink(setup_file);

    /* services for a computer that is paired already */
    static const struct { int chip, unlocked_once, refused; } services[] = {
        {0, 1, 0}, {3, 0, 0}, {1, 1, 0}, {2, 1, 0}, {1, 0, 1}, {-1, 0, 1}, {-1, -8, 0}};
    for (int i = 0; i < 7; i++) {
        chip = services[i].chip, unlocked_once = services[i].unlocked_once;
        COUNT(service_refused() != NULL, services[i].refused);
    }

    if (failed) return printf("%d checks of the pairing question failed\n", failed), 1;
    return puts("The pairing question works as planned."), 0;
}
