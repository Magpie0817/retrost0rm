// What SkeuseSignIn.m does with iOS 6's own requests, with stand-ins for Apple's classes and for the program that gets the
// token. The user's name tells that program what to do.
// xcrun clang -fblocks -w tools/signin/test_requests.m -framework Foundation -o /tmp/test_requests && /tmp/test_requests
#include <dlfcn.h>
#include <sched.h>
#include <signal.h>
#include <spawn.h>
#include <sys/wait.h>
#include <time.h>
#include <unistd.h>
#define notify_register_check state_find
#define notify_get_state state_read
#define dlopen(path, how) 0  // a Mac has classes with the same names
#define usleep nap
#define time(where) seconds
#define posix_spawn launch
#define waitpid reap
#define kill end
#define constructor used
#define PROGRAM "/bin/ls"
#define LAUNCHER launcher
#define LOCK lock_file
#define LOG "/dev/null"
#define TURN_MS 3000
static char launcher[1024], lock_file[1024];
static time_t seconds = 1000;
int nap(unsigned microseconds);
int launch(pid_t *, const char *, const posix_spawn_file_actions_t *, const posix_spawnattr_t *, char *const *, char *const *);
pid_t reap(pid_t, int *, int);
int end(pid_t, int);
#include "SkeuseSignIn.m"
#undef constructor
#undef usleep
#undef posix_spawn
#undef waitpid
#undef kill

extern int printf(const char *, ...), snprintf(char *, unsigned long, const char *, ...), _NSGetExecutablePath(char *, unsigned *);
extern void setprogname(const char *);
extern void *dispatch_semaphore_create(long), *dispatch_queue_create(const char *, void *);
extern long dispatch_semaphore_wait(void *, unsigned long long), dispatch_semaphore_signal(void *);
@interface NSObject (Test)
+ (id)alloc;
+ (id)new;
+ (id)dictionaryWithObjectsAndKeys:(id)first, ...;
- (id)init;
- (void)dealloc;
- (BOOL)isEqual:(id)other;
- (id)domain;
- (int)code;
- (id)userInfo;
- (void)start;
- (void)_startTimeout;
- (id)urlRequest;
- (id)urlCredential;
- (id)sent;
- (void)addEntriesFromDictionary:(id)other;
- (BOOL)_sendAuthenticateRequest:(id *)error;
@end
#define TEXT(...) [objc_getClass("NSString") stringWithFormat:__VA_ARGS__]
#define TRUE_THAT(what) do { if (!(what)) { failed++; printf("line %d: %s\n", __LINE__, #what); } } while (0)
static int failed;

// --- The phone's state, time and lock ---

static int is_locked, is_on, naps, naps_before, starts, ended, held = -1, held_for;
unsigned state_find(const char *name, int *token) {
    *token = strstr(name, "lockstate") ? 1 : 2;
    return 0;
}
unsigned state_read(int token, unsigned long long *state) {
    *state = token == 1 ? is_locked : is_on;
    return 0;
}
int nap(unsigned microseconds) {
    if (++naps == held_for)
        flock(held, LOCK_UN);
    return sched_yield();
}
int launch(pid_t *child, const char *path, const posix_spawn_file_actions_t *files, const posix_spawnattr_t *attributes, char *const *program,
           char *const *surroundings) {
    naps_before = naps;
    starts++;
    return posix_spawn(child, path, files, attributes, program, surroundings);
}
static enum { HEARS, IS_DEAF, IS_STUCK } program_is;
static pid_t stuck;
pid_t reap(pid_t child, int *status, int how) {
    if (program_is == IS_STUCK) {
        stuck = child;
        return 0;
    }
    pid_t got = waitpid(child, status, how);
    if (got == child)
        ended = *status;
    return got;
}
int end(pid_t child, int with) {
    int result = kill(child, with);
    siginfo_t info;
    if (program_is == HEARS || with == SIGKILL)
        waitid(P_PID, child, &info, WEXITED | WNOWAIT);  // so that the test doesn't depend on how fast the Mac is
    return result;
}
static void hold_the_lock(int naps_until_free) {
    held = open(LOCK, O_RDWR | O_CREAT, 0600);
    flock(held, LOCK_EX);
    naps = 0;
    held_for = naps_until_free;
}

// --- The program: its token says what it got ---

