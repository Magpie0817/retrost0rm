// Two-factor authentication for iOS 6's own sign-ins: iCloud, iMessage, FaceTime, Game Center, the App Store and iTunes.
//
// iOS 6 sends the Apple ID and its password straight to each of these services. If the account has two-factor
// authentication, they all say that the password is wrong. Since iOS 9 the phone signs in with Apple first, asks for the
// code and gets a token, and that goes to the services in the password's place. This does the same: before iOS 6 sends a
// password, the program skeuse_signin10 gets the token with iOS 10's own service, and the code is asked for here.
//
// Without a token everything goes on as before with the password. So nothing gets worse for an account without two-factor
// authentication, or if Apple's service can't be reached.
// It's built without an iOS SDK, so this declares what it uses.
#include <dlfcn.h>
#include <fcntl.h>
#include <poll.h>
#include <signal.h>
#include <spawn.h>
#include <stdlib.h>
#include <string.h>
#include <sys/file.h>
#include <sys/socket.h>
#include <sys/stat.h>
#include <sys/wait.h>
#include <time.h>
#include "frames.h"

typedef signed char BOOL;
typedef struct objc_method *Method;
typedef struct objc_ivar *Ivar;
typedef void (*IMP)(void);
typedef const void *CFTypeRef;
typedef long CFIndex;
typedef void (^Work)(void);
typedef void (^Answer)(id request, id response, id error);
#define nil ((id)0)

extern Class objc_getClass(const char *), object_getClass(id);
extern Method class_getInstanceMethod(Class, SEL);
extern IMP method_setImplementation(Method, IMP), method_getImplementation(Method);
extern const char *method_getTypeEncoding(Method);
extern BOOL class_addMethod(Class, SEL, IMP, const char *types);
extern Ivar class_getInstanceVariable(Class, const char *), object_getInstanceVariable(id, const char *, void **);
extern long ivar_getOffset(Ivar);
extern id objc_getAssociatedObject(id, const void *);
extern void objc_setAssociatedObject(id, const void *, id, unsigned long);
extern void *objc_autoreleasePoolPush(void);
extern void objc_autoreleasePoolPop(void *);

extern CFTypeRef CFUserNotificationCreate(CFTypeRef, double timeout, unsigned long flags, int *error, CFTypeRef dictionary);
extern int CFUserNotificationReceiveResponse(CFTypeRef, double timeout, unsigned long *flags);
extern CFTypeRef CFUserNotificationGetResponseValue(CFTypeRef, CFTypeRef key, CFIndex index);
extern CFTypeRef CFPropertyListCreateData(CFTypeRef, CFTypeRef list, CFIndex format, unsigned long options, CFTypeRef *error);
extern CFTypeRef CFPropertyListCreateWithData(CFTypeRef, CFTypeRef data, unsigned long options, CFIndex *format, CFTypeRef *error);
extern CFTypeRef CFDataCreate(CFTypeRef, const void *bytes, CFIndex length), CFBundleCreate(CFTypeRef, CFTypeRef url);
extern CFTypeRef CFURLCreateWithFileSystemPath(CFTypeRef, CFTypeRef path, CFIndex style, BOOL folder);
extern CFTypeRef CFBundleCopyLocalizedString(CFTypeRef bundle, CFTypeRef key, CFTypeRef value, CFTypeRef table);
extern const void *CFDataGetBytePtr(CFTypeRef);
extern CFIndex CFDataGetLength(CFTypeRef);
extern void CFRelease(CFTypeRef);

extern unsigned notify_register_check(const char *, int *), notify_get_state(int, unsigned long long *), notify_cancel(int);
extern void dispatch_async(void *queue, Work), dispatch_sync(void *queue, Work), *dispatch_queue_create(const char *, void *);
extern void *dispatch_get_global_queue(long priority, unsigned long flags);

