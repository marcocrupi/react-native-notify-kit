// One case per process. Exercise production parsing and the Apple attachment factory.
// No notification is submitted. The network boundary redirects only fixture URLs to files.
#import <CoreGraphics/CoreGraphics.h>
#import <Foundation/Foundation.h>
#import <objc/runtime.h>
#import "NotifeeCore.h"
#import "NotifeeCoreUtil.h"

static NSInteger logs;
static BOOL dynamicLog;
void InspectLog(NSString *format, ...) {
  logs++;
  dynamicLog |= [format containsString:@"%"];
}

typedef void (^Completion)(NSURL *, NSURLResponse *, NSError *);

static void RedirectFixture(NSString *directory) {
  NSURLSession *sample =
      [NSURLSession sessionWithConfiguration:NSURLSessionConfiguration.defaultSessionConfiguration];
  SEL selector = @selector(downloadTaskWithURL:completionHandler:);
  Method method = class_getInstanceMethod(sample.class, selector);
  [sample finishTasksAndInvalidate];
  id (*download)(id, SEL, id, Completion) = (void *)method_getImplementation(method);
  method_setImplementation(
      method, imp_implementationWithBlock(^id(id session, NSURL *url, Completion callback) {
        if (![url.host isEqual:@"fixture.invalid"]) abort();
        NSURL *file = [NSURL
            fileURLWithPath:[directory stringByAppendingPathComponent:url.lastPathComponent]];
        return download(session, selector, file,
                        ^(NSURL *temp, NSURLResponse *response, NSError *error) {
                          @try {
                            callback(temp, response, error);
                          } @catch (NSException *exception) {
                            fprintf(stderr, "async exception %s\n", exception.name.UTF8String);
                            exit(2);
                          }
                        });
      }));
}

// Only the options dictionary should own the Core Graphics representation.
static BOOL CheckOwnership(void) {
  __weak NSDictionary *observed;
  @autoreleasepool {
    NSDictionary *options = [NotifeeCoreUtil attachmentOptionsFromDictionary:@{
      @"thumbnailClippingRect" : @{@"x" : @0.25, @"width" : @0.5}
    }];
    observed = options[UNNotificationAttachmentOptionsThumbnailClippingRectKey];
    if (!observed) return NO;
  }
  printf("clipping dictionary retained after release=%d\n", observed != nil);
  return observed == nil;
}

static BOOL CheckLocal(NSString *directory) {
  NSString *url = [directory stringByAppendingPathComponent:@"asset.png"];
  NSArray *entries = @[
    @{@"id" : @"local", @"url" : url},
    @{@"id" : @"private", @"url" : @"missing-private-image"},
    @{@"id" : @"second", @"url" : url},
    @{@"id" : @"second", @"url" : url},
  ];
  NSDictionary *input = @{@"id" : @"notice", @"ios" : @{@"attachments" : entries}};
  NSDictionary *trigger = @{@"type" : @0};
  for (int pending = 0; pending < 2; pending++) {
    UNNotificationContent *result = [NotifeeCore buildNotificationContent:input
                                                              withTrigger:pending ? trigger : nil];
    NSArray *ids = [result.attachments valueForKey:@"identifier"];
    NSDictionary *metadata = result.userInfo[kNotifeeUserInfoNotification];
    if (![metadata isEqual:input] || ![ids isEqual:@[ @"local", @"second", @"second" ]]) return NO;
    if (pending && ![result.userInfo[kNotifeeUserInfoTrigger] isEqual:trigger]) return NO;
  }
  printf("immediate + trigger metadata=4 native=3 logs=%ld dynamic=%d\n", (long)logs, dynamicLog);
  return logs == 2 && !dynamicLog;
}

