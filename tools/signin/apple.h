// What skeuse_signin10.m uses of iOS 10. It's built without an iOS SDK.
#include <dlfcn.h>
#include <signal.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

typedef _Bool BOOL;
#define YES ((BOOL)1)
#define NO ((BOOL)0)
#define nil ((void *)0)
typedef long NSInteger;
typedef unsigned long NSUInteger;
typedef struct { NSUInteger location, length; } NSRange;
typedef struct { unsigned long state; __unsafe_unretained id *itemsPtr; unsigned long *mutationsPtr; unsigned long extra[5]; } NSFastEnumerationState;
@class NSString, NSArray, NSDictionary, NSData, NSError, NSURL, NSXMLParser, NSSet;

@protocol NSObject
- (BOOL)isKindOfClass:(Class)class;
- (BOOL)respondsToSelector:(SEL)selector;
- (BOOL)isEqual:(id)other;
@end
// With its field: the compiler counts on the size of this class.
__attribute__((objc_root_class)) @interface NSObject <NSObject> { Class isa; }
+ (instancetype)new;
+ (instancetype)alloc;
+ (Class)class;
- (instancetype)init;
- (id)copy;
- (id)mutableCopy;
@end
@interface NSString : NSObject
+ (instancetype)stringWithFormat:(NSString *)format, ...;
+ (instancetype)stringWithUTF8String:(const char *)bytes;
- (instancetype)initWithData:(NSData *)data encoding:(NSUInteger)encoding;
@property (readonly) NSUInteger length;
@property (readonly) const char *UTF8String;
@property (readonly) BOOL boolValue;
@property (readonly) NSInteger integerValue;
@property (readonly, copy) NSString *lowercaseString, *uppercaseString;
- (BOOL)isEqualToString:(NSString *)other;
- (BOOL)hasPrefix:(NSString *)start;
- (NSString *)substringFromIndex:(NSUInteger)index;
- (NSRange)rangeOfString:(NSString *)part options:(NSUInteger)options;
- (NSArray *)componentsSeparatedByCharactersInSet:(id)characters;
- (NSString *)stringByReplacingOccurrencesOfString:(NSString *)part withString:(NSString *)other;
@end
@interface NSMutableString : NSString
- (void)appendString:(NSString *)more;
@end
@interface NSNumber : NSObject
+ (NSNumber *)numberWithBool:(BOOL)value;
+ (NSNumber *)numberWithInt:(int)value;
+ (NSNumber *)numberWithInteger:(NSInteger)value;
+ (NSNumber *)numberWithUnsignedInteger:(NSUInteger)value;
@property (readonly) NSInteger integerValue;
@property (readonly) BOOL boolValue;
@end
@interface NSArray : NSObject
+ (instancetype)arrayWithObjects:(const id [])objects count:(NSUInteger)count;
@property (readonly) NSUInteger count;
@property (readonly) id firstObject;
- (id)objectAtIndexedSubscript:(NSUInteger)index;
- (BOOL)containsObject:(id)object;
- (NSString *)componentsJoinedByString:(NSString *)between;
- (NSUInteger)countByEnumeratingWithState:(NSFastEnumerationState *)state objects:(id __unsafe_unretained [])buffer count:(NSUInteger)count;
@end
@interface NSMutableArray : NSArray
- (void)addObject:(id)object;
- (void)removeObject:(id)object;
@end
@interface NSDictionary : NSObject
+ (instancetype)dictionaryWithObjects:(const id [])objects forKeys:(const id [])keys count:(NSUInteger)count;
@property (readonly) NSUInteger count;
- (id)objectForKeyedSubscript:(id)key;
- (NSUInteger)countByEnumeratingWithState:(NSFastEnumerationState *)state objects:(id __unsafe_unretained [])buffer count:(NSUInteger)count;
@end
@interface NSMutableDictionary : NSDictionary
- (void)setObject:(id)object forKeyedSubscript:(id)key;
- (void)addEntriesFromDictionary:(NSDictionary *)other;
@end
@interface NSData : NSObject
+ (instancetype)dataWithBytes:(const void *)bytes length:(NSUInteger)length;
@property (readonly) NSUInteger length;
@property (readonly) const void *bytes;
@end
@interface NSError : NSObject
+ (instancetype)errorWithDomain:(NSString *)domain code:(NSInteger)code userInfo:(NSDictionary *)info;
@property (readonly) NSInteger code;
@property (readonly) NSString *domain, *localizedDescription;
@property (readonly) NSDictionary *userInfo;
@end
@interface NSCharacterSet : NSObject
+ (NSCharacterSet *)whitespaceAndNewlineCharacterSet;
@end
@interface NSPropertyListSerialization : NSObject
+ (NSData *)dataWithPropertyList:(id)list format:(NSUInteger)format options:(NSUInteger)options error:(NSError **)error;
+ (id)propertyListWithData:(NSData *)data options:(NSUInteger)options format:(NSUInteger *)format error:(NSError **)error;
@end
// It takes no notice of capitals.
@interface NSScanner : NSObject
+ (instancetype)scannerWithString:(NSString *)text;
@property (readonly, getter=isAtEnd) BOOL atEnd;
- (BOOL)scanUpToString:(NSString *)stop intoString:(NSString **)text;
- (BOOL)scanString:(NSString *)part intoString:(NSString **)text;
@end
@protocol NSXMLParserDelegate <NSObject>
@end
@interface NSXMLParser : NSObject
- (instancetype)initWithData:(NSData *)data;
@property (assign) id delegate;
- (BOOL)parse;
@end
@interface NSURL : NSObject
+ (instancetype)URLWithString:(NSString *)text relativeToURL:(NSURL *)base;
@property (readonly) NSString *scheme, *host, *path;
@property (readonly) NSURL *absoluteURL;
@end
@interface NSURLRequest : NSObject
@property (readonly) NSURL *URL;
@end
@interface NSMutableURLRequest : NSURLRequest
+ (instancetype)requestWithURL:(NSURL *)url;
@property (copy) NSString *HTTPMethod;
@property (copy) NSData *HTTPBody;
@property NSUInteger cachePolicy;
@property double timeoutInterval;
- (void)setValue:(NSString *)value forHTTPHeaderField:(NSString *)name;
@end
@interface NSHTTPURLResponse : NSObject
@property (readonly) NSInteger statusCode;
@property (readonly) NSURL *URL;
@property (readonly) NSDictionary *allHeaderFields;
@end
@interface NSURLProtectionSpace : NSObject
@property (readonly) NSString *authenticationMethod, *host;
@property (readonly) void *serverTrust;
@end
@interface NSURLAuthenticationChallenge : NSObject
@property (readonly) NSURLProtectionSpace *protectionSpace;
@end
@interface NSURLCredential : NSObject
+ (instancetype)credentialForTrust:(void *)trust;
@end
@interface NSURLSessionConfiguration : NSObject
+ (instancetype)ephemeralSessionConfiguration;
@end
@interface NSURLSessionTask : NSObject
- (void)resume;
@end
@interface NSURLSession : NSObject
+ (instancetype)sessionWithConfiguration:(NSURLSessionConfiguration *)configuration delegate:(id)delegate delegateQueue:(id)queue;
- (NSURLSessionTask *)dataTaskWithRequest:(NSURLRequest *)request completionHandler:(void (^)(NSData *, NSHTTPURLResponse *, NSError *))done;
@end
extern NSString *const NSURLAuthenticationMethodServerTrust, *const NSLocalizedDescriptionKey, *const NSUnderlyingErrorKey;
enum { NSUTF8StringEncoding = 4, NSCaseInsensitiveSearch = 1, NSPropertyListXMLFormat_v1_0 = 100, NSPropertyListBinaryFormat_v1_0 = 200,
       NO_CACHE = 1, USE_CREDENTIAL = 0, CANCEL_CHALLENGE = 2 };