@interface NSObject {
    Class isa;
}
+ (id)dictionary;
+ (id)arrayWithObject:(id)object;
+ (id)numberWithInt:(int)value;
+ (id)errorWithDomain:(id)domain code:(int)code userInfo:(id)info;
+ (id)stringWithFormat:(id)format, ...;
- (id)retain;
- (oneway void)release;
- (id)autorelease;
- (id)mutableCopy;
- (Class)class;
- (BOOL)isKindOfClass:(Class)class;
- (BOOL)respondsToSelector:(SEL)selector;
- (BOOL)isEqualToString:(id)other;
- (unsigned)length;
- (unsigned)hash;
- (unsigned)count;
- (unsigned short)characterAtIndex:(unsigned)index;
- (id)objectAtIndex:(unsigned)index;
- (id)objectForKey:(id)key;
- (void)setObject:(id)object forKey:(id)key;
- (int)intValue;
- (BOOL)boolValue;
// Apple's request for a sign-in to iCloud, and what sends it.
- (id)username;
- (id)password;
- (void)setPassword:(id)password;
- (void)setExecuting:(BOOL)on;
- (void)setFinished:(BOOL)on;
- (void)connection:(id)connection didFailWithError:(id)error;
- (void)performRequestWithHandler:(Answer)handler;
// The app that this is in
+ (id)sharedApplication;
- (unsigned)beginBackgroundTaskWithExpirationHandler:(Work)handler;
- (void)endBackgroundTask:(unsigned)task;
// The page for signing in to Messages and FaceTime
- (void)_startTimeoutWithDuration:(double)seconds;
// The App Store's
- (id)signInResponse;
- (id)userName;
- (id)authenticationContext;
- (BOOL)shouldSuppressDialogs;
// Game Center's
- (void)_authenticateUsername:(id)user password:(id)password validateOnly:(BOOL)only handler:(void (^)(id error))handler;
@end
@interface NSString : NSObject
@end
@interface NSConstantString : NSString
@end

static BOOL is(id object, const char *class) {
    Class c = objc_getClass(class);
    return c && [object isKindOfClass:c];
}
static NSString *string_in(id message, NSString *key) {
    id value = [message objectForKey:key];
    return is(value, "NSString") && [value length] ? value : nil;
}

// --- Dialogs ----------------------------------------------------------------------------------------------------------

enum { PLAIN = 3, SECRET = 1 << 16, OK = 0, OTHER_ONE = 1, THIRD_ONE = 2, CLOSED = 3, NUMBER_PAD = 4, ANSWER_WITHIN = 900 };

typedef struct {
    NSString *name;  // what is written in it while it's empty
    int digits;      // of a code. 0 is for any other text
    BOOL secret;     // a password: it shows dots only
} Field;

// iOS 6's own word for it, in the phone's language.
static NSString *in_the_phones_language(NSString *word) {
    static CFTypeRef interface;
    if (!interface) {
        CFTypeRef url = CFURLCreateWithFileSystemPath(NULL, @"/System/Library/Frameworks/UIKit.framework", 0, 1);
        interface = url ? CFBundleCreate(NULL, url) : NULL;
        if (url)
            CFRelease(url);
    }
    return interface ? [(id)CFBundleCopyLocalizedString(interface, word, word, @"Localizable") autorelease] : word;
}

// Shows a message box and says which button was pressed. If it has a field, *typed gets what's in it.
// iOS 6 leaves such a box only so much room above the keyboard that it can't have more than two buttons.
static int show(NSString *title, NSString *text, NSString *first, NSString *second, NSString *third, const Field *field, NSString **typed) {
    id box = [objc_getClass("NSMutableDictionary") dictionary], array = objc_getClass("NSArray"), number = objc_getClass("NSNumber");
    [box setObject:[title length] ? title : @"Apple ID" forKey:@"AlertHeader"];
    if ([text length])
        [box setObject:text forKey:@"AlertMessage"];
    [box setObject:first forKey:@"DefaultButtonTitle"];
    if (second)
        [box setObject:second forKey:@"AlternateButtonTitle"];
    if (third)
        [box setObject:third forKey:@"OtherButtonTitle"];
    if (field) {
        [box setObject:[array arrayWithObject:field->name ? field->name : @""] forKey:@"TextFieldTitles"];
        [box setObject:[array arrayWithObject:[number numberWithInt:field->digits ? NUMBER_PAD : 0]] forKey:@"KeyboardTypes"];
        // no capital at the start, and nothing gets corrected
        [box setObject:[array arrayWithObject:[number numberWithInt:0]] forKey:@"SBUserNotificationTextAutocapitalizationType"];
        [box setObject:[array arrayWithObject:[number numberWithInt:1]] forKey:@"SBUserNotificationTextAutocorrectionType"];
    } else  // side by side, longer names would be cut off
        [box setObject:[number numberWithInt:1] forKey:@"SBUserNotificationOneButtonPerLine"];
    // iOS 6's setup hides the message boxes of others unless they say this.
    [box setObject:[number numberWithInt:1] forKey:@"SBUserNotificationAllowInSetup"];
    int error = 0;
    unsigned long pressed = CLOSED;
    CFTypeRef shown = CFUserNotificationCreate(NULL, ANSWER_WITHIN, field && field->secret ? PLAIN | SECRET : PLAIN, &error, box);
    if (!shown)
        return CLOSED;
    if (error || CFUserNotificationReceiveResponse(shown, ANSWER_WITHIN + 5, &pressed))
        pressed = CLOSED;
    else if (field)
        *typed = [[(id)CFUserNotificationGetResponseValue(shown, @"TextFieldValues", 0) retain] autorelease];
    CFRelease(shown);
    return pressed & 3;
}

