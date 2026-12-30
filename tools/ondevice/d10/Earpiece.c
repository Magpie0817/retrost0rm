// The earpiece. On the iPhone 5 it hangs on the codec, so iOS 6 plays calls there. The iPhone 7's codec has none:
// its earpiece is the upper loudspeaker, on a device of its own that only runs at 48000 Hz. This takes the sound
// iOS 6 has for the earpiece and plays it there, quietly enough for an ear. In a call on the loudspeaker iOS 6 uses
// the same way (overlay.py), and this plays loudly on both speakers.
#include "Gain.h"
#include "dsp.h"
#include "bridge.h"
#include "device.h"
extern P dispatch_queue_create(const char *, P);
extern uint64_t dispatch_time(uint64_t, int64_t);
extern void dispatch_after(uint64_t, P, void (^)(void)), dispatch_async(P, void (^)(void));

enum { RATE = 48000, BUFFER = 256, UPPER = 1 /* the driver's order: BotS, TopS */, MS = 24000 /* clock ticks */ };
#define LOUDEST -9. // dB at full volume. At 0 dB the same speaker fills a room.
#define SOFTEST -30.

typedef int (*Proc)(U, const void *, const List *, const void *, List *, const void *, P);
static struct {
    Proc callback;
    P client, tag;
    volatile U dev;
    volatile U rate; // iOS 6 can change it while the device is open
    U wide[4];       // streams with 24 bits in 32
    volatile uint64_t last;
} call;
static Bridge bridge;
static State *state;
static P queue, proc;
static U speaker, stream, group, was_active, running;
static volatile float goal;
static volatile int loud, fresh_start;
static int watching;
static double (*power)(double, double);

// How loud every stream is, in the second page of the shared file, for "Level status" and tests
static void note(int slot, const Buffer *b, int wide) {
    Meter *m = meter(state);
    U top = 0, old = m->b[slot].now;
    for (U i = 0; b->data && i < b->bytes / (wide ? 4 : 2) && i < 8192; i++) {
        int v = wide ? ((const int *)b->data)[i] >> 8 : ((const int16_t *)b->data)[i];
        U size = v < 0 ? -v : v;
        if (size > top)
            top = size;
    }
    old -= old >> 6;
    m->b[slot].channels = b->channels;
    m->b[slot].bytes = b->bytes;
    m->b[slot].now = top > old ? top : old;
    if (top > m->b[slot].max)
        m->b[slot].max = top;
}

// The audio thread of the call: iOS 6 fills the codec's stream, the first one
static int listen(U dev, const void *now, const List *in, const void *it, List *out, const void *ot, P context) {
    int rc = call.callback(dev, now, in, it, out, ot, call.client);
    for (U i = 0; in && i < in->count && i < 4; i++)
        note(i, &in->b[i], call.wide[i]);
    for (U i = 0; out && i < out->count && i < 2; i++)
        note(4 + i, &out->b[i], 0);
    if (!rc && out && out->count && out->b[0].data && out->b[0].channels == 1) {
        bridge_write(&bridge, out->b[0].data, out->b[0].bytes / 2);
        memset(out->b[0].data, 0, out->b[0].bytes); // the microphone picks it up inside the codec, as an echo
    }
    meter(state)->calls++;
    call.last = mach_absolute_time();
    return rc;
}
// The audio thread of the speaker
static int play(U dev, const void *now, const List *in, const void *it, List *out, const void *ot, P context) {
    static U rate;
    static Split split;
    if (!out || !out->count || !out->b[0].data || out->b[0].channels != 2)
        return 0;
    if (fresh_start || rate != call.rate) {
        fresh_start = 0;
        bridge_reset(&bridge, rate = call.rate, RATE);
        memset(&split, 0, sizeof split);
    }
    int both = loud;
    bridge_read(&bridge, out->b[0].data, out->b[0].bytes / 4, 2, UPPER, both, goal);
    if (both)
        render(out, 16, GAIN_ONE, GAIN_ONE, &split, &(U){0});
    note(7, &out->b[0], 0);
    meter(state)->dry = bridge.dry;
    return 0;
}

