// Reads the pages Apple's server sends during a sign-in. They're made for iOS's own page framework (RemoteUI), which
// iOS 6 has in a version that doesn't know the field for a code yet. This only looks for what a dialog can show: texts,
// the fields for a code or a password and the links ("Didn't get a code?").
@interface Node : NSObject <NSXMLParserDelegate>
@property (nonatomic, copy) NSString *name;
@property (nonatomic, copy) NSDictionary *attributes;
@property (nonatomic, strong) NSMutableArray *children;
@property (nonatomic, strong) NSMutableString *text;
@property (nonatomic, unsafe_unretained) Node *parent;
@property (nonatomic, unsafe_unretained) Node *open;  // while reading: the element that isn't closed yet
@end

@implementation Node
- (instancetype)init {
    if ((self = [super init])) {
        _children = [NSMutableArray new];
        _text = [NSMutableString new];
        _attributes = @{};
        _name = @"";
    }
    return self;
}
- (void)parser:(NSXMLParser *)parser didStartElement:(NSString *)name namespaceURI:(NSString *)space
 qualifiedName:(NSString *)qualified attributes:(NSDictionary *)attributes {
    Node *node = [Node new];
    node.name = name;
    node.attributes = attributes ?: @{};
    node.parent = self.open;
    [self.open.children addObject:node];
    self.open = node;
}
- (void)parser:(NSXMLParser *)parser didEndElement:(NSString *)name namespaceURI:(NSString *)space qualifiedName:(NSString *)qualified {
    if (self.open.parent)
        self.open = self.open.parent;
}
- (void)parser:(NSXMLParser *)parser foundCharacters:(NSString *)characters {
    [self.open.text appendString:characters];
}
- (void)parser:(NSXMLParser *)parser foundCDATA:(NSData *)data {
    NSString *characters = [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding];
    if (characters)
        [self.open.text appendString:characters];
}

// This element and everything in it, in the order of the document.
- (void)collect:(NSMutableArray *)all {
    [all addObject:self];
    for (Node *child in self.children)
        [child collect:all];
}
- (NSArray *)all {
    NSMutableArray *all = [NSMutableArray new];
    [self collect:all];
    return all;
}
- (Node *)first:(NSString *)name {
    for (Node *node in self.all)
        if ([node.name isEqualToString:name])
            return node;
    return nil;
}
@end

static NSString *tidy(NSString *text) {
    NSMutableArray *words = [NSMutableArray new];
    for (NSString *word in [text componentsSeparatedByCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]])
        if (word.length)
            [words addObject:word];
    return [words componentsJoinedByString:@" "];
}

// Apple puts whole pages of HTML with their styles into some elements. This is what can be read of them.
static NSString *read_html(NSString *html) {
    NSMutableArray *pieces = [NSMutableArray new];
    NSScanner *scanner = [NSScanner scannerWithString:html];
    while (!scanner.atEnd) {
        NSString *piece = @"", *tag = @"";
        [scanner scanUpToString:@"<" intoString:&piece];
        [pieces addObject:piece];
        if ([scanner scanString:@"<!--" intoString:NULL]) {
            [scanner scanUpToString:@"-->" intoString:NULL];
            [scanner scanString:@"-->" intoString:NULL];
        } else if ([scanner scanString:@"<" intoString:NULL]) {
            [scanner scanUpToString:@">" intoString:&tag];
            [scanner scanString:@">" intoString:NULL];
            NSString *name = [[tag componentsSeparatedByCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]][0] lowercaseString];
            if ([@[@"head", @"style", @"script"] containsObject:name])
                [scanner scanUpToString:[NSString stringWithFormat:@"</%@", name] intoString:NULL];
        }
    }
    NSString *text = [pieces componentsJoinedByString:@" "];
    NSArray *signs = @[@"&nbsp;", @" ", @"&lt;", @"<", @"&gt;", @">", @"&quot;", @"\"", @"&#39;", @"'", @"&apos;", @"'", @"&amp;", @"&"];
    for (NSUInteger i = 0; i < signs.count; i += 2)
        text = [text stringByReplacingOccurrencesOfString:signs[i] withString:signs[i + 1]];
    return text;
}

// The text of an element is in it, or in one of these attributes.
static NSString *words_of(Node *node) {
    NSString *text = tidy([node.name hasPrefix:@"html"] ? read_html(node.text) : node.text);
    for (NSString *key in @[@"label", @"title", @"value", @"header", @"message"])
        if (!text.length && [node.attributes[key] isKindOfClass:[NSString class]])
            text = tidy(node.attributes[key]);
    return text;
}

static NSString *link_of(Node *node) {
    NSString *link = node.attributes[@"url"] ?: node.attributes[@"footerLinkURL"];
    return link.length && ![node.name isEqualToString:@"pinView"] ? link : nil;
}