static int play_program(void) {
    void *pool = objc_autoreleasePoolPush();
    char *bytes = malloc(LONGEST_FRAME);
    id start = receive(0, bytes);
    NSString *user = string_in(start, @"user"), *password = string_in(start, @"password");
    if ([user isEqualToString:@"gone"])
        return 1;
    if ([user isEqualToString:@"asleep"] || [user isEqualToString:@"deaf"]) {
        if ([user isEqualToString:@"deaf"])
            signal(SIGTERM, SIG_IGN);
        close(0);
        close(1);
        sleep(20);
        return 2;
    }
    if ([user isEqualToString:@"cancel"])
        send_message(1, YES_TO(@"cancelled"));
    else if ([user isEqualToString:@"without"])
        send_message(1, answer(@"failed", @"-7018"));
    else
        send_message(1, answer(@"token", TEXT(@"token(%@,%d,%d)", password, [[start objectForKey:@"service"] intValue], [[start objectForKey:@"quiet"] intValue])));
    objc_autoreleasePoolPop(pool);
    return 0;
}

// --- Apple's classes ---

@interface UIApplication : NSObject
@end
static UIApplication *application;
static int tasks, tasks_started;
@implementation UIApplication
+ (id)sharedApplication { return application; }
- (unsigned)beginBackgroundTaskWithExpirationHandler:(Work)handler {
    tasks++;
    return ++tasks_started;
}
- (void)endBackgroundTask:(unsigned)task { tasks -= task == tasks_started; }
@end

static int living, sent_requests;
@interface AARequest : NSObject {
    id _urlString;
}
@end
@implementation AARequest
- (id)init {
    living++;
    return [super init];
}
- (void)dealloc {
    living--;
    [super dealloc];
}
- (id)sent { return @"nothing"; }
- (void)performRequestWithHandler:(Answer)handler {  // as in iOS 6: what's sent is put together later, on another thread
    sent_requests++;
    dispatch_async(dispatch_queue_create("performRequestQueue", 0), ^{ handler(self, [self sent], nil); });
}
@end
@interface WithList : AARequest {
@public
    id signingSession;
}
@end
@implementation WithList
@end
@interface AASetupAssistantDelegateTokenFetchRequest : WithList {
@public
    id accountParameters;
}
@end
@implementation AASetupAssistantDelegateTokenFetchRequest
- (id)sent { return [[accountParameters retain] autorelease]; }
- (void)dealloc {
    [accountParameters release];
    [super dealloc];
}
@end
@interface AASetupAssistantSetupDelegatesRequest : WithList {
@public
    id setupParameters, _account;
}
@end
@implementation AASetupAssistantSetupDelegatesRequest
- (id)sent { return [[setupParameters retain] autorelease]; }
- (void)dealloc {
    [setupParameters release];
    [super dealloc];
}
@end
@interface AASetupAssistantTermsFetchRequest : WithList {
@public
    id accountParameters;
}
@end
@implementation AASetupAssistantTermsFetchRequest
- (id)sent { return accountParameters; }
@end

@interface AAAuthenticateRequest : AARequest {
    id _username, _password;
}
@end
@implementation AAAuthenticateRequest
- (id)initWith:(id)user and:(id)password {
    self = [super init];
    _username = user;
    _password = password;
    return self;
}
- (id)username { return _username; }
- (id)password { return _password; }
- (void)setPassword:(id)password { _password = password; }
- (id)urlRequest { return TEXT(@"%@:%@", _username, _password); }
- (id)urlCredential { return TEXT(@"%@/%@", _username, _password); }
@end
@interface AARequester : NSObject {
@public
    id _request, sent, failure;
    int state;
}
@end
@implementation AARequester
- (void)start { sent = [TEXT(@"%@ %@", [_request urlRequest], [_request urlCredential]) retain]; }
- (void)setExecuting:(BOOL)on { state |= on ? 1 : 2; }
- (void)setFinished:(BOOL)on { state |= on ? 4 : 8; }
- (void)connection:(id)connection didFailWithError:(id)error { failure = [error retain]; }
@end

