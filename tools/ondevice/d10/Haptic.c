// The Taptic Engine on iOS 6, inside mediaserverd: the only program with access to the kernel's audio devices.
// Taps: any program posts the notification com.skeuse.haptic.<name>; the waves are Apple's, from iOS 10.
// Vibration: iOS 6 sends its patterns to a kernel entry named "vibrator". The iPhone 7 has none, so the
// engine plays them, with the 73 Hz tone that iOS 10 uses.
#include "Gain.h"
#include <fcntl.h>
#include <mach-o/loader.h>
#include <mach-o/nlist.h>
extern P dispatch_queue_create(const char *, P);
extern uint64_t dispatch_time(uint64_t, int64_t);
extern void dispatch_after(uint64_t, P, void (^)(void)), dispatch_async(P, void (^)(void));

enum { RATE = 48000, BUFFER = 256, VOICES = 12, STEPS = 66, PLANS = 4, RAMP = RATE / 50, REST = 2000, MS = 24000 /* clock ticks */ };
#define PATH 0.293f // -10.66 dB, from iOS 10's tuning of the engine's audio path, like the filter in soften()
#define FOLDER "/private/var/db/skeuse-d10-camera/Haptics"

enum { MICRO, MINI, FULL };
enum { H80, H100, H125, H150, H200, H230, H270, H300 };
static const char *const shapes[] = {"Micro", "Mini", "Full"};
static const uint16_t hertz[] = {80, 100, 125, 150, 200, 230, 270, 300};
// Apple's gain for each wave (hapticengineconfig.plist)
static const float zone[3][8] = {{.984f, .984f, .984f, .988f, .984f, .984f, .968f, .733f},
                                 {.960f, .960f, .960f, .986f, .984f, .689f, .397f, .280f},
                                 {.989f, .989f, .989f, .984f, .907f, .575f, .375f, .290f}};

typedef struct {
    uint8_t shape, tone;
    uint16_t at; // ms
    float volume;
} Tap;
// The patterns and volumes of UIKit and MediaToolbox in iOS 10.2.1 for the iPhone 7
static const struct {
    const char *name;
    Tap tap[4];
} feels[] = {
    {"ready", {{0}}}, // a finger is down: start the engine
    {"key", {{MICRO, H270, 0, .5f}}},
    {"selection", {{MICRO, H270, 0, .4f}}},
    {"light", {{MICRO, H150, 0, .7f}}},
    {"medium", {{MINI, H150, 0, .7f}}},
    {"heavy", {{FULL, H200, 0, .8f}}},
    {"success", {{FULL, H200, 0, .7f}, {MINI, H300, 185, 1}}},
    {"warning", {{FULL, H300, 0, .9f}, {FULL, H270, 215, .9f}}},
    {"error", {{MINI, H300, 0, .85f}, {MINI, H300, 100, .75f}, {FULL, H200, 200, .65f}, {FULL, H150, 300, .75f}}},
    {"grab", {{MINI, H270, 0, 1}}},
    {"slot", {{MICRO, H270, 0, .8f}}},
    {"drop", {{MINI, H270, 0, .6f}}},
    {"edge", {{MICRO, H150, 0, 1}}},
    {"zoom", {{MICRO, H270, 0, .5f}}},
    {"passcode", {{FULL, H150, 0, 1}, {FULL, H150, 100, 1}}},
    {"siri", {{MINI, H150, 0, 1}, {MINI, H150, 95, 1}}},
};
enum { KEY = 1, FEELS = sizeof feels / sizeof *feels };

typedef struct {
    const int16_t *wave;
    int count, position; // a negative position waits
    float gain;
    volatile int live;
} Voice;
typedef struct {
    float level;
    int frames;
} Step;
typedef struct {
    int count, again;
    Step step[STEPS];
} Plan;

static struct {
    int16_t *data;
    int count;
} waves[3][8];
static Voice voices[VOICES];
static Plan plans[PLANS];
static volatile int plan = -1; // the vibration to play, taken over by the audio thread
static volatile int humming;
static P queue, proc;
static U actuator, stream, group;
static int running;
static uint64_t until;

static int (*get)(U, const U *, U, const void *, U *, P), (*set)(U, const U *, U, const void *, U, const void *);
static int (*startDevice)(U, P), (*stopDevice)(U, P);

static int read32(U object, U selector, U scope, U *value) {
    U a[3] = {selector, scope, 0}, size = 4;
    return !get(object, a, 0, 0, &size, value) && size == 4;
}
static int write32(U object, U selector, U value) {
    U a[3] = {selector, 'glob', 0};
    return !set(object, a, 0, 0, 4, &value);
}

