// Run with scripts/test-ios-events.sh after generating the iOS core.
#import <UIKit/UIKit.h>
#import <objc/runtime.h>
#import "NotifeeApiModule.h"
#import "NotifeeCore+UNUserNotificationCenter.h"
#import "NotifeeCoreDelegateHolder.h"
#import "NotifeeCoreUtil.h"

static int failures;
static NSMutableArray *events;
static NSMutableArray *channels;
static NSMutableArray *requests;
static NSMutableArray *completions;
static NotifeeApiModule *bridge;
static NSError *failure;
static NSUInteger results;

static void Check(BOOL ok, NSString *name) {
  printf("%s %s\n", ok ? "PASS" : "FAIL", name.UTF8String);
  if (!ok) failures++;
}

@implementation RCTEventEmitter
- (void)startObserving {
}
- (void)stopObserving {
}
- (void)addListener:(NSString *)name {
}
- (void)removeListeners:(double)count {
}
- (void)sendEventWithName:(NSString *)name body:(id)body {
  [events addObject:body];
  [channels addObject:name];
}
@end

// Supply only external inputs to the core. UN requests and content are real.
@interface Center : NSObject
@property(weak) id<UNUserNotificationCenterDelegate> delegate;
@property UIApplicationState applicationState;
@end
@implementation Center
- (void)addNotificationRequest:(UNNotificationRequest *)request
         withCompletionHandler:(void (^)(NSError *))completion {
  [requests addObject:request];
  [completions addObject:[completion copy]];
}
@end
static Center *center;

@interface Delivery : NSObject
@property(strong) UNNotificationRequest *request;
@end
@implementation Delivery
@end
@interface Response : NSObject
@property(strong) Delivery *notification;
@property(copy) NSString *actionIdentifier;
@end
@implementation Response
@end

static void Replace(Class cls, SEL selector, id block) {
  Method method = class_getClassMethod(cls, selector);
  if (!method) abort();
  method_setImplementation(method, imp_implementationWithBlock(block));
}

// Bounded wait for main-queue work, never used to decide event ownership.
static void Pump(BOOL (^ready)(void)) {
  NSDate *limit = [NSDate dateWithTimeIntervalSinceNow:5];
  while (!ready()) {
    if (limit.timeIntervalSinceNow <= 0) abort();
    [NSRunLoop.mainRunLoop runMode:NSDefaultRunLoopMode
                        beforeDate:[NSDate dateWithTimeIntervalSinceNow:0.01]];
  }
}

static void Drain(void) {
  __block BOOL done = NO;
  dispatch_async(dispatch_get_main_queue(), ^{
    dispatch_async(dispatch_get_main_queue(), ^{
      done = YES;
    });
  });
  Pump(^{
    return done;
  });
}

static NSDictionary *Payload(NSString *identifier) {
  return @{
    @"id" : identifier,
    @"data" : @{@"key" : @"value"},
    @"ios" : @{@"foregroundPresentationOptions" : @{@"banner" : @YES}}
  };
}

static Delivery *Wrap(UNNotificationRequest *request) {
  Delivery *delivery = [Delivery new];
  delivery.request = request;
  return delivery;
}

static void Present(UNNotificationRequest *request) {
  __block int calls = 0;
  [center.delegate userNotificationCenter:(id)center
                  willPresentNotification:(id)Wrap(request)
                    withCompletionHandler:^(UNNotificationPresentationOptions options) {
                      if (options != UNNotificationPresentationOptionBanner) abort();
                      calls++;
                    }];
  if (calls != 1) abort();
}

static void RespondTo(UNNotificationRequest *request, NSString *action) {
  Response *response = [Response new];
  response.notification = Wrap(request);
  response.actionIdentifier = action;
  __block int calls = 0;
  [center.delegate userNotificationCenter:(id)center
           didReceiveNotificationResponse:(id)response
                    withCompletionHandler:^{
                      calls++;
                    }];
  if (calls != 1) abort();
}

