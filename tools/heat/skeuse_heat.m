// What iOS 10's heat service finds in iOS 6 instead of its own libraries.
//
// The service (ThermalMonitor) watches the iPhone 7's sensors. When the phone gets warm, it dims the screen, charges more
// slowly and slows the chip down, and with a cold battery, above all a nearly empty one, it keeps the chip from drawing more
// than the battery can give. iOS 6's own service knows neither these sensors nor these parts. This library passes on what
// iOS 6 has, answers for what iOS 6 doesn't know, and looks after the service:
// - No limit stays behind. All are taken back before the service starts and whenever it ends.
// - The service never goes on with numbers that aren't true. It starts once all sensors that it needs answer. If one of them
//   falls silent, or if the service hangs, it ends. launchd starts it again.
// - What isn't known here isn't made up. The modem's temperature, for example, has no answer.
#include <dispatch/dispatch.h>
#include <dlfcn.h>
#include <mach/mach_time.h>
#include <notify.h>
#include <objc/NSObject.h>
#include <pthread.h>
#include <signal.h>
#include <stdarg.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <sys/time.h>
#include <time.h>
#include <unistd.h>

typedef const void *CFTypeRef;
extern CFTypeRef CFArrayCreateMutableCopy(CFTypeRef, long, CFTypeRef), CFArrayGetValueAtIndex(CFTypeRef, long), CFDictionaryGetValue(CFTypeRef, CFTypeRef),
    CFNumberCreate(CFTypeRef, long, const void *), CFRetain(CFTypeRef), CFStringCreateWithCString(CFTypeRef, const char *, uint32_t);
extern void CFArrayAppendValue(CFTypeRef, CFTypeRef), CFRelease(CFTypeRef);
extern long CFArrayGetCount(CFTypeRef);
extern unsigned long CFBooleanGetTypeID(void), CFGetTypeID(CFTypeRef), CFNumberGetTypeID(void), CFStringGetTypeID(void);
extern unsigned char CFBooleanGetValue(CFTypeRef), CFNumberGetValue(CFTypeRef, long, void *), CFStringGetCString(CFTypeRef, char *, long, uint32_t);
#define TEXT(name) CFStringCreateWithCString(NULL, name, 0x08000100)
enum { INT = 3 };  // kCFNumberSInt32Type
enum { TEMPERATURE = 15, DEGREES = 15 << 16 };  // kIOHIDEventTypeTemperature and its value

#ifndef TEST
#define LOG "/private/var/log/skeuse_heat.log"
#define quit _exit
#define rest sleep
static void *real(const char *library, const char *name) {
    void *handle = dlopen(library, RTLD_LAZY);
    return handle ? dlsym(handle, name) : NULL;
}

static double awake(void) {  // seconds, without the time the phone has slept
    static mach_timebase_info_data_t base;
    if (!base.denom)
        mach_timebase_info(&base);
    return (double)mach_absolute_time() * base.numer / base.denom / 1e9;
}
#endif
#define SYSTEM "/usr/lib/libSystem.B.dylib"
#define IOKIT "/System/Library/Frameworks/IOKit.framework/Versions/A/IOKit"
#define HEAT_LEVEL "com.apple.system.thermalstatus"
// iOS 6's own function, although this library has one with the same name
#define REAL(library, result, name, ...) static result (*own_##name)(__VA_ARGS__); if (!own_##name) own_##name = (result (*)(__VA_ARGS__))real(library, #name)

enum {
    SILENT_FOR = 60,   // seconds for which a silent sensor's last value still counts
    ALL_SILENT = 15,   // the same if none of them answers: the input system has ended, and all sensors with it
    HANGING = 60,      // seconds without a look at any sensor. The service looks every five.
    AGAIN = 10,        // seconds after which the screen's limit and the marks are looked after
    LOG_SIZE = 64 << 10
};