// Nil if it isn't one of Apple's pages, for example because an error page in HTML came instead.
static Node *read_page(NSData *data) {
    if (!data.length)
        return nil;
    NSXMLParser *parser = [[NSXMLParser alloc] initWithData:data];
    Node *top = [Node new];
    top.open = top;
    parser.delegate = top;
    return [parser parse] && [top first:@"xmlui"] ? top : nil;
}

// The page or the message box that a link like "#more" means.
static Node *named(Node *document, NSString *name) {
    for (Node *node in document.all)
        if (([node.name isEqualToString:@"page"] || [node.name isEqualToString:@"alert"]) &&
            ([node.attributes[@"id"] isEqualToString:name] || [node.attributes[@"name"] isEqualToString:name]))
            return node;
    return nil;
}

static BOOL is_one_of(NSString *name, NSArray *names) {
    return [names containsObject:name];
}

static NSString *title_of(Node *page) {
    if ([page.name isEqualToString:@"alert"])
        return tidy(page.attributes[@"title"]);
    NSString *header = nil, *bar = nil;
    for (Node *node in page.all) {
        if (!header.length && is_one_of(node.name, @[@"header", @"pinView", @"headerView", @"htmlHeader"]))
            header = [node.name isEqualToString:@"pinView"] ? tidy(node.attributes[@"label"] ?: node.attributes[@"header"]) : words_of(node);
        if (!bar.length && [node.name isEqualToString:@"navigationBar"])
            bar = tidy(node.attributes[@"title"]);
    }
    return header.length ? header : bar.length ? bar : tidy(page.attributes[@"title"]);
}

// Everything else to read on the page, except the names of the links.
static NSString *text_of(Node *page) {
    if ([page.name isEqualToString:@"alert"])
        return tidy(page.attributes[@"message"]);
    NSMutableArray *texts = [NSMutableArray new];
    NSString *title = title_of(page);
    for (Node *node in page.all) {
        if (link_of(node) || !is_one_of(node.name, @[@"subHeader", @"detailHeader", @"footer", @"footerView", @"header", @"labelRow", @"label", @"htmlHeader", @"htmlFooter"]))
            continue;
        NSString *text = words_of(node);
        if (text.length && ![text isEqualToString:title] && ![texts containsObject:text])
            [texts addObject:text];
    }
    return [texts componentsJoinedByString:@"\n"];
}

static BOOL is_to_cancel(Node *node) {
    for (NSString *key in node.attributes)
        if ([node.attributes[key] rangeOfString:@"cancel" options:NSCaseInsensitiveSearch].length)
            return YES;
    return [node.name rangeOfString:@"cancel" options:NSCaseInsensitiveSearch].length > 0;
}

// What can be chosen: elements with a link and a name, without a way to cancel, which the dialog has itself.
static NSArray *links_of(Node *page) {
    NSMutableArray *links = [NSMutableArray new];
    for (Node *node in page.all) {
        NSString *link = link_of(node), *name = [node.attributes[@"footerLinkURL"] length] ? tidy(node.attributes[@"footer"]) : words_of(node);
        if (!link || !name.length || is_to_cancel(node) ||
            [node.attributes[@"isModalHTMLView"] boolValue] || [node.attributes[@"footerLinkIsModalHTMLView"] boolValue])
            continue;
        [links addObject:@{@"name": name, @"link": link, @"method": node.attributes[@"httpMethod"] ?: @"GET"}];
    }
    return links;
}

// The rows to enter a text in, such as the password that Apple wants once more from an older version of iOS
static NSArray *fields_of(Node *page) {
    NSMutableArray *fields = [NSMutableArray new];
    for (Node *node in page.all)
        if ([node.name isEqualToString:@"editableTextRow"] && [node.attributes[@"id"] length])
            [fields addObject:node];
    return fields;
}

// The link that sends what was entered in them
static NSDictionary *link_to_send(NSArray *links) {
    for (NSDictionary *link in links)
        if ([[link[@"method"] uppercaseString] isEqualToString:@"POST"])
            return link;
    return links.firstObject;
}

// A message box that is shown together with the page, for example for a wrong code.
static Node *alert_of(Node *document) {
    for (Node *node in document.all)
        if ([node.name isEqualToString:@"alert"] && ![node.attributes[@"id"] length])
            return node;
    // Without a page, a message box with a name is there to be shown as well.
    return [document first:@"page"] ? nil : [document first:@"alert"];
}

// What goes back to the server: what was entered, under the names of the fields, and what the page wants to get back.
static NSData *answer_for(Node *document, NSDictionary *entered) {
    NSMutableDictionary *answer = [NSMutableDictionary new];
    [answer addEntriesFromDictionary:entered ?: @{}];
    [answer addEntriesFromDictionary:[document first:@"updateInfo"].attributes ?: @{}];
    Node *info = [document first:@"serverInfo"];
    if (info)
        answer[@"serverInfo"] = info.attributes;
    return [NSPropertyListSerialization dataWithPropertyList:answer format:NSPropertyListXMLFormat_v1_0 options:0 error:NULL];
}