static void Respond(NSString *identifier, NSString *action) {
  UNNotificationContent *content = [NotifeeCore buildNotificationContent:Payload(identifier)
                                                             withTrigger:nil];
  RespondTo([UNNotificationRequest requestWithIdentifier:identifier content:content trigger:nil],
            action);
}

static void Reset(void) {
  Drain();
  [events removeAllObjects];
  [channels removeAllObjects];
  results = 0;
  [requests removeAllObjects];
  [completions removeAllObjects];
}

static void Post(NSUInteger count, NSError *expected = nil) {
  NSUInteger total = requests.count + count;
  for (NSUInteger i = 0; i < count; i++) {
    [NotifeeCore displayNotification:Payload(@"same")
                           withBlock:^(NSError *error) {
                             @synchronized(center) {
                               results++;
                             }
                             if (error != expected) abort();
                           }];
  }
  Pump(^{
    return (BOOL)(requests.count == total);
  });
}

static void Complete(NSUInteger index, NSError *error = nil) {
  void (^callback)(NSError *) = completions[index];
  callback(error);
}

static void Expect(NSString *name, NSUInteger count, BOOL foreground) {
  Drain();
  NSString *channel =
      foreground ? @"app.notifee.notification-event" : @"app.notifee.notification-event-background";
  BOOL ok = events.count == count && channels.count == count;
  for (NSDictionary *event in events) {
    ok &= [event[@"type"] isEqual:@3] &&
          [event[@"detail"][@"notification"][@"id"] isEqual:@"same"] &&
          [event[@"detail"][@"notification"][@"data"] isEqual:Payload(@"same")[@"data"]];
  }
  for (NSString *actual in channels) ok &= [actual isEqual:channel];
  Check(ok, [NSString stringWithFormat:@"B18 %@ expected=%lu actual=%lu", name,
                                       (unsigned long)count, (unsigned long)events.count]);
}

static void DeliveryCases(void) {
  center.applicationState = UIApplicationStateInactive;
  Post(1);
  Present(requests[0]);
  Complete(0);
  Drain();
  bridge = [NotifeeApiModule new];
  Drain();
  Check(events.count == 0, @"B18 wait for listener");
  [bridge startObserving];
  Expect(@"cold will then add, delayed delegate and listener", 1, NO);

  Reset();
  center.applicationState = UIApplicationStateActive;
  Post(1);
  Present(requests[0]);
  Complete(0);
  Expect(@"warm", 1, YES);
  Check([events.firstObject[@"detail"][@"notification"] isEqual:Payload(@"same")],
        @"B18 exact foreground payload");

  Reset();
  center.applicationState = UIApplicationStateBackground;
  Post(1);
  Complete(0);
  Expect(@"background without will", 1, NO);
  Check([events.firstObject[@"detail"][@"notification"][@"remote"] isEqual:@NO],
        @"B18 background remote flag");
  center.applicationState = UIApplicationStateActive;
  Present(requests[0]);
  Expect(@"late will after activation", 1, NO);

  Reset();
  Post(1);
  Complete(0);
  Expect(@"active completion without will", 1, YES);
  center.applicationState = UIApplicationStateInactive;
  Present(requests[0]);
  Expect(@"late will after deactivation", 1, YES);

  Reset();
  Post(1, failure);
  Complete(0, failure);
  Present(requests[0]);
  Expect(@"failed add and late will", 0, NO);
  Check(results == 1, @"B18 error returned once");
  Reset();
  Post(1);
  Present(requests[0]);
  Expect(@"no add result yet", 0, NO);
  Post(1);
  Complete(1);
  Expect(@"same ID completes independently", 1, NO);
  Complete(0);
  Complete(0);
  Expect(@"late and repeated completion", 2, NO);
  Check(results == 2, @"B18 each completion settles once");
  Reset();
  Post(1);
  Present(requests[0]);
  Drain();
  center.applicationState = UIApplicationStateActive;
  Complete(0);
  Drain();
  Check(events.count == 1, @"B18 inactive to active");
  Reset();
  Post(1);
  Present(requests[0]);
  Drain();
  center.applicationState = UIApplicationStateBackground;
  Complete(0);
  Drain();
  Check(events.count == 1, @"B18 active to background");

  Reset();
  Post(32);
  dispatch_apply(32, dispatch_get_global_queue(QOS_CLASS_DEFAULT, 0), ^(size_t i) {
    if (i % 2) Present(requests[i]);
    Complete(i);
    if (!(i % 2)) Present(requests[i]);
  });
  Expect(@"32 concurrent identical posts", 32, NO);
  Check(results == 32, @"B18 all independent promises settled");

  Reset();
  [bridge stopObserving];
  UNNotificationContent *content = [NotifeeCore buildNotificationContent:Payload(@"same")
                                                             withTrigger:@{
                                                               @"type" : @1
                                                             }];
  UNNotificationTrigger *trigger = [UNTimeIntervalNotificationTrigger triggerWithTimeInterval:120
                                                                                      repeats:YES];
  UNNotificationRequest *request = [UNNotificationRequest requestWithIdentifier:@"same"
                                                                        content:content
                                                                        trigger:trigger];
  Present(request);
  Present(request);
  NSMutableDictionary *remote = [Payload(@"same") mutableCopy];
  remote[@"remote"] = @YES;
  content = [NotifeeCore buildNotificationContent:remote withTrigger:nil];
  Present([UNNotificationRequest requestWithIdentifier:@"physical" content:content trigger:nil]);
  [bridge startObserving];
  Expect(@"repeated trigger and marked push", 3, NO);
  Reset();
}