static BOOL Check(NSDictionary *test) {
  NSDictionary *payload = test[@"payload"];
  UNMutableNotificationContent *content = [UNMutableNotificationContent new];
  content.userInfo = payload;
  UNNotificationRequest *request = [UNNotificationRequest requestWithIdentifier:@"request"
                                                                        content:content
                                                                        trigger:nil];
  dispatch_semaphore_t done = dispatch_semaphore_create(0);
  __block UNNotificationContent *result;
  __block int calls = 0;
  [NotifeeCore populateNotificationContent:request
                               withContent:content
                        withContentHandler:^(UNNotificationContent *out) {
                          result = [out copy];
                          calls++;
                          dispatch_semaphore_signal(done);
                        }];
  if (dispatch_semaphore_wait(done, dispatch_time(DISPATCH_TIME_NOW, 5 * NSEC_PER_SEC))) return NO;
  NSDictionary *metadata = result.userInfo[kNotifeeUserInfoNotification];
  NSDictionary *wire = [NSJSONSerialization
      JSONObjectWithData:[payload[@"notifee_options"] dataUsingEncoding:NSUTF8StringEncoding]
                 options:0
                   error:NULL];
  if ([test[@"name"] isEqual:@"valid-rect"]) {
    NSDictionary *options =
        [NotifeeCoreUtil attachmentOptionsFromDictionary:wire[@"ios"][@"attachments"][0]];
    CGRect rect;
    if (!CGRectMakeWithDictionaryRepresentation(
            (__bridge CFDictionaryRef)
                options[UNNotificationAttachmentOptionsThumbnailClippingRectKey],
            &rect) ||
        !CGRectEqualToRect(rect, CGRectMake(.25, 0, .75, .5)))
      return NO;
  }
  UNNotificationAttachment *asset = result.attachments.firstObject;
  NSString *actual = asset.identifier;
  id expected = test[@"expected"];
  BOOL present = ![expected isEqual:@NO];
  BOOL validClass = [actual isKindOfClass:NSString.class];
  BOOL identity =
      validClass && (expected == NSNull.null ? [[NSUUID alloc] initWithUUIDString:actual] != nil
                                             : [actual isEqual:expected]);
  // Native-only fallback cannot infer a public URL for the private temporary file.
  UNMutableNotificationContent *bare = [result mutableCopy];
  bare.userInfo = @{};
  UNNotificationRequest *native = [UNNotificationRequest requestWithIdentifier:@"bare"
                                                                       content:bare
                                                                       trigger:nil];
  NSDictionary *parsed = [NotifeeCoreUtil parseUNNotificationRequest:native];
  BOOL metadataOK = [metadata[@"ios"] isEqual:wire[@"ios"]] &&
                    [metadata[@"id"] isEqual:@"notice"] &&
                    [result.threadIdentifier isEqual:@"thread"] &&
                    [result.title isEqual:@"Title"] && [result.body isEqual:@"Body"] &&
                    [parsed[@"id"] isEqual:@"bare"] && !parsed[@"ios"][@"attachments"];
  printf("calls=%d count=%lu native=%s metadata=%d logs=%ld dynamic=%d\n", calls,
         (unsigned long)result.attachments.count,
         validClass ? actual.UTF8String : (actual ? "non-string" : "none"), metadataOK, (long)logs,
         dynamicLog);
  if (asset) [NSFileManager.defaultManager removeItemAtURL:asset.URL error:NULL];
  if (!present && ![test[@"name"] isEqual:@"null-element"] && logs == 0) return NO;
  return calls == 1 && metadataOK && !dynamicLog && result.attachments.count == present &&
         (!present || identity);
}

int main(int argc, const char *argv[]) {
  @autoreleasepool {
    RedirectFixture(@(argv[1]));
    NSDictionary *test = [NSJSONSerialization
        JSONObjectWithData:NSFileHandle.fileHandleWithStandardInput.readDataToEndOfFile
                   options:0
                     error:NULL];
    @try {
      if ([test[@"name"] isEqual:@"ownership"]) return CheckOwnership() ? 0 : 1;
      if ([test[@"name"] isEqual:@"local"]) return CheckLocal(@(argv[1])) ? 0 : 1;
      return Check(test) ? 0 : 1;
    } @catch (NSException *exception) {
      fprintf(stderr, "sync exception %s\n", exception.name.UTF8String);
      return 2;
    }
  }
}
