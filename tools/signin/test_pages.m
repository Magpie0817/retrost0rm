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

static const char TEXT_MESSAGE[] = "<xmlui action='showModal'><page><navigationBar title='Two-Factor Authentication'>\
<linkBarItem label='Stop' position='left' httpMethod='GET' url='/dismiss' type='cancel'/></navigationBar>\
<pinView id='code' url='/submit' httpMethod='POST' numberOfFields='6'><htmlHeader><![CDATA[<html lang='en'><head><meta charset='UTF-8'/><style>body {\n\
padding: 0px 10px;\n}\n@media (prefers-color-scheme: dark) { body {color: white;} }</style></head><body><div class='subheader' style='margin: 1px'>\
Enter the code sent as a&nbsp;message<br/>to &lt;you&gt; &amp; \u2022\u202212.</div></body></html>]]></htmlHeader><footer url='#none'>No code?</footer></pinView><htmlFooter><![CDATA[<p>Below</p>]]></htmlFooter></page>\
<alert id='none' title='No code?' message='Get another one.'><button httpMethod='POST' url='/again'>Text Again</button>\
<button httpMethod='POST' url='/call'>Get a Call</button><cancelButton>Cancel</cancelButton></alert><serverInfo mode='sms'/></xmlui>";

static const char PASSWORD[] = "<xmlui style='setupAssistant'><script><![CDATA[\nfunction ready() { return xmlui.getFieldValue('password') != ''; }\n]]></script>\
<page><navigationBar title='Re-Enter Password'><linkBarItem httpMethod='GET' label='Forgot?' url='/forgot'/><linkBarItem httpMethod='POST' label='Next' enabledFunction='ready' url='/next'/></navigationBar>\
<tableView image='https://a.b/c.png'><subHeader>Because it's old.</subHeader><section><labelRow label='A NAME' disabled='true'/>\
<editableTextRow id='password' placeholder='Password' secure='true'/><editableTextRow label='nothing to send'/></section></tableView></page></xmlui>";

static NSData *data_of(const char *text) {
    return [NSData dataWithBytes:text length:strlen(text)];
}
static NSDictionary *sent(Node *document, NSDictionary *entered) {
    return [NSPropertyListSerialization propertyListWithData:answer_for(document, entered) options:0 format:NULL error:NULL];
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
        CHECK([sent(document, @{@"code": @"012345"}) isEqual:(@{@"code": @"012345", @"form": @"7", @"serverInfo": @{@"trust": @"yes"}})]);
        CHECK([sent(document, nil) isEqual:(@{@"form": @"7", @"serverInfo": @{@"trust": @"yes"}})] && !fields_of(page).count);
        // The page for a code from a text message: its header is a whole page of HTML with styles.
        Node *message = read_page(data_of(TEXT_MESSAGE)), *sms = [message first:@"page"];
        CHECK([title_of(sms) isEqualToString:@"Enter the code sent as a message to <you> & \u2022\u202212."] && [text_of(sms) isEqualToString:@"Below"]);
        CHECK([links_of(sms) isEqual:(@[@{@"name": @"No code?", @"link": @"#none", @"method": @"GET"}])]);
        CHECK(links_of(named(message, @"none")).count == 2 && ![tidy(read_html(@"a<style>b")) isEqualToString:@"a b"]);
        CHECK([tidy(read_html(@"a<!-- <b> -->b<BR>c<Script type='x'>d<e</Script >f< g>h &amp;lt; i<")) isEqualToString:@"a b c f h &lt; i"]);
        CHECK(!read_html(@"").length && !tidy(read_html(@"<head>a</head>")).length);
        // The page that wants the password once more
        Node *again = read_page(data_of(PASSWORD)), *row = [fields_of(again) firstObject];
        CHECK([title_of([again first:@"page"]) isEqualToString:@"Re-Enter Password"] && [text_of([again first:@"page"]) isEqualToString:@"Because it's old.\nA NAME"]);
        CHECK(fields_of(again).count == 1 && [row.attributes[@"id"] isEqualToString:@"password"]);
        CHECK([sent(again, @{@"password": @"a b"}) isEqual:(@{@"password": @"a b"})]);
        CHECK([link_to_send(links_of([again first:@"page"])) isEqual:(@{@"name": @"Next", @"link": @"/next", @"method": @"POST"})]);
        CHECK([link_to_send(@[@{@"method": @"get"}, @{@"method": @"post"}]) isEqual:(@{@"method": @"post"})]);
        CHECK([link_to_send(@[@{@"method": @"GET"}]) isEqual:(@{@"method": @"GET"})] && !link_to_send(@[]));
        // Without a page, a message box is what there is to see.
        Node *locked = read_page(data_of("<xmlui><alert id='a' title='Locked'/></xmlui>"));
        CHECK([title_of(alert_of(locked)) isEqualToString:@"Locked"]);
        CHECK(!read_page(data_of("<html><p>Oops<br></html>")) && !read_page(data_of("<html/>")) && !read_page(data_of("")));
        puts(failed ? "FAILED" : "The page reader of the sign-in is fine.");
    }
    return failed;
}