static int prepare(void) {
    if (speaker)
        return 1;
    U found = open_audio() ? find_device("Speaker") : 0;
    if (!found || !read32(found, 'stm#', 'outp', &stream) || (!group && !(group = make_group("Speaker", "com.skeuse.earpiece"))) ||
        !group_ready(group, RATE, 2))
        return 0;
    write32(group, 'fsiz', BUFFER);
    if (createProc(group, play, 0, &proc))
        return 0;
    speaker = found;
    return 1;
}
static void stop(void) {
    stopDevice(group, proc);
    if (!was_active)
        write32(stream, 'sact', 0);
    running = 0;
}
static void start(void) {
    U codec, unused, runs = 0;
    if (!prepare())
        return;
    own(speaker);
    if (!read32(stream, 'sact', 'glob', &was_active))
        was_active = 1;
    if (!was_active)
        write32(stream, 'sact', 1);
    // The amplifier refuses to start while the codec's own output runs. That goes nowhere, so it can stop.
    if ((codec = find_device("Codec")) && read32(codec, 'stm#', 'outp', &unused))
        write32(unused, 'sact', 0), usleep(150000); // it takes a moment
    fresh_start = 1;
    if (startDevice(group, proc))
        return;
    meter(state)->starts++;
    // It reports success even if the kernel said no. Then watch() tries again.
    for (int i = 0; i < 10 && !runs; i++) {
        usleep(10000);
        read32(group, 'goin', 'glob', &runs);
    }
    if (runs)
        running = 1;
    else
        stop();
}
// Follows the volume, and starts and stops the speaker along with the call's device
static void watch(void) {
    uint64_t now = mach_absolute_time();
    int fresh = state->magic == FLAG && (U)now - state->tick < LEVEL_TIMEOUT_TICKS;
    float level = fresh && state->level <= GAIN_ONE ? state->level / (float)GAIN_ONE : .5f;
    int here = call.dev && call.last && now - call.last < 300 * MS && !(fresh && state->speaker == 2 /* headphones */);
    int open = fresh && state->loud && state->speaker == 1;
    if (open)
        goal = level * level; // like all other sound on the loudspeaker, see taper()
    else
        goal = level > 0 ? (float)power(10, (SOFTEST + (LOUDEST - SOFTEST) * level) / 20) : 0;
    loud = open;
    double rate = 0;
    U a[3] = {'nsrt', 'glob', 0}, size = sizeof rate, dev = call.dev;
    if (dev && !get(dev, a, 0, 0, &size, &rate) && rate >= 8000 && rate <= RATE)
        meter(state)->rate = call.rate = (U)rate;
    if (here != (int)running) {
        if (here)
            start();
        else
            stop();
    }
    watching = call.dev || running;
    if (watching)
        dispatch_after(dispatch_time(0, 50 * 1000000), queue, ^{ watch(); });
}

// For Gain.c: whether this device plays to the codec. Then `*with` has to run instead of iOS 6's own procedure.
int earpiece_opens(U dev, P callback, P client, State *s, P *with) {
    U out[4], in[4], size = sizeof out, inputs = sizeof in, a[3] = {'stm#', 'outp', 0}, b[3] = {'stm#', 'inpt', 0}, f[3] = {'sfmt', 'glob', 0};
    Format format = {0};
    if (!queue || !open_audio() || get(dev, a, 0, 0, &size, out) || !size)
        return 0;
    size = sizeof format;
    if (get(out[0], f, 0, 0, &size, &format) || format.format != 'lpcm' || format.bits != 16 || (format.flags & 7) != 4 ||
        format.channels != 1 || format.rate < 8000 || format.rate > RATE || !__sync_bool_compare_and_swap(&call.dev, 0, dev))
        return 0;
    state = s;
    call.callback = callback;
    call.client = client;
    call.rate = format.rate;
    call.last = 0;
    Meter *m = meter(s);
    U starts = m->starts;
    memset(m, 0, sizeof *m);
    m->dev = dev;
    m->rate = call.rate;
    m->starts = starts;
    m->out = 2;
    if (get(dev, b, 0, 0, &inputs, in))
        inputs = 0;
    m->in = inputs / 4;
    for (U i = 0; i < inputs / 4; i++) {
        size = sizeof format;
        call.wide[i] = !get(in[i], f, 0, 0, &size, &format) && format.bits == 24;
    }
    m->magic = METER;
    *with = listen;
    return 1;
}
void earpiece_opened(P tag, int failed) {
    call.tag = tag;
    if (failed) {
        call.dev = 0;
        return;
    }
    dispatch_async(queue, ^{
        if (!watching)
            watch();
    });
}
void earpiece_closed(U dev, P tag) {
    if (call.dev == dev && call.tag == tag) {
        call.tag = 0;
        __sync_lock_release(&call.dev);
    }
}

__attribute__((constructor)) static void begin(void) {
    double (*sine)(double) = dlsym(RTLD_DEFAULT, "sin");
    power = dlsym(RTLD_DEFAULT, "pow");
    if (strcmp(getprogname(), "mediaserverd") || !sine || !power)
        return;
    bridge_init(&bridge, sine);
    queue = dispatch_queue_create("com.skeuse.earpiece", 0);
    dispatch_after(dispatch_time(0, 4000 * 1000000ll), queue, ^{ prepare(); });
}
