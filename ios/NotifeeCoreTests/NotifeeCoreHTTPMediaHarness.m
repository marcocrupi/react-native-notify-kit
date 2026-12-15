// One process per scenario. No requests are submitted to the notification center.
#import <Foundation/Foundation.h>
#import <Intents/Intents.h>
#import <UserNotifications/UserNotifications.h>
#import <objc/runtime.h>
#import <stdatomic.h>
#import "NotifeeCore+NSURLSession.h"
#import "NotifeeCore.h"
#import "NotifeeCoreDownloadDelegate.h"
#import "NotifeeCoreExtensionHelper.h"
#import "NotifeeCoreUtil.h"

@interface NotifeeCore (HTTPMediaHarness)
+ (UNMutableNotificationContent *)triggerNotificationContentForNotification:
                                      (NSDictionary *)notification
                                                                    trigger:(NSDictionary *)trigger;
+ (UNNotificationRequest *)rollingNotificationRequestForPublicId:(NSString *)publicId
                                                    occurrenceMs:(NSNumber *)occurrenceMs
                                                         content:
                                                             (UNMutableNotificationContent *)content
                                                           error:(NSError **)error;
@end

@interface NotifeeCoreUtil (HTTPMediaHarness)
+ (INSendMessageIntent *)generateSenderIntentForCommunicationNotification:(NSDictionary *)info
                                                                 deadline:(dispatch_time_t)deadline;
@end

static NSString *cache;
static NSString *scenario;
static NSData *png;
static NSString *typeHint;
static BOOL injected;
static NSString *collision;
static NSURL *factoryFile;
static NSInteger transportCode;
static BOOL optionsSeen;
static NSInteger factoryCalls;
static NSString *promotedPath;
static dispatch_semaphore_t downloadReturned;
static dispatch_block_t expire;
static dispatch_time_t cutoff;
static _Atomic(dispatch_time_t) clockValue;
static atomic_int clockReads;
static dispatch_semaphore_t releaseWorker;
static dispatch_semaphore_t workerReady;

// Let actual networking, promotion and factory run. Only move the clock at
// publication, or fire the request's own finalizer before returning the object.
static dispatch_time_t PublicationTime(void) {
  if ([scenario hasSuffix:@"Before"]) return cutoff - 1;
  return [scenario hasSuffix:@"At"] ? cutoff : cutoff + 1;
}

static void ControlDeadline(BOOL nse) {
  clockValue = dispatch_time(DISPATCH_TIME_NOW, 0);
  cutoff = dispatch_time(clockValue, 20 * NSEC_PER_SEC);
  if (!nse) {
    Method now = class_getClassMethod(NotifeeCoreUtil.class,
                                      NSSelectorFromString(@"communicationAvatarCurrentTime"));
    if ([scenario isEqual:@"deadlineAbandoned"]) {
      // Pause after the worker observed a pre-cutoff time. The caller must
      // return at its real deadline without waiting for this worker.
      cutoff = dispatch_time(clockValue, 2 * NSEC_PER_SEC);
      releaseWorker = dispatch_semaphore_create(0);
      workerReady = dispatch_semaphore_create(0);
    }
    method_setImplementation(
        now, imp_implementationWithBlock(^dispatch_time_t(id cls) {
          if (atomic_fetch_add(&clockReads, 1) < 2) return clockValue;
          if (releaseWorker) {
            dispatch_semaphore_signal(workerReady);
            if (dispatch_semaphore_wait(releaseWorker,
                                        dispatch_time(DISPATCH_TIME_NOW, 6 * NSEC_PER_SEC)))
              abort();
            return cutoff - 1;
          }
          return PublicationTime();
        }));
    return;
  }
  Class helper = NotifeeCoreExtensionHelper.class;
  Method now = class_getInstanceMethod(helper, NSSelectorFromString(@"orchestrationCurrentTime"));
  method_setImplementation(now, imp_implementationWithBlock(^dispatch_time_t(id obj) {
                             return clockValue;
                           }));
  Method schedule = class_getInstanceMethod(
      helper, NSSelectorFromString(@"scheduleOrchestrationFinalizerAtDeadline:block:"));
  method_setImplementation(schedule, imp_implementationWithBlock(
                                         ^(id obj, dispatch_time_t time, dispatch_block_t block) {
                                           cutoff = time;
                                           expire = [block copy];
                                         }));
}

