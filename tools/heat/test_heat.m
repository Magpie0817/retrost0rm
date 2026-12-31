// Tests of skeuse_heat.m on a Mac. The sensors, the drivers and the clock are made up.
#include <setjmp.h>
#include <unistd.h>
static double clock_now = 1000;
static double awake(void) { return clock_now; }
static void quit(int), pass(unsigned);
static unsigned rest(unsigned);
static void *real(const char *, const char *);
#define TEST
#define LOG "test_heat.log"
#define alarm(seconds) (void)0
#define usleep pass
#define AVAudioSession OurAudioSession  // macOS has one, too
#include "skeuse_heat.m"
extern CFTypeRef CFArrayCreateMutable(CFTypeRef, long, const void *);
extern const char kCFTypeArrayCallBacks[];

static int failed, case_number;
static const char *case_name = "";
#define CHECK(condition) do { if (!(condition)) { failed++; printf("%s: line %d: %s\n", case_name, __LINE__, #condition); } } while (0)

// MARK: - What is made up

static struct { const char *name; float degrees; int silent, absent; } made[] = {
    {"PMU tdev1", 21}, {"PMU tdev2", 22}, {"PMU tdev3", 23}, {"PMU tdev4", 24}, {"PMU tcal", 25}, {"PMU tjunc", 26},
    {"PMGR SOC Die Temp Sensor0", 30}, {"PMGR SOC Die Temp Sensor1", 31}, {"PMGR SOC Die Temp Sensor2", 32},
    {"Avg: PMGR SOC Die Temp Sensor0", 33}, {"Avg: PMGR SOC Die Temp Sensor1", 34}, {"Avg: PMGR SOC Die Temp Sensor2", 35},
    {"Max: PMGR SOC Die Temp Sensor0", 36}, {"Max: PMGR SOC Die Temp Sensor1", 37}, {"Max: PMGR SOC Die Temp Sensor2", 38},
    {"ACC Temp Sensor0", 40}, {"ACC Temp Sensor1", 41}, {"ACC Temp Sensor2", 42}, {"Avg: ACC Temp Sensor0", 43}, {"Avg: ACC Temp Sensor1", 44},
    {"Avg: ACC Temp Sensor2", 45}, {"Max: ACC Temp Sensor0", 46}, {"Max: ACC Temp Sensor1", 47}, {"Max: ACC Temp Sensor2", 48},
    {"AppleICA60", 0, 1}, {"Ambient", 20},
};
enum { MADE = sizeof made / sizeof *made, OTHER = MADE - 1 };
static CFTypeRef services[MADE];
static int battery_degrees, battery_known, clients, lost, order, percent_now, percent_known;
static struct { char key[80]; int value, times, when; } set[16];
static uint64_t level, posted;
static int level_when, screen, screen_when, rests, appear_after, ended, held_by_other, passed_on;
static double battery_value;
static int marked[11], marked_times;
static jmp_buf back;

static int place(const char *key) {
    for (int i = 0; i < 16; i++) {
        if (!*set[i].key)
            strcpy(set[i].key, key);
        if (!strcmp(set[i].key, key))
            return i;
    }
    abort();
}
static int value_of(const char *key) { return set[place(key)].value; }

