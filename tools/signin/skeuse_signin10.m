// skeuse_signin10: signs in to an Apple ID the way iOS 10 does, for iOS 6's own sign-ins.
//
// iOS 6 sends the Apple ID and its password straight to each service. An account with two-factor authentication needs
// more: Apple first asks for a code that it shows on the account's other devices. iOS 10's own service for this (akd) can
// do that, and it runs on this phone. So the library in SkeuseSignIn.m starts this program before a sign-in. It hands the
// name and the password to akd, passes on what Apple wants to know, and returns the token that takes the password's place.
//
// It talks to the library through its standard input and output (frames.h). When the library goes away, so does this.
// The log has the steps only: no names, passwords, codes or tokens.
#include "apple.h"
#include "frames.h"
#include "page.h"
#include "version.h"

static BOOL quiet, stopped;  // stopped: by the person, in one of the dialogs

static void note(NSString *what) {
    fprintf(stderr, "sign-in: %s\n", what.UTF8String);
}

// --- Questions to the person, through the library ---------------------------------------------------------------------

static NSDictionary *reply;
static Semaphore *replied;

static void send(NSDictionary *message) {
    NSData *data = [NSPropertyListSerialization dataWithPropertyList:message format:NSPropertyListBinaryFormat_v1_0 options:0 error:NULL];
    if (!data || !send_frame(1, data.bytes, data.length))
        exit(1);
}

static NSDictionary *receive(void) {
    static char bytes[LONGEST_FRAME];
    size_t length = receive_frame(0, bytes);
    if (!length)
        return nil;
    id list = [NSPropertyListSerialization propertyListWithData:[NSData dataWithBytes:bytes length:length] options:0 format:NULL error:NULL];
    return [list isKindOfClass:[NSDictionary class]] ? list : nil;
}

static NSDictionary *ask(NSDictionary *question) {
    send(question);
    dispatch_semaphore_wait(replied, FOREVER);
    return reply;
}

static NSString *string_in(NSDictionary *message, NSString *key) {
    id value = message[key];
    return [value isKindOfClass:[NSString class]] ? value : nil;
}

// A dialog has room for a few lines.
static NSString *lines(NSString *first, NSString *second) {
    return first.length && second.length ? [NSString stringWithFormat:@"%@\n\n%@", first, second] : first.length ? first : second ?: @"";
}

static void tell(NSString *title, NSString *text) {
    ask(@{@"ask": @"tell", @"title": title ?: @"", @"text": text ?: @""});
}

// --- Apple's pages --------------------------------------------------------------------------------------------------

@interface Browser : NSObject
@end
@implementation Browser
// Apple's servers for sign-ins have certificates of their own. AuthKit knows how to check them.
- (void)URLSession:(NSURLSession *)session didReceiveChallenge:(NSURLAuthenticationChallenge *)challenge
 completionHandler:(void (^)(NSInteger, NSURLCredential *))done {
    NSURLProtectionSpace *space = challenge.protectionSpace;
    if ([space.authenticationMethod isEqualToString:NSURLAuthenticationMethodServerTrust] &&
        [AKCertificatePinning isValidCertificateTrust:space.serverTrust forHostname:space.host])
        done(USE_CREDENTIAL, [NSURLCredential credentialForTrust:space.serverTrust]);
    else {
        note(@"the server's certificate isn't Apple's");
        done(CANCEL_CHALLENGE, nil);
    }
}
@end

// AuthKit doesn't call a context back if its class has a name without its own two letters.
@interface AKSkeuseSignIn : AKAppleIDAuthenticationContext <AKAppleIDAuthenticationUIProvider>
@end
@implementation AKSkeuseSignIn {
    NSURLSession *_session;
    Queue *_pages;
}

static NSError *failure(NSInteger code) {
    return [NSError errorWithDomain:AKAppleIDAuthenticationErrorDomain code:code userInfo:nil];
}

static NSError *cancelled(void) {
    note(@"cancelled");
    stopped = YES;
    return failure(CANCELLED);
}

