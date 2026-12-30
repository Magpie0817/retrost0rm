#include "Gain.h"
#include "dsp.h"
typedef int (*Proc)(U, const void *, const List *, const void *, List *, const void *, P);
typedef int (*Create)(U, Proc, P, P *);
typedef int (*Destroy)(U, P);
extern int earpiece_opens(U, Proc, P, State *, Proc *);
extern void earpiece_opened(P, int), earpiece_closed(U, P);
typedef struct {
    Proc callback;
    P client;
    P tag;
    U dev, bits, gain;
    U first, buffers;
    U has_level, updates, live;
    uint64_t started, published;
    State *state;
    Split split;
} Speaker;
static Speaker speakers[8];
static const char *core = "/System/Library/Frameworks/CoreAudio.framework/CoreAudio";
static int output(U dev, const void *now, const List *in, const void *it, List *out, const void *ot,
                  P ctx) {
    Speaker *p = ctx;
    int rc = p->callback(dev, now, in, it, out, ot, p->client);
    if (!rc && out && p->dev == dev) {
        State *s = p->state;
        U v = s->level;
        uint64_t now = mach_absolute_time();
        U updates = s->updates;
        if (updates != p->updates) {
            p->updates = updates;
            p->published = now;
            p->live = 1;
        }
        int fresh = s->magic == FLAG && v <= GAIN_ONE &&
                    ((U)now - s->tick) < LEVEL_TIMEOUT_TICKS &&
                    now - p->published < LEVEL_TIMEOUT_TICKS;
        U route = s->speaker, target;
        if (route == 2 && !p->live)
            route = 0;
        if (fresh) {
            target = route == 2 ? GAIN_ONE : taper(v);
            if (route != 1 && route != 2 && target > GAIN_FALLBACK)
                target = GAIN_FALLBACK;
        } else if (p->has_level) {
            target = p->gain < GAIN_FALLBACK ? p->gain : GAIN_FALLBACK;
        } else {
            // Give Level three seconds to publish before using reduced-volume fallback.
            target = now - p->started < LEVEL_TIMEOUT_TICKS ? 0 : GAIN_FALLBACK;
        }
        // Only the speaker's part of the list.
        _Alignas(List) char room[sizeof(List) + sizeof(Buffer)] = {0};
        List *own = (List *)room;
        for (U i = p->first; i < out->count && own->count < p->buffers; i++)
            own->b[own->count++] = out->b[i];
        s->nb = out->count;
        if (own->count) {
            s->bytes = own->b[0].bytes;
            s->bufferchannels = own->b[0].channels;
        }
        U active = 0, n = render(own, p->bits, p->gain, target, route == 2 ? 0 /* headphones */ : &p->split, &active);
        if (n) {
            p->gain = target;
            p->has_level |= fresh;
            s->callbacks++;
            s->frames += n;
            s->applied = target;
            s->nonzero += active;
        }
    }
    return rc;
}
static int property(P h, U dev, U selector, U scope, P data, U sz) {
    int (*get)(U, U *, U, P, U *, P) = dlsym(h, "AudioObjectGetPropertyData");
    U attr[3] = {selector, scope, 0}, got = sz;
    return get && !get(dev, attr, 0, 0, &got, data) && got == sz;
}
// Every route gets a combined device of its own ("VAD Aggregate Device UID 1", 2, 3 ...). With the microphone in
// it, the codec's one-channel stream comes first, and in a call the modem's. Only the speaker has two channels.
static int speaker(P h, U dev, Format *f, U *first) {
    int (*get)(U, U *, U, P, U *, P) = dlsym(h, "AudioObjectGetPropertyData");
    U attr[3] = {'stm#', 'outp', 0}, streams[8], size = sizeof streams;
    if (!get || get(dev, attr, 0, 0, &size, streams))
        return 0;
    *first = 0;
    for (U i = 0; i < size / sizeof *streams; i++) {
        if (!property(h, streams[i], 'sfmt', 'glob', f, sizeof *f))
            return 0;
        if (f->channels == 2)
            return f->format == 'lpcm' && f->bits == 16 && (f->flags & 7) == 4 &&
                   f->bpf == ((f->flags & 32) ? 2 : 4);
        *first += (f->flags & 32) ? f->channels : 1;
    }
    return 0;
}
static State *state;
int AudioDeviceCreateIOProcID(U dev, Proc proc, P arg, P *result) {
    P h = dlopen(core, RTLD_LAZY | RTLD_LOCAL);
    Create create = h ? dlsym(h, "AudioDeviceCreateIOProcID") : 0;
    if (!create || create == AudioDeviceCreateIOProcID)
        return -1;
    if (!state)
        state = mapState();
    State *s = state;
    P uid = 0;
    char name[48] = {0};
    Format f = {0};
    if (s && proc && result && property(h, dev, 'uid ', 'glob', &uid, sizeof uid) && uid) {
        CFStringGetCString(uid, name, sizeof name, 0x08000100);
        CFRelease(uid);
        s->starts++;
        U first = 0;
        if ((!strncmp(name, "VAD Aggregate Device UID ", 25) || !strcmp(name, "Speaker")) &&
            speaker(h, dev, &f, &first)) {
            memcpy(s->uid, name, sizeof name);
            s->fmt = f.format;
            s->flags = f.flags;
            s->bits = f.bits;
            s->channels = f.channels;
            for (int i = 0; i < 8; i++) {
                Speaker *p = &speakers[i];
                if (!__sync_bool_compare_and_swap(&p->dev, 0, dev))
                    continue;
                p->callback = proc;
                p->client = arg;
                p->bits = f.bits;
                p->first = first;
                p->buffers = (f.flags & 32) ? 2 : 1;
                p->gain = 0;
                p->has_level = 0;
                p->live = 0;
                p->started = mach_absolute_time();
                p->published = p->started;
                p->updates = s->updates;
                p->state = s;
                memset(&p->split, 0, sizeof p->split);
                int rc = create(dev, output, p, result);
                if (rc)
                    p->dev = 0;
                else
                    p->tag = *result;
                return rc;
            }
        }
        Proc with;
        if (!strncmp(name, "VAD Aggregate Device UID ", 25) && !speaker(h, dev, &f, &first) &&
            earpiece_opens(dev, proc, arg, s, &with)) {
            int rc = create(dev, with, 0, result);
            earpiece_opened(rc ? 0 : *result, rc);
            return rc;
        }
    }
    return create(dev, proc, arg, result);
}
int AudioDeviceDestroyIOProcID(U dev, P id) {
    P h = dlopen(core, RTLD_LAZY | RTLD_LOCAL);
    Destroy destroy = h ? dlsym(h, "AudioDeviceDestroyIOProcID") : 0;
    if (!destroy || destroy == AudioDeviceDestroyIOProcID)
        return -1;
    int r = destroy(dev, id);
    if (!r)
        earpiece_closed(dev, id);
    if (!r)
        for (int i = 0; i < 8; i++)
            if (speakers[i].dev == dev && speakers[i].tag == id) {
                speakers[i].tag = 0;
                __sync_lock_release(&speakers[i].dev);
            }
    if (state)
        state->ends++;
    return r;
}