static CFTypeRef f_client(CFTypeRef a) { clients++; return TEXT("client"); }
static unsigned char f_client_set(CFTypeRef c, CFTypeRef key, CFTypeRef value) {
    CHECK(same(key, "MaxBrightness"));
    if (lost && lost--)
        return 0;
    number_in(value, &screen);
    screen_when = ++order;
    return 1;
}
static CFTypeRef f_services(CFTypeRef c) {
    CFTypeRef list = CFArrayCreateMutable(NULL, 0, kCFTypeArrayCallBacks);
    for (int i = 0; i < MADE; i++) {
        if (!services[i])
            services[i] = TEXT(made[i].name);
        if (!made[i].absent)
            CFArrayAppendValue(list, services[i]);
    }
    return list;
}
static CFTypeRef f_property(CFTypeRef s, CFTypeRef key) { return same(key, "Product") ? CFRetain(s) : NULL; }
static CFTypeRef f_event(CFTypeRef s, int64_t type, int32_t o, int64_t w) {
    for (int i = 0; i < MADE; i++)
        if (services[i] == s)
            return made[i].silent || type != TEMPERATURE ? NULL : CFNumberCreate(NULL, 12, &made[i].degrees);
    abort();
}
static CFTypeRef f_make(CFTypeRef a, unsigned type, uint64_t when, unsigned o) { CHECK(type == TEMPERATURE); return TEXT("battery's event"); }
static void f_float(CFTypeRef e, unsigned field, float value) { CHECK(field == DEGREES); battery_value = value; }
static CFTypeRef f_match(const char *name) { return TEXT(name); }
static unsigned f_find(unsigned m, CFTypeRef match) { return same(match, "AppleDieTempController") ? 1 : same(match, "AppleARMPMUCharger") ? 2 : same(match, "AppleD2333PMU") ? 3 : 0; }
static int f_object_release(unsigned o) { return 0; }
static int f_set(unsigned entry, CFTypeRef key, CFTypeRef value) {
    char name[80];
    CFStringGetCString(key, name, sizeof name, 0x08000100);
    int i = place(name);
    number_in(value, &set[i].value);
    set[i].times++;
    set[i].when = ++order;
    return 0;
}
static CFTypeRef f_get(unsigned entry, CFTypeRef key, CFTypeRef a, unsigned o) { CHECK(entry == 2 && same(key, "Temperature")); return battery_known ? CFNumberCreate(NULL, INT, &battery_degrees) : NULL; }
static uint32_t f_check(const char *name, int *token) { *token = strcmp(name, "com.apple.system.thermalstatus") ? 8 : 7; return 0; }
// How hot it is now and the first of the levels are the same place in iOS 6
static uint32_t f_state(int token, uint64_t state) { if (token == 7) level = marked[0] = state, level_when = ++order; return 0; }
static uint32_t f_post(const char *name) { posted++; return 0; }
static void f_mark(int level_of, int which) {
    if (which < 0 || which > 10)
        return;
    marked[which] = level_of;
    if (!which)
        level = level_of;
    marked_times++;
    if (which == 8)
        marked[10] = 11;
}
static int f_marked(int which) { return which < 0 || which > 10 ? -1 : marked[which]; }
static CFTypeRef f_id(CFTypeRef s) { return s; }
static unsigned char f_service_set(CFTypeRef s, CFTypeRef key, CFTypeRef value) { passed_on++; return 1; }
static void f_removal(CFTypeRef s, CFTypeRef function, CFTypeRef target, CFTypeRef context) { passed_on++; }
static CFTypeRef f_info(void) { return TEXT("info"); }
static CFTypeRef f_list(CFTypeRef i) { CFTypeRef l = CFArrayCreateMutable(NULL, 0, kCFTypeArrayCallBacks); CFArrayAppendValue(l, i); return l; }
extern CFTypeRef CFDictionaryCreateMutable(CFTypeRef, long, const void *, const void *), kCFBooleanTrue;
extern void CFDictionarySetValue(CFTypeRef, CFTypeRef, CFTypeRef);
extern const char kCFTypeDictionaryKeyCallBacks[], kCFTypeDictionaryValueCallBacks[];
static CFTypeRef f_about(CFTypeRef i, CFTypeRef s) {
    static const int most = 2000;
    CFTypeRef d = CFDictionaryCreateMutable(NULL, 0, kCFTypeDictionaryKeyCallBacks, kCFTypeDictionaryValueCallBacks);
    CFDictionarySetValue(d, TEXT("Max Capacity"), CFNumberCreate(NULL, INT, &most));
    CFDictionarySetValue(d, TEXT("Is Charging"), kCFBooleanTrue);
    if (percent_known)
        CFDictionarySetValue(d, TEXT("Current Capacity"), CFNumberCreate(NULL, INT, &percent_now));
    return d;
}