// 750 Hz low-pass, second-order Butterworth
static float soften(float in) {
    static float s1, s2;
    float out = .00225158f * in + s1;
    s1 = .00450316f * in + 1.861361f * out + s2;
    s2 = .00225158f * in - .870367f * out;
    if (s2 < 1e-6f && s2 > -1e-6f && s1 < 1e-6f && s1 > -1e-6f)
        s1 = s2 = 0;
    return out;
}
// The audio thread: no locks, no allocation
static int render_engine(U device, const void *t, const List *in, const void *it, List *out, const void *ot, P context) {
    static Plan *current;
    static int step, left;
    static float level, slope, x, y = 1;
    if (!out || !out->count || !out->b[0].data)
        return 0;
    int16_t *d = out->b[0].data;
    int frames = out->b[0].bytes / 2;
    int next = plan;
    if (next >= 0 && __sync_bool_compare_and_swap(&plan, next, -1)) {
        current = &plans[next];
        step = -1;
        left = 0;
    }
    for (int i = 0; i < frames; i++) {
        float v = 0;
        for (Voice *p = voices; p < voices + VOICES; p++) {
            if (!p->live)
                continue;
            if (p->position >= 0)
                v += p->wave[p->position] * p->gain;
            if (++p->position == p->count)
                p->live = 0;
        }
        while (current && !left) {
            if (++step == current->count) {
                step = 0;
                if (!current->again) {
                    current = 0;
                    level = slope = 0;
                    humming = 0;
                    break;
                }
            }
            left = current->step[step].frames;
            slope = left ? (current->step[step].level - level) / left : 0;
        }
        if (current) {
            left--;
            level += slope;
            v += y * level * 32767.f * PATH;
            float a = x * .99995387f - y * .00960498f, b = y * .99995387f + x * .00960498f; // 73.38 Hz
            float g = 1.5f - .5f * (a * a + b * b);
            x = a * g;
            y = b * g;
        }
        v = soften(v);
        float most = 32767.f * PATH;
        d[i] = v > most ? most : v < -most ? -most : v;
    }
    return 0;
}

static void load(void) {
    for (int s = 0; s < 3; s++)
        for (int h = 0; h < 8; h++) {
            char path[128];
            snprintf(path, sizeof path, FOLDER "/%sTap_%03dHz_Maggie_Ct_48kSPS.wav", shapes[s], hertz[h]);
            int f = open(path, O_RDONLY), got;
            uint8_t head[44];
            U n = 0;
            if (f < 0)
                continue;
            if (read(f, head, 44) == 44 && !memcmp(head, "RIFF", 4) && !memcmp(head + 36, "data", 4) &&
                head[22] == 1 && head[34] == 16)
                memcpy(&n, head + 40, 4);
            if (n && n <= 8192 && (waves[s][h].data = malloc(n)) && (got = read(f, waves[s][h].data, n)) > 0)
                waves[s][h].count = got / 2;
            close(f);
        }
}