// The sensors that this phone's model of the heat is made of. The two at the microphones aren't there: they never answer in
// iOS 6, and the service only keeps statistics with them.
#define THREE(name) name "0", name "1", name "2"
#define WITH_AVERAGE_AND_HIGHEST(name) THREE(name), THREE("Avg: " name), THREE("Max: " name)
static const char *const NEEDED[] = {
    "PMU tdev1", "PMU tdev2", "PMU tdev3", "PMU tdev4", "PMU tcal", "PMU tjunc",
    WITH_AVERAGE_AND_HIGHEST("PMGR SOC Die Temp Sensor"), WITH_AVERAGE_AND_HIGHEST("ACC Temp Sensor"),
};
enum { NEEDED_COUNT = sizeof NEEDED / sizeof *NEEDED };

// What the service sets, and what each is without a limit
static const struct { const char *service, *key; int normal; } LIMITS[] = {
    {"AppleDieTempController", "LifetimeServoDieTemperatureTargetPropertyKey", 10000},
    {"AppleDieTempController", "AppleARMPerformanceControllerDVDFactor1", 65536},
    {"AppleDieTempController", "GPUPowerTarget", 100},
    {"AppleDieTempController", "CameraStrobeMaxLoad", 65536},
    {"AppleARMPMUCharger", "AppleChargeRateLimitIndex", 0},
    {"AppleD2333PMU", "ApplePreUVLOIndex", 11},
};
enum { LIMIT_COUNT = sizeof LIMITS / sizeof *LIMITS, SCREEN = LIMIT_COUNT, LEVEL, NOTED };

static double looked_at, after_at;  // when the service has last asked for a sensor's value, and when the screen's limit and the marks were last looked after
// Everything that sets something needs this lock. The one who ends the service keeps it, so nothing can be set afterwards.
static pthread_mutex_t gate = PTHREAD_MUTEX_INITIALIZER, log_lock = PTHREAD_MUTEX_INITIALIZER;

static void note(const char *format, ...) {
    char line[256];
    time_t now = time(NULL);
    struct tm parts;
    size_t used = strftime(line, sizeof line, "%Y-%m-%d %H:%M:%S ", localtime_r(&now, &parts));
    va_list rest_of;
    va_start(rest_of, format);
    vsnprintf(line + used, sizeof line - used, format, rest_of);
    va_end(rest_of);
    pthread_mutex_lock(&log_lock);
    struct stat info;
    if (!lstat(LOG, &info) && info.st_size > LOG_SIZE)
        rename(LOG, LOG ".old");
    FILE *file = fopen(LOG, "a");
    if (file) {
        fprintf(file, "%s\n", line);
        fclose(file);
    }
    pthread_mutex_unlock(&log_lock);
}

static int same(CFTypeRef text, const char *name) {
    char held[80];
    return text && CFGetTypeID(text) == CFStringGetTypeID() && CFStringGetCString(text, held, sizeof held, 0x08000100) && !strcmp(held, name);
}

static int number_in(CFTypeRef value, int *number) {
    return value && CFGetTypeID(value) == CFNumberGetTypeID() && CFNumberGetValue(value, INT, number);
}

// Writes down when a limit begins and ends. In between it says at most once a minute how much it is.
static struct { int value, known; double at; } last_note[NOTED];

static void noted(int which, const char *name, int value, int normal) {
    double now = awake();
    if (last_note[which].known ? last_note[which].value == value : value == normal)
        return;
    if (value != normal && last_note[which].known && last_note[which].value != normal && now - last_note[which].at < 60)
        return;
    last_note[which].value = value;
    last_note[which].known = 1;
    last_note[which].at = now;
    if (value == normal)
        note("%s: no limit", name);
    else
        note("%s: %d instead of %d", name, value, normal);
}

// MARK: - Taking every limit back

static int set_screen(int percent) {
    REAL(IOKIT, CFTypeRef, IOHIDEventSystemClientCreate, CFTypeRef);
    REAL(IOKIT, unsigned char, IOHIDEventSystemClientSetProperty, CFTypeRef, CFTypeRef, CFTypeRef);
    static CFTypeRef client;
    CFTypeRef key = TEXT("MaxBrightness"), value = CFNumberCreate(NULL, INT, &percent);
    int done = 0;
    for (int tries = 0; !done && tries < 2; tries++) {  // the connection is lost if that program has started again since the last time
        if (!client)
            client = own_IOHIDEventSystemClientCreate(NULL);
        done = client && own_IOHIDEventSystemClientSetProperty(client, key, value);
        if (client && !done) {
            CFRelease(client);
            client = NULL;
        }
    }
    CFRelease(key);
    CFRelease(value);
    return done;
}