// Only the digits, if it's as many as Apple wants.
static NSString *digits_of(NSString *text, int wanted) {
    char digits[16];
    int count = 0;
    for (unsigned i = 0; i < [text length]; i++) {
        unsigned short c = [text characterAtIndex:i];
        if (c >= '0' && c <= '9') {
            if (count == wanted)
                return nil;
            digits[count++] = (char)c;
        }
    }
    digits[count] = 0;
    return count == wanted ? [objc_getClass("NSString") stringWithFormat:@"%s", digits] : nil;
}

static id answer(NSString *key, id value) {
    id message = [objc_getClass("NSMutableDictionary") dictionary];
    [message setObject:value forKey:key];
    return message;
}
#define YES_TO(key) answer(key, [objc_getClass("NSNumber") numberWithInt:1])

// About how many lines a text takes up. Chinese, Japanese and Korean characters are twice as wide.
static int lines_of(NSString *text, int characters_in_one) {
    int lines = 0, used = 0;
    unsigned length = [text length];
    for (unsigned i = 0; i < length; i++) {
        unsigned short c = [text characterAtIndex:i];
        used += c == '\n' ? 0 : c < 0x1100 ? 1 : 2;
        if (c == '\n' || i + 1 == length) {
            lines += used ? (used + characters_in_one - 1) / characters_in_one : 1;
            used = 0;
        }
    }
    return lines;
}

// A code, or another text such as the password that Apple wants once more
static id ask_for_text(id question, NSString *kind) {
    BOOL is_code = [kind isEqualToString:@"code"];
    int digits = [[question objectForKey:@"digits"] intValue];
    Field field = { string_in(question, @"name"), !is_code ? 0 : digits < 1 || digits > 12 ? 6 : digits, [[question objectForKey:@"secret"] boolValue] };
    NSString *title = string_in(question, @"title"), *text = string_in(question, @"text"), *ok = in_the_phones_language(@"OK");
    // Above the keyboard there's only room for a title and two lines. A longer text gets a box of its own first.
    if (lines_of(title, 28) + lines_of(text, 32) > 3) {
        if (show(title, text, ok, nil, nil, NULL, NULL) != OK)
            return YES_TO(@"cancel");
        text = nil;
    }
    for (;;) {
        NSString *typed = nil;
        if (show(title, text, ok, in_the_phones_language(@"Cancel"), nil, &field, &typed) != OK)
            return YES_TO(@"cancel");
        NSString *wanted = is_code ? digits_of(typed, field.digits) : [typed length] ? typed : nil;
        if (wanted)
            return answer(kind, wanted);
    }
}

// A message box has room for three buttons. The last one is for stopping, so more than two choices take turns.
static id ask_for_choice(id question) {
    id choices = [question objectForKey:@"choices"];
    unsigned count = is(choices, "NSArray") ? [choices count] : 0, at = 0;
    while (at < count) {
        BOOL two = count - at == 2, more = count - at > 2;
        int pressed = show(string_in(question, @"title"), string_in(question, @"text"), in_the_phones_language(@"Cancel"), [choices objectAtIndex:at],
                           two ? [choices objectAtIndex:at + 1] : more ? in_the_phones_language(@"More") : nil, NULL, NULL);
        if (pressed == OTHER_ONE || (pressed == THIRD_ONE && two))
            return answer(@"choice", [objc_getClass("NSNumber") numberWithInt:(int)at + (pressed == THIRD_ONE)]);
        if (pressed != THIRD_ONE)
            break;
        at++;
    }
    return YES_TO(@"cancel");
}