@interface AuthenticateAttemptOperation : NSObject {
@public
    id entered, sent;
    BOOL hidden;
}
@end
@implementation AuthenticateAttemptOperation
- (id)signInResponse { return entered; }
- (id)authenticationContext { return self; }
- (BOOL)shouldSuppressDialogs { return hidden; }
- (BOOL)_sendAuthenticateRequest:(id *)error {
    sent = [[entered password] retain];
    return 1;
}
@end
@interface Entered : NSObject {
@public
    id userName, password;
}
@end
@implementation Entered
- (id)userName { return userName; }
- (id)password { return password; }
- (void)setPassword:(id)new {
    [new retain];
    [password release];
    password = new;
}
@end

static double time_limit;
@interface CNFRegSignInController : NSObject
@end
@implementation CNFRegSignInController
- (void)_startTimeout { time_limit = 30; }
- (void)_startTimeoutWithDuration:(double)duration { time_limit = duration; }
@end

static id sent_to_game_center;
@interface GKClientProxy : NSObject
@end
@implementation GKClientProxy
- (void)_authenticateUsername:(id)user password:(id)password validateOnly:(BOOL)only handler:(void (^)(id error))handler {
    sent_to_game_center = [TEXT(@"%@ %@ %d", user, password, only) retain];
    handler(nil);
}
@end

// --- Tests ---

static void *done;
static id got_request, got_response, got_error;
static int handed_on, gap = AT_ONCE;
static void wait_for_answer(void) { TRUE_THAT(!dispatch_semaphore_wait(done, ~0ull)); }

// Sends one of the two requests with a list, and returns the list that has been sent.
static id perform(const char *class, NSString *user, NSString *password) {
    id list = [objc_getClass("NSMutableDictionary") dictionary];
    [list setObject:@"all" forKey:@"delegates"];
    if (user)
        [list setObject:user forKey:@"apple-id"];
    if (password)
        [list setObject:password forKey:@"password"];
    WithList *request = [objc_getClass(class) new];
    ((AASetupAssistantDelegateTokenFetchRequest *)request)->accountParameters = [list retain];
    got_response = got_error = nil;
    seconds += gap;
    [request performRequestWithHandler:^(id with, id response, id error) {
        got_request = with;
        got_response = [response retain];
        got_error = [error retain];
        handed_on++;
        dispatch_semaphore_signal(done);
    }];
    wait_for_answer();
    TRUE_THAT(got_request == request);
    TRUE_THAT(!password || [[list objectForKey:@"password"] isEqual:password]);  // It isn't changed for anybody else.
    [request release];
    return got_response;
}

static AARequester *start_requester(id request) {
    AARequester *requester = [AARequester new];
    requester->_request = request;
    [requester start];
    return requester;
}

static id game_center(NSString *user, NSString *password, BOOL only, id *error) {
    sent_to_game_center = got_error = nil;
    [[GKClientProxy new] _authenticateUsername:user password:password validateOnly:only handler:^(id failure) {
        got_error = [failure retain];
        dispatch_semaphore_signal(done);
    }];
    wait_for_answer();
    *error = got_error;
    return sent_to_game_center;
}