NSArray<NSString *> *MediaCache(NSSearchPathDirectory directory, NSSearchPathDomainMask mask,
                                BOOL expand) {
  if (directory == NSCachesDirectory && mask == NSUserDomainMask) return @[ cache ];
  return NSSearchPathForDirectoriesInDomains(directory, mask, expand);
}

// Arrange a real move failure with an existing destination owned by someone else.
static void Occupy(NSString *destination) {
  if ([@"sentinel" writeToFile:destination
                    atomically:NO
                      encoding:NSUTF8StringEncoding
                         error:NULL]) {
    collision = destination;
    injected = YES;
  }
}

static void CancelAfterGET(NSURLSessionTask *task) {
  dispatch_async(dispatch_get_global_queue(QOS_CLASS_DEFAULT, 0), ^{
    NSString *flag = [cache stringByAppendingPathComponent:@"started"];
    for (int i = 0; i < 500; ++i) {
      if ([[NSFileManager defaultManager] fileExistsAtPath:flag]) {
        [task cancel];
        return;
      }
      [NSThread sleepForTimeInterval:0.01];
    }
  });
}

typedef void (^DownloadCompletion)(NSURL *, NSURLResponse *, NSError *);

// Forward the original task and response. For the missing-file probe only,
// remove the temporary file before the consumer can promote it.
static void ObserveDownloads(BOOL nse) {
  NSURLSession *sample = [NSURLSession
      sessionWithConfiguration:[NSURLSessionConfiguration defaultSessionConfiguration]];
  Class sessionClass = [sample class];
  [sample finishTasksAndInvalidate];
  if (nse) {
    SEL sel = @selector(downloadTaskWithURL:completionHandler:);
    Method method = class_getInstanceMethod(sessionClass, sel);
    id (*original)(id, SEL, id, DownloadCompletion) = (void *)method_getImplementation(method);
    method_setImplementation(
        method,
        imp_implementationWithBlock(^id(id session, NSURL *url, DownloadCompletion callback) {
          NSURLSessionTask *task =
              original(session, sel, url, ^(NSURL *file, NSURLResponse *response, NSError *error) {
                transportCode = error.code;
                promotedPath = [file.path
                    stringByAppendingPathExtension:response.suggestedFilename.pathExtension.length
                                                       ? response.suggestedFilename.pathExtension
                                                       : @"png"];
                if ([scenario isEqual:@"missing"] && file)
                  injected = [[NSFileManager defaultManager] removeItemAtURL:file error:NULL];
                if ([scenario isEqual:@"move"] && file)
                  Occupy([file.path stringByAppendingString:@".png"]);
                callback(file, response, error);
                dispatch_semaphore_signal(downloadReturned);
              });
          if ([scenario isEqual:@"cancel"]) CancelAfterGET(task);
          return task;
        }));
  } else if ([scenario isEqual:@"cancel"]) {
    SEL sel = @selector(dataTaskWithRequest:);
    Method method = class_getInstanceMethod(sessionClass, sel);
    id (*original)(id, SEL, id) = (void *)method_getImplementation(method);
    method_setImplementation(method, imp_implementationWithBlock(^id(id session, id request) {
                               NSURLSessionTask *task = original(session, sel, request);
                               CancelAfterGET(task);
                               return task;
                             }));
  }
  if ([scenario isEqual:@"midCancel"]) {
    SEL sel = @selector(URLSession:dataTask:didReceiveData:);
    Method m = class_getInstanceMethod(NotifeeCoreDownloadDelegate.class, sel);
    void (*original)(id, SEL, id, id, id) = (void *)method_getImplementation(m);
    method_setImplementation(m, imp_implementationWithBlock(^(
                                    id delegate, id session, NSURLSessionTask *task, NSData *data) {
                               original(delegate, sel, session, task, data);
                               injected = data.length > 0 && ![delegate isDone];
                               [task cancel];
                             }));
  }
  if ([scenario isEqual:@"afterClose"]) {
    SEL sel = @selector(URLSession:task:didCompleteWithError:);
    Method m = class_getInstanceMethod(NotifeeCoreDownloadDelegate.class, sel);
    void (*original)(id, SEL, id, id, id) = (void *)method_getImplementation(m);
    method_setImplementation(
        m, imp_implementationWithBlock(
               ^(id delegate, id session, NSURLSessionTask *task, NSError *error) {
                 original(delegate, sel, session, task, error);
                 injected = !error && [delegate isDone];
                 [task cancel];
                 dispatch_semaphore_signal(downloadReturned);
               }));
  }
  if (!nse && ([scenario isEqual:@"move"] || [scenario isEqual:@"missing"])) {
    SEL sel = @selector(URLSession:task:didCompleteWithError:);
    Method method = class_getInstanceMethod(NotifeeCoreDownloadDelegate.class, sel);
    void (*original)(id, SEL, id, id, id) = (void *)method_getImplementation(method);
    method_setImplementation(
        method, imp_implementationWithBlock(^(id delegate, id session, id task, id error) {
          NSFileManager *manager = NSFileManager.defaultManager;
          NSString *name = [[manager contentsOfDirectoryAtPath:cache error:NULL] firstObject];
          NSString *path = [cache stringByAppendingPathComponent:name];
          if ([scenario isEqual:@"move"])
            Occupy([path stringByAppendingString:@".png"]);
          else
            injected = [manager removeItemAtPath:path error:NULL];
          original(delegate, sel, session, task, error);
        }));
  }
}

