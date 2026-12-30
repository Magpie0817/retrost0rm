/* Asks on the iPhone before a computer may pair with it, as newer versions of iOS do.
 *
 * On iOS 6 every computer that is plugged in while the phone is unlocked pairs without a question. From then on it gets the
 * backup, the photos and more, also later and while the phone is locked. This library is loaded into lockdownd, the service
 * that computers talk to over the cable. Until somebody taps "Trust" on the phone, lockdownd doesn't find the new
 * computer's record in its request. A computer that is already paired uses its old record and never comes here.
 *
 * lockdownd refuses to pair while the phone is locked, but our kernel answers iOS 6's question for that with "unlocked", always.
 * So the library asks the Secure Enclave itself.
 */
#include <CoreFoundation/CFNotificationCenter.h>
#include <CoreFoundation/CFNumber.h>
#include <CoreFoundation/CFPropertyList.h>
#include <fcntl.h>
#include <mach-o/dyld.h>
#include <pthread.h>
#include <stdbool.h>
#include <stdlib.h>
#include <string.h>
#include <sys/time.h>
#include <unistd.h>

typedef struct __CFUserNotification *Box;                /* its header says that iOS doesn't have it */
extern Box CFUserNotificationCreate(CFAllocatorRef, CFTimeInterval, CFOptionFlags, SInt32 *error, CFDictionaryRef);
extern SInt32 CFUserNotificationReceiveResponse(Box, CFTimeInterval, CFOptionFlags *answer);
extern SInt32 CFUserNotificationCancel(Box);
extern int MKBGetDeviceLockState(CFDictionaryRef), MKBDeviceUnlockedSinceBoot(void);
extern int skeuse_sep_lock_state(void);

enum { UNLOCKED = 0, NO_PASSCODE = 3 };                 /* the Secure Enclave's answers */
enum { PLAIN = 3, DONT_TRUST = 0, TRUST = 1 };          /* a box without a symbol, and its two buttons */
/* In seconds. A Mac waits 20 for the answer to its request, usbmuxd 30. */
enum { REQUEST_WAITS = 15, QUESTION_STAYS = 120, TRUST_LASTS = 600, REFUSAL_LASTS = 600 };
enum { MOST_WAITING = 4 };                              /* requests at a time, so that a computer can't keep all threads busy */

static pthread_mutex_t lock = PTHREAD_MUTEX_INITIALIZER;
static pthread_cond_t changed = PTHREAD_COND_INITIALIZER;
static enum { NONE, ASKING, TRUSTED, REFUSED } verdict; /* about the computer at the cable */
static CFAbsoluteTime since;
static volatile uintptr_t question;                     /* the number of the last one; it also moves on when the cable is pulled */
static int waiting;

static bool locked(void) {
    int state = skeuse_sep_lock_state();
    return state != UNLOCKED && state != NO_PASSCODE;   /* also if there's no answer */
}

/* Apple doesn't ask during the first setup either: a computer that sets up the phone or restores it has to pair then, and
 * there's nothing to protect yet. */
static bool first_setup(void) {
    uint8_t bytes[8192];
    int file = open("/private/var/mobile/Library/Preferences/com.apple.purplebuddy.plist", O_RDONLY);
    ssize_t size = file < 0 ? 0 : read(file, bytes, sizeof bytes);
    if (file >= 0) close(file);
    CFDataRef data = size > 0 ? CFDataCreate(NULL, bytes, size) : NULL;
    CFDictionaryRef setup = data ? CFPropertyListCreateWithData(NULL, data, kCFPropertyListImmutable, NULL, NULL) : NULL;
    bool first = setup && CFGetTypeID(setup) == CFDictionaryGetTypeID() &&
                 CFDictionaryGetValue(setup, CFSTR("SetupDone")) == kCFBooleanFalse;
    if (setup) CFRelease(setup);
    if (data) CFRelease(data);
    return first && skeuse_sep_lock_state() == NO_PASSCODE;
}