@class Queue, Semaphore;
typedef void (^Work)(void);
extern Queue *dispatch_queue_create(const char *name, void *attributes) __attribute__((ns_returns_retained));
extern Semaphore *dispatch_semaphore_create(long value) __attribute__((ns_returns_retained));
extern long dispatch_semaphore_wait(Semaphore *, unsigned long long until), dispatch_semaphore_signal(Semaphore *);
extern void dispatch_async(Queue *, Work), dispatch_main(void) __attribute__((noreturn));
#define FOREVER (~0ull)

// AuthKit, the part of iOS that signs in to an Apple ID.
@interface AKAppleIDAuthenticationContext : NSObject
@property (copy) NSString *username;
@property (copy, getter=_password, setter=_setPassword:) NSString *password;
@property (copy) NSDictionary *httpHeadersForRemoteUI;
@property NSInteger serviceType;
@property BOOL shouldPreventInteractiveAuth, isUsernameEditable, shouldAllowAppleIDCreation;
@property NSUInteger maximumLoginAttempts;
@end
@interface AKAppleIDAuthenticationController : NSObject
- (void)authenticateWithContext:(AKAppleIDAuthenticationContext *)context completion:(void (^)(NSDictionary *results, NSError *error))done;
@end
@interface AKAppleIDServerResourceLoadDelegate : NSObject
- (void)signRequest:(NSMutableURLRequest *)request;
- (BOOL)isResponseFinal:(NSHTTPURLResponse *)response;
@end
@interface AKCertificatePinning : NSObject
+ (BOOL)isValidCertificateTrust:(void *)trust forHostname:(NSString *)host;
@end
extern NSString *const AKAuthenticationPasswordKey, *const AKAuthenticationUsernameKey, *const AKAppleIDAuthenticationErrorDomain;
// What akd calls while it signs in, if the context says that it can do these.
@protocol AKAppleIDAuthenticationLimitedUIProvider <NSObject>
@end
@protocol AKAppleIDAuthenticationUIProvider <AKAppleIDAuthenticationLimitedUIProvider>
@end
enum { CANCELLED = -7003, CANNOT_SHOW = -7013 };