static void ObserveFactories(void) {
  SEL sel = @selector(attachmentWithIdentifier:URL:options:error:);
  Method method = class_getClassMethod(UNNotificationAttachment.class, sel);
  id (*original)(id, SEL, id, id, id, NSError **) = (void *)method_getImplementation(method);
  method_setImplementation(
      method, imp_implementationWithBlock(^id(id cls, NSString *identifier, NSURL *url,
                                              NSDictionary *options, NSError **error) {
        factoryCalls++;
        if ([identifier isEqual:@"asset"])
          optionsSeen = [options[UNNotificationAttachmentOptionsTypeHintKey] isEqual:typeHint];
        if ([scenario hasPrefix:@"factory"]) {
          factoryFile = url;
          injected = [[NSData dataWithContentsOfURL:url] isEqual:png];
          return nil;
        }
        id attachment = original(cls, sel, identifier, url, options, error);
        if ([scenario hasPrefix:@"deadline"] && attachment) {
          injected = [NSFileManager.defaultManager fileExistsAtPath:url.path];
          clockValue = PublicationTime();
          if ([scenario isEqual:@"deadlineDelivered"]) expire();
        }
        return attachment;
      }));
  if ([scenario hasPrefix:@"avatarNil"]) {
    Method image = class_getClassMethod(INImage.class, @selector(imageWithURL:));
    id (*make)(id, SEL, id) = (void *)method_getImplementation(image);
    method_setImplementation(image, imp_implementationWithBlock(^id(id cls, NSURL *url) {
                               if (!injected || [scenario isEqual:@"avatarNilBoth"]) {
                                 injected = [[NSData dataWithContentsOfURL:url] isEqual:png];
                                 factoryFile = url;
                                 return nil;
                               }
                               return make(cls, @selector(imageWithURL:), url);
                             }));
  }
}

// Observe the exact publication boundary, independent of scheduler timing.
@interface CloseProbe : NSObject
@property(nonatomic, weak) NotifeeCoreDownloadDelegate *delegate;
@property(nonatomic) BOOL early;
@property(nonatomic) int closes;
@end
@implementation CloseProbe
- (void)closeFile {
  self.early |= self.delegate.isDone;
  self.closes++;
}
- (BOOL)closeAndReturnError:(NSError **)error {
  [self closeFile];
  if (![scenario isEqual:@"close"]) return YES;
  *error = [NSError errorWithDomain:NSCocoaErrorDomain code:NSFileWriteUnknownError userInfo:nil];
  return NO;
}
- (void)writeData:(NSData *)data {
}
- (BOOL)writeData:(NSData *)data error:(NSError **)error {
  *error = [NSError errorWithDomain:NSCocoaErrorDomain
                               code:NSFileWriteOutOfSpaceError
                           userInfo:nil];
  return NO;
}
@end