// The program that looks after the screen forgets the limit when it starts again, and the service only says it once.
static int screen_limit = 100, screen_done = 1;

static int limit_screen(void) {
    screen_done = set_screen(screen_limit);
    if (screen_done)
        noted(SCREEN, "brightness limit", screen_limit, 100);
    return screen_done;
}

// The heat levels at which iOS 6 warns, ends the app in front and so on, and in the first place how hot it is now. The service only sets
// them when they change. iOS 6's own service doesn't know this phone: whenever the program that runs it (UserEventAgent) starts again,
// it puts the levels too high, and says that it's cool.
enum { NOW, WARNS = 8, MARKS = 10 };
static struct { int level, known; } marks[MARKS];

static void set_mark(int level, int which) {
    REAL(SYSTEM, void, _OSThermalNotificationSetLevelForBehavior, int, int);
    own__OSThermalNotificationSetLevelForBehavior(level, which);
}

static void set_marks_again(void) {
    REAL(SYSTEM, int, _OSThermalNotificationLevelForBehavior, int);
    REAL(SYSTEM, uint32_t, notify_post, const char *);
    int changed = 0;
    for (int i = 0; i < MARKS; i++) {
        int right = own__OSThermalNotificationLevelForBehavior(i) == marks[i].level;
        if (i == WARNS)  // with this one iOS 6 writes an 11 behind the last: all are there. Without it the level counts as unknown.
            right = right && own__OSThermalNotificationLevelForBehavior(MARKS) == 11;
        if (!marks[i].known || right)
            continue;
        set_mark(marks[i].level, i);
        changed++;
    }
    if (!changed)
        return;
    own_notify_post(HEAT_LEVEL);  // so that iOS 6 compares the level with them now
    note("%d of iOS 6's heat levels were changed, set again", changed);
}

static void look_after(void) {
    if (pthread_mutex_trylock(&gate))
        return;  // the next time, or never again because the service is ending
    if (screen_limit < 100 || !screen_done)
        limit_screen();
    set_marks_again();
    pthread_mutex_unlock(&gate);
}

static void no_limits(void) {
    REAL(IOKIT, CFTypeRef, IOServiceMatching, const char *);
    REAL(IOKIT, unsigned, IOServiceGetMatchingService, unsigned, CFTypeRef);
    REAL(IOKIT, int, IOObjectRelease, unsigned);
    REAL(IOKIT, int, IORegistryEntrySetCFProperty, unsigned, CFTypeRef, CFTypeRef);
    REAL(SYSTEM, uint32_t, notify_register_check, const char *, int *);
    REAL(SYSTEM, uint32_t, notify_set_state, int, uint64_t);
    REAL(SYSTEM, uint32_t, notify_post, const char *);
    for (int i = 0; i < LIMIT_COUNT; i++) {
        unsigned service = own_IOServiceGetMatchingService(0, own_IOServiceMatching(LIMITS[i].service));
        if (!service)
            continue;
        CFTypeRef key = TEXT(LIMITS[i].key), value = CFNumberCreate(NULL, INT, &LIMITS[i].normal);
        own_IORegistryEntrySetCFProperty(service, key, value);
        CFRelease(key);
        CFRelease(value);
        own_IOObjectRelease(service);
    }
    int token;
    if (!own_notify_register_check(HEAT_LEVEL, &token)) {
        own_notify_set_state(token, 0);
        own_notify_post(HEAT_LEVEL);
    }
    set_screen(100);  // last, because it needs an answer from another program
}

void skeuse_heat_leave(const char *reason) {
    // If the service hangs, it could have the lock for ever.
    for (int tries = 0; pthread_mutex_trylock(&gate) && tries < 200; tries++)
        usleep(10000);
    note("ends: %s", reason);
    alarm(10);
    no_limits();
    quit(0);
}

