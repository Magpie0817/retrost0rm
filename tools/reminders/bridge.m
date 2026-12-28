// Reminders for iOS 6: reads and writes the Mac's reminders for server.py, which the iPhone talks to.
#import <AppKit/AppKit.h>
#import <EventKit/EventKit.h>

static EKEventStore *store;
static NSTask *server;

static NSString *hex(CGColorRef color) {
    NSColor *c = color ? [[NSColor colorWithCGColor:color] colorUsingColorSpace:NSColorSpace.sRGBColorSpace] : nil;
    return c ? [NSString stringWithFormat:@"#%02X%02X%02X", (int)lround(c.redComponent * 255),
                (int)lround(c.greenComponent * 255), (int)lround(c.blueComponent * 255)] : nil;
}

static CGColorRef color(NSString *text) {
    unsigned value = 0;
    [[NSScanner scannerWithString:[text substringFromIndex:1]] scanHexInt:&value];
    return [NSColor colorWithSRGBRed:(value >> 16 & 255) / 255. green:(value >> 8 & 255) / 255.
                                blue:(value & 255) / 255. alpha:1].CGColor;
}

static NSDictionary *moment(NSDateComponents *c) {
    if (!c || c.year == NSDateComponentUndefined)
        return nil;
    NSMutableDictionary *d = [@{@"date": [NSString stringWithFormat:@"%04ld%02ld%02ld", (long)c.year, (long)c.month, (long)c.day]} mutableCopy];
    if (c.hour != NSDateComponentUndefined) {
        long minute = c.minute == NSDateComponentUndefined ? 0 : c.minute, second = c.second == NSDateComponentUndefined ? 0 : c.second;
        d[@"time"] = [NSString stringWithFormat:@"%02ld%02ld%02ld", (long)c.hour, minute, second];
        // No time zone means "wherever you are". The phone gets the one of the Mac.
        d[@"tz"] = (c.timeZone ?: NSTimeZone.localTimeZone).name;
    }
    return d;
}

static NSDateComponents *components(NSDictionary *d) {
    NSDateComponents *c = [NSDateComponents new];
    NSString *date = d[@"date"], *time = d[@"time"];
    c.calendar = [NSCalendar calendarWithIdentifier:NSCalendarIdentifierGregorian];
    c.year = [date substringToIndex:4].integerValue;
    c.month = [date substringWithRange:NSMakeRange(4, 2)].integerValue;
    c.day = [date substringFromIndex:6].integerValue;
    if ([time isKindOfClass:NSString.class]) {
        c.hour = [time substringToIndex:2].integerValue;
        c.minute = [time substringWithRange:NSMakeRange(2, 2)].integerValue;
        c.second = [time substringFromIndex:4].integerValue;
        if ([d[@"tz"] isKindOfClass:NSString.class])
            c.timeZone = [NSTimeZone timeZoneWithName:d[@"tz"]];
    }
    return c;
}

static NSDictionary *rule(EKRecurrenceRule *r) {
    NSMutableDictionary *d = [@{@"frequency": @(r.frequency), @"interval": @(r.interval)} mutableCopy];
    if (r.recurrenceEnd.endDate)
        d[@"until"] = @(floor(r.recurrenceEnd.endDate.timeIntervalSince1970));
    else if (r.recurrenceEnd.occurrenceCount)
        d[@"count"] = @(r.recurrenceEnd.occurrenceCount);
    NSMutableArray *days = [NSMutableArray array];
    for (EKRecurrenceDayOfWeek *day in r.daysOfTheWeek)
        [days addObject:@[@(day.dayOfTheWeek), @(day.weekNumber)]];
    if (days.count)
        d[@"days"] = days;
    d[@"monthdays"] = r.daysOfTheMonth;
    d[@"months"] = r.monthsOfTheYear;
    d[@"weeks"] = r.weeksOfTheYear;
    d[@"yeardays"] = r.daysOfTheYear;
    d[@"positions"] = r.setPositions;
    return d;
}