static id reply_to(id question) {
    NSString *kind = string_in(question, @"ask");
    if ([kind isEqualToString:@"code"] || [kind isEqualToString:@"text"])
        return ask_for_text(question, kind);
    if ([kind isEqualToString:@"choose"])
        return ask_for_choice(question);
    show(string_in(question, @"title"), string_in(question, @"text"), in_the_phones_language(@"OK"), nil, nil, NULL, NULL);
    return YES_TO(@"ok");
}

// --- The program that signs in ----------------------------------------------------------------------------------------

enum { ICLOUD = 1, STORE = 2, GAME_CENTER = 6, NETWORK_MS = 150000 };
typedef enum { NO_TOKEN, TOKEN, CANCELLED } Outcome;

#ifndef PROGRAM  // a test has others
#define PROGRAM "/usr/libexec/skeuse_signin10"
#define LAUNCHER "/usr/libexec/skeuse_xpc6launch"
#define LOCK "/private/var/mobile/Library/Caches/com.skeuse.signin.lock"
#define LOG "/private/var/mobile/Library/Logs/skeuse_signin.log"
enum { TURN_MS = 180000 };
#endif

// The app that this is in. A service doesn't have one.
static id this_app(void) { return [objc_getClass("UIApplication") sharedApplication]; }

// Says whether somebody can see a question now: the screen is on and the phone isn't locked.
static BOOL is_used(void) {
    unsigned long long locked = 1, screen = 0;
    int token;
    if (!notify_register_check("com.apple.springboard.lockstate", &token)) {
        notify_get_state(token, &locked);
        notify_cancel(token);
    }
    if (!notify_register_check("com.apple.iokit.hid.displayStatus", &token)) {
        notify_get_state(token, &screen);
        notify_cancel(token);
    }
    return screen && !locked;
}

static BOOL send_message(int file, id message) {
    CFTypeRef data = CFPropertyListCreateData(NULL, message, 200, 0, NULL);
    BOOL sent = data && send_frame(file, CFDataGetBytePtr(data), (size_t)CFDataGetLength(data));
    if (data)
        CFRelease(data);
    return sent;
}

static id receive(int file, char *bytes) {
    struct pollfd wait = { file, POLLIN, 0 };
    if (poll(&wait, 1, NETWORK_MS) != 1)
        return nil;
    size_t length = receive_frame(file, bytes);
    CFTypeRef data = length ? CFDataCreate(NULL, bytes, (CFIndex)length) : NULL;
    id message = data ? (id)CFPropertyListCreateWithData(NULL, data, 0, NULL, NULL) : nil;
    if (data)
        CFRelease(data);
    return is([message autorelease], "NSDictionary") ? message : nil;
}

static pid_t start_program(int file) {
    static char *const program[] = { "skeuse_signin_launch", PROGRAM, NULL };
    // The last one is Apple's own switch, for a sign-in without iOS 10's list of accounts. That doesn't exist here, and
    // without the switch AuthKit would wait for it for ever. com.skeuse.akd10.plist has it as well.
    static char *const surroundings[] = { "HOME=/private/var/mobile", "PATH=/usr/bin:/bin:/usr/sbin:/sbin", "__OSINSTALL_ENVIRONMENT=1", NULL };
    struct stat info;
    int log = open(LOG, O_WRONLY | O_CREAT | O_APPEND | O_NOFOLLOW, 0600);
    if (log >= 0 && (fstat(log, &info) || info.st_size > 100000))
        ftruncate(log, 0);
    if (log < 0)
        log = open("/dev/null", O_WRONLY);
    posix_spawnattr_t attributes;
    posix_spawn_file_actions_t files;
    posix_spawnattr_init(&attributes);
    // The threads of a queue hold signals back, and a program gets that from the thread that starts it. This one has to
    // hear SIGTERM.
    sigset_t none = 0;
    posix_spawnattr_setsigmask(&attributes, &none);
    posix_spawnattr_setflags(&attributes, POSIX_SPAWN_CLOEXEC_DEFAULT | POSIX_SPAWN_SETSIGMASK);
    posix_spawn_file_actions_init(&files);
    posix_spawn_file_actions_adddup2(&files, file, 0);
    posix_spawn_file_actions_adddup2(&files, file, 1);
    posix_spawn_file_actions_adddup2(&files, log, 2);
    pid_t child = 0;
    if (posix_spawn(&child, LAUNCHER, &files, &attributes, program, surroundings))
        child = 0;
    posix_spawn_file_actions_destroy(&files);
    posix_spawnattr_destroy(&attributes);
    close(log);
    return child;
}