static BOOL DelegateProbe(void) {
  NSString *path = [cache stringByAppendingPathComponent:@"probe"];
  NotifeeCoreDownloadDelegate *delegate =
      [[NotifeeCoreDownloadDelegate alloc] initWithFilePath:path];
  CloseProbe *probe = [CloseProbe new];
  probe.delegate = delegate;
  [delegate setValue:probe forKey:@"outputHandle"];
  NSError *failure = [NSError errorWithDomain:NSURLErrorDomain
                                         code:NSURLErrorCancelled
                                     userInfo:nil];
  NSURLSession *session = NSURLSession.sharedSession;
  NSURLSessionDataTask *task = [session dataTaskWithURL:[NSURL URLWithString:@"http://127.0.0.1/"]];
  if ([scenario isEqual:@"limit"]) {
    for (NSNumber *length in @[ @50000000, @50000001 ]) {
      NSURLResponse *response = [[NSURLResponse alloc] initWithURL:task.originalRequest.URL
                                                          MIMEType:@"image/png"
                                             expectedContentLength:length.integerValue
                                                  textEncodingName:nil];
      __block NSInteger disposition = -1;
      [delegate URLSession:session
                    dataTask:task
          didReceiveResponse:response
           completionHandler:^(NSURLSessionResponseDisposition value) {
             disposition = value;
           }];
      if (disposition != (length.integerValue == 50000000 ? NSURLSessionResponseAllow
                                                          : NSURLSessionResponseCancel))
        return NO;
    }
  }
  if ([scenario isEqual:@"write"] || [scenario isEqual:@"close"]) {
    BOOL write = [scenario isEqual:@"write"];
    if (write) [delegate URLSession:session dataTask:task didReceiveData:png];
    [delegate URLSession:session task:task didCompleteWithError:nil];
    printf("error=%ld\n", (long)delegate.error.code);
    return delegate.isDone &&
           delegate.error.code == (write ? NSFileWriteOutOfSpaceError : NSFileWriteUnknownError);
  }
  [delegate URLSession:session task:task didCompleteWithError:failure];
  if ([scenario isEqual:@"limit"]) return YES;
  BOOL published = delegate.isDone && delegate.error == failure;
  [delegate URLSession:session didBecomeInvalidWithError:nil];
  printf("early=%d closes=%d published=%d preserved=%d\n", probe.early, probe.closes, published,
         delegate.error == failure);
  return !probe.early && probe.closes == 1 && published && delegate.error == failure;
}

// Fire the real finalizer after INImage has consumed a successful avatar but
// before the intent can be passed to the provider.
static BOOL ExpireDuringIntent(NSString *sender, NSString *group) {
  ControlDeadline(YES);
  Method method = class_getClassMethod(INImage.class, @selector(imageWithURL:));
  id (*make)(id, SEL, id) = (void *)method_getImplementation(method);
  __block int images = 0;
  method_setImplementation(method, imp_implementationWithBlock(^id(id cls, NSURL *url) {
                             id image = make(cls, @selector(imageWithURL:), url);
                             if (image && [[NSData dataWithContentsOfURL:url] isEqual:png])
                               images++;
                             if (images == 1) expire();
                             return image;
                           }));
  __block int providers = 0;
  Method provider = class_getInstanceMethod(UNNotificationContent.class,
                                            @selector(contentByUpdatingWithProvider:error:));
  method_setImplementation(provider,
                           imp_implementationWithBlock(^id(id obj, id intent, NSError **err) {
                             providers++;
                             return nil;
                           }));
  NSDictionary *info = @{
    @"sender" : @{@"id" : @"sender", @"displayName" : @"Sender", @"avatar" : sender},
    @"groupName" : @"Group",
    @"groupAvatar" : group,
    @"conversationId" : @"same"
  };
  NSDictionary *options =
      @{@"title" : @"Enriched",
        @"body" : @"Message",
        @"ios" : @{@"communicationInfo" : info}};
  UNMutableNotificationContent *raw = [UNMutableNotificationContent new];
  raw.userInfo = @{@"notifee_options" : options};
  UNNotificationRequest *request = [UNNotificationRequest requestWithIdentifier:@"same"
                                                                        content:raw
                                                                        trigger:nil];
  __block int calls = 0;
  __block UNNotificationContent *result;
  [NotifeeCore populateNotificationContent:request
                               withContent:raw
                        withContentHandler:^(UNNotificationContent *content) {
                          calls++;
                          result = content;
                        }];
  printf("calls=%d images=%d providers=%d\n", calls, images, providers);
  return calls == 1 && images == 2 && providers == 0 && [result.title isEqual:@"Enriched"] &&
         [result.body isEqual:@"Message"];
}

