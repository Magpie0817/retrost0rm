// The questions of SkeuseSignIn.m, with a stand-in for iOS 6's message boxes that presses the buttons from a list.
// xcrun clang -fblocks -w tools/signin/test_dialogs.m -framework Foundation -o /tmp/test_dialogs && /tmp/test_dialogs
#define CFUserNotificationCreate box_create
#define CFUserNotificationReceiveResponse box_receive
#define CFUserNotificationGetResponseValue box_value
#define constructor used  // there's nothing to hook on a Mac
#include "SkeuseSignIn.m"
#undef constructor
#include <stdarg.h>

extern int printf(const char *, ...);
extern id CFRetain(CFTypeRef);
@interface NSObject (Test)
+ (id)arrayWithObjects:(id)first, ...;
- (BOOL)isEqual:(id)other;
@end

typedef struct { int button; const char *typed; } Press;
enum { LAST = 0, FIRST = 1, SECOND = 2, GONE = 3 };  // in a box with a field, LAST is "OK", otherwise it's "Cancel"
static const Press *presses;
static id boxes[10];
static unsigned long flags_of[10];
static int count, failed;

CFTypeRef box_create(CFTypeRef allocator, double timeout, unsigned long flags, int *error, CFTypeRef box) {
    flags_of[count] = flags;
    boxes[count++] = [(id)box retain];
    return CFRetain(@"box");
}
int box_receive(CFTypeRef box, double timeout, unsigned long *flags) {
    static NSString *const names[] = { @"DefaultButtonTitle", @"AlternateButtonTitle", @"OtherButtonTitle" };
    int button = presses[count - 1].button;
    if (button != GONE && ![boxes[count - 1] objectForKey:names[button]]) {
        failed++;
        printf("box %d doesn't have button %d\n", count, button);
    }
    *flags = button;
    return 0;
}
CFTypeRef box_value(CFTypeRef box, CFTypeRef key, CFIndex index) {
    const char *typed = presses[count - 1].typed;
    return typed ? [objc_getClass("NSString") stringWithFormat:@"%s", typed] : nil;
}

static id question(NSString *kind, NSString *title, NSString *text, int digits, id choices) {
    id all = answer(@"ask", kind);
    if (title)
        [all setObject:title forKey:@"title"];
    if (text)
        [all setObject:text forKey:@"text"];
    if (choices)
        [all setObject:choices forKey:@"choices"];
    [all setObject:[objc_getClass("NSNumber") numberWithInt:digits] forKey:@"digits"];
    return all;
}
// Whether these presses lead to this answer, after as many boxes.
static void check(int line, id asked, const Press *with, int wanted_boxes, NSString *key, id wanted) {
    presses = with;
    count = 0;
    id value = [reply_to(asked) objectForKey:key];
    if (count != wanted_boxes || !(wanted ? [value isEqual:wanted] : value != nil)) {
        failed++;
        printf("line %d: %d boxes\n", line, count);
    }
}
#define CHECK(asked, boxes, key, wanted, ...) check(__LINE__, asked, (const Press[]){__VA_ARGS__}, boxes, key, wanted)
#define TRUE_THAT(what) do { if (!(what)) { failed++; printf("line %d: %s\n", __LINE__, #what); } } while (0)
#define NUMBER(n) [objc_getClass("NSNumber") numberWithInt:n]
#define LIST(...) [objc_getClass("NSArray") arrayWithObjects:__VA_ARGS__, nil]