static Box show(void) {
    /* SpringBoard looks the texts up in the phone's language. tools/hardware.py takes them from iOS 10. */
    const void *names[] = {CFSTR("AlertHeader"), CFSTR("AlertMessage"), CFSTR("DefaultButtonTitle"), CFSTR("AlternateButtonTitle"),
                           CFSTR("LocalizationPath"), CFSTR("DismissOnLock"), CFSTR("SBUserNotificationAllowInSetup")};
    const void *values[] = {CFSTR("Trust This Computer?"),
                            CFSTR("Your settings and data will be accessible from this computer when connected."),
                            CFSTR("Don’t Trust"), CFSTR("Trust"), CFSTR("/System/Library/Lockdown/Localization.bundle"),
                            kCFBooleanTrue, kCFBooleanTrue};
    CFDictionaryRef texts = CFDictionaryCreate(NULL, names, values, sizeof names / sizeof *names, &kCFTypeDictionaryKeyCallBacks,
                                               &kCFTypeDictionaryValueCallBacks);
    SInt32 error;
    Box box = CFUserNotificationCreate(NULL, 0, PLAIN, &error, texts);
    CFRelease(texts);
    return box;
}

static void *ask(void *mine) {
    Box box = show();
    CFOptionFlags answer = DONT_TRUST;
    bool answered = false;
    for (int second = 0; box && !answered && second < QUESTION_STAYS && question == (uintptr_t)mine; second++)
        answered = !CFUserNotificationReceiveResponse(box, 1, &answer);
    if (box && !answered) CFUserNotificationCancel(box);
    if (box) CFRelease(box);
    pthread_mutex_lock(&lock);
    if (question == (uintptr_t)mine) {
        verdict = answered && answer == TRUST ? TRUSTED : answered && answer == DONT_TRUST ? REFUSED : NONE;
        since = CFAbsoluteTimeGetCurrent();
        pthread_cond_broadcast(&changed);
    }
    pthread_mutex_unlock(&lock);
    return NULL;
}

/* NULL if the computer may pair, otherwise lockdownd's word for the reason. Not inlined, because get_value is called all the
 * time and would take its memory each time. */
__attribute__((noinline)) static CFStringRef pairing_refused(void) {
    if (locked()) return CFSTR("PasswordProtected");
    if (first_setup()) return NULL;
    pthread_mutex_lock(&lock);
    CFTimeInterval age = CFAbsoluteTimeGetCurrent() - since;
    if ((verdict == TRUSTED && !(age >= 0 && age < TRUST_LASTS)) || (verdict == REFUSED && !(age >= 0 && age < REFUSAL_LASTS)))
        verdict = NONE;
    if (verdict == NONE) {
        pthread_t thread;
        question++;
        if (!pthread_create(&thread, NULL, ask, (void *)question)) {
            pthread_detach(thread);
            verdict = ASKING;
        }
    }
    uintptr_t mine = question;
    if (verdict == ASKING && waiting < MOST_WAITING) {
        struct timeval now;
        gettimeofday(&now, NULL);
        struct timespec end = {now.tv_sec + REQUEST_WAITS, now.tv_usec * 1000};
        waiting++;
        while (verdict == ASKING && question == mine && !pthread_cond_timedwait(&changed, &lock, &end)) {}
        waiting--;
    }
    CFStringRef reason = question != mine || verdict == NONE || verdict == REFUSED ? CFSTR("UserDeniedPairing") :
                         verdict == ASKING ? CFSTR("PairingDialogResponsePending") : NULL;
    pthread_mutex_unlock(&lock);
    return locked() ? CFSTR("PasswordProtected") : reason;
}

/* As in iOS 10: after a start, no computer gets anything before the passcode was entered once. */
static CFStringRef service_refused(void) {
    return locked() && !MKBDeviceUnlockedSinceBoot() ? CFSTR("PasswordProtected") : NULL;
}

static void cable(bool plugged_in) {
    pthread_mutex_lock(&lock);
    if (!plugged_in || verdict != ASKING) {
        question++;
        verdict = NONE;
        pthread_cond_broadcast(&changed);
    }
    pthread_mutex_unlock(&lock);
}