static BOOL CheckContent(NSString *mode, NSString *url, NSString *other, int expected) {
  NSDictionary *media = @{@"url" : url, @"id" : @"asset", @"typeHint" : typeHint};
  NSMutableDictionary *ios = [@{@"badgeCount" : @7, @"attachments" : @[ media ]} mutableCopy];
  NSMutableDictionary *options = [@{
    @"title" : @"Enriched",
    @"body" : @"Message",
    @"ios" : ios,
    @"data" : @{@"test" : @"metadata"},
    @"id" : @"note"
  } mutableCopy];
  if ([scenario hasPrefix:@"mixed"]) {
    ios[@"attachments"] =
        @[ media, @{@"url" : other, @"id" : @"rejected"}, @{@"url" : url, @"id" : @"last"} ];
  }
  BOOL image = [scenario hasPrefix:@"image"];
  if (image) {
    [ios removeObjectForKey:@"attachments"];
    options[@"image"] = url;
  }
  if ([scenario isEqual:@"explicit"]) options[@"image"] = other;
  __block UNNotificationContent *result;
  __block int calls = 0;
  BOOL nse = [mode isEqual:@"nse"];
  if (nse) {
    UNMutableNotificationContent *raw = [UNMutableNotificationContent new];
    raw.title = @"Original";
    raw.userInfo = @{@"notifee_options" : options, @"gcm.message_id" : @"preserved"};
    UNNotificationRequest *request = [UNNotificationRequest requestWithIdentifier:@"request"
                                                                          content:raw
                                                                          trigger:nil];
    dispatch_semaphore_t done = dispatch_semaphore_create(0);
    [NotifeeCore populateNotificationContent:request
                                 withContent:raw
                          withContentHandler:^(UNNotificationContent *content) {
                            result = content;
                            calls++;
                            dispatch_semaphore_signal(done);
                          }];
    if (dispatch_semaphore_wait(done, dispatch_time(DISPATCH_TIME_NOW, 30 * NSEC_PER_SEC)))
      return NO;
    if ([scenario hasPrefix:@"deadline"]) {
      if (dispatch_semaphore_wait(downloadReturned,
                                  dispatch_time(DISPATCH_TIME_NOW, 5 * NSEC_PER_SEC)))
        return NO;
      expire();
      BOOL remains = [NSFileManager.defaultManager fileExistsAtPath:promotedPath];
      printf("promoted=%d retained=%d count=%lu calls=%d\n", injected, remains,
             (unsigned long)result.attachments.count, calls);
      if (!injected || remains != (expected != 0)) {
        if (injected && remains)
          [NSFileManager.defaultManager removeItemAtPath:promotedPath error:NULL];
        return NO;
      }
    }
  } else if ([mode isEqual:@"local"]) {
    result = [NotifeeCore buildNotificationContent:options withTrigger:nil];
  } else {
    UNMutableNotificationContent *content =
        [NotifeeCore triggerNotificationContentForNotification:options trigger:@{}];
    if ([mode isEqual:@"rolling"]) {
      NSError *error = nil;
      UNNotificationRequest *request =
          [NotifeeCore rollingNotificationRequestForPublicId:@"note"
                                                occurrenceMs:@4102444800000
                                                     content:content
                                                       error:&error];
      if (error || !request.trigger) return NO;
      result = request.content;
    } else
      result = content;
  }
  printf("count=%lu title=%s calls=%d transport=%ld\n", (unsigned long)result.attachments.count,
         result.title.UTF8String, calls, (long)transportCode);
  BOOL ok = [result.title isEqual:@"Enriched"] && [result.body isEqual:@"Message"] &&
            [result.badge isEqual:@7] && [result.userInfo[@"test"] isEqual:@"metadata"] &&
            (!nse || (calls == 1 && [result.userInfo[@"gcm.message_id"] isEqual:@"preserved"])) &&
            result.attachments.count == expected;
  if (![scenario hasPrefix:@"factory"] && ![scenario hasPrefix:@"deadline"] &&
      ![scenario hasSuffix:@"Wav"] && ![scenario hasSuffix:@"Movie"] &&
      ![scenario hasPrefix:@"mixed-html"] &&
      ![@[ @"html", @"json", @"plain", @"random", @"header", @"truncated" ]
          containsObject:scenario])
    ok &= factoryCalls == expected;
  if (nse && expected == 0 && promotedPath && !collision) {
    ok &= ![NSFileManager.defaultManager fileExistsAtPath:promotedPath];
  }
  int i = 0;
  for (UNNotificationAttachment *attachment in result.attachments) {
    ok &= [[NSData dataWithContentsOfURL:attachment.URL] isEqual:png];
    if (!image) ok &= optionsSeen && [attachment.identifier isEqual:(i++ ? @"last" : @"asset")];
    if (nse && ![attachment.URL.path isEqual:url] && ![attachment.URL.absoluteString isEqual:url]) {
      // No OS submission. Release the observed download after checking its bytes.
      [[NSFileManager defaultManager] removeItemAtURL:attachment.URL error:NULL];
    }
  }
  if (nse && [scenario isEqual:@"cancel"]) ok &= transportCode == NSURLErrorCancelled;
  if (nse && [scenario isEqual:@"broken"]) ok &= transportCode != 0;
  return ok;
}