- (NSData *)load:(NSMutableURLRequest *)request signer:(AKAppleIDServerResourceLoadDelegate *)signer
        response:(NSHTTPURLResponse **)response error:(NSError **)error {
    [signer signRequest:request];
    [request setValue:@"application/x-buddyml" forHTTPHeaderField:@"Accept"];
    NSDictionary *more = self.httpHeadersForRemoteUI;
    for (NSString *name in more)
        [request setValue:more[name] forHTTPHeaderField:name];
    if (!_session)
        _session = [NSURLSession sessionWithConfiguration:[NSURLSessionConfiguration ephemeralSessionConfiguration]
                                                 delegate:[Browser new] delegateQueue:nil];
    Semaphore *loaded = dispatch_semaphore_create(0);
    __block NSData *data;
    __block NSHTTPURLResponse *answer;
    __block NSError *problem;
    [[_session dataTaskWithRequest:request completionHandler:^(NSData *d, NSHTTPURLResponse *r, NSError *e) {
        data = d;
        answer = r;
        problem = e;
        dispatch_semaphore_signal(loaded);
    }] resume];
    dispatch_semaphore_wait(loaded, FOREVER);
    *response = answer;
    *error = problem;
    return problem ? nil : data;
}

static NSMutableURLRequest *request_for(NSString *link, NSString *method, NSURL *base, NSData *answer) {
    NSURL *url = [NSURL URLWithString:link relativeToURL:base].absoluteURL;
    if (![url.scheme.lowercaseString isEqualToString:@"https"])
        return nil;
    NSMutableURLRequest *request = [NSMutableURLRequest requestWithURL:url];
    if ([method.uppercaseString isEqualToString:@"POST"]) {
        request.HTTPMethod = @"POST";
        request.HTTPBody = answer;
        [request setValue:@"application/x-plist" forHTTPHeaderField:@"Content-Type"];
    }
    request.cachePolicy = NO_CACHE;
    request.timeoutInterval = 60;
    return request;
}

// Asks for each of a page's texts. Nil if the person doesn't want to.
static NSDictionary *texts_for(NSArray *fields, NSString *title, NSString *text) {
    NSMutableDictionary *entered = [NSMutableDictionary new];
    for (Node *field in fields) {
        NSString *name = tidy(field.attributes[@"placeholder"] ?: field.attributes[@"label"]);
        NSString *typed = string_in(ask(@{@"ask": @"text", @"title": title ?: @"", @"text": entered.count ? @"" : text, @"name": name ?: @"",
                                          @"secret": @([field.attributes[@"secure"] boolValue])}), @"text");
        if (!typed)
            return nil;
        entered[field.attributes[@"id"]] = typed;
    }
    return entered;
}

#define UNKNOWN_PAGE @"Apple's server sent something that this iPhone can't show. Please try again later."