static void *real(const char *library, const char *name) {
    static const struct { const char *name; void *function; } all[] = {
        {"IOHIDEventSystemClientCreate", f_client}, {"IOHIDEventSystemClientSetProperty", f_client_set}, {"IOHIDEventSystemClientCopyServices", f_services},
        {"IOHIDServiceClientCopyProperty", f_property}, {"IOHIDServiceClientCopyEvent", f_event}, {"IOHIDServiceClientGetRegistryID", f_id}, {"IOHIDServiceClientSetProperty", f_service_set}, {"IOHIDServiceClientRegisterRemovalCallback", f_removal},
        {"IOHIDEventCreate", f_make},
        {"IOHIDEventSetFloatValue", f_float}, {"IOServiceMatching", f_match}, {"IOServiceGetMatchingService", f_find}, {"IOObjectRelease", f_object_release},
        {"IORegistryEntrySetCFProperty", f_set}, {"IORegistryEntryCreateCFProperty", f_get}, {"notify_register_check", f_check}, {"notify_set_state", f_state},
        {"notify_post", f_post}, {"_OSThermalNotificationSetLevelForBehavior", f_mark}, {"_OSThermalNotificationLevelForBehavior", f_marked}, {"IOPSCopyPowerSourcesInfo", f_info}, {"IOPSCopyPowerSourcesList", f_list}, {"IOPSGetPowerSourceDescription", f_about},
    };
    for (unsigned i = 0; i < sizeof all / sizeof *all; i++)
        if (!strcmp(all[i].name, name))
            return all[i].function;
    printf("nothing made up for %s\n", name);
    abort();
}

static unsigned rest(unsigned seconds) {
    clock_now += seconds;
    if (++rests == appear_after)
        for (int i = 0; i < MADE; i++)
            made[i].absent = 0;
    if (rests > 500)
        abort();
    return 0;
}

static pthread_t tester;
static dispatch_semaphore_t told;

static void quit(int code) {
    ended++;
    if (pthread_equal(pthread_self(), tester))
        longjmp(back, 1);
    dispatch_semaphore_signal(told);  // the signal's case: this is another thread
    for (;;)
        pause();
}

static void pass(unsigned time) {
    if (held_by_other && ++held_by_other == 100) {  // another thread gives the lock back after a second
        held_by_other = 0;
        pthread_mutex_unlock(&gate);
    }
}

// MARK: - The cases

static char *logged(void) {
    static char text[200000];
    FILE *file = fopen(LOG, "r");
    text[file ? fread(text, 1, sizeof text - 1, file) : 0] = 0;
    if (file)
        fclose(file);
    return text;
}

static int count(const char *part) {
    int n = 0;
    for (const char *at = logged(); (at = strstr(at, part)); at++)
        n++;
    return n;
}

static void begin(const char *name) {
    case_name = name;
    case_number++;
    for (int i = 0; i < MADE; i++)
        made[i].silent = i == MADE - 2, made[i].absent = 0;
    pthread_mutex_init(&gate, NULL);
    for (int i = 0; i < sensor_count; i++)
        CFRelease(sensors[i].service);
    memset(sensors, 0, sizeof sensors);
    memset(set, 0, sizeof set);
    memset(last_note, 0, sizeof last_note);
    sensor_count = clients = order = rests = ended = held_by_other = lost = 0;
    any_answer = after_at = 0;
    memset(marks, 0, sizeof marks);
    memset(marked, 0, sizeof marked);
    marked_times = 0;
    screen_limit = 100;
    screen_done = 1;
    level = posted = level_when = screen = screen_when = 0;
    appear_after = 1;
    battery_known = 1;
    battery_degrees = 2180;
    clock_now += 1000;
    looked_at = clock_now;
    unlink(LOG);
    unlink(LOG ".old");
}