static void Read(NSMutableArray *values) {
  [bridge
      getInitialNotification:^(id value) {
        @synchronized(values) {
          [values addObject:value ?: @"undefined"];
        }
      }
      reject:^(NSString *, NSString *, NSError *) {
        abort();
      }];
}

static void InitialCases(void) {
  NSMutableArray *values = [NSMutableArray new];
  id null = (__bridge id)kCFNull;
  NotifeeCoreUNUserNotificationCenter *delegate = [NotifeeCoreUNUserNotificationCenter instance];
  Read(values);
  Read(values);
  Check(!values.count, @"B19 held until launch");
  [delegate markInitialNotificationGathered];
  [delegate getInitialNotification];
  Check([values isEqual:@[ null, null ]],
        [NSString stringWithFormat:@"B19 two pending reads %@", values]);
  [values removeAllObjects];
  Read(values);
  Check(values.count == 1 && values[0] == null, @"B19 no interaction kCFNull, never nil");
  [values removeAllObjects];
  Respond(@"one", UNNotificationDefaultActionIdentifier);
  Read(values);
  Read(values);
  Read(values);
  NSDictionary *first =
      @{@"notification" : Payload(@"one"),
        @"pressAction" : @{@"id" : @"default"}};
  Check([values.firstObject isEqual:first], @"B19 exact first");
  Check([values isEqual:@[ first, null, null ]], @"B19 second and third strict null");
  [values removeAllObjects];
  Respond(@"two", @"reply");
  Read(values);
  NSDictionary *second = @{@"notification" : Payload(@"two"), @"pressAction" : @{@"id" : @"reply"}};
  Check([values.firstObject isEqual:second], @"B19 new action");
  Respond(@"two", UNNotificationDismissActionIdentifier);
  Read(values);
  Check([values isEqual:@[ second, null ]], @"B19 dismissal does not create interaction");
  Drain();
  Check([[events valueForKey:@"type"] isEqual:@[ @1, @2, @0 ]],
        @"B19 PRESS ACTION_PRESS DISMISSED");
  [values removeAllObjects];
  Respond(@"one", UNNotificationDefaultActionIdentifier);
  dispatch_apply(32, dispatch_get_global_queue(QOS_CLASS_DEFAULT, 0), ^(size_t i) {
    Read(values);
  });
  NSCountedSet *counts = [[NSCountedSet alloc] initWithArray:values];
  Check(values.count == 32 && [counts countForObject:first] == 1 &&
            [counts countForObject:null] == 31,
        @"B19 concurrent consume once");

  [values removeAllObjects];
  Respond(@"one", UNNotificationDefaultActionIdentifier);
  [bridge
      getInitialNotification:^(id value) {
        [values addObject:value ?: @"undefined"];
        Read(values);
        Respond(@"two", @"reply");
        Read(values);
      }
      reject:^(NSString *, NSString *, NSError *) {
        abort();
      }];
  Check([values isEqual:@[ first, null, second ]], @"B19 reentrant read and response");
  [values removeAllObjects];
  delegate.initialNotificationGathered = NO;
  Read(values);
  Read(values);
  Respond(@"one", UNNotificationDefaultActionIdentifier);
  [delegate markInitialNotificationGathered];
  [delegate getInitialNotification];
  Read(values);
  Check([values isEqual:@[ first, null, null ]], @"B19 pending readers share one interaction");

  // Inject an actual NSError at the core boundary only for the final case.
  Replace(NotifeeCore.class, @selector(getInitialNotification:),
          ^(id, notifeeMethodNSDictionaryBlock block) {
            block(failure, nil);
          });
  __block int rejects = 0;
  [bridge
      getInitialNotification:^(id) {
        abort();
      }
      reject:^(NSString *, NSString *, NSError *error) {
        if (error == failure) rejects++;
      }];
  Check(rejects == 1, @"B19 genuine failure rejects unchanged");
}