/* The calls in iOS 6.1.4's lockdownd where this steps in. */
enum { PAIR_RECORD, PAIR_ERROR, SERVICE, SERVICE_ERROR, CALLS };
static const struct { uint32_t address; uint8_t code[4]; } CALL[CALLS] = {
    [PAIR_RECORD] = {0x15e82, {0x65, 0xf0, 0xe8, 0xed}},    /* "Pair": CFDictionaryGetValue(request, "PairRecord") */
    [PAIR_ERROR] = {0x15fce, {0x65, 0xf0, 0x46, 0xed}},     /* CFDictionarySetValue(answer, "Error", "MissingPairRecord") */
    [SERVICE] = {0x16634, {0x65, 0xf0, 0x0e, 0xea}},        /* "StartService": CFDictionaryGetValue(request, "Service") */
    [SERVICE_ERROR] = {0x172e2, {0x64, 0xf0, 0xbc, 0xeb}},  /* CFDictionarySetValue(answer, "Error", "MissingService") */
};
static enum { OTHER_PROGRAM, LOCKDOWND, UNKNOWN_LOCKDOWND } program;
static uintptr_t slide;
static pthread_key_t refusal;                           /* on its way from the first call to the second */

__attribute__((constructor)) static void start(void) {
    if (strcmp(getprogname(), "lockdownd")) return;
    program = LOCKDOWND;
    slide = (uintptr_t)_dyld_get_image_vmaddr_slide(0);
    for (int i = 0; i < CALLS; i++)
        if (memcmp((const void *)(slide + CALL[i].address), CALL[i].code, sizeof CALL[i].code)) program = UNKNOWN_LOCKDOWND;
    if (pthread_key_create(&refusal, NULL)) program = UNKNOWN_LOCKDOWND;
}

static bool called_from(int call, const void *back) {
    return program == LOCKDOWND && (uintptr_t)back == slide + CALL[call].address + 5;  /* behind the call, + 1 for Thumb */
}

static int lock_state(CFDictionaryRef options) {
    return program == OTHER_PROGRAM ? MKBGetDeviceLockState(options) : program == UNKNOWN_LOCKDOWND || locked();
}

static const void *get_value(CFDictionaryRef dictionary, const void *key) {
    const void *back = __builtin_return_address(0), *value = CFDictionaryGetValue(dictionary, key);
    CFStringRef reason = !value ? NULL : called_from(PAIR_RECORD, back) ? pairing_refused() :
                         called_from(SERVICE, back) ? service_refused() : NULL;
    if (!reason) return value;
    pthread_setspecific(refusal, reason);
    return NULL;
}

static void set_value(CFMutableDictionaryRef dictionary, const void *key, const void *value) {
    const void *back = __builtin_return_address(0);
    if (called_from(PAIR_ERROR, back) || called_from(SERVICE_ERROR, back)) {
        const void *reason = pthread_getspecific(refusal);
        if (reason) value = reason;
        pthread_setspecific(refusal, NULL);
    }
    CFDictionarySetValue(dictionary, key, value);
}

static void post(CFNotificationCenterRef center, CFStringRef name, const void *object, CFDictionaryRef info, Boolean at_once) {
    if (CFEqual(name, CFSTR("com.apple.mobile.lockdown.host_attached"))) cable(true);
    if (CFEqual(name, CFSTR("com.apple.mobile.lockdown.host_detached"))) cable(false);
    CFNotificationCenterPostNotification(center, name, object, info, at_once);
}

__attribute__((used, section("__DATA,__interpose"))) static const struct { const void *new, *old; } REPLACED[] = {
    {(const void *)lock_state, (const void *)MKBGetDeviceLockState},
    {(const void *)get_value, (const void *)CFDictionaryGetValue},
    {(const void *)set_value, (const void *)CFDictionarySetValue},
    {(const void *)post, (const void *)CFNotificationCenterPostNotification},
};
