// Tells Siri's server whether the phone may show content from the web.
//
// Newer versions of iOS send that along with the time zone, the region and so on. iOS 6 doesn't know the setting yet, and without
// it today's server says no: ask about the weather, and Siri answers "To allow Web Search Content, you'll need to change
// settings on your device." Like iOS 6's own web search, this follows the switch for Safari in Settings > General > Restrictions.
// It's built without an iOS SDK, so this declares what it uses.
typedef signed char BOOL;
typedef struct objc_method *Method;
typedef void (*IMP)(void);

extern Class objc_getClass(const char *);
extern Method class_getInstanceMethod(Class, SEL);
extern IMP method_setImplementation(Method, IMP);
extern id MCFeatureSafariAllowed;

@interface NSObject
+ (id)sharedConnection;
+ (id)numberWithBool:(BOOL)value;
- (int)effectiveBoolValueForSetting:(id)setting;
- (void)setProperty:(id)value forKey:(id)key;
@end

enum { FORBIDDEN = 2 };
static void (*set_restrictions)(id, SEL, id);

// iOS 6 calls this once for every message with the phone's settings.
static void add_web_content(id message, SEL command, id restrictions) {
    set_restrictions(message, command, restrictions);
    BOOL allowed = [[objc_getClass("MCProfileConnection") sharedConnection] effectiveBoolValueForSetting:MCFeatureSafariAllowed] != FORBIDDEN;
    [message setProperty:[objc_getClass("NSNumber") numberWithBool:allowed] forKey:@"allowUserGeneratedContent"];
}

__attribute__((constructor)) static void start(void) {
    Method method = class_getInstanceMethod(objc_getClass("SASetAssistantData"), @selector(setParentalRestrictions:));
    if (method)
        set_restrictions = (void (*)(id, SEL, id))method_setImplementation(method, (IMP)add_web_content);
}