static P text(const char *s) { return CFStringCreateWithCString(0, s, 0x08000100); }
// The engine cannot be opened directly, only as part of a group device. The plug-in 'aplg' makes one.
static U make_group(void) {
    P (*dictionary)(P, long, const void *, const void *) = dlsym(RTLD_DEFAULT, "CFDictionaryCreateMutable");
    void (*put)(P, P, P) = dlsym(RTLD_DEFAULT, "CFDictionarySetValue");
    P (*array)(P, P *, long, const void *) = dlsym(RTLD_DEFAULT, "CFArrayCreate");
    P (*number)(P, long, const void *) = dlsym(RTLD_DEFAULT, "CFNumberCreate");
    const void *k = dlsym(RTLD_DEFAULT, "kCFTypeDictionaryKeyCallBacks"), *v = dlsym(RTLD_DEFAULT, "kCFTypeDictionaryValueCallBacks"),
               *a = dlsym(RTLD_DEFAULT, "kCFTypeArrayCallBacks");
    if (!dictionary || !put || !array || !number || !k || !v || !a)
        return 0;
    int one = 1;
    P part = dictionary(0, 0, k, v), whole = dictionary(0, 0, k, v), private = number(0, 3, &one);
    put(part, text("uid"), text("Actuator"));
    P parts = array(0, &part, 1, a), sets = array(0, &parts, 1, a);
    put(whole, text("uid"), text("com.skeuse.haptics"));
    put(whole, text("name"), text("Haptics"));
    put(whole, text("master"), text("Actuator"));
    put(whole, text("private"), private);
    put(whole, text("subdevices"), sets);
    U made = 0, what[3] = {'cagg', 'glob', 0}, class;
    for (U id = 1; id < 400 && !made; id++) {
        U size = 4;
        if (read32(id, 'clas', 'glob', &class) && class == 'aplg' && get(id, what, 4, &whole, &size, &made))
            made = 0;
    }
    CFRelease(whole);
    return made;
}
static int prepare(void) {
    U class, owner, active;
    if (!actuator) {
        P core = dlopen("/System/Library/Frameworks/CoreAudio.framework/CoreAudio", RTLD_LAZY | RTLD_LOCAL);
        int (*create)(U, P, P, P *) = core ? dlsym(core, "AudioDeviceCreateIOProcID") : 0;
        if (!core || !create || !(get = dlsym(core, "AudioObjectGetPropertyData")) ||
            !(set = dlsym(core, "AudioObjectSetPropertyData")) || !(startDevice = dlsym(core, "AudioDeviceStart")) ||
            !(stopDevice = dlsym(core, "AudioDeviceStop")))
            return 0;
        U found = 0;
        for (U id = 2; id < 400 && !found; id++) {
            P uid = 0;
            char name[32] = "";
            if (!read32(id, 'clas', 'glob', &class) || class != 'rdev' || !read32(id, 'uid ', 'glob', (U *)&uid) || !uid)
                continue;
            CFStringGetCString(uid, name, sizeof name, 0x08000100);
            CFRelease(uid);
            if (!strcmp(name, "Actuator"))
                found = id;
        }
        if (!found || !read32(found, 'stm#', 'outp', &stream))
            return 0;
        if (!group && !(group = make_group()))
            return 0;
        // A new group needs a moment. Starting it before it has its format brings mediaserverd down.
        for (int i = 0;; i++) {
            U a[3] = {'sfmt', 'glob', 0}, size = sizeof(Format), out = 0;
            Format f = {0};
            if (read32(group, 'stm#', 'outp', &out) && !get(out, a, 0, 0, &size, &f) && f.rate == RATE &&
                f.format == 'lpcm' && f.bits == 16 && f.channels == 1)
                break;
            if (i == 40)
                return 0;
            usleep(50000);
        }
        write32(group, 'fsiz', BUFFER);
        if (create(group, render_engine, 0, &proc))
            return 0;
        load();
        actuator = found;
    }
    // Setting the owner twice would give the engine back
    if (read32(actuator, 'oink', 'glob', &owner) && owner != (U)getpid())
        write32(actuator, 'oink', getpid());
    if (read32(stream, 'sact', 'glob', &active) && !active)
        write32(stream, 'sact', 1);
    return 1;
}