static void leave_if_it_hangs(void *unused) {
    if (awake() - looked_at > HANGING)
        skeuse_heat_leave("it hangs");
}

// MARK: - The sensors

// iOS 6 has a plug-in for the battery's sensor, but it reads a serial line that this phone doesn't have. The charger's driver
// knows the temperature, so this object stands for one more sensor.
static CFTypeRef battery;
enum { BATTERY_PLACE = 0x54473042 };  // "TG0B", where the service looks for it

static struct sensor { CFTypeRef service, last; int needed; double at; } sensors[96];
static int sensor_count;
static double any_answer;

static CFTypeRef battery_event(void) {
    REAL(IOKIT, CFTypeRef, IOServiceMatching, const char *);
    REAL(IOKIT, unsigned, IOServiceGetMatchingService, unsigned, CFTypeRef);
    REAL(IOKIT, CFTypeRef, IORegistryEntryCreateCFProperty, unsigned, CFTypeRef, CFTypeRef, unsigned);
    REAL(IOKIT, CFTypeRef, IOHIDEventCreate, CFTypeRef, unsigned, uint64_t, unsigned);
    REAL(IOKIT, void, IOHIDEventSetFloatValue, CFTypeRef, unsigned, float);
    static unsigned charger;
    if (!charger)
        charger = own_IOServiceGetMatchingService(0, own_IOServiceMatching("AppleARMPMUCharger"));
    if (!charger)
        return NULL;
    CFTypeRef key = TEXT("Temperature"), value = own_IORegistryEntryCreateCFProperty(charger, key, NULL, 0), event = NULL;
    int hundredths;
    if (number_in(value, &hundredths) && hundredths > -4000 && hundredths < 12000)
        event = own_IOHIDEventCreate(NULL, TEMPERATURE, mach_absolute_time(), 0);
    if (event)
        own_IOHIDEventSetFloatValue(event, DEGREES, hundredths / 100.0f);
    CFRelease(key);
    if (value)
        CFRelease(value);
    return event;
}

CFTypeRef IOHIDServiceClientCopyProperty(CFTypeRef service, CFTypeRef key) {
    REAL(IOKIT, CFTypeRef, IOHIDServiceClientCopyProperty, CFTypeRef, CFTypeRef);
    if (service != battery || !battery)
        return own_IOHIDServiceClientCopyProperty(service, key);
    static const struct { const char *name; int value; } about[] = {{"LocationID", BATTERY_PLACE}, {"PrimaryUsagePage", 0xFF00}, {"PrimaryUsage", 5}};
    for (int i = 0; i < 3; i++)
        if (same(key, about[i].name))
            return CFNumberCreate(NULL, INT, &about[i].value);
    return same(key, "Product") ? TEXT("gas gauge battery") : NULL;
}

CFTypeRef IOHIDEventSystemClientCopyServices(CFTypeRef client) {
    REAL(IOKIT, CFTypeRef, IOHIDEventSystemClientCopyServices, CFTypeRef);
    CFTypeRef list = own_IOHIDEventSystemClientCopyServices(client);
    if (!list)
        return NULL;
    if (!battery)
        battery = TEXT("the battery's temperature");
    CFTypeRef longer = CFArrayCreateMutableCopy(NULL, 0, list);
    CFArrayAppendValue(longer, battery);
    CFRelease(list);
    return longer;
}

CFTypeRef IOHIDServiceClientGetRegistryID(CFTypeRef service) {
    REAL(IOKIT, CFTypeRef, IOHIDServiceClientGetRegistryID, CFTypeRef);
    static CFTypeRef id_of_battery;
    static const int place = BATTERY_PLACE;
    if (service != battery || !battery)
        return own_IOHIDServiceClientGetRegistryID(service);
    if (!id_of_battery)
        id_of_battery = CFNumberCreate(NULL, INT, &place);
    return id_of_battery;
}

