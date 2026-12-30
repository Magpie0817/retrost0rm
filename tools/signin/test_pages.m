// The page reader of the sign-in, with a page like Apple's.
// xcrun clang -fobjc-arc tools/signin/test_pages.m -framework Foundation -o /tmp/test_pages && /tmp/test_pages
#include <stdio.h>
#include "apple.h"
#include "page.h"

static int failed;
#define CHECK(what) do { if (!(what)) { failed++; printf("line %d: %s\n", __LINE__, #what); } } while (0)

static const char PAGE[] = "<?xml version='1.0' encoding='UTF-8'?>\
<xmlui><serverInfo trust='yes'/><updateInfo form='7'/><alert id='info' title='Information' message='Something to read'/>\
<alert title='Incorrect code' message='Try again.'/>\
<page id='first' title='Page'><navigationBar title='Bar'><linkBarItem id='cancelItem' label='Stop' url='/stop'/></navigationBar>\
<tableView><section><pinView id='code' url='/submit' numberOfFields='6' label='Enter the\n code'><subHeader>Sent to your\n   devices.</subHeader>\
</pinView></section><section><footer url='#more'>No code?</footer></section></tableView></page>\
<page id='more'><navigationBar title='Bar'/><header>No code?</header><tableView><section><linkRow label='Resend' url='/resend' httpMethod='POST'/>\
<linkRow url='/none'/><linkRow label='Cancel' url='/cancel'/><footer footer='Phone' footerLinkURL='/phone'/></section></tableView></page></xmlui>";

static NSData *data_of(const char *text) {
    return [NSData dataWithBytes:text length:strlen(text)];
}

int main(void) {
    @autoreleasepool {
        Node *document = read_page(data_of(PAGE)), *page = [document first:@"page"], *more = named(document, @"more");
        CHECK([title_of(page) isEqualToString:@"Enter the code"]);
        CHECK([text_of(page) isEqualToString:@"Sent to your devices."]);
        CHECK(links_of(page).count == 1 && [links_of(page)[0][@"link"] isEqualToString:@"#more"]);
        CHECK([title_of(more) isEqualToString:@"No code?"] && !text_of(more).length && links_of(more).count == 2);
        CHECK([links_of(more)[0][@"method"] isEqualToString:@"POST"] && [links_of(more)[1][@"name"] isEqualToString:@"Phone"]);
        CHECK([title_of(alert_of(document)) isEqualToString:@"Incorrect code"]);
        CHECK([text_of(named(document, @"info")) isEqualToString:@"Something to read"] && !named(document, @"none"));
        NSDictionary *answer = [NSPropertyListSerialization propertyListWithData:answer_for(document, [page first:@"pinView"], @"012345")
                                                                         options:0 format:NULL error:NULL];
        CHECK([answer isEqual:(@{@"code": @"012345", @"form": @"7", @"serverInfo": @{@"trust": @"yes"}})]);
        // Without a page, a message box is what there is to see.
        Node *locked = read_page(data_of("<xmlui><alert id='a' title='Locked'/></xmlui>"));
        CHECK([title_of(alert_of(locked)) isEqualToString:@"Locked"]);
        CHECK(!read_page(data_of("<html><p>Oops<br></html>")) && !read_page(data_of("<html/>")) && !read_page(data_of("")));
        puts(failed ? "FAILED" : "The page reader of the sign-in is fine.");
    }
    return failed;
}