static void later(U ms, void (^work)(void)) {
    dispatch_after(dispatch_time(0, (int64_t)ms * 1000000), queue, work);
}
static void rest(void) {
    if (!running)
        return;
    uint64_t t = mach_absolute_time();
    if (humming || t < until)
        return later(humming ? 500 : (U)(until - t) / MS + 5, ^{ rest(); });
    stopDevice(group, proc);
    running = 0;
}
// Keeps the engine awake for this long and a little more: starting takes 70 ms
static int wake(U ms) {
    if (!prepare())
        return 0;
    uint64_t end = mach_absolute_time() + (uint64_t)(ms + REST) * MS;
    if (until < end)
        until = end;
    if (running)
        return 1;
    if (startDevice(group, proc))
        return 0;
    running = 1;
    rest();
    return 1;
}
static void hum(const Plan *p) {
    static int slot;
    slot = (slot + 1) % PLANS;
    plans[slot] = *p;
    humming = 1;
    __sync_synchronize();
    plan = slot;
}
static long (*typeOf)(P);
static int number(P n, int fallback) {
    static int (*value)(P, long, P);
    static long (*numbers)(void), (*booleans)(void);
    static int (*truth)(P);
    if (!value) {
        numbers = dlsym(RTLD_DEFAULT, "CFNumberGetTypeID");
        booleans = dlsym(RTLD_DEFAULT, "CFBooleanGetTypeID");
        truth = dlsym(RTLD_DEFAULT, "CFBooleanGetValue");
        value = dlsym(RTLD_DEFAULT, "CFNumberGetValue");
    }
    int v = fallback;
    if (n && typeOf(n) == booleans())
        return truth(n) != 0;
    if (n && typeOf(n) == numbers())
        value(n, 3, &v);
    return v;
}
// Settings > Sounds. The keyboard has its own switch, and is off until it's switched on.
static int system_on, keys_on;
static int setting(const char *key, int fallback) {
    P (*copy)(P, P) = dlsym(RTLD_DEFAULT, "CFPreferencesCopyAppValue");
    P k = text(key), domain = text("com.skeuse.enhancements"), value = copy ? copy(k, domain) : 0;
    int on = number(value, fallback);
    CFRelease(k);
    CFRelease(domain);
    if (value)
        CFRelease(value);
    return on;
}
static void read_settings(void) {
    int (*refresh)(P) = dlsym(RTLD_DEFAULT, "CFPreferencesAppSynchronize");
    P domain = text("com.skeuse.enhancements");
    if (refresh)
        refresh(domain);
    CFRelease(domain);
    system_on = setting("systemHaptics", 1);
    keys_on = setting("keyboardHaptics", 0);
}
static void play(int i) {
    static uint64_t last[FEELS];
    uint64_t t = mach_absolute_time();
    if (!(i == KEY ? keys_on : system_on) || !wake(300) || t - last[i] < 40 * MS) // Apple's shortest gap between two
        return;
    last[i] = t;
    for (const Tap *a = feels[i].tap; a < feels[i].tap + 4 && a->volume; a++)
        for (Voice *p = voices; p < voices + VOICES; p++)
            if (!p->live && waves[a->shape][a->tone].count) {
                p->wave = waves[a->shape][a->tone].data;
                p->count = waves[a->shape][a->tone].count;
                p->position = -(int)a->at * (RATE / 1000);
                p->gain = a->volume * zone[a->shape][a->tone] * PATH;
                __sync_synchronize();
                p->live = 1;
                break;
            }
}

static void add(Plan *p, float level, int ms) {
    int frames = (ms < 1 ? 1 : ms > 60000 ? 60000 : ms) * (RATE / 1000), ramp = frames < RAMP ? frames : RAMP;
    if (p->count + 2 > STEPS)
        return;
    p->step[p->count++] = (Step){level, ramp};
    if (frames > ramp)
        p->step[p->count++] = (Step){level, frames - ramp};
}
// iOS 6's vibration: {hertz_millisecs: [on, ms, off, ms, ...], repeat: yes/no}, or a number of ms (0 stops).
// "On" is yes, or {intensity: 65536 for full}.
static int vibrate(U service, P what) {
    static P pattern, repeat, intensity, (*item)(P, long), (*valueOf)(P, P);
    static long dictionaries, (*items)(P);
    if (!pattern) {
        items = dlsym(RTLD_DEFAULT, "CFArrayGetCount");
        item = dlsym(RTLD_DEFAULT, "CFArrayGetValueAtIndex");
        valueOf = dlsym(RTLD_DEFAULT, "CFDictionaryGetValue");
        dictionaries = ((long (*)(void))dlsym(RTLD_DEFAULT, "CFDictionaryGetTypeID"))();
        repeat = text("repeat");
        intensity = text("intensity");
        pattern = text("hertz_millisecs");
    }
    if (!what)
        return 0;
    Plan p = {0};
    int total = 0;
    if (typeOf(what) == dictionaries) {
        P list = valueOf(what, pattern);
        for (long i = 0; list && i + 1 < items(list) && p.count < STEPS - 2; i += 2) {
            P on = item(list, i);
            float level = typeOf(on) == dictionaries ? number(valueOf(on, intensity), 65536) / 65536.f : number(on, 0) != 0;
            int ms = number(item(list, i + 1), 0);
            add(&p, level < 0 ? 0 : level > 1 ? 1 : level, ms);
            total += ms;
        }
        p.again = p.count && number(valueOf(what, repeat), 0);
    } else if ((total = number(what, 0)) > 0) {
        add(&p, 1, total);
    }
    if (!p.again)
        add(&p, 0, 20);
    dispatch_async(queue, ^{
        if ((total > 0 || humming) && wake(total))
            hum(&p);
    });
    return 0;
}
static P vibrator(const char *name) {
    P (*matching)(const char *) = dlsym(RTLD_DEFAULT, strcmp(name, "vibrator") ? "IOServiceNameMatching" : "IOServiceMatching");
    return matching(strcmp(name, "vibrator") ? name : "IOPlatformExpertDevice"); // any entry that exists will do
}