void IOHIDServiceClientRegisterRemovalCallback(CFTypeRef service, CFTypeRef function, CFTypeRef target, CFTypeRef context) {
    REAL(IOKIT, void, IOHIDServiceClientRegisterRemovalCallback, CFTypeRef, CFTypeRef, CFTypeRef, CFTypeRef);
    if (service != battery || !battery)
        own_IOHIDServiceClientRegisterRemovalCallback(service, function, target, context);
}

unsigned char IOHIDServiceClientSetProperty(CFTypeRef service, CFTypeRef key, CFTypeRef value) {
    REAL(IOKIT, unsigned char, IOHIDServiceClientSetProperty, CFTypeRef, CFTypeRef, CFTypeRef);
    return service == battery && battery ? 1 : own_IOHIDServiceClientSetProperty(service, key, value);
}

static int is_needed(CFTypeRef service) {
    if (service == battery)
        return 1;
    CFTypeRef key = TEXT("Product"), name = IOHIDServiceClientCopyProperty(service, key);
    int needed = 0;
    for (int i = 0; i < NEEDED_COUNT; i++)
        needed |= same(name, NEEDED[i]);
    CFRelease(key);
    if (name)
        CFRelease(name);
    return needed;
}

static CFTypeRef ask(CFTypeRef service, int64_t type, int32_t options, int64_t when) {
    REAL(IOKIT, CFTypeRef, IOHIDServiceClientCopyEvent, CFTypeRef, int64_t, int32_t, int64_t);
    if (service == battery && battery)
        return type == TEMPERATURE ? battery_event() : NULL;
    return own_IOHIDServiceClientCopyEvent(service, type, options, when);
}

// The service asks for every sensor's value here, always on the same thread.
CFTypeRef IOHIDServiceClientCopyEvent(CFTypeRef service, int64_t type, int32_t options, int64_t when) {
    CFTypeRef event = ask(service, type, options, when);
    if (type != TEMPERATURE)
        return event;
    double now = awake();
    struct sensor *sensor = NULL;
    for (int i = 0; i < sensor_count && !sensor; i++)
        if (sensors[i].service == service)
            sensor = &sensors[i];
    if (!sensor && sensor_count < 96) {
        sensor = &sensors[sensor_count++];
        *sensor = (struct sensor){.service = CFRetain(service), .needed = is_needed(service), .at = now};
    }
    looked_at = now;
    if (now - after_at >= AGAIN) {
        after_at = now;
        look_after();
    }
    if (!sensor || !sensor->needed)
        return event;
    if (event) {
        if (service != battery)  // it has another source, so it says nothing about the others
            any_answer = now;
        if (sensor->last)
            CFRelease(sensor->last);
        sensor->last = CFRetain(event);
        sensor->at = now;
        return event;
    }
    if (any_answer && now - any_answer > ALL_SILENT)
        skeuse_heat_leave("no sensor answers any more");
    if (now - sensor->at > SILENT_FOR)
        skeuse_heat_leave("a sensor doesn't answer any more");
    return sensor->last ? CFRetain(sensor->last) : NULL;
}

// Says how many of the sensors that are needed don't answer yet.
static int missing(void) {
    REAL(IOKIT, CFTypeRef, IOHIDEventSystemClientCreate, CFTypeRef);
    int found[NEEDED_COUNT] = {0}, left = NEEDED_COUNT + 1;
    CFTypeRef client = own_IOHIDEventSystemClientCreate(NULL);  // a new one each time, because the input system may have started again
    CFTypeRef list = client ? IOHIDEventSystemClientCopyServices(client) : NULL, key = TEXT("Product");
    for (long i = 0; list && i < CFArrayGetCount(list); i++) {
        CFTypeRef service = CFArrayGetValueAtIndex(list, i), name = IOHIDServiceClientCopyProperty(service, key);
        int which = 0;
        while (which < NEEDED_COUNT && !same(name, NEEDED[which]))
            which++;
        CFTypeRef event = which < NEEDED_COUNT || service == battery ? ask(service, TEMPERATURE, 0, 0) : NULL;
        if (event) {
            left -= service == battery || !found[which];
            if (service != battery)
                found[which] = 1;
            CFRelease(event);
        }
        if (name)
            CFRelease(name);
    }
    CFRelease(key);
    if (list)
        CFRelease(list);
    if (client)
        CFRelease(client);
    return left;
}