// Gets the token that takes the place of the password. It isn't for the main thread: it can take as long as it takes to
// look at the other device and to type the code.
static Outcome sign_in(NSString *user, NSString *password, int service, BOOL quiet, NSString **token) {
    if (![user length] || ![password length])
        return NO_TOKEN;
    // One after the other: after the first one Apple knows this phone, and the next one works without a code. But it doesn't
    // wait for ever, because the one before could be asleep.
    int lock = open(LOCK, O_RDWR | O_CREAT | O_NOFOLLOW | O_CLOEXEC, 0600), ends[2], on = 1;
    for (int waited = 0; lock >= 0 && flock(lock, LOCK_EX | LOCK_NB) && waited < TURN_MS; waited += 100)
        usleep(100000);
    Outcome outcome = NO_TOKEN;
    char *bytes = malloc(LONGEST_FRAME);
    if (bytes && !socketpair(AF_UNIX, SOCK_STREAM, 0, ends)) {
        fcntl(ends[0], F_SETFD, FD_CLOEXEC);
        fcntl(ends[1], F_SETFD, FD_CLOEXEC);
        setsockopt(ends[0], SOL_SOCKET, SO_NOSIGPIPE, &on, sizeof on);
        pid_t child = start_program(ends[1]);
        close(ends[1]);
        if (child) {
            id message = [objc_getClass("NSMutableDictionary") dictionary], number = objc_getClass("NSNumber");
            [message setObject:user forKey:@"user"];
            [message setObject:password forKey:@"password"];
            [message setObject:[number numberWithInt:service] forKey:@"service"];
            [message setObject:[number numberWithInt:quiet] forKey:@"quiet"];
            for (BOOL going = send_message(ends[0], message); going;) {
                id next = receive(ends[0], bytes);
                NSString *got = string_in(next, @"token");
                if (got) {
                    *token = got;
                    outcome = TOKEN;
                } else if ([[next objectForKey:@"cancelled"] boolValue])
                    outcome = CANCELLED;
                going = string_in(next, @"ask") && send_message(ends[0], reply_to(next));
            }
        }
        close(ends[0]);  // The program ends when it notices this.
        // One that is stuck in the kernel can't be waited for: the next sign-in needs the lock.
        int status;
        for (int tenths = 0; child && tenths < 120 && !waitpid(child, &status, WNOHANG); tenths++) {
            if (tenths == 30 || tenths == 100)
                kill(child, tenths == 30 ? SIGTERM : SIGKILL);
            usleep(100000);
        }
    }
    for (volatile char *p = bytes; p && p < bytes + LONGEST_FRAME; p++)
        *p = 0;
    free(bytes);
    if (lock >= 0)
        close(lock);
    return outcome;
}

static IMP replace(const char *class, SEL selector, void *with) {
    Method method = class_getInstanceMethod(objc_getClass(class), selector);
    return method ? method_setImplementation(method, (IMP)with) : NULL;
}

// The same for a class that gets the method from the one above it, which stays as it is.
static IMP replace_here(const char *class, SEL selector, void *with) {
    Method method = class_getInstanceMethod(objc_getClass(class), selector);
    IMP original = method ? method_getImplementation(method) : NULL;
    if (method)
        class_addMethod(objc_getClass(class), selector, (IMP)with, method_getTypeEncoding(method));
    return original;
}

static id cancelled(NSString *domain, int code) {
    return [objc_getClass("NSError") errorWithDomain:domain code:code userInfo:answer(@"NSLocalizedDescription", @"The sign-in was cancelled.")];
}

// --- iCloud: Settings, Mail and iOS 6's setup ----------------------------------------------------------------------------