int main(int argc, char **argv) {
  @autoreleasepool {
    if (argc != 7) return 2;
    NSString *mode = @(argv[1]);
    scenario = @(argv[2]);
    cache = @(argv[3]);
    NSString *url = @(argv[4]);
    NSString *other = @(argv[5]);
    int expected = atoi(argv[6]);
    png = [NSData dataWithContentsOfFile:[NSBundle.mainBundle pathForResource:@"fixture"
                                                                       ofType:@"png"]];
    BOOL audio = [scenario isEqual:@"audio"];
    if (audio)
      png = [NSData dataWithContentsOfFile:[NSBundle.mainBundle pathForResource:@"fixture"
                                                                         ofType:@"wav"]];
    typeHint = audio || [scenario hasSuffix:@"Wav"] ? @"com.microsoft.waveform-audio"
               : [scenario hasSuffix:@"Movie"]      ? @"public.mpeg-4"
                                                    : @"public.png";
    if (!png.length) return 2;
    if ([mode isEqual:@"delegate"]) return DelegateProbe() ? 0 : 1;
    NSURLCache.sharedURLCache = [[NSURLCache alloc] initWithMemoryCapacity:0
                                                              diskCapacity:0
                                                                  diskPath:nil];
    downloadReturned = dispatch_semaphore_create(0);
    if ([scenario hasPrefix:@"deadline"]) ControlDeadline([mode isEqual:@"nse"]);
    if ([mode isEqual:@"intent"]) return ExpireDuringIntent(url, other) ? 0 : 1;
    ObserveDownloads([mode isEqual:@"nse"]);
    ObserveFactories();
    BOOL ok;
    if ([mode isEqual:@"avatar"] || [mode isEqual:@"bounded"]) {
      NSMutableDictionary *info = [@{
        @"sender" : @{@"id" : @"sender", @"displayName" : @"Sender", @"avatar" : url},
        @"groupName" : @"Group",
        @"groupAvatar" : other,
        @"body" : @"Message",
        @"conversationId" : @"conversation"
      } mutableCopy];
      INSendMessageIntent *intent =
          [mode isEqual:@"avatar"]
              ? [NotifeeCoreUtil generateSenderIntentForCommunicationNotification:info]
              : [NotifeeCoreUtil
                    generateSenderIntentForCommunicationNotification:info
                                                            deadline:cutoff
                                                                         ?: dispatch_time(
                                                                                DISPATCH_TIME_NOW,
                                                                                20 * NSEC_PER_SEC)];
      if (releaseWorker) {
        if (dispatch_semaphore_wait(workerReady, DISPATCH_TIME_NOW)) return 1;
        NSFileManager *manager = NSFileManager.defaultManager;
        NSArray *files = [manager contentsOfDirectoryAtPath:cache error:NULL];
        if (files.count != 1) return 1;
        NSString *promoted = [cache stringByAppendingPathComponent:files.firstObject];
        if (![[NSData dataWithContentsOfFile:promoted] isEqual:png]) return 1;
        dispatch_semaphore_signal(releaseWorker);
        for (int i = 0; i < 200 && [manager fileExistsAtPath:promoted]; ++i)
          [NSThread sleepForTimeInterval:0.01];
        printf("abandoned retained=%d\n", [manager fileExistsAtPath:promoted]);
      }
      int slots = (intent.sender.image ? 1 : 0) +
                  ([intent imageForParameterNamed:@"speakableGroupName"] ? 2 : 0);
      printf("slots=%d clockReads=%d\n", slots, atomic_load(&clockReads));
      if ([scenario hasPrefix:@"deadline"] && clockReads < 3) return 1;
      ok = slots == expected && [intent.sender.displayName isEqual:@"Sender"] &&
           [intent.content isEqual:@"Message"] &&
           [intent.conversationIdentifier isEqual:@"conversation"] &&
           [intent.speakableGroupName.spokenPhrase isEqual:@"Group"];
    } else if ([mode isEqual:@"sync"]) {
      NSError *error = nil;
      NSString *path = [cache stringByAppendingPathComponent:@"stage"];
      if ([scenario isEqual:@"collision"]) Occupy(path);
      NSString *name = [NotifeeCoreNSURLSession downloadItemAtURL:[NSURL URLWithString:url]
                                                           toFile:path
                                                            error:&error];
      printf("name=%s error=%s/%ld\n", name.UTF8String, error.domain.UTF8String, (long)error.code);
      ok = !name && error != nil;
      if ([scenario isEqual:@"cancel"]) ok &= error.code == NSURLErrorCancelled;
      if ([scenario isEqual:@"midCancel"]) ok &= injected && error.code == NSURLErrorCancelled;
      if ([scenario isEqual:@"broken"])
        ok &= [error.domain isEqual:NSURLErrorDomain] &&
              error.code == NSURLErrorNetworkConnectionLost;
      if ([scenario isEqual:@"png404"])
        ok &= error.code == NSURLErrorBadServerResponse &&
              [error.userInfo[@"statusCode"] isEqual:@404];
      if ([scenario isEqual:@"empty"]) ok &= error.code == NSURLErrorZeroByteResource;
      if ([scenario isEqual:@"missing"]) ok &= error.code == NSURLErrorFileDoesNotExist;
    } else {
      ok = CheckContent(mode, url, other, expected);
    }
    if ([scenario isEqual:@"afterClose"]) {
      ok &= !dispatch_semaphore_wait(downloadReturned,
                                     dispatch_time(DISPATCH_TIME_NOW, 3 * NSEC_PER_SEC)) &&
            injected;
    }
    if ([scenario hasPrefix:@"factory"] || [scenario hasPrefix:@"avatarNil"] ||
        [scenario isEqual:@"move"] || [scenario isEqual:@"missing"])
      ok &= injected;
    if (collision) {
      ok &= [[NSString stringWithContentsOfFile:collision encoding:NSUTF8StringEncoding
                                          error:NULL] isEqual:@"sentinel"];
      [[NSFileManager defaultManager] removeItemAtPath:collision error:NULL];
    }
    if (factoryFile && [scenario isEqual:@"factory"]) {
      BOOL leaked = [[NSFileManager defaultManager] fileExistsAtPath:factoryFile.path];
      printf("factoryResidual=%d\n", leaked);
      ok &= !leaked;
      if (leaked) [[NSFileManager defaultManager] removeItemAtURL:factoryFile error:NULL];
    }
    return ok ? 0 : 1;
  }
}