static void NativeEvents(void) {
  Reset();
  __block int topUps = 0;
  Replace(NotifeeCore.class, @selector(topUpRollingTimestampTriggersWithCompletion:),
          ^(id, notifeeMethodVoidBlock block) {
            topUps++;
            block(nil);
          });
  NSDictionary *payload = Payload(@"weekly");
  NSMutableDictionary *trigger = [@{
    @"type" : @0,
    @"repeatFrequency" : @2,
    @"repeatInterval" : @1,
    @"timestamp" : @(((long long)NSDate.date.timeIntervalSince1970 + 1800) * 1000),
    @"iosSchedulingMode" : @"native"
  } mutableCopy];
  UNNotificationContent *content = [NotifeeCore buildNotificationContent:payload
                                                             withTrigger:trigger];
  UNNotificationRequest *request =
      [UNNotificationRequest requestWithIdentifier:@"weekly"
                                           content:content
                                           trigger:[NotifeeCoreUtil triggerFromDictionary:trigger]];
  Present(request);
  RespondTo(request, UNNotificationDefaultActionIdentifier);
  RespondTo(request, @"reply");
  RespondTo(request, UNNotificationDismissActionIdentifier);
  Drain();
  Check([[events valueForKey:@"type"] isEqual:@[ @3, @1, @2, @0 ]],
        @"native delivery, press, action, dismissal");
  for (NSDictionary *event in events) {
    Check([event[@"detail"][@"notification"] isEqual:payload], @"native original payload");
  }
  Check(!topUps, @"native interaction never initiates rolling top-up");
  [trigger removeObjectForKey:@"iosSchedulingMode"];
  content = [NotifeeCore buildNotificationContent:payload withTrigger:trigger];
  Present([UNNotificationRequest
      requestWithIdentifier:@"__notifee_rolling__weekly__1900000000000"
                    content:content
                    trigger:[UNTimeIntervalNotificationTrigger triggerWithTimeInterval:60
                                                                               repeats:NO]]);
  Drain();
  Check(topUps == 1 && [events.lastObject[@"detail"][@"notification"] isEqual:payload],
        @"rolling delivery retains public identity and tops up");
}

int main(void) {
  @autoreleasepool {
    center = [Center new];
    events = [NSMutableArray new];
    channels = [NSMutableArray new];
    requests = [NSMutableArray new];
    completions = [NSMutableArray new];
    failure = [NSError errorWithDomain:@"test" code:17 userInfo:nil];
    Replace(UNUserNotificationCenter.class, @selector(currentNotificationCenter), ^(id) {
      return center;
    });
    Replace(UIApplication.class, @selector(sharedApplication), ^(id) {
      return center;
    });
    DeliveryCases();
    InitialCases();
    NativeEvents();
    return failures ? 1 : 0;
  }
}