static EKRecurrenceRule *made_rule(NSDictionary *d) {
    NSMutableArray *days = d[@"days"] ? [NSMutableArray array] : nil;
    for (NSArray *day in d[@"days"])
        [days addObject:[EKRecurrenceDayOfWeek dayOfWeek:[day[0] integerValue] weekNumber:[day[1] integerValue]]];
    EKRecurrenceEnd *end = nil;
    if (d[@"until"])
        end = [EKRecurrenceEnd recurrenceEndWithEndDate:[NSDate dateWithTimeIntervalSince1970:[d[@"until"] doubleValue]]];
    else if (d[@"count"])
        end = [EKRecurrenceEnd recurrenceEndWithOccurrenceCount:[d[@"count"] unsignedIntegerValue]];
    return [[EKRecurrenceRule alloc] initRecurrenceWithFrequency:[d[@"frequency"] integerValue]
        interval:MAX(1, [d[@"interval"] integerValue]) daysOfTheWeek:days daysOfTheMonth:d[@"monthdays"]
        monthsOfTheYear:d[@"months"] weeksOfTheYear:d[@"weeks"] daysOfTheYear:d[@"yeardays"]
        setPositions:d[@"positions"] end:end];
}

static NSDictionary *alert(EKAlarm *a) {
    CLLocation *place = a.structuredLocation.geoLocation;
    if (place && a.proximity != EKAlarmProximityNone)
        return @{@"lat": @(place.coordinate.latitude), @"lon": @(place.coordinate.longitude),
                 @"radius": @(a.structuredLocation.radius), @"title": a.structuredLocation.title ?: @"",
                 @"proximity": a.proximity == EKAlarmProximityLeave ? @"leave" : @"enter"};
    if (a.absoluteDate)
        return @{@"at": @(floor(a.absoluteDate.timeIntervalSince1970))};
    return @{@"offset": @(a.relativeOffset)};
}

static EKAlarm *made_alert(NSDictionary *d) {
    if (d[@"at"])
        return [EKAlarm alarmWithAbsoluteDate:[NSDate dateWithTimeIntervalSince1970:[d[@"at"] doubleValue]]];
    if (d[@"offset"])
        return [EKAlarm alarmWithRelativeOffset:[d[@"offset"] doubleValue]];
    EKStructuredLocation *place = [EKStructuredLocation locationWithTitle:d[@"title"]];
    place.geoLocation = [[CLLocation alloc] initWithLatitude:[d[@"lat"] doubleValue] longitude:[d[@"lon"] doubleValue]];
    place.radius = [d[@"radius"] doubleValue];
    EKAlarm *a = [EKAlarm new];
    a.structuredLocation = place;
    a.proximity = [d[@"proximity"] isEqual:@"leave"] ? EKAlarmProximityLeave : EKAlarmProximityEnter;
    return a;
}

static NSDictionary *item(EKReminder *r) {
    NSMutableDictionary *d = [@{@"id": r.calendarItemIdentifier, @"title": r.title ?: @"", @"priority": @(r.priority),
                                @"created": @(floor(r.creationDate.timeIntervalSince1970)),
                                @"modified": @(floor((r.lastModifiedDate ?: r.creationDate).timeIntervalSince1970))} mutableCopy];
    d[@"notes"] = r.notes.length ? r.notes : nil;
    d[@"url"] = r.URL.absoluteString;
    d[@"due"] = moment(r.dueDateComponents);
    if (r.recurrenceRules.count)
        d[@"rule"] = rule(r.recurrenceRules[0]);
    if (r.completed)
        d[@"completed"] = @(floor((r.completionDate ?: r.lastModifiedDate ?: NSDate.date).timeIntervalSince1970));
    NSMutableArray *alarms = [NSMutableArray array];
    for (EKAlarm *a in r.alarms)
        [alarms addObject:alert(a)];
    if (alarms.count)
        d[@"alarms"] = alarms;
    return d;
}

