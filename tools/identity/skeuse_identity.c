/* skeuse_identity [FILE | check] : gives iOS 6 this phone's own device certificate and key.
 *
 * Push notifications, iMessage and FaceTime need the pair Apple made for this very phone. iOS 6 can't get one any more,
 * so it is saved on iOS 15 and the installer leaves it in FILE, a property list with "certificate" and "key" (DER, the
 * key as PKCS#1). At the next start this program moves it into the keychain and deletes FILE. Without FILE it reads
 * standard input. Nothing changes unless both belong together. check only says what is there. Never prints a value.
 */
#include <CoreFoundation/CoreFoundation.h>
#include <errno.h>
#include <fcntl.h>
#include <notify.h>
#include <stdio.h>
#include <string.h>
#include <unistd.h>

typedef const void *Ref;
extern const CFStringRef kSecClass, kSecClassIdentity, kSecAttrAccessGroup, kSecAttrLabel, kSecValueRef, kSecReturnRef;
extern int SecItemAdd(CFDictionaryRef, CFTypeRef *), SecItemDelete(CFDictionaryRef), SecItemCopyMatching(CFDictionaryRef, CFTypeRef *);
extern Ref SecCertificateCreateWithData(CFAllocatorRef, CFDataRef), SecCertificateCopyPublicKey(Ref);
extern CFDataRef SecCertificateCopyData(Ref);
extern Ref SecKeyCreateRSAPrivateKey(CFAllocatorRef, const uint8_t *, CFIndex, uint32_t);
extern int SecKeyRawSign(Ref, uint32_t, const uint8_t *, size_t, uint8_t *, size_t *);
extern int SecKeyRawVerify(Ref, uint32_t, const uint8_t *, size_t, const uint8_t *, size_t);
extern Ref SecIdentityCreate(CFAllocatorRef, Ref, Ref);
extern int SecIdentityCopyCertificate(Ref, Ref *), SecIdentityCopyPrivateKey(Ref, Ref *);

enum { PKCS1 = 1, SHA1_PADDING = 0x8002, NOT_FOUND = -25300, OTHER = 1 };

/* The two items Apple's own apsd and lockdownd keep. */
static const struct { CFStringRef group, label; const char *name; } ITEMS[] = {
    {CFSTR("com.apple.apsd"), CFSTR("APSClientIdentity"), "push"},
    {CFSTR("lockdown-identities"), CFSTR("com.apple.lockdown.identity.activation"), "activation"},
};

static int belong(Ref certificate, Ref key) {
    static const uint8_t digest[20] = "do these two match?";
    uint8_t signature[512];
    size_t size = sizeof signature;
    Ref open = certificate && key ? SecCertificateCopyPublicKey(certificate) : NULL;
    int good = open && !SecKeyRawSign(key, SHA1_PADDING, digest, sizeof digest, signature, &size) &&
               !SecKeyRawVerify(open, SHA1_PADDING, digest, sizeof digest, signature, size);
    if (open) CFRelease(open);
    return good;
}

static CFMutableDictionaryRef item(int i) {
    CFMutableDictionaryRef d = CFDictionaryCreateMutable(NULL, 0, &kCFTypeDictionaryKeyCallBacks, &kCFTypeDictionaryValueCallBacks);
    CFDictionarySetValue(d, kSecAttrAccessGroup, ITEMS[i].group);
    CFDictionarySetValue(d, kSecAttrLabel, ITEMS[i].label);
    return d;
}