static char token_key;
static void (*start_request)(id, SEL);
static id (*url_request)(id, SEL), (*url_credential)(id, SEL);

// iOS 6 does this on a thread of its own and waits here until the answer has come.
static void sign_in_and_start(id self, SEL command) {
    id request = nil, app = this_app();
    object_getInstanceVariable(self, "_request", (void **)&request);
    if (!is(request, "AAAuthenticateRequest") || ![[request username] length] || ![[request password] length]) {
        start_request(self, command);
        return;
    }
    void *pool = objc_autoreleasePoolPush();
    // An app sleeps as soon as somebody leaves it, for example to look for the code. This keeps it awake for some minutes.
    __block unsigned task = 0;
    task = [app beginBackgroundTaskWithExpirationHandler:^{ [app endBackgroundTask:task]; }];
    NSString *token = nil;
    Outcome outcome = sign_in([request username], [request password], ICLOUD, !app && !is_used(), &token);
    if (outcome == CANCELLED) {
        [self setExecuting:1];
        [self setFinished:0];
        [self connection:nil didFailWithError:cancelled(@"NSCocoaErrorDomain", 3072)];
    } else {
        if (outcome == TOKEN)
            objc_setAssociatedObject(request, &token_key, token, 1);
        start_request(self, command);
    }
    [app endBackgroundTask:task];
    objc_autoreleasePoolPop(pool);
}

static id with_token(id self, SEL command, id (*original)(id, SEL)) {
    id token = objc_getAssociatedObject(self, &token_key);
    if (!token)
        return original(self, command);
    id password = [[self password] retain];
    [self setPassword:token];
    id result = original(self, command);
    [self setPassword:password];
    [password release];
    return result;
}
static id url_request_with_token(id self, SEL command) { return with_token(self, command, url_request); }
static id url_credential_with_token(id self, SEL command) { return with_token(self, command, url_credential); }

// --- All of Apple's services at once: the second step of iOS 6's setup, and later its accounts service -----------------------
// iMessage and FaceTime sign in through that service, and it renews the sign-ins when it has to.

static void (*perform_request)(id, SEL, Answer);

// After a failure iOS 6 sends the same request once more at once. It gets the same answer then, so that nobody is asked twice
// and Apple doesn't count a wrong password twice.
enum { AT_ONCE = 5 };
static struct { id response, error; unsigned of; time_t at; } last_answer;
static void *answers;

static void sign_in_and_perform(id self, SEL command, Answer handler) {
    Class class = object_getClass(self);
    Ivar place = class_getInstanceVariable(class, "accountParameters") ?: class_getInstanceVariable(class, "setupParameters");
    id *list = place ? (id *)((char *)self + ivar_getOffset(place)) : NULL;
    NSString *user = list ? string_in(*list, @"apple-id") : nil, *password = list ? string_in(*list, @"password") : nil;
    if (!user || !password) {
        perform_request(self, command, handler);
        return;
    }
    unsigned of = [[objc_getClass("NSString") stringWithFormat:@"%@\n%@", user, password] hash];
    Answer keep_and_hand_on = ^(id request, id response, id error) {
        dispatch_sync(answers, ^{
            [last_answer.response release];
            [last_answer.error release];
            last_answer.response = [response retain];
            last_answer.error = [error retain];
            last_answer.of = of;
            last_answer.at = time(NULL);
        });
        handler(request, response, error);
    };
    dispatch_async(dispatch_get_global_queue(0, 0), ^{
        void *pool = objc_autoreleasePoolPush();
        __block id response = nil, error = nil;
        dispatch_sync(answers, ^{
            // Without a sign, because somebody can set the clock back.
            if (last_answer.of == of && (unsigned)(time(NULL) - last_answer.at) < AT_ONCE) {
                response = [[last_answer.response retain] autorelease];
                error = [[last_answer.error retain] autorelease];
            }
        });
        NSString *token = nil;
        Outcome outcome = NO_TOKEN;
        if (!response && !error)
            outcome = sign_in(user, password, ICLOUD, !this_app() && !is_used(), &token);
        if (outcome == TOKEN) {
            id before = *list;
            *list = [before mutableCopy];
            [*list setObject:token forKey:@"password"];
            [before release];
        }
        if (response || error)
            handler(self, response, error);
        else if (outcome == CANCELLED)
            keep_and_hand_on(self, nil, cancelled(@"com.apple.appleaccount", 0));
        else
            perform_request(self, command, keep_and_hand_on);
        objc_autoreleasePoolPop(pool);
    });
}