static int is_free(void) {  // whether the lock was left to be taken
    if (pthread_mutex_trylock(&gate))
        return 0;
    pthread_mutex_unlock(&gate);
    return 1;
}

static void no_limit_left(void) {
    for (int i = 0; i < LIMIT_COUNT; i++)
        CHECK(set[place(LIMITS[i].key)].times && value_of(LIMITS[i].key) == LIMITS[i].normal);
    CHECK(level == 0 && level_when && posted && screen == 100 && screen_when);
}

// One round of the service: it asks all sensors, and gets how many answers.
static int look(void) {
    CFTypeRef list = IOHIDEventSystemClientCopyServices(TEXT("client"));
    int answers = 0;
    for (long i = 0; i < CFArrayGetCount(list); i++) {
        CFTypeRef event = IOHIDServiceClientCopyEvent(CFArrayGetValueAtIndex(list, i), TEMPERATURE, 0, 0);
        answers += event != NULL;
        if (event)
            CFRelease(event);
    }
    CFRelease(list);
    return answers;
}

// Goes on for so many seconds, a round every five. Says after how many the service has ended, or -1.
static int go_on(int seconds) {
    volatile double start = clock_now;
    if (setjmp(back))
        return (int)(clock_now - start);
    while (clock_now - start < seconds) {
        clock_now += 5;
        look();
    }
    return -1;
}

static void silence(int from, int to) {
    for (int i = from; i < to; i++)
        made[i].silent = 1;
}

static void put(const char *key, int value) { CFTypeRef k = TEXT(key), v = CFNumberCreate(NULL, INT, &value); IORegistryEntrySetCFProperty(1, k, v); CFRelease(k); CFRelease(v); }