// Shows one page after the other until Apple's server says that it's done. Its last answer has the tokens, for akd.
- (void)pagesFrom:(NSURLRequest *)first signer:(AKAppleIDServerResourceLoadDelegate *)signer
             done:(void (^)(NSHTTPURLResponse *, NSDictionary *, NSError *))done {
    NSMutableURLRequest *request = [first mutableCopy];
    Node *document = nil, *page = nil, *box = nil, *boxDocument = nil;   // the box for a code that "Cancel" led away from
    NSURL *base = nil, *boxBase = nil;
    NSString *notice = nil;
    BOOL leaving = NO;
    // Each round loads a page or asks something, and a second "Cancel" for a code without a choice in between is the end.
    // So there's always a way out.
    for (int pages = 0;;) {
        if (request) {
            NSHTTPURLResponse *response = nil;
            NSError *error = nil;
            NSData *data = [self load:request signer:signer response:&response error:&error];
            request = nil;
            leaving = NO;
            if (error) {
                note([NSString stringWithFormat:@"no page: %@ %ld", error.domain, (long)error.code]);
                return done(nil, nil, error);
            }
            BOOL final = [signer isResponseFinal:response];
            note([NSString stringWithFormat:@"page %d: status %ld%@", ++pages, (long)response.statusCode, final ? @", done" : @""]);
            if (final)
                return done(response, @{}, nil);
            Node *next = read_page(data);
            Node *shown = [next first:@"page"];
            Node *alert = alert_of(next);
            NSMutableArray *names = [NSMutableArray new];
            for (Node *node in next.all)
                if (node.name.length && ![names containsObject:node.name])
                    [names addObject:node.name];
            note([NSString stringWithFormat:@"it has: %@", [names componentsJoinedByString:@" "]]);
            if (alert)
                notice = lines(title_of(alert), text_of(alert));
            if (shown || (alert && ![document first:@"page"])) {
                document = next;
                page = shown ?: alert;
                base = response.URL;
            } else {
                if (!alert) {
                    if (!page) {
                        tell(nil, UNKNOWN_PAGE);
                        return done(nil, nil, failure(CANNOT_SHOW));
                    }
                    notice = @"Apple's server didn't accept that. Please try again.";
                }
                // A page that only has choices, like "No code?", isn't the place to go on. The one with the box for the code is,
                // even if the choices came as a document of their own.
                if (![page first:@"pinView"] && !fields_of(page).count) {
                    if (box)
                        page = box, document = boxDocument, base = boxBase;
                    else
                        page = [document first:@"page"] ?: page;
                }
            }
        }
        Node *field = [page first:@"pinView"];
        NSArray *links = links_of(page), *fields = field ? nil : fields_of(page);
        NSString *title = title_of(page), *text = text_of(page);
        if (notice.length && ![page.name isEqualToString:@"alert"])
            // The box for a code has only room for two lines.
            text = field ? [notice stringByReplacingOccurrencesOfString:@"\n\n" withString:@"\n"] : lines(notice, text);
        notice = nil;
        NSDictionary *chosen = nil, *entered = nil;
        if (field) {
            NSInteger digits = [field.attributes[@"numberOfFields"] integerValue];
            NSString *code = string_in(ask(@{@"ask": @"code", @"title": title ?: @"", @"text": text, @"digits": @(digits > 0 && digits < 13 ? digits : 6)}), @"code");
            if (code) {
                note(@"a code was entered");
                box = nil;
                request = request_for(field.attributes[@"url"], field.attributes[@"httpMethod"] ?: @"POST", base,
                                      answer_for(document, @{field.attributes[@"id"] ?: @"": code}));
                if (!request)
                    return done(nil, nil, failure(CANNOT_SHOW));
                continue;
            }
            // The box for the code only has room for "Cancel" beside it. So whatever else there is, such as a new code or
            // a text message, comes after that. A link to the server isn't followed without asking.
            if (!links.count || leaving)
                return done(nil, nil, cancelled());
            leaving = YES;
            box = page, boxDocument = document, boxBase = base;
            if (links.count == 1 && [links[0][@"link"] hasPrefix:@"#"])
                chosen = links[0];
        }
        if (fields.count) {
            chosen = link_to_send(links);
            if (!chosen) {
                tell(title, UNKNOWN_PAGE);
                return done(nil, nil, failure(CANNOT_SHOW));
            }
            entered = texts_for(fields, title, text);
            if (!entered) {
                // Whatever else there is comes after "Cancel" here as well.
                NSMutableArray *others = [links mutableCopy];
                [others removeObject:chosen];
                links = others;
                chosen = nil;
                if (!links.count)
                    return done(nil, nil, cancelled());
            }
        }
        if (!chosen && links.count) {
            NSMutableArray *names = [NSMutableArray new];
            for (NSDictionary *link in links)
                [names addObject:link[@"name"]];
            id answer = ask(@{@"ask": @"choose", @"title": title ?: @"", @"text": field || fields.count ? @"" : text, @"choices": names})[@"choice"];
            NSInteger index = [answer isKindOfClass:[NSNumber class]] ? [answer integerValue] : -1;
            if (index < 0 || index >= (NSInteger)links.count)
                return done(nil, nil, cancelled());
            chosen = links[index];
            leaving = NO;
        }
        if (!chosen) {
            // Nothing to enter and nothing to choose: only something to read.
            tell(title, title.length || text.length ? text : UNKNOWN_PAGE);
            Node *back = [document first:@"page"];
            if ([page.name isEqualToString:@"alert"] && back && back != page) {
                page = back;
                continue;
            }
            return done(nil, nil, leaving ? cancelled() : failure(CANNOT_SHOW));
        }
        NSString *link = chosen[@"link"];
        if ([link hasPrefix:@"#"]) {
            Node *next = named(document, [link substringFromIndex:1]);
            if (next && next != page) {
                page = next;
                continue;
            }
            if (leaving)
                return done(nil, nil, cancelled());
            tell(title, UNKNOWN_PAGE);
            return done(nil, nil, failure(CANNOT_SHOW));
        }
        note(entered ? @"the fields were filled in" : @"a link was chosen");
        request = request_for(link, chosen[@"method"], base, answer_for(document, entered));
        if (!request)
            return done(nil, nil, failure(CANNOT_SHOW));
    }
}

- (void)presentServerProvidedUIWithURLRequest:(NSURLRequest *)request delegate:(AKAppleIDServerResourceLoadDelegate *)signer
                                   completion:(void (^)(NSHTTPURLResponse *, NSDictionary *, NSError *))done {
    note(@"Apple wants to know more");
    if (quiet)
        return done(nil, nil, failure(CANNOT_SHOW));
    if (!_pages)
        _pages = dispatch_queue_create("pages", NULL);
    dispatch_async(_pages, ^{ [self pagesFrom:request signer:signer done:done]; });
}
- (void)dismissServerProvidedUIWithCompletion:(void (^)(BOOL, NSError *))done {
    if (done)
        done(YES, nil);
}