// MARK: - What the service sets

int IORegistryEntrySetCFProperty(unsigned entry, CFTypeRef key, CFTypeRef value) {
    REAL(IOKIT, int, IORegistryEntrySetCFProperty, unsigned, CFTypeRef, CFTypeRef);
    int number;
    pthread_mutex_lock(&gate);
    int result = own_IORegistryEntrySetCFProperty(entry, key, value);
    if (number_in(value, &number))
        for (int i = 0; i < LIMIT_COUNT; i++)
            if (same(key, LIMITS[i].key))
                noted(i, LIMITS[i].key, number, LIMITS[i].normal);
    pthread_mutex_unlock(&gate);
    return result;
}

static int level_token = -1;

uint32_t notify_register_check(const char *name, int *token) {
    REAL(SYSTEM, uint32_t, notify_register_check, const char *, int *);
    uint32_t result = own_notify_register_check(name, token);
    if (!result && !strcmp(name, HEAT_LEVEL))
        level_token = *token;
    return result;
}

uint32_t notify_set_state(int token, uint64_t state) {
    REAL(SYSTEM, uint32_t, notify_set_state, int, uint64_t);
    pthread_mutex_lock(&gate);
    uint32_t result = own_notify_set_state(token, state);
    if (token == level_token) {
        marks[NOW].level = (int)state;
        noted(LEVEL, "heat level", (int)state, 0);
    }
    pthread_mutex_unlock(&gate);
    return result;
}

void _OSThermalNotificationSetLevelForBehavior(int level, int which) {
    pthread_mutex_lock(&gate);
    if (which >= 0 && which < MARKS) {
        marks[which].level = level;
        marks[which].known = 1;
    }
    set_mark(level, which);
    pthread_mutex_unlock(&gate);
}

int IOPMSleepSystem(unsigned connection) {
    REAL(IOKIT, int, IOPMSleepSystem, unsigned);
    note("too hot, the phone goes to sleep");
    return own_IOPMSleepSystem(connection);
}

// iOS 6 has no such object. The screen's limit goes to the program that looks after the screen, as with iOS 6's own service.
@interface BrightnessSystemClient : NSObject @end
@implementation BrightnessSystemClient
- (BOOL)setProperty:(void *)value forKey:(void *)key {
    int percent;
    if (!same(key, "MaxBrightness") || !number_in(value, &percent) || percent < 1 || percent > 100)
        return 0;
    pthread_mutex_lock(&gate);
    screen_limit = percent;
    int done = limit_screen();
    pthread_mutex_unlock(&gate);
    return done != 0;
}
- (void *)copyPropertyForKey:(void *)key { return NULL; }
- (void)registerNotificationBlock:(void *)block forProperties:(void *)keys {}
@end

// MARK: - What iOS 6 doesn't know, or what the service doesn't need here

// The loudspeaker's and the Taptic Engine's limits
@interface AVAudioSession : NSObject @end
@implementation AVAudioSession
+ (void *)sharedInstance { return NULL; }
@end
int IOMobileFramebufferGetMainDisplay(void **display) { *display = NULL; return 0xE00002C7; }  // kIOReturnUnsupported: the screen's colors by temperature
CFTypeRef IOMobileFramebufferCopyProperty(void *display, CFTypeRef key) { return NULL; }
int IOMobileFramebufferSetParameter(void *display, int parameter, int count, const uint64_t *values) { return 0xE00002C7; }

// The service's settings files. There are none, and none are written.
CFTypeRef SCPreferencesCreate(CFTypeRef allocator, CFTypeRef name, CFTypeRef file) { return TEXT("no settings"); }
CFTypeRef SCPreferencesGetValue(CFTypeRef settings, CFTypeRef key) { return NULL; }
unsigned char SCPreferencesSetValue(CFTypeRef settings, CFTypeRef key, CFTypeRef value) { return 1; }
unsigned char SCPreferencesRemoveValue(CFTypeRef settings, CFTypeRef key) { return 1; }
unsigned char SCPreferencesCommitChanges(CFTypeRef settings) { return 1; }
unsigned char SCPreferencesSetCallback(CFTypeRef settings, void *function, void *context) { return 1; }
unsigned char SCPreferencesScheduleWithRunLoop(CFTypeRef settings, CFTypeRef loop, CFTypeRef mode) { return 1; }
void SCPreferencesSynchronize(CFTypeRef settings) {}
int SCError(void) { return 0; }
const char *SCErrorString(int error) { return "none"; }