int main(int count, char **arguments) {
    if (!strcmp(arguments[0], "skeuse_signin_launch"))
        return play_program();
    unsigned room = sizeof launcher;
    _NSGetExecutablePath(launcher, &room);
    snprintf(lock_file, sizeof lock_file, "%s.lock", launcher);
    void *pool = objc_autoreleasePoolPush();
    done = dispatch_semaphore_create(0);
    Class fetch = objc_getClass("AASetupAssistantDelegateTokenFetchRequest");
    IMP before = method_getImplementation(class_getInstanceMethod(objc_getClass("AARequest"), @selector(performRequestWithHandler:)));

    // Messages on a phone without cellular: only the page's time
    setprogname("MobileSMS");
    start();
    [[CNFRegSignInController new] _startTimeout];
    TRUE_THAT(time_limit == 900);
    time_limit = 0;
    TRUE_THAT(before == method_getImplementation(class_getInstanceMethod(fetch, @selector(performRequestWithHandler:))));

    // Apple's accounts service, with somebody using the phone
    setprogname("accountsd");
    start();
    is_on = 1;
    for (int i = 0; i < 2; i++) {
        const char *class = i ? "AASetupAssistantSetupDelegatesRequest" : "AASetupAssistantDelegateTokenFetchRequest";
        id sent = perform(class, @"me", @"secret");
        TRUE_THAT([[sent objectForKey:@"password"] isEqual:@"token(secret,1,0)"] && [[sent objectForKey:@"apple-id"] isEqual:@"me"]);
        TRUE_THAT([[sent objectForKey:@"delegates"] isEqual:@"all"] && [sent count] == 3 && !got_error);
        TRUE_THAT([[perform(class, @"without", @"secret") objectForKey:@"password"] isEqual:@"secret"] && !got_error);
        TRUE_THAT([[perform(class, @"gone", @"secret") objectForKey:@"password"] isEqual:@"secret"] && !got_error);
        TRUE_THAT(!perform(class, @"cancel", @"secret") && [[got_error domain] isEqual:@"com.apple.appleaccount"]);
        TRUE_THAT([[[got_error userInfo] objectForKey:@"NSLocalizedDescription"] length]);
        gap = AT_ONCE - 1;  // iOS 6's second try
        id cancel = got_error;
        sent_requests = starts = 0;
        TRUE_THAT(!perform(class, @"cancel", @"secret") && got_error == cancel && !starts);
        gap = 1;
        TRUE_THAT(!perform(class, @"cancel", @"secret") && got_error != cancel && starts == 1 && !sent_requests);
        gap = AT_ONCE;
        id wrong = perform(class, @"without", @"wrong");
        gap = 0;
        TRUE_THAT(perform(class, @"without", @"wrong") == wrong && !got_error && sent_requests == 1);
        TRUE_THAT([[perform(class, @"without", @"right") objectForKey:@"password"] isEqual:@"right"] && sent_requests == 2);
        TRUE_THAT([[perform(class, @"without", @"wrong") objectForKey:@"password"] isEqual:@"wrong"] && sent_requests == 3);
        gap = -3600;  // The clock has been set back.
        starts = 0;
        TRUE_THAT([[perform(class, @"without", @"wrong") objectForKey:@"password"] isEqual:@"wrong"] && starts == 1);
        gap = AT_ONCE;
        // One that hangs has to end, although the queue's threads hold signals back. Nobody waits for one that can't.
        TRUE_THAT([[perform(class, @"asleep", @"secret") objectForKey:@"password"] isEqual:@"secret"] && !got_error);
        TRUE_THAT(WIFSIGNALED(ended) && WTERMSIG(ended) == SIGTERM);
        program_is = IS_DEAF;
        TRUE_THAT([[perform(class, @"deaf", @"secret") objectForKey:@"password"] isEqual:@"secret"] && !got_error);
        TRUE_THAT(WIFSIGNALED(ended) && WTERMSIG(ended) == SIGKILL);
        program_is = IS_STUCK;
        TRUE_THAT([[perform(class, @"me", @"secret") objectForKey:@"password"] isEqual:@"token(secret,1,0)"] && naps - naps_before == 120);
        program_is = HEARS;
        TRUE_THAT(waitpid(stuck, &ended, 0) == stuck);
        TRUE_THAT([perform(class, @"me", nil) count] == 2 && [perform(class, nil, @"secret") count] == 2);
        TRUE_THAT([[perform(class, @"me", @"") objectForKey:@"password"] isEqual:@""]);
        is_locked = 1;
        TRUE_THAT([[perform(class, @"me", @"secret") objectForKey:@"password"] isEqual:@"token(secret,1,1)"]);
        is_locked = 0;
    }
    TRUE_THAT(handed_on == 36);
    // Other requests stay as they are.
    TRUE_THAT(before == method_getImplementation(class_getInstanceMethod(objc_getClass("AARequest"), @selector(performRequestWithHandler:))));
    TRUE_THAT(before != method_getImplementation(class_getInstanceMethod(fetch, @selector(performRequestWithHandler:))));
    TRUE_THAT([[perform("AASetupAssistantTermsFetchRequest", @"me", @"secret") objectForKey:@"password"] isEqual:@"secret"]);

    // Nobody waits for ever for the sign-in before.
    hold_the_lock(0);
    TRUE_THAT([[perform("AASetupAssistantDelegateTokenFetchRequest", @"me", @"a") objectForKey:@"password"] isEqual:@"token(a,1,0)"] && naps_before == TURN_MS / 100);
    close(held);
    hold_the_lock(5);
    TRUE_THAT([[perform("AASetupAssistantDelegateTokenFetchRequest", @"me", @"b") objectForKey:@"password"] isEqual:@"token(b,1,0)"] && naps_before == 5);
    close(held);

    [[CNFRegSignInController new] _startTimeout];
    TRUE_THAT(time_limit == 900);

    // iCloud in an app and in a service
    id request = [[AAAuthenticateRequest alloc] initWith:@"me" and:@"secret"];
    AARequester *requester = start_requester(request);
    TRUE_THAT([requester->sent isEqual:@"me:token(secret,1,0) me/token(secret,1,0)"] && [[request password] isEqual:@"secret"] && !requester->failure);
    is_on = 0;
    TRUE_THAT([start_requester([[AAAuthenticateRequest alloc] initWith:@"me" and:@"secret"])->sent isEqual:@"me:token(secret,1,1) me/token(secret,1,1)"]);
    TRUE_THAT(!tasks_started);
    application = [UIApplication new];
    TRUE_THAT([start_requester([[AAAuthenticateRequest alloc] initWith:@"me" and:@"secret"])->sent isEqual:@"me:token(secret,1,0) me/token(secret,1,0)"]);
    TRUE_THAT(tasks_started == 1 && !tasks);
    requester = start_requester([[AAAuthenticateRequest alloc] initWith:@"cancel" and:@"secret"]);
    TRUE_THAT(!requester->sent && [requester->failure code] == 3072 && requester->state == 9 && tasks_started == 2 && !tasks);
    TRUE_THAT([start_requester([[AAAuthenticateRequest alloc] initWith:@"without" and:@"secret"])->sent isEqual:@"without:secret without/secret"]);
    TRUE_THAT([start_requester([[AAAuthenticateRequest alloc] initWith:@"me" and:nil])->sent isEqual:@"me:(null) me/(null)"] && tasks_started == 3 && !tasks);
    TRUE_THAT([[perform("AASetupAssistantSetupDelegatesRequest", @"me", @"secret") objectForKey:@"password"] isEqual:@"token(secret,1,0)"]);
    application = nil;

    // The App Store
    setprogname("itunesstored");
    start();
    is_on = 1;
    for (int hidden = 0; hidden < 2; hidden++) {
        AuthenticateAttemptOperation *store = [AuthenticateAttemptOperation new];
        Entered *entered = store->entered = [Entered new];
        id error = nil;
        entered->userName = @"me";
        entered->password = [TEXT(@"secret") retain];
        store->hidden = hidden;
        TRUE_THAT([store _sendAuthenticateRequest:&error] && [store->sent isEqual:TEXT(@"token(secret,2,%d)", hidden)] && !error);
        TRUE_THAT([[entered password] isEqual:@"secret"]);
        store->sent = nil;
        entered->userName = @"cancel";
        TRUE_THAT(![store _sendAuthenticateRequest:&error] && !store->sent && [error code] == 16);
        entered->userName = @"without";
        TRUE_THAT([store _sendAuthenticateRequest:&error] && [store->sent isEqual:@"secret"]);
        entered->userName = @"me";
        is_locked = 1;
        TRUE_THAT([store _sendAuthenticateRequest:&error] && [store->sent isEqual:@"token(secret,2,1)"]);
        is_locked = 0;
    }

    // Game Center
    setprogname("gamed");
    start();
    id error;
    TRUE_THAT([game_center(@"me", @"secret", 0, &error) isEqual:@"me token(secret,6,0) 0"] && !error);
    TRUE_THAT([game_center(@"me", @"secret", 1, &error) isEqual:@"me token(secret,6,0) 1"] && !error);
    TRUE_THAT([game_center(@"without", @"secret", 0, &error) isEqual:@"without secret 0"] && !error);
    TRUE_THAT(!game_center(@"cancel", @"secret", 0, &error) && [error code] == 2 && [[error domain] isEqual:@"GKErrorDomain"]);
    is_on = 0;
    TRUE_THAT([game_center(@"me", @"secret", 0, &error) isEqual:@"me token(secret,6,1) 0"] && !error);
    TRUE_THAT([game_center(nil, nil, 0, &error) isEqual:@"(null) (null) 0"] && !error);

    objc_autoreleasePoolPop(pool);
    for (int i = 0; living > 6 && i < 1000; i++)  // the last ones are let go on other threads
        usleep(10000);
    TRUE_THAT(living == 6);  // the six for iCloud
    unlink(LOCK);
    printf("%s\n", failed ? "FAILED" : "The sign-in's way through iOS 6's requests is fine.");
    return failed;
}
