/* read_identity : writes this phone's own device certificate and key to standard output, in the form skeuse_identity
 * reads on iOS 6.
 *
 * For the owner of the phone, as root on iOS 15. Apple's activation makes the pair and iOS 15 keeps it only in its
 * keychain, so it has to be asked for here. The keychain groups are asked for by name: iOS 15 gives a program that may
 * see "*" nothing at all, without an error. What it says goes to standard error and never holds a value.
 */
#include <CoreFoundation/CoreFoundation.h>
#include <stdio.h>
#include <unistd.h>

typedef const void *Ref;
extern const CFStringRef kSecClass, kSecClassIdentity, kSecAttrAccessGroup, kSecAttrLabel, kSecReturnRef;
extern int SecItemCopyMatching(CFDictionaryRef, CFTypeRef *);
extern int SecIdentityCopyCertificate(Ref, Ref *), SecIdentityCopyPrivateKey(Ref, Ref *);
extern Ref SecCertificateCopyKey(Ref), SecKeyCopyPublicKey(Ref);
extern CFDataRef SecCertificateCopyData(Ref), SecKeyCopyExternalRepresentation(Ref, CFErrorRef *);

/* Where iOS 15 keeps it, and the copy of its push service. */
static const struct { CFStringRef group, label; const char *name; } ITEMS[] = {
    {CFSTR("lockdown-identities"), CFSTR("com.apple.lockdown.identity.activation"), "activation"},
    {CFSTR("com.apple.apsd"), CFSTR("APSClientIdentity"), "push"},
};

static CFMutableDictionaryRef dictionary(void) {
    return CFDictionaryCreateMutable(NULL, 0, &kCFTypeDictionaryKeyCallBacks, &kCFTypeDictionaryValueCallBacks);
}

static CFDictionaryRef copy_pair(int i) {
    CFMutableDictionaryRef query = dictionary();
    CFDictionarySetValue(query, kSecClass, kSecClassIdentity);
    CFDictionarySetValue(query, kSecAttrAccessGroup, ITEMS[i].group);
    CFDictionarySetValue(query, kSecAttrLabel, ITEMS[i].label);
    CFDictionarySetValue(query, kSecReturnRef, kCFBooleanTrue);
    CFTypeRef identity = NULL;
    int error = SecItemCopyMatching(query, &identity);
    if (error || !identity) return fprintf(stderr, "%s: nothing there (%d)\n", ITEMS[i].name, error), NULL;
    Ref certificate = NULL, key = NULL;
    SecIdentityCopyCertificate(identity, &certificate);
    SecIdentityCopyPrivateKey(identity, &key);
    CFDataRef public = certificate ? SecCertificateCopyData(certificate) : NULL;
    CFDataRef private = key ? SecKeyCopyExternalRepresentation(key, NULL) : NULL;
    if (!public || !private) return fprintf(stderr, "%s: there, but can't be read\n", ITEMS[i].name), NULL;
    Ref one = SecCertificateCopyKey(certificate), other = SecKeyCopyPublicKey(key);
    CFDataRef a = one ? SecKeyCopyExternalRepresentation(one, NULL) : NULL, b = other ? SecKeyCopyExternalRepresentation(other, NULL) : NULL;
    if (!a || !b || !CFEqual(a, b)) return fprintf(stderr, "%s: certificate and key don't belong together\n", ITEMS[i].name), NULL;
    CFMutableDictionaryRef pair = dictionary();
    CFDictionarySetValue(pair, CFSTR("certificate"), public);
    CFDictionarySetValue(pair, CFSTR("key"), private);
    return fprintf(stderr, "%s: found\n", ITEMS[i].name), pair;
}

int main(void) {
    CFDictionaryRef pair = copy_pair(0);
    if (!pair) pair = copy_pair(1);
    if (!pair) return 1;
    CFDataRef data = CFPropertyListCreateData(NULL, pair, kCFPropertyListBinaryFormat_v1_0, 0, NULL);
    if (!data) return 1;
    const UInt8 *bytes = CFDataGetBytePtr(data);
    for (CFIndex left = CFDataGetLength(data); left > 0;) {
        ssize_t n = write(1, bytes, (size_t)left);
        if (n <= 0) return 1;
        bytes += n;
        left -= n;
    }
    return 0;
}