// Older accounts: Apple's service itself wants the code.
- (void)presentSecondFactorUIWithCompletion:(void (^)(NSNumber *, NSError *))done {
    note(@"a code is wanted");
    if (quiet)
        return done(nil, failure(CANNOT_SHOW));
    if (!_pages)
        _pages = dispatch_queue_create("pages", NULL);
    dispatch_async(_pages, ^{
        NSString *code = string_in(ask(@{@"ask": @"code", @"title": @"Apple ID Verification", @"digits": @6,
            @"text": @"Enter the code from your other devices or from the text message."}), @"code");
        done(code ? @(code.integerValue) : nil, code ? nil : cancelled());
    });
}
- (void)dismissSecondFactorUIWithCompletion:(void (^)(BOOL, NSError *))done {
    if (done)
        done(YES, nil);
}
- (void)presentSecondFactorAlertWithError:(NSError *)error title:(NSString *)title message:(NSString *)message completion:(void (^)(NSNumber *, NSError *))done {
    note([NSString stringWithFormat:@"a code wasn't accepted: %ld", (long)error.code]);
    if (quiet)
        return done(nil, failure(CANNOT_SHOW));
    if (!_pages)
        _pages = dispatch_queue_create("pages", NULL);
    dispatch_async(_pages, ^{
        NSString *code = string_in(ask(@{@"ask": @"code", @"title": title ?: @"", @"text": message ?: @"", @"digits": @6}), @"code");
        done(code ? @(code.integerValue) : nil, code ? nil : cancelled());
    });
}

// The name and the password were entered in iOS 6 already. If they're wrong, iOS 6 says so.
- (void)presentBasicLoginUIWithCompletion:(void (^)(NSString *, NSString *, NSDictionary *, NSError *))done {
    note(@"the password wasn't enough");
    done(nil, nil, nil, failure(CANCELLED));
}
- (void)dismissBasicLoginUIWithCompletion:(void (^)(BOOL, NSError *))done {
    if (done)
        done(YES, nil);
}
- (void)presentLoginAlertWithError:(NSError *)error title:(NSString *)title message:(NSString *)message
                        completion:(void (^)(NSString *, NSString *, NSDictionary *, NSError *))done {
    note([NSString stringWithFormat:@"the password wasn't accepted: %ld", (long)error.code]);
    done(nil, nil, nil, failure(CANCELLED));
}
@end

// --------------------------------------------------------------------------------------------------------------------

static void finish(NSDictionary *results, NSError *error) {
    NSString *token = string_in(results, AKAuthenticationPasswordKey);
    if (token.length) {
        note(@"signed in");
        send(@{@"token": token});
        exit(0);
    }
    for (NSError *e = error; e; e = e.userInfo[NSUnderlyingErrorKey])
        note([NSString stringWithFormat:@"%@: %@ %ld", e == error ? @"not signed in" : @"because", e.domain, (long)e.code]);
    if (!error)
        note(@"not signed in: no token");
    send(@{@"failed": @(error.code), @"domain": error.domain ?: @"", @"cancelled": @(stopped), @"text": error.localizedDescription ?: @""});
    exit(0);
}

int main(void) {
    signal(SIGPIPE, SIG_IGN);
    setvbuf(stderr, NULL, _IOLBF, 0);
    if (!tell_version())
        note(@"can't set the version");
    @autoreleasepool {
        NSDictionary *start = receive();
        NSString *user = string_in(start, @"user"), *password = string_in(start, @"password");
        if (!user.length || !password.length)
            return 1;
        quiet = [start[@"quiet"] boolValue];
        note(quiet ? @"starts, without questions" : @"starts");
        replied = dispatch_semaphore_create(0);
        static AKSkeuseSignIn *context;
        static AKAppleIDAuthenticationController *controller;
        context = [AKSkeuseSignIn new];
        controller = [AKAppleIDAuthenticationController new];
        context.username = user;
        context.password = password;
        context.isUsernameEditable = NO;
        context.shouldAllowAppleIDCreation = NO;
        context.maximumLoginAttempts = 1;
        context.shouldPreventInteractiveAuth = quiet;
        context.serviceType = [start[@"service"] integerValue];
        [controller authenticateWithContext:context completion:^(NSDictionary *results, NSError *error) { finish(results, error); }];
    }
    dispatch_async(dispatch_queue_create("replies", NULL), ^{
        for (;;) {
            @autoreleasepool {
                NSDictionary *message = receive();
                if (!message) {
                    note(@"the app has gone");
                    exit(0);
                }
                reply = message;
                dispatch_semaphore_signal(replied);
            }
        }
    });
    dispatch_main();
}