int main(void) {
    tester = pthread_self();
    told = dispatch_semaphore_create(0);

    begin("waits for the sensors");
    for (int i = 3; i < 9; i++)
        made[i].absent = 1;
    appear_after = 3;
    CHECK(missing() == 6);
    no_limits();
    no_limit_left();
    int left;
    while ((left = missing()))
        rest(5);
    CHECK(rests == 3 && clients >= 3);
    made[7].silent = 1;
    CHECK(missing() == 1);
    made[7].silent = 0;
    battery_known = 0;
    CHECK(missing() == 1);
    battery_known = 1;
    made[MADE - 2].silent = made[OTHER].silent = 1;
    CHECK(missing() == 0);

    begin("gives the service every value");
    CHECK(look() == MADE - 1 + 1);  // one never answers, and the battery comes on top
    CHECK(battery_value > 21.79 && battery_value < 21.81 && sensor_count == MADE + 1);
    CFTypeRef list = IOHIDEventSystemClientCopyServices(TEXT("client")), last = CFArrayGetValueAtIndex(list, MADE);
    int number = 0;
    CHECK(CFArrayGetCount(list) == MADE + 1 && same(IOHIDServiceClientCopyProperty(last, TEXT("Product")), "gas gauge battery"));
    CHECK(number_in(IOHIDServiceClientCopyProperty(last, TEXT("LocationID")), &number) && number == BATTERY_PLACE);
    CHECK(number_in(IOHIDServiceClientCopyProperty(last, TEXT("PrimaryUsagePage")), &number) && number == 0xFF00);
    CHECK(number_in(IOHIDServiceClientCopyProperty(last, TEXT("PrimaryUsage")), &number) && number == 5);
    CHECK(!IOHIDServiceClientCopyProperty(last, TEXT("Other")) && number_in(IOHIDServiceClientGetRegistryID(last), &number) && number == BATTERY_PLACE);
    CHECK(!IOHIDServiceClientCopyEvent(last, 3, 0, 0) && IOHIDServiceClientSetProperty(last, TEXT("ReportInterval"), last));
    IOHIDServiceClientRegisterRemovalCallback(last, NULL, NULL, NULL);
    CHECK(!passed_on);
    IOHIDServiceClientRegisterRemovalCallback(services[0], NULL, NULL, NULL);
    CHECK(IOHIDServiceClientSetProperty(services[0], TEXT("ReportInterval"), last) && passed_on == 2 && IOHIDServiceClientGetRegistryID(services[0]) == services[0]);

    begin("a silent sensor");
    CHECK(go_on(100) == -1 && look() == MADE);
    silence(2, 3);
    CHECK(look() == MADE);  // its last value is still good
    CHECK(go_on(55) == -1);
    put("GPUPowerTarget", 40);
    CHECK(value_of("GPUPowerTarget") == 40 && is_free());
    int after = go_on(100);
    CHECK(after == 10 && ended == 1);
    no_limit_left();
    CHECK(!is_free() && count("a sensor doesn't answer any more") == 1);

    begin("a sensor comes back");
    look();
    silence(4, 5);
    CHECK(go_on(50) == -1);
    made[4].silent = 0;
    look();
    made[4].silent = 1;
    CHECK(go_on(55) == -1 && go_on(20) > 0);

    begin("sensors that aren't needed");
    look();
    made[OTHER].silent = 1;
    CHECK(look() == MADE - 1 && go_on(1000) == -1 && !ended);

    begin("all sensors fall silent");
    CHECK(go_on(30) == -1);
    silence(0, MADE);
    after = go_on(100);
    CHECK(after == 20 && count("no sensor answers any more") == 1);
    no_limit_left();

    begin("the battery's sensor");
    look();
    battery_known = 0;
    CHECK(look() == MADE && go_on(55) == -1 && go_on(20) > 0);
    begin("an impossible value of the battery");
    look();
    battery_degrees = 32000;
    CHECK(go_on(55) == -1 && go_on(20) > 0);
    begin("a cold battery");
    battery_degrees = -550;
    CHECK(look() == MADE && battery_value < -5.49 && battery_value > -5.51);

    begin("notes about limits");
    put("GPUPowerTarget", 100);
    CHECK(!*logged());
    put("GPUPowerTarget", 80);
    CHECK(count("GPUPowerTarget: 80 instead of 100") == 1);
    for (int i = 0; i < 11; i++) {
        clock_now += 5;
        put("GPUPowerTarget", 70 - i);
    }
    CHECK(count("\n") == 1 && value_of("GPUPowerTarget") == 60);
    clock_now += 5;
    put("GPUPowerTarget", 50);
    CHECK(count("GPUPowerTarget: 50 instead of 100") == 1 && count("\n") == 2);
    put("GPUPowerTarget", 100);
    put("GPUPowerTarget", 100);
    CHECK(count("GPUPowerTarget: no limit") == 1 && count("\n") == 3);
    put("TSFC", 5);
    CHECK(count("\n") == 3 && value_of("TSFC") == 5);

    begin("the heat level");
    int token = 0, other = 0;
    CHECK(!notify_register_check("com.apple.system.thermalstatus", &token) && !notify_register_check("com.apple.system.other", &other) && token == 7 && other == 8);
    notify_set_state(other, 3);
    CHECK(level == 0 && !*logged());
    notify_set_state(token, 2);
    CHECK(level == 2 && count("heat level: 2 instead of 0") == 1 && is_free());
    notify_set_state(token, 0);
    CHECK(level == 0 && count("heat level: no limit") == 1);

    begin("the screen");
    BrightnessSystemClient *client = [[BrightnessSystemClient alloc] init];
    int values[] = {90, 0, 101, 50};
    CFTypeRef key = TEXT("MaxBrightness");
    CHECK([client setProperty:(void *)CFNumberCreate(NULL, INT, &values[0]) forKey:(void *)key] == 1 && screen == 90 && count("brightness limit: 90 instead of 100") == 1);
    CHECK(![client setProperty:(void *)CFNumberCreate(NULL, INT, &values[1]) forKey:(void *)key] && ![client setProperty:(void *)CFNumberCreate(NULL, INT, &values[2]) forKey:(void *)key]);
    CHECK(![client setProperty:(void *)TEXT("50") forKey:(void *)key] && ![client setProperty:(void *)CFNumberCreate(NULL, INT, &values[3]) forKey:(void *)TEXT("Other")]);
    CHECK(screen == 90 && is_free());
    begin("the screen's program has started again");
    CFTypeRef limits[] = {CFNumberCreate(NULL, INT, &values[0]), CFNumberCreate(NULL, INT, &values[3])};
    CHECK([client setProperty:(void *)limits[0] forKey:(void *)key] == 1 && !clients);
    lost = 1;
    CHECK([client setProperty:(void *)limits[1] forKey:(void *)key] == 1 && screen == 50 && clients == 1);
    lost = 2;
    CHECK([client setProperty:(void *)limits[0] forKey:(void *)key] == 0 && screen == 50 && is_free());
    CHECK([client setProperty:(void *)limits[0] forKey:(void *)key] == 1 && screen == 90);
    screen = 100;  // it has started again, and the limit is the same
    lost = 1;
    CHECK(go_on(15) == -1 && screen == 90 && is_free() && go_on(60) == -1);
    lost = 2;
    CHECK([client setProperty:(void *)limits[1] forKey:(void *)key] == 0 && screen == 90 && !count("limit: 50"));
    CHECK(go_on(15) == -1 && screen == 50 && count("brightness limit: 90 instead of 100") == 1 && count("limit: 50") == 1);
    CFTypeRef none = CFNumberCreate(NULL, INT, &LIMITS[2].normal);  // 100
    lost = 2;
    CHECK([client setProperty:(void *)none forKey:(void *)key] == 0 && go_on(15) == -1 && screen == 100 && count("brightness limit: no limit") == 1);
    int last_time = screen_when;
    CHECK(go_on(60) == -1 && screen_when == last_time);  // without a limit there is nothing to say

    begin("iOS 6's own service changes the marks");
    static const int right[] = {0, 1, 3, 3, 5, 5, 99, 9, 12, 16, 11};
    f_mark(16, 8);
    CHECK(go_on(60) == -1 && marked_times == 1 && !posted);  // the service hasn't said anything yet
    for (int i = 0; i < 10; i++)
        _OSThermalNotificationSetLevelForBehavior(right[i], i);
    _OSThermalNotificationSetLevelForBehavior(7, 12);  // iOS 6 doesn't know it
    CHECK(!memcmp(marked, right, sizeof right) && marked_times == 11 && is_free());
    CHECK(go_on(60) == -1 && marked_times == 11 && !posted && !*logged());
    for (int i = 0; i < 11; i++)
        f_mark(i ? 16 : 0, i);
    CHECK(marked[8] == 16 && marked[10] == 16);
    CHECK(go_on(15) == -1 && !memcmp(marked, right, sizeof right) && posted == 1 && is_free());
    CHECK(count("8 of iOS 6's heat levels were changed, set again") == 1);
    f_mark(16, 10);
    CHECK(go_on(15) == -1 && !memcmp(marked, right, sizeof right) && posted == 2);
    marked_times = 0;
    CHECK(go_on(60) == -1 && !marked_times && posted == 2 && count("\n") == 2);

    begin("hot for a while");
    notify_register_check("com.apple.system.thermalstatus", &token);
    for (int i = 0; i < 10; i++)
        _OSThermalNotificationSetLevelForBehavior(right[i], i);
    marked_times = 0;
    notify_set_state(token, 12);
    notify_set_state(other, 3);
    CHECK(go_on(60) == -1 && level == 12 && !marked_times && !posted && count("\n") == 1);
    for (int i = 0; i < 11; i++)
        f_mark(i ? 16 : 0, i);  // iOS 6's own service starts again meanwhile
    CHECK(level == 0);
    CHECK(go_on(15) == -1 && level == 12 && !memcmp(marked + 1, right + 1, sizeof right - sizeof *right) && posted == 1);
    CHECK(count("9 of iOS 6's heat levels were changed, set again") == 1);
    notify_set_state(token, 16);
    CHECK(go_on(60) == -1 && level == 16 && posted == 1);
    notify_set_state(token, 0);
    CHECK(go_on(60) == -1 && level == 0 && posted == 1 && !memcmp(marked, right, sizeof right) && is_free());

    begin("the service hangs");
    clock_now += 59;
    CHECK(!setjmp(back) ? (leave_if_it_hangs(NULL), 1) : 0);
    look();
    clock_now += 61;
    CHECK(!setjmp(back) ? (leave_if_it_hangs(NULL), 0) : 1);
    CHECK(count("it hangs") == 1);
    no_limit_left();
    begin("it hangs with the lock");
    clock_now += 61;
    pthread_mutex_lock(&gate);
    CHECK(!setjmp(back) ? (leave_if_it_hangs(NULL), 0) : 1);
    no_limit_left();
    begin("something is just being set");
    pthread_mutex_lock(&gate);
    held_by_other = 1;
    CHECK(!setjmp(back) ? (skeuse_heat_leave("test"), 0) : 1);
    CHECK(!held_by_other && !is_free());
    no_limit_left();

    begin("the notes stay small");
    for (int i = 0; i < 4000; i++)
        note("a line that only fills the file, number %d", i);
    struct stat now, old;
    CHECK(!stat(LOG, &now) && !stat(LOG ".old", &old) && now.st_size <= LOG_SIZE + 256 && old.st_size <= LOG_SIZE + 256 && count("number 3999\n") == 1);

    begin("the battery's charge");
    int percent = -1;
    unsigned char charging = 9, full = 9;
    percent_known = 1;
    percent_now = 1500;
    CHECK(!IOPSGetPercentRemaining(&percent, &charging, &full) && percent == 75 && charging == 1 && full == 0);
    percent_now = 2000;
    CHECK(!IOPSGetPercentRemaining(&percent, NULL, &full) && percent == 100 && full == 1);
    percent_known = 0;
    percent = -1;
    CHECK(IOPSGetPercentRemaining(&percent, &charging, &full) && percent == -1);

    begin("small functions");
    char joined[8] = "abc";
    CHECK(__strlcat_chk(joined, "defghi", 8, 8) == 9 && !strcmp(joined, "abcdefg"));
    CHECK(clock_gettime_nsec_np(4) == (uint64_t)(clock_now * 1e9) && clock_gettime_nsec_np(0) / 1000000000ull - time(NULL) + 2 < 4);
    CHECK(same(kCTThermalTxBackoff, "kCTThermalTxBackoff") && same(AVAudioSessionMediaServicesWereResetNotification, "AVAudioSessionMediaServicesWereResetNotification"));

    // Last, because this one goes on with the real start, and its end is on another thread.
    begin("starts, and ends when it is told to");
    made[0].absent = made[1].absent = 1;
    appear_after = 70;
    double start = clock_now;
    skeuse_heat_prepare();
    CHECK(rests == 70 && clock_now - start == 59 * 5 + 11 * 60);
    CHECK(count("waits, 2 sensors don't answer") == 1 && count("starts, all sensors answer now") == 1 && count("\n") == 2);
    no_limit_left();
    put("AppleChargeRateLimitIndex", 1);
    kill(getpid(), SIGTERM);
    dispatch_semaphore_wait(told, DISPATCH_TIME_FOREVER);
    CHECK(ended == 1 && count("it was told to") == 1 && !is_free());
    no_limit_left();

    unlink(LOG);
    unlink(LOG ".old");
    if (failed) {
        printf("heat: %d checks failed\n", failed);
        return 1;
    }
    printf("heat: %d cases are fine\n", case_number);
    return 0;
}