int main(void) {
    void *pool = objc_autoreleasePoolPush();
    NSString *title = @"Apple ID Verification Code", *text = @"Enter the verification code sent to your other devices.";
    id code = question(@"code", title, text, 6, nil);
    CHECK(code, 1, @"code", @"012345", {LAST, "012345"});
    TRUE_THAT([boxes[0] objectForKey:@"TextFieldTitles"] && ![boxes[0] objectForKey:@"OtherButtonTitle"]);
    CHECK(code, 1, @"code", @"012345", {LAST, " 012 345"});
    CHECK(code, 4, @"code", @"012345", {LAST, "12345"}, {LAST, "1234567"}, {LAST, ""}, {LAST, "012345"});
    CHECK(code, 2, @"code", @"012345", {LAST, "1234567890123456789012345678901234567890123456789012345678901234567890"}, {LAST, "012345"});
    CHECK(code, 1, @"cancel", nil, {FIRST, "012345"});
    CHECK(code, 1, @"cancel", nil, {GONE});
    CHECK(question(@"code", title, text, 8, nil), 2, @"code", @"12345678", {LAST, "123456"}, {LAST, "12345678"});
    CHECK(question(@"code", nil, nil, 99, nil), 1, @"code", @"123456", {LAST, "123456"});
    // A text that doesn't fit beside the field comes first.
    id longer = question(@"code", title, @"A message with a verification code has been sent to your devices. Enter it to continue.", 6, nil);
    CHECK(longer, 2, @"code", @"654321", {LAST}, {LAST, "654321"});
    TRUE_THAT(![boxes[0] objectForKey:@"TextFieldTitles"] && ![boxes[1] objectForKey:@"AlertMessage"]);
    CHECK(longer, 1, @"cancel", nil, {GONE});
    TRUE_THAT(lines_of(nil, 32) == 0 && lines_of(@"a\n\nb", 32) == 3 && lines_of(@"1234", 4) == 1 && lines_of(@"12345", 4) == 2);
    TRUE_THAT(lines_of(@"\u9a57\u8a3c\u78bc", 4) == 2);
    // A password: dots only, no capital at the start, and it's passed on as it is. An empty one isn't.
    id secret = question(@"text", @"Re-Enter Password", @"Because it's old.", 0, nil);
    [secret setObject:@"Password" forKey:@"name"];
    [secret setObject:NUMBER(1) forKey:@"secret"];
    CHECK(secret, 1, @"text", @" a B1 ", {LAST, " a B1 "});
    TRUE_THAT(flags_of[0] == (3 | 1 << 16) && [[boxes[0] objectForKey:@"TextFieldTitles"] isEqual:LIST(@"Password")]);
    TRUE_THAT([[boxes[0] objectForKey:@"KeyboardTypes"] isEqual:LIST(NUMBER(0))]);
    TRUE_THAT([[boxes[0] objectForKey:@"SBUserNotificationTextAutocapitalizationType"] isEqual:LIST(NUMBER(0))]);
    TRUE_THAT([[boxes[0] objectForKey:@"SBUserNotificationTextAutocorrectionType"] isEqual:LIST(NUMBER(1))]);
    CHECK(secret, 2, @"text", @"a", {LAST, ""}, {LAST, "a"});
    CHECK(secret, 1, @"cancel", nil, {FIRST, "a"});
    [secret setObject:@"Because this iPhone is using an earlier version of iOS, you need to re-enter your password to sign in." forKey:@"text"];
    CHECK(secret, 2, @"text", @"a", {LAST}, {LAST, "a"});
    TRUE_THAT(flags_of[0] == 3 && flags_of[1] == (3 | 1 << 16) && ![boxes[1] objectForKey:@"AlertMessage"]);
    CHECK(question(@"text", title, nil, 6, nil), 1, @"text", @"a", {LAST, "a"});
    TRUE_THAT(flags_of[0] == 3 && [[boxes[0] objectForKey:@"TextFieldTitles"] isEqual:LIST(@"")]);
    // Up to two choices fit into a box.
    CHECK(question(@"choose", title, nil, 0, LIST(@"a")), 1, @"choice", NUMBER(0), {FIRST});
    CHECK(question(@"choose", title, nil, 0, LIST(@"a", @"b")), 1, @"choice", NUMBER(1), {SECOND});
    CHECK(question(@"choose", title, nil, 0, LIST(@"a", @"b")), 1, @"cancel", nil, {LAST});
    CHECK(question(@"choose", title, nil, 0, LIST(@"a", @"b", @"c")), 2, @"choice", NUMBER(1), {SECOND}, {FIRST});
    CHECK(question(@"choose", title, nil, 0, LIST(@"a", @"b", @"c", @"d")), 3, @"choice", NUMBER(3), {SECOND}, {SECOND}, {SECOND});
    CHECK(question(@"choose", title, nil, 0, LIST(@"a", @"b", @"c")), 2, @"cancel", nil, {SECOND}, {GONE});
    CHECK(question(@"choose", title, nil, 0, nil), 0, @"cancel", nil, {FIRST});
    CHECK(question(@"choose", title, nil, 0, @"a"), 0, @"cancel", nil, {FIRST});
    CHECK(question(@"tell", title, text, 0, nil), 1, @"ok", nil, {LAST});
    objc_autoreleasePoolPop(pool);
    printf("%s\n", failed ? "FAILED" : "The questions of the sign-in are fine.");
    return failed;
}