// Points an import of CoreMedia, the only place that knows the vibrator, to a function of this file
static void replace(const struct mach_header *h, intptr_t slide, const char *name, const void *function) {
    const struct load_command *c = (const void *)(h + 1);
    const struct symtab_command *symbols = 0;
    const struct dysymtab_command *dynamic = 0;
    const char *link = 0;
    for (U i = 0; i < h->ncmds; i++, c = (const void *)((const char *)c + c->cmdsize)) {
        const struct segment_command *s = (const void *)c;
        if (c->cmd == LC_SYMTAB)
            symbols = (const void *)c;
        else if (c->cmd == LC_DYSYMTAB)
            dynamic = (const void *)c;
        else if (c->cmd == LC_SEGMENT && !strcmp(s->segname, "__LINKEDIT"))
            link = (const char *)(s->vmaddr + slide - s->fileoff);
    }
    if (!symbols || !dynamic || !link)
        return;
    const struct nlist *table = (const void *)(link + symbols->symoff);
    const U *indirect = (const void *)(link + dynamic->indirectsymoff);
    c = (const void *)(h + 1);
    for (U i = 0; i < h->ncmds; i++, c = (const void *)((const char *)c + c->cmdsize)) {
        const struct segment_command *s = (const void *)c;
        const struct section *e = (const void *)(s + 1);
        for (U k = 0; c->cmd == LC_SEGMENT && k < s->nsects; k++, e++)
            if ((e->flags & 255) == S_LAZY_SYMBOL_POINTERS || (e->flags & 255) == S_NON_LAZY_SYMBOL_POINTERS)
                for (U j = 0; j < e->size / 4; j++) {
                    U symbol = indirect[e->reserved1 + j];
                    if (symbol < symbols->nsyms && !strcmp(link + symbols->stroff + table[symbol].n_un.n_strx, name))
                        ((const void **)(e->addr + slide))[j] = function;
                }
    }
}
static void stand_in(void) {
    U (*count)(void) = dlsym(RTLD_DEFAULT, "_dyld_image_count");
    const char *(*path)(U) = dlsym(RTLD_DEFAULT, "_dyld_get_image_name");
    const struct mach_header *(*header)(U) = dlsym(RTLD_DEFAULT, "_dyld_get_image_header");
    intptr_t (*slide)(U) = dlsym(RTLD_DEFAULT, "_dyld_get_image_vmaddr_slide");
    for (U i = 0; count && path && header && slide && i < count(); i++)
        if (!strcmp(path(i), "/System/Library/Frameworks/CoreMedia.framework/CoreMedia")) {
            replace(header(i), slide(i), "_IORegistryEntrySetCFProperties", vibrate);
            replace(header(i), slide(i), "_IOServiceNameMatching", vibrator);
        }
}
// iOS 6 has looked for the vibrator before this library was there. Its code needs a thread with a run loop.
static P vibrator_thread(P unused) {
    int (*initialize)(P) = dlsym(RTLD_DEFAULT, "FigVibratorInitialize");
    P (*loop)(void) = dlsym(RTLD_DEFAULT, "CFRunLoopGetCurrent");
    void (*run)(void) = dlsym(RTLD_DEFAULT, "CFRunLoopRun");
    if (initialize && loop && run && !initialize(loop()))
        run();
    return 0;
}

__attribute__((constructor)) static void begin(void) {
    if (strcmp(getprogname(), "mediaserverd"))
        return;
    queue = dispatch_queue_create("com.skeuse.haptic", 0);
    typeOf = dlsym(RTLD_DEFAULT, "CFGetTypeID");
    stand_in();
    later(3000, ^{
        static int token[FEELS];
        U (*listen)(const char *, int *, P, void (^)(int)) = dlsym(RTLD_DEFAULT, "notify_register_dispatch");
        prepare();
        static int settings;
        read_settings();
        if (listen)
            listen("com.skeuse.haptic.settings", &settings, queue, ^(int t) { read_settings(); });
        for (int i = 0; listen && i < FEELS; i++) {
            char name[48];
            snprintf(name, sizeof name, "com.skeuse.haptic.%s", feels[i].name);
            listen(name, &token[i], queue, ^(int t) { play(i); });
        }
        int (*thread)(P *, P, P (*)(P), P) = dlsym(RTLD_DEFAULT, "pthread_create");
        P made;
        if (thread)
            thread(&made, 0, vibrator_thread, 0);
    });
}