static void change(EKReminder *r, NSDictionary *set) {
    id (^value)(NSString *) = ^id(NSString *key) { return set[key] == NSNull.null ? nil : set[key]; };
    if (set[@"title"])
        r.title = value(@"title");
    if (set[@"notes"])
        r.notes = value(@"notes");
    if (set[@"url"])
        r.URL = value(@"url") ? [NSURL URLWithString:value(@"url")] : nil;
    if (set[@"priority"])
        r.priority = [value(@"priority") unsignedIntegerValue];
    if (set[@"rule"] && !value(@"rule"))
        r.recurrenceRules = nil;
    if (set[@"due"])
        r.dueDateComponents = value(@"due") ? components(value(@"due")) : nil;
    if (value(@"rule"))
        r.recurrenceRules = @[made_rule(value(@"rule"))];
    if (set[@"alarms"]) {
        NSMutableArray *alarms = [NSMutableArray array];
        for (NSDictionary *a in value(@"alarms"))
            [alarms addObject:made_alert(a)];
        r.alarms = alarms;
    }
    if (set[@"completed"]) {
        r.completed = value(@"completed") != nil;
        if (r.completed)
            r.completionDate = [NSDate dateWithTimeIntervalSince1970:[value(@"completed") doubleValue]];
    }
}

static NSDictionary *failed(NSError *error, int status) {
    return @{@"error": error.localizedDescription ?: @"Not found", @"status": @(status)};
}

static NSDictionary *answer(NSDictionary *q) {
    NSString *what = q[@"do"];
    NSError *error = nil;
    if ([EKEventStore authorizationStatusForEntityType:EKEntityTypeReminder] != EKAuthorizationStatusFullAccess)
        return @{@"error": @"This Mac doesn't allow access to Reminders yet", @"status": @503};
    if ([what isEqual:@"lists"]) {
        [store refreshSourcesIfNecessary];
        NSMutableArray *lists = [NSMutableArray array];
        for (EKCalendar *c in [store calendarsForEntityType:EKEntityTypeReminder]) {
            NSMutableDictionary *d = [@{@"id": c.calendarIdentifier, @"title": c.title ?: @"",
                                        @"fixed": @(!c.allowsContentModifications)} mutableCopy];
            d[@"color"] = hex(c.CGColor);
            [lists addObject:d];
        }
        return @{@"lists": lists};
    }
    if ([what isEqual:@"items"]) {
        EKCalendar *c = [store calendarWithIdentifier:q[@"list"]];
        if (!c)
            return failed(nil, 404);
        dispatch_semaphore_t done = dispatch_semaphore_create(0);
        __block NSMutableArray *items = nil;
        id fetch = [store fetchRemindersMatchingPredicate:[store predicateForRemindersInCalendars:@[c]]
                                               completion:^(NSArray<EKReminder *> *found) {
            if (found) {
                items = [NSMutableArray array];
                for (EKReminder *r in found)
                    [items addObject:item(r)];
            }
            dispatch_semaphore_signal(done);
        }];
        if (dispatch_semaphore_wait(done, dispatch_time(DISPATCH_TIME_NOW, 60 * NSEC_PER_SEC)))
            [store cancelFetchRequest:fetch];
        // Never an empty list by mistake: the phone would delete its copy.
        return items ? @{@"items": items} : @{@"error": @"Reminders didn't answer", @"status": @503};
    }
    if ([what isEqual:@"save"]) {
        EKReminder *r = nil;
        if (q[@"id"]) {
            r = (EKReminder *)[store calendarItemWithIdentifier:q[@"id"]];
        } else {
            r = [EKReminder reminderWithEventStore:store];
            r.calendar = [store calendarWithIdentifier:q[@"list"]];
        }
        if (!r.calendar)
            return failed(nil, 404);
        change(r, q[@"set"]);
        if (![store saveReminder:r commit:YES error:&error]) {
            [store reset];
            return failed(error, 500);
        }
        return @{@"id": r.calendarItemIdentifier};
    }
    if ([what isEqual:@"delete"]) {
        EKReminder *r = (EKReminder *)[store calendarItemWithIdentifier:q[@"id"]];
        return r && [store removeReminder:r commit:YES error:&error] ? @{} : failed(error, r ? 500 : 404);
    }
    if ([what isEqual:@"save-list"]) {
        EKCalendar *c = q[@"id"] ? [store calendarWithIdentifier:q[@"id"]]
                                 : [EKCalendar calendarForEntityType:EKEntityTypeReminder eventStore:store];
        if (!q[@"id"])
            c.source = store.defaultCalendarForNewReminders.source;
        if (q[@"set"][@"title"])
            c.title = q[@"set"][@"title"];
        if (q[@"set"][@"color"])
            c.CGColor = color(q[@"set"][@"color"]);
        return c && [store saveCalendar:c commit:YES error:&error] ? @{@"id": c.calendarIdentifier} : failed(error, c ? 500 : 404);
    }
    if ([what isEqual:@"delete-list"]) {
        EKCalendar *c = [store calendarWithIdentifier:q[@"id"]];
        return c && [store removeCalendar:c commit:YES error:&error] ? @{} : failed(error, c ? 500 : 404);
    }
    return failed(nil, 400);
}

