// Runs the library on a Mac, with small stand-ins for what it sits on in Safari.
// xcrun clang -fno-objc-arc -w tools/profiles/test_profiles.m -framework Foundation -o /tmp/test_profiles && /tmp/test_profiles
#include "SkeuseProfiles.m"
extern int printf(const char *, ...), strcmp(const char *, const char *), memcmp(const void *, const void *, unsigned long);
extern void *malloc(unsigned long), *memset(void *, int, unsigned long), *memcpy(void *, const void *, unsigned long);
extern void *objc_autoreleasePoolPush(void);

@interface NSObject (More)
+ (id)new;
+ (id)stringWithUTF8String:(const char *)text;
- (id)stringByAppendingPathComponent:(id)name;
- (id)stringByDeletingLastPathComponent;
+ (id)fileURLWithPath:(id)path;
+ (id)dataWithBytes:(const void *)bytes length:(unsigned long)length;
- (BOOL)writeToFile:(id)path atomically:(BOOL)whole;
- (BOOL)fileExistsAtPath:(id)path;
- (BOOL)createDirectoryAtPath:(id)path withIntermediateDirectories:(BOOL)all attributes:(id)attributes error:(id *)error;
+ (id)currentRunLoop;
+ (id)dateWithTimeIntervalSinceNow:(double)seconds;
- (void)runUntilDate:(id)date;
@end

static int faults, asked, shown, told, readable = 1, moved;
static const char *title, *asked_name;
static id asked_data;

@implementation MCProfileConnection
+ (id)sharedConnection { static id one; return one = one ?: [self new]; }
- (id)queueFileDataForAcceptance:(id)data originalFileName:(id)name outError:(id *)error {
    asked++;
    asked_name = [name UTF8String];
    asked_data = data;
    return readable ? name : 0;
}
@end
@interface Page : NSObject @end
@implementation Page
- (void)documentInteractionControllerDidEndPreview:(id)controller { told++; }
@end
@implementation UIDocumentInteractionController
static id url, page;
- (id)URL { return url; }
- (id)delegate { return page; }
- (BOOL)presentPreviewAnimated:(BOOL)animated { shown++; moved = animated; return 0; }
@end

static void check(int right, const char *what) {
    if (!right) {
        faults++;
        printf("%s: %s\n", title, what);
    }
}

static id folder, files;

// What Safari does with a file that has arrived. A file for Settings goes there, is gone afterwards, and Safari hears that it's over.
static void open_file(const char *name, const void *bytes, unsigned long length, int for_settings) {
    title = name;
    id path = [folder stringByAppendingPathComponent:[objc_getClass("NSString") stringWithUTF8String:name]];
    if (bytes)
        [[objc_getClass("NSData") dataWithBytes:bytes length:length] writeToFile:path atomically:YES];
    url = [objc_getClass("NSURL") fileURLWithPath:path];
    asked = shown = told = moved = 0;
    BOOL done = [[UIDocumentInteractionController new] presentPreviewAnimated:YES];
    check(!told, "Safari heard that it's over while it was still opening the file");
    [[objc_getClass("NSRunLoop") currentRunLoop] runUntilDate:[objc_getClass("NSDate") dateWithTimeIntervalSinceNow:0.02]];
    int went = for_settings && readable;
    check(done == went, went ? "Safari looks for an app" : "Safari thinks the file is open");
    check(asked == for_settings, for_settings ? "Settings wasn't asked" : "went to Settings");
    check(shown == !went && moved == !went, went ? "also opened as a document" : "wasn't opened as before");
    check(told == (went && page), went ? "Safari doesn't open another file after this" : "Safari heard that it's over");
    check(!bytes || [files fileExistsAtPath:path] == !went, went ? "the file is still there" : "the file is gone");
    if (went && asked)
        check(!strcmp(asked_name, name) && [asked_data length] == length && !memcmp([asked_data bytes], bytes, length), "other data or another name");
    [files removeItemAtPath:path error:0];
}

int main(int count, char **arguments) {
    objc_autoreleasePoolPush();
    files = [objc_getClass("NSFileManager") defaultManager];
    folder = [[[objc_getClass("NSString") stringWithUTF8String:arguments[0]] stringByDeletingLastPathComponent] stringByAppendingPathComponent:@"profiles-test"];
    [files createDirectoryAtPath:folder withIntermediateDirectories:YES attributes:0 error:0];
    page = [Page new];
#define FILE(name, text, for_settings) open_file(name, text, sizeof text - 1, for_settings)
    static const char profile[] = "<?xml version=\"1.0\"?><plist><dict><key>PayloadIdentifier</key><string>a</string><key>PayloadType</key>"
                                  "<string>Configuration</string><key>PayloadUUID</key><string>b</string></dict></plist>";
    static const char certificate[] = "-----BEGIN CERTIFICATE-----\nMIIB\n-----END CERTIFICATE-----\n";
    FILE("reminders.mobileconfig", profile, 1);
    FILE("Profile.MobileConfig", "\x30\x82\x01\x00 signed", 1);
    FILE("download", profile, 1);
    FILE("signed", "\x30\x82\x04\x00\x06PayloadIdentifier\0\x01PayloadUUID\0PayloadType\0", 1);
    FILE("office.cer", "\x30\x82\x01\x00\x01", 1);
    FILE("OFFICE.CRT", "\x30\x82\x01\x00\x03", 1);
    FILE("mine.p12", "\x30\x82\x01\x00\x02", 1);
    FILE("authority", certificate, 1);
    FILE("paper.pdf", "%PDF-1.4 PayloadType", 0);
    FILE("notes", "A PayloadType and a PayloadIdentifier, but nothing else", 0);
    FILE("list", "A PayloadType and a PayloadUUID, but nothing else", 0);
    FILE("names", "A PayloadIdentifier and a PayloadUUID, but nothing else", 0);
    FILE("short", "-----BEGIN", 0);
    FILE("letter", "Look at this: -----BEGIN CERTIFICATE-----", 0);
    FILE("song.cera", "abc", 0);
    FILE("empty.mobileconfig", "", 0);
    open_file("missing.mobileconfig", 0, 0, 0);
    readable = 0;
    FILE("broken.mobileconfig", "no profile", 1);
    readable = 1;
    char *large = memset(malloc(LARGEST + 1), ' ', LARGEST + 1);
    memcpy(large, profile, sizeof profile - 1);
    open_file("largest", large, LARGEST, 1);
    open_file("larger.mobileconfig", large, LARGEST + 1, 0);
    page = 0;
    FILE("nobody.mobileconfig", profile, 1);
    [files removeItemAtPath:folder error:0];
    printf(faults ? "%d faults\n" : "Profiles: every file went to the right place\n", faults);
    return faults != 0;
}