// The modem looks after its own temperature.
typedef struct { int domain, error; } CTError;
#define NO_ANSWER ((CTError){1, 45})  // ENOTSUP
void *_CTServerConnectionCreateWithIdentifier(CFTypeRef allocator, CFTypeRef name, void *function, void *context) { return NULL; }
void _CTServerConnectionAddToRunLoop(void *connection, CFTypeRef loop, CFTypeRef mode) {}
CTError _CTServerConnectionRegisterForNotification(void *connection, CFTypeRef name) { return NO_ANSWER; }
CTError _CTServerConnectionUnregisterForNotification(void *connection, CFTypeRef name) { return NO_ANSWER; }
CTError _CTServerConnectionGetTemperature(void *connection, ...) { return NO_ANSWER; }
CTError _CTServerConnectionGetTxDutyCycle(void *connection, ...) { return NO_ANSWER; }
CTError _CTServerConnectionConfigLTECounterParams(void *connection, ...) { return NO_ANSWER; }
CTError _CTServerConnectionSetMaxTransmitPower(void *connection, ...) { return NO_ANSWER; }
CTError _CTServerConnectionConfigMaxTransmitPower(void *connection, ...) { return NO_ANSWER; }
CTError _CTServerConnectionSetMaxTemperature(void *connection, ...) { return NO_ANSWER; }
CTError _CTServerConnectionSetPeriodicTemperatureUpdate(void *connection, ...) { return NO_ANSWER; }
CFTypeRef CTRegistrationGetDataIndicator(void) { return NULL; }
#define NAMES(X) X(kCTDaemonReadyNotification) X(kCTIndicatorsRadioLTECountersBandwidth) X(kCTIndicatorsRadioLTECountersChangeNotification) \
    X(kCTIndicatorsRadioLTECountersRxSlot) X(kCTIndicatorsRadioLTECountersStatus) X(kCTIndicatorsRadioLTECountersTxPower) X(kCTIndicatorsRadioLTECountersTxSlot) \
    X(kCTMaxThroughputPercentageLTE) X(kCTMaxThroughputPercentageUTRAN3) X(kCTMaxTransmitPowerPercentage2G) X(kCTMaxTransmitPowerPercentageC2K) \
    X(kCTMaxTransmitPowerPercentageUMTS) X(kCTMaxTransmitPowerPercentageUTRAN2) X(kCTRegistrationDataIndicator4G) X(kCTRegistrationStatusChangedNotification) \
    X(kCTThermalTxBackoff) X(kCTThermalTxDutyCycle) X(AVAudioSessionMediaServicesWereResetNotification)
#define DECLARE(name) CFTypeRef name;
NAMES(DECLARE)

// Statistics and notes for Apple, and the service's own log
int GetThermalState(void) { return 0; }
void logEventForAppleCare(CFTypeRef event, ...) {}
unsigned char PLShouldLogRegisteredEvent(int client, CFTypeRef name) { return 0; }
void PLLogRegisteredEvent(int client, CFTypeRef name, CFTypeRef event, CFTypeRef filters) {}
void ADClientAddValueForScalarKey(CFTypeRef key, int64_t value) {}
void ADClientPushValueForDistributionKey(CFTypeRef key, double value) {}
void *os_log_create(const char *subsystem, const char *category) { static int log; return &log; }
unsigned char os_log_type_enabled(void *log, uint8_t type) { return 0; }
void _os_log_impl(void *library, void *log, uint8_t type, const char *format, uint8_t *values, uint32_t size) {}

