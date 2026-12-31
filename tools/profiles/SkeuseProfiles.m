// Profiles and certificates in Safari, when it runs with the engine of WebKit6. That one saves every file it can't show and
// looks for an app that opens it, but no app opens a profile. Apple's Safari gives them to Settings, which shows what they
// are and asks whether to install them. This does the same.
// It's built without an iOS SDK, so this declares what it uses.
typedef signed char BOOL;
typedef struct objc_method *Method;
typedef void (*IMP)(void);
#define YES ((BOOL)1)

extern Class objc_getClass(const char *);
extern Method class_getInstanceMethod(Class, SEL);
extern IMP method_setImplementation(Method, IMP);
extern int strcasecmp(const char *, const char *), strncmp(const char *, const char *, unsigned long);
extern void *memmem(const void *, unsigned long, const void *, unsigned long);
extern unsigned long strlen(const char *);

__attribute__((objc_root_class)) @interface NSObject {
    Class isa;
}
- (BOOL)respondsToSelector:(SEL)selector;
- (void)performSelector:(SEL)selector withObject:(id)object afterDelay:(double)delay;
@end
@interface NSObject (Files)
- (id)path;
- (id)pathExtension;
- (id)lastPathComponent;
- (const char *)UTF8String;
+ (id)defaultManager;
- (id)attributesOfItemAtPath:(id)path error:(id *)error;
- (BOOL)removeItemAtPath:(id)path error:(id *)error;
- (unsigned long long)fileSize;
+ (id)dataWithContentsOfFile:(id)path;
- (const void *)bytes;
- (unsigned)length;
@end
@interface UIDocumentInteractionController : NSObject
- (id)URL;
- (id)delegate;
- (void)documentInteractionControllerDidEndPreview:(id)controller;
@end
@interface MCProfileConnection : NSObject
+ (id)sharedConnection;
- (id)queueFileDataForAcceptance:(id)data originalFileName:(id)name outError:(id *)error;
@end

#define LARGEST (4 << 20)  // a profile of 4 MB would be a very large one

static BOOL contains(const void *bytes, unsigned long length, const char *word) {
    return memmem(bytes, length, word, strlen(word)) != 0;
}

// The name can be missing, for example if the address doesn't end in one. A profile can also be told by its words, signed or not.
static BOOL is_for_settings(const char *extension, const void *bytes, unsigned long length) {
    static const char *const known[] = {"mobileconfig", "cer", "crt", "der", "pem", "p12", "pfx"};
    static const char start[] = "-----BEGIN CERTIFICATE-----";
    for (unsigned i = 0; extension && i < sizeof known / sizeof *known; i++)
        if (!strcasecmp(extension, known[i]))
            return YES;
    return (length > sizeof start && !strncmp(bytes, start, sizeof start - 1)) ||
           (contains(bytes, length, "PayloadType") && contains(bytes, length, "PayloadIdentifier") && contains(bytes, length, "PayloadUUID"));
}

static BOOL (*original)(id, SEL, BOOL);

static BOOL present(UIDocumentInteractionController *self, SEL _cmd, BOOL animated) {
    id path = [[self URL] path], files = [objc_getClass("NSFileManager") defaultManager], data = 0;
    unsigned long long size = path ? [[files attributesOfItemAtPath:path error:0] fileSize] : 0;
    if (size && size <= LARGEST)
        data = [objc_getClass("NSData") dataWithContentsOfFile:path];
    if (!data || !is_for_settings([[path pathExtension] UTF8String], [data bytes], [data length]) ||
        ![[objc_getClass("MCProfileConnection") sharedConnection] queueFileDataForAcceptance:data originalFileName:[path lastPathComponent] outError:0])
        return original(self, _cmd, animated);  // also if Settings can't read it: then Safari says that no app opens this file
    [files removeItemAtPath:path error:0];  // there can be a password in it
    // Settings comes to the front. Safari waits until it hears that this is over, before it opens another file.
    id delegate = [self delegate];
    if ([delegate respondsToSelector:@selector(documentInteractionControllerDidEndPreview:)])
        [delegate performSelector:@selector(documentInteractionControllerDidEndPreview:) withObject:self afterDelay:0];
    return YES;
}

__attribute__((constructor)) static void start(void) {
    Method method = class_getInstanceMethod(objc_getClass("UIDocumentInteractionController"), @selector(presentPreviewAnimated:));
    if (method && objc_getClass("MCProfileConnection"))
        original = (void *)method_setImplementation(method, (IMP)present);
}