/* 0 = a working pair (the wanted one, if there is a choice), OTHER = something else, or the keychain's error. */
static int look(int i, CFDataRef wanted) {
    CFMutableDictionaryRef query = item(i);
    CFDictionarySetValue(query, kSecClass, kSecClassIdentity);
    CFDictionarySetValue(query, kSecReturnRef, kCFBooleanTrue);
    CFTypeRef found = NULL;
    Ref certificate = NULL, key = NULL;
    int error = SecItemCopyMatching(query, &found);
    CFRelease(query);
    if (error || !found) return error ? error : NOT_FOUND;
    SecIdentityCopyCertificate(found, &certificate);
    SecIdentityCopyPrivateKey(found, &key);
    CFDataRef data = certificate ? SecCertificateCopyData(certificate) : NULL;
    return belong(certificate, key) && (!wanted || (data && CFEqual(data, wanted))) ? 0 : OTHER;
}

static int check(void) {
    int bad = 0;
    for (int i = 0; i < 2; i++) {
        int state = look(i, NULL);
        const char *text = state == 0 ? "there, certificate and key belong together" : state == NOT_FOUND ? "nothing there" :
                           state == OTHER ? "there, but it doesn't work" : "not readable";
        printf("%s: %s (%d)\n", ITEMS[i].name, text, state);
        bad |= state != 0;
    }
    return bad;
}

static int store(int i, Ref identity, CFDataRef certificate) {
    int state = look(i, certificate);
    if (!state) return printf("%s: was there already\n", ITEMS[i].name), 0;
    if (state != NOT_FOUND) {
        CFMutableDictionaryRef old = item(i);
        CFDictionarySetValue(old, kSecClass, kSecClassIdentity);
        printf("%s: the old one is replaced (%d)\n", ITEMS[i].name, SecItemDelete(old));
        CFRelease(old);
    }
    CFMutableDictionaryRef new = item(i);
    CFDictionarySetValue(new, kSecValueRef, identity);
    state = SecItemAdd(new, NULL);
    CFRelease(new);
    if (!state) state = look(i, certificate);
    printf("%s: %s (%d)\n", ITEMS[i].name, state ? "FAILED" : "ready", state);
    return state;
}

static CFDataRef read_all(int file) {
    static uint8_t buffer[65536];
    size_t size = 0;
    ssize_t n;
    while (size < sizeof buffer && (n = read(file, buffer + size, sizeof buffer - size)) > 0) size += (size_t)n;
    return size < sizeof buffer ? CFDataCreate(NULL, buffer, (CFIndex)size) : NULL;
}

static CFDataRef part(CFDictionaryRef saved, CFStringRef name) {
    CFTypeRef value = CFDictionaryGetValue(saved, name);
    return value && CFGetTypeID(value) == CFDataGetTypeID() ? value : NULL;
}

int main(int count, char **argument) {
    const char *path = count == 2 ? argument[1] : NULL;
    if (path && !strcmp(path, "check")) return check();
    int file = path ? open(path, O_RDONLY) : 0;
    if (file < 0 && errno == ENOENT) return 0;
    CFDataRef raw = file < 0 ? NULL : read_all(file);
    CFDictionaryRef saved = raw ? CFPropertyListCreateWithData(NULL, raw, kCFPropertyListImmutable, NULL, NULL) : NULL;
    if (!saved || CFGetTypeID(saved) != CFDictionaryGetTypeID()) return puts("no saved identity"), 2;
    CFDataRef public = part(saved, CFSTR("certificate")), private = part(saved, CFSTR("key"));
    if (!public || !private) return puts("the saved identity is incomplete"), 2;
    Ref certificate = SecCertificateCreateWithData(NULL, public);
    Ref key = SecKeyCreateRSAPrivateKey(NULL, CFDataGetBytePtr(private), CFDataGetLength(private), PKCS1);
    if (!belong(certificate, key)) return puts("certificate and key don't belong together, nothing changed"), 3;
    Ref identity = SecIdentityCreate(NULL, certificate, key);
    int failed = store(0, identity, public) != 0;
    failed |= store(1, identity, public) != 0;
    notify_post("com.apple.mobile.lockdown.activation_identity_changed");
    if (!failed && path && unlink(path)) failed = printf("%s is still there\n", path);
    return failed ? 1 : 0;
}