static void run_server(NSString *folder, NSString *code) {
    NSPipe *questions = [NSPipe pipe], *answers = [NSPipe pipe];
    server = [NSTask new];
    server.executableURL = [NSURL fileURLWithPath:@"/usr/bin/python3"];
    NSString *program = [NSBundle.mainBundle pathForResource:@"server" ofType:@"py"];
    server.arguments = code ? @[@"-B", program, folder, code] : @[@"-B", program, folder];
    server.standardOutput = questions;
    server.standardInput = answers;
    server.terminationHandler = ^(NSTask *task) { exit(1); };  // launchd starts both again
    NSError *error = nil;
    if (![server launchAndReturnError:&error]) {
        NSLog(@"server: %@", error);
        exit(1);
    }
    NSFileHandle *in = questions.fileHandleForReading, *out = answers.fileHandleForWriting;
    [NSThread detachNewThreadWithBlock:^{
        NSMutableData *left = [NSMutableData data];
        for (;;) {
            @autoreleasepool {
                NSData *more = in.availableData;
                if (!more.length)
                    exit(1);
                [left appendData:more];
                NSRange end;
                while ((end = [left rangeOfData:[NSData dataWithBytes:"\n" length:1] options:0
                                          range:NSMakeRange(0, left.length)]).location != NSNotFound) {
                    NSDictionary *question = [NSJSONSerialization JSONObjectWithData:[left subdataWithRange:NSMakeRange(0, end.location)]
                                                                             options:0 error:nil];
                    [left replaceBytesInRange:NSMakeRange(0, NSMaxRange(end)) withBytes:NULL length:0];
                    __block NSDictionary *reply = nil;
                    dispatch_sync(dispatch_get_global_queue(0, 0), ^{
                        @try {
                            reply = answer(question);
                        } @catch (NSException *e) {
                            [store reset];
                            reply = @{@"error": e.reason ?: e.name, @"status": @500};
                        }
                    });
                    NSMutableData *line = [[NSJSONSerialization dataWithJSONObject:reply options:0 error:nil] mutableCopy];
                    [line appendBytes:"\n" length:1];
                    [out writeData:line error:nil];
                }
            }
        }
    }];
}

int main(int argc, const char **argv) {
    @autoreleasepool {
        signal(SIGPIPE, SIG_IGN);
        NSString *folder = [NSSearchPathForDirectoriesInDomains(NSApplicationSupportDirectory, NSUserDomainMask, YES)[0]
                            stringByAppendingPathComponent:@"Reminders for iOS 6"];
        NSString *code = [NSString stringWithContentsOfFile:[folder stringByAppendingPathComponent:@"code"]
                                                   encoding:NSUTF8StringEncoding error:nil];
        [NSFileManager.defaultManager removeItemAtPath:[folder stringByAppendingPathComponent:@"code"] error:nil];
        store = [EKEventStore new];
        [NSApplication sharedApplication];
        NSApp.activationPolicy = NSApplicationActivationPolicyAccessory;
        [store requestFullAccessToRemindersWithCompletion:^(BOOL granted, NSError *error) {
            if (!granted)
                NSLog(@"no access to Reminders: %@", error);
            [(granted ? @"allowed" : @"denied") writeToFile:[folder stringByAppendingPathComponent:@"status"] atomically:YES
                                                 encoding:NSUTF8StringEncoding error:nil];
            dispatch_async(dispatch_get_main_queue(), ^{ run_server(folder, code.length ? code : nil); });
        }];
        [NSApp run];
    }
    return 0;
}
