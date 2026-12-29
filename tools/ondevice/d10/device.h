// Access to the kernel's audio devices from inside mediaserverd, for Haptic.c and Earpiece.c
static int (*get)(U, const U *, U, const void *, U *, P), (*set)(U, const U *, U, const void *, U, const void *);
static int (*startDevice)(U, P), (*stopDevice)(U, P), (*createProc)(U, P, P, P *);

static int read32(U object, U selector, U scope, U *value) {
    U a[3] = {selector, scope, 0}, size = 4;
    return !get(object, a, 0, 0, &size, value) && size == 4;
}
static int write32(U object, U selector, U value) {
    U a[3] = {selector, 'glob', 0};
    return !set(object, a, 0, 0, 4, &value);
}
static P text(const char *s) { return CFStringCreateWithCString(0, s, 0x08000100); }
static int open_audio(void) {
    P core = dlopen("/System/Library/Frameworks/CoreAudio.framework/CoreAudio", RTLD_LAZY | RTLD_LOCAL);
    return core && (createProc = dlsym(core, "AudioDeviceCreateIOProcID")) && (get = dlsym(core, "AudioObjectGetPropertyData")) &&
           (set = dlsym(core, "AudioObjectSetPropertyData")) && (startDevice = dlsym(core, "AudioDeviceStart")) &&
           (stopDevice = dlsym(core, "AudioDeviceStop"));
}
// The kernel's device with this name
static U find_device(const char *wanted) {
    U class;
    for (U id = 2; id < 400; id++) {
        P uid = 0;
        char name[32] = "";
        if (!read32(id, 'clas', 'glob', &class) || class != 'rdev' || !read32(id, 'uid ', 'glob', (U *)&uid) || !uid)
            continue;
        CFStringGetCString(uid, name, sizeof name, 0x08000100);
        CFRelease(uid);
        if (!strcmp(name, wanted))
            return id;
    }
    return 0;
}
// These devices cannot be opened directly, only as part of a group device. The plug-in 'aplg' makes one.
static U make_group(const char *device, const char *id_of_group) {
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
    put(part, text("uid"), text(device));
    P parts = array(0, &part, 1, a), sets = array(0, &parts, 1, a);
    put(whole, text("uid"), text(id_of_group));
    put(whole, text("name"), text(device));
    put(whole, text("master"), text(device));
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
// A new group needs a moment. Starting it before it has its format brings mediaserverd down.
static int group_ready(U group, double rate, U channels) {
    for (int i = 0; i < 40; i++) {
        U a[3] = {'sfmt', 'glob', 0}, size = sizeof(Format), out = 0;
        Format f = {0};
        if (read32(group, 'stm#', 'outp', &out) && !get(out, a, 0, 0, &size, &f) && f.rate == rate && f.format == 'lpcm' &&
            f.bits == 16 && f.channels == channels)
            return 1;
        usleep(50000);
    }
    return 0;
}
// Makes this process the owner. Setting that twice would give the device back.
static void own(U device) {
    U owner;
    if (read32(device, 'oink', 'glob', &owner) && owner != (U)getpid())
        write32(device, 'oink', getpid());
}