// The page for Messages and FaceTime, in Settings and in Messages, gives up after 30 seconds. Nobody has the code by then.
static void wait_for_the_code(id self, SEL command) { [self _startTimeoutWithDuration:ANSWER_WITHIN]; }

// --- App Store and iTunes ----------------------------------------------------------------------------------------------

static BOOL (*send_to_store)(id, SEL, id *);

// This is on a thread of its own as well.
static BOOL sign_in_and_send_to_store(id self, SEL command, id *error) {
    id entered = [self signInResponse], password = [[entered password] retain], context = [self authenticationContext];
    void *pool = objc_autoreleasePoolPush();
    NSString *token = nil;
    BOOL quiet = !is_used() || ([context respondsToSelector:@selector(shouldSuppressDialogs)] && [context shouldSuppressDialogs]);
    Outcome outcome = sign_in([entered userName], password, STORE, quiet, &token);
    [token retain];
    objc_autoreleasePoolPop(pool);
    BOOL done = 0;
    if (outcome == CANCELLED) {
        id *domain = dlsym(RTLD_DEFAULT, "SSErrorDomain");
        if (error)
            *error = [objc_getClass("NSError") errorWithDomain:domain ? *domain : @"SSErrorDomain" code:16 userInfo:nil];
    } else {
        if (token)
            [entered setPassword:token];
        done = send_to_store(self, command, error);
        if (token)
            [entered setPassword:password];
    }
    [token release];
    [password release];
    return done;
}

// --- Game Center --------------------------------------------------------------------------------------------------------

static void (*send_to_game_center)(id, SEL, id, id, BOOL, void (^)(id));

static void sign_in_and_send_to_game_center(id self, SEL command, id user, id password, BOOL only, void (^handler)(id error)) {
    dispatch_async(dispatch_get_global_queue(0, 0), ^{
        void *pool = objc_autoreleasePoolPush();
        NSString *token = nil;
        if (sign_in(user, password, GAME_CENTER, !is_used(), &token) == CANCELLED)
            handler(cancelled(@"GKErrorDomain", 2));
        else
            send_to_game_center(self, command, user, token ?: password, only, handler);
        objc_autoreleasePoolPop(pool);
    });
}

__attribute__((constructor)) static void start(void) {
    const char *name = getprogname();
    if (access(PROGRAM, X_OK))
        return;
    if (!strcmp(name, "itunesstored"))
        send_to_store = (BOOL (*)(id, SEL, id *))replace("AuthenticateAttemptOperation", @selector(_sendAuthenticateRequest:), sign_in_and_send_to_store);
    else if (!strcmp(name, "gamed"))
        send_to_game_center = (void (*)(id, SEL, id, id, BOOL, void (^)(id)))replace("GKClientProxy", @selector(_authenticateUsername:password:validateOnly:handler:), sign_in_and_send_to_game_center);
    else {
        // On a phone without cellular, Messages shows this page as well.
        replace("CNFRegSignInController", @selector(_startTimeout), wait_for_the_code);
        if (!strcmp(name, "MobileSMS"))
            return;
        dlopen("/System/Library/PrivateFrameworks/AppleAccount.framework/AppleAccount", RTLD_LAZY);
        url_request = (id (*)(id, SEL))replace("AAAuthenticateRequest", @selector(urlRequest), url_request_with_token);
        url_credential = (id (*)(id, SEL))replace("AAAuthenticateRequest", @selector(urlCredential), url_credential_with_token);
        start_request = (void (*)(id, SEL))replace("AARequester", @selector(start), sign_in_and_start);
        answers = dispatch_queue_create("com.skeuse.signin.answers", NULL);
        perform_request = (void (*)(id, SEL, Answer))replace_here("AASetupAssistantDelegateTokenFetchRequest", @selector(performRequestWithHandler:), sign_in_and_perform);
        replace_here("AASetupAssistantSetupDelegatesRequest", @selector(performRequestWithHandler:), sign_in_and_perform);
    }
}