// Small functions that iOS 6 doesn't have yet
const char *const kOSThermalNotificationPressureLevelName = "com.apple.system.thermalpressurelevel";
size_t __strlcat_chk(char *to, const char *from, size_t size, size_t room) { return strlcat(to, from, size < room ? size : room); }

__uint64_t clock_gettime_nsec_np(clockid_t clock) {
    if (clock)
        return (uint64_t)(awake() * 1e9);
    struct timeval now;
    gettimeofday(&now, NULL);
    return now.tv_sec * 1000000000ull + now.tv_usec * 1000ull;
}

unsigned char MGGetBoolAnswer(CFTypeRef question) {
    REAL("/usr/lib/libMobileGestalt.dylib", CFTypeRef, MGCopyAnswer, CFTypeRef);
    CFTypeRef answer = own_MGCopyAnswer(question);
    unsigned char yes = answer && CFGetTypeID(answer) == CFBooleanGetTypeID() && CFBooleanGetValue(answer);
    if (answer)
        CFRelease(answer);
    return yes;
}

int IOPSGetPercentRemaining(int *percent, unsigned char *charging, unsigned char *full) {
    REAL(IOKIT, CFTypeRef, IOPSCopyPowerSourcesInfo, void);
    REAL(IOKIT, CFTypeRef, IOPSCopyPowerSourcesList, CFTypeRef);
    REAL(IOKIT, CFTypeRef, IOPSGetPowerSourceDescription, CFTypeRef, CFTypeRef);
    CFTypeRef info = own_IOPSCopyPowerSourcesInfo(), list = info ? own_IOPSCopyPowerSourcesList(info) : NULL;
    CFTypeRef about = list && CFArrayGetCount(list) > 0 ? own_IOPSGetPowerSourceDescription(info, CFArrayGetValueAtIndex(list, 0)) : NULL;
    static CFTypeRef keys[3];
    if (!keys[0]) {
        keys[1] = TEXT("Max Capacity");
        keys[2] = TEXT("Is Charging");
        keys[0] = TEXT("Current Capacity");
    }
    int now = 0, most = 0, known = about && number_in(CFDictionaryGetValue(about, keys[0]), &now) && number_in(CFDictionaryGetValue(about, keys[1]), &most) && most > 0;
    CFTypeRef loads = about ? CFDictionaryGetValue(about, keys[2]) : NULL;
    if (known) {
        if (percent)
            *percent = now * 100 / most;
        if (charging)
            *charging = loads && CFGetTypeID(loads) == CFBooleanGetTypeID() && CFBooleanGetValue(loads);
        if (full)
            *full = now >= most;
    }
    if (list)
        CFRelease(list);
    if (info)
        CFRelease(info);
    return known ? 0 : 0xE00002F0;  // kIOReturnNotFound
}

// MARK: - The start

__attribute__((constructor)) static void names(void) {
#define FILL(name) name = TEXT(#name);
    NAMES(FILL)
}

// Called by the program that launchd starts, before it loads the service. It comes back once the service can start.
void skeuse_heat_prepare(void) {
    static dispatch_source_t end, hang;
    dispatch_queue_t queue = dispatch_get_global_queue(0, 0);
    signal(SIGTERM, SIG_IGN);  // the source below gets it
    end = dispatch_source_create(DISPATCH_SOURCE_TYPE_SIGNAL, SIGTERM, 0, queue);
    dispatch_source_set_event_handler_f(end, (void (*)(void *))skeuse_heat_leave);
    dispatch_set_context(end, "it was told to");
    dispatch_resume(end);
    no_limits();
    int left, tries = 0;
    while ((left = missing())) {
        if (++tries == 60)
            note("waits, %d sensors don't answer", left);
        rest(tries < 60 ? 5 : 60);
    }
    note("starts, all sensors answer%s", tries ? " now" : "");
    looked_at = awake();
    hang = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, 0, queue);
    dispatch_source_set_timer(hang, dispatch_time(DISPATCH_TIME_NOW, HANGING * NSEC_PER_SEC), HANGING * NSEC_PER_SEC, 5 * NSEC_PER_SEC);
    dispatch_source_set_event_handler_f(hang, leave_if_it_hangs);
    dispatch_resume(hang);
}
