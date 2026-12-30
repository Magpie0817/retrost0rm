#include <dlfcn.h>
#include <pthread.h>
#include <string.h>

/* At the ear the screen has to go off, and a finger over the light sensor mustn't darken it. backboardd chooses how
 * closely the proximity sensor has to look, but tells the sensor only "ReportInterval" 1 or 0. The iPhone 7's knows
 * the words of iOS 10: "DetectionMode" with one number for a call and another for the rest of the time. Without them
 * it never measures, the screen stays on in a call and a cheek can press its buttons. */
typedef const void *CFTypeRef;
enum { UTF8 = 0x08000100, INT = 9, VENDOR = 0xff00, PROXIMITY = 8 };
enum { OFF, PASSIVE, ACTIVE, ESTIMATED, ENGAGED };   /* the sensor's numbers */
extern const char *getprogname(void);
extern CFTypeRef CFNumberCreate(CFTypeRef, long, const void *), CFStringCreateWithCString(CFTypeRef, const char *, unsigned), CFRetain(CFTypeRef);
extern unsigned char CFStringGetCString(CFTypeRef, char *, long, unsigned);
extern void CFRelease(CFTypeRef);
extern unsigned char IOHIDServiceSetProperty(void *, CFTypeRef, CFTypeRef), _IOHIDServiceConformsTo(void *, unsigned, unsigned);
static pthread_mutex_t g_lock = PTHREAD_MUTEX_INITIALIZER;
static void *g_sensor;
static int g_told = -1;

static int wanted(void) {   /* the mode backboardd has just chosen, in the sensor's numbers */
    void *(*class)(const char *) = dlsym(RTLD_DEFAULT, "objc_getClass"), *(*sel)(const char *) = dlsym(RTLD_DEFAULT, "sel_registerName");
    void *(*send)(void *, void *) = dlsym(RTLD_DEFAULT, "objc_msgSend"), *it = class && sel && send ? class("BKProximitySensorInterface") : NULL;
    if (it) it = send(it, sel("sharedInstance"));
    switch (it ? (int)(long)send(it, sel("_queue_currentMode")) : 0) {
        case 2: return PASSIVE;
        case 3: return ENGAGED;
        case 4: case 5: return ACTIVE;
        default: return OFF;      /* 1 leaves it to the screen, 255 is a locked phone */
    }
}

static unsigned char tell(void *sensor) {
    unsigned char done = 1;
    pthread_mutex_lock(&g_lock);
    if (sensor && sensor != g_sensor) { g_sensor = (void *)CFRetain(sensor); g_told = -1; }
    int mode = g_sensor ? wanted() : g_told;
    if (mode != g_told) {
        CFTypeRef key = CFStringCreateWithCString(NULL, "DetectionMode", UTF8), value = CFNumberCreate(NULL, INT, &mode);
        done = key && value && IOHIDServiceSetProperty(g_sensor, key, value);
        if (done) g_told = mode;
        if (key) CFRelease(key);
        if (value) CFRelease(value);
    }
    pthread_mutex_unlock(&g_lock);
    return done;
}

static unsigned char set_property(void *service, CFTypeRef key, CFTypeRef value) {
    char name[24];
    if (!service || !key || !value || !getprogname() || strcmp(getprogname(), "backboardd")
        || !CFStringGetCString(key, name, sizeof name, UTF8)) return IOHIDServiceSetProperty(service, key, value);
    if (!strcmp(name, "InputDetectionMode")) {   /* the screen hears of every change, the sensor only of on and off */
        unsigned char done = IOHIDServiceSetProperty(service, key, value);
        tell(NULL);
        return done;
    }
    int interval = !strcmp(name, "ReportInterval"), reset = !strcmp(name, "Reset");
    if ((!interval && !reset) || !_IOHIDServiceConformsTo(service, VENDOR, PROXIMITY)) return IOHIDServiceSetProperty(service, key, value);
    if (interval) return tell(service);
    CFTypeRef other = CFStringCreateWithCString(NULL, "ReceiverProximityReset", UTF8);
    unsigned char done = IOHIDServiceSetProperty(service, other ? other : key, value);
    if (other) CFRelease(other);
    return done;
}
__attribute__((used)) static const struct { const void *r, *o; } _ip_proximity
    __attribute__((section("__DATA,__interpose"))) = { (const void *)set_property, (const void *)IOHIDServiceSetProperty };
