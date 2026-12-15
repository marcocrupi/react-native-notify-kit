#import <UIKit/UIKit.h>
#import <objc/runtime.h>
#import "NotifeeApiModule.h"
#import "NotifeeCore.h"
#import "NotifeeCoreUtil.h"

@interface NotifeeApiModule (BadgeTests)
- (dispatch_queue_t)methodQueue;
- (void)getBadgeCount:(RCTPromiseResolveBlock)resolve reject:(RCTPromiseRejectBlock)reject;
- (void)setBadgeCount:(double)value
              resolve:(RCTPromiseResolveBlock)resolve
               reject:(RCTPromiseRejectBlock)reject;
- (void)incrementBadgeCount:(double)value
                    resolve:(RCTPromiseResolveBlock)resolve
                     reject:(RCTPromiseRejectBlock)reject;
- (void)decrementBadgeCount:(double)value
                    resolve:(RCTPromiseResolveBlock)resolve
                     reject:(RCTPromiseRejectBlock)reject;
@end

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
  abort();
}
@end

static int failures;
static void Check(BOOL ok, NSString *name) {
  printf("%s %s\n", ok ? "PASS" : "FAIL", name.UTF8String);
  if (!ok) failures++;
}

static void Replace(Class cls, SEL selector, id block) {
  Method method = class_getClassMethod(cls, selector);
  if (!method) abort();
  method_setImplementation(method, imp_implementationWithBlock(block));
}

typedef void (^Completion)(NSError *);
static NSMutableArray<NSNumber *> *writes;
static NSMutableArray<Completion> *callbacks;
static NSInteger badge;
static NotifeeApiModule *bridge;
static NSError *denied;

@interface Center : NSObject
@property(weak) id<UNUserNotificationCenterDelegate> delegate;
@property UIApplicationState applicationState;
@end
@implementation Center
- (NSInteger)applicationIconBadgeNumber {
  if (!NSThread.isMainThread) abort();
  return badge;
}
- (void)setBadgeCount:(NSInteger)value withCompletionHandler:(Completion)completion {
  [writes addObject:@(value)];
  [callbacks addObject:[completion copy]];
}
@end
static Center *center;

@interface Result : NSObject
@property NSUInteger resolved;
@property NSUInteger rejected;
@property(strong) NSError *error;
@property(strong) id value;
@end
@implementation Result
@end

static Result *Call(NSString *action, double arg = 0) {
  Result *r = [Result new];
  RCTPromiseResolveBlock resolve = ^(id v) {
    r.value = v;
    r.resolved++;
  };
  RCTPromiseRejectBlock reject = ^(NSString *, NSString *, NSError *error) {
    r.error = error;
    r.rejected++;
  };
  if ([action isEqual:@"set"])
    [bridge setBadgeCount:arg resolve:resolve reject:reject];
  else if ([action isEqual:@"inc"])
    [bridge incrementBadgeCount:arg resolve:resolve reject:reject];
  else if ([action isEqual:@"dec"])
    [bridge decrementBadgeCount:arg resolve:resolve reject:reject];
  else if ([action isEqual:@"get"])
    [bridge getBadgeCount:resolve reject:reject];
  else
    abort();
  return r;
}

static BOOL Pending(Result *r) { return r.resolved == 0 && r.rejected == 0; }
static BOOL Success(Result *r) { return r.resolved == 1 && r.rejected == 0; }
static BOOL Error(Result *r) { return r.rejected == 1 && r.error && r.resolved == 0; }

static void Read(NSInteger from, NSInteger expected) {
  badge = from;
  Result *r = Call(@"get");
  Check(Success(r) && [r.value isEqual:@(expected)],
        [NSString
            stringWithFormat:@"read %ld -> %@ expected %ld", (long)from, r.value, (long)expected]);
}

static void Write(NSString *action, NSInteger from, double arg, NSInteger expected) {
  badge = from;
  NSUInteger i = writes.count;
  Result *r = Call(action, arg);
  BOOL sent = writes.count == i + 1 && Pending(r);
  if (sent) callbacks[i](nil);
  Check(sent && [writes[i] isEqual:@(expected)] && Success(r) && r.value == nil,
        [NSString stringWithFormat:@"%@ from=%ld arg=%.0f sent=%@ expected=%ld", action, (long)from,
                                   arg, sent ? writes[i] : nil, (long)expected]);
}

static void ExpectError(NSString *action, double arg, NSString *label) {
  NSUInteger i = writes.count;
  Result *r = Call(action, arg);
  if (writes.count > i) callbacks[i](nil);
  Check(Error(r) && writes.count == i,
        [NSString stringWithFormat:@"%@ %@ rejected=%lu result=%@ write=%@", label, action,
                                   (unsigned long)r.rejected, r.value,
                                   writes.count > i ? writes[i] : nil]);
}

int main(int argc, char **argv) {
  @autoreleasepool {
    center = [Center new];
    writes = [NSMutableArray new];
    callbacks = [NSMutableArray new];
    denied = [NSError errorWithDomain:UNErrorDomain
                                 code:UNErrorCodeNotificationsNotAllowed
                             userInfo:nil];
    Replace(UNUserNotificationCenter.class, @selector(currentNotificationCenter), ^(id) {
      return center;
    });
    Replace(UIApplication.class, @selector(sharedApplication), ^(id) {
      return center;
    });
    bridge = [NotifeeApiModule new];
    Check(bridge.methodQueue == dispatch_get_main_queue() && NSThread.isMainThread, @"main queue");
    {
      for (NSString *action in @[ @"set", @"inc", @"dec" ]) {
        for (NSNumber *x in @[ @(NAN), @(INFINITY), @(0x1p63), @(DBL_MAX) ]) {
          ExpectError(action, x.doubleValue, [x description]);
        }
      }
    }
    for (NSString *method in @[ @"set", @"inc", @"dec" ]) {
      badge = 3;
      for (NSNumber *firstFails in @[ @YES, @NO ]) {
        NSUInteger index = callbacks.count;
        Result *result = Call(method, 2);
        if (!Pending(result) || callbacks.count != index + 1) abort();
        callbacks[index](firstFails.boolValue ? denied : nil);
        callbacks[index](firstFails.boolValue ? nil : denied);
        Check(firstFails.boolValue ? (Error(result) && result.error == denied) : Success(result),
              [method stringByAppendingString:firstFails.boolValue ? @" first error wins"
                                                                   : @" first success wins"]);
      }
    }
    Read(6, 6);
    Read(-1, 0);
    Write(@"set", 6, 0, 0);
    Write(@"set", 0, 1, 1);
    Write(@"set", 1, 15, 15);
    Write(@"inc", 15, 1, 16);
    Write(@"inc", 16, 4, 20);
    Write(@"inc", -1, 1, 1);
    Write(@"dec", 20, 1, 19);
    Write(@"dec", 19, 5, 14);
    Write(@"dec", 14, 14, 0);
    Write(@"dec", 14, 21, 0);
    Write(@"dec", 0, 2, 0);
    Write(@"dec", -1, 1, 0);
    Write(@"set", 4, 0, 0);
    for (NSString *action in @[ @"set", @"inc", @"dec" ]) {
      badge = 5;
      NSUInteger i = writes.count;
      Result *r = Call(action, 1);
      Check(Pending(r) && callbacks.count == i + 1,
            [action stringByAppendingString:@" no premature settlement"]);
      dispatch_sync(dispatch_get_global_queue(QOS_CLASS_DEFAULT, 0), ^{
        callbacks[i](denied);
      });
      Check(Error(r) && r.error == denied, [action stringByAppendingString:@" original error"]);
    }
    badge = 7;
    NSUInteger i = writes.count;
    Result *a = Call(@"inc", 1);
    Result *b = Call(@"inc", 1);
    Check(Pending(a) && Pending(b) && callbacks.count == i + 2, @"two in flight");
    printf("OBSERVE concurrent inc from=7 sent=%s,%s no atomicity assumption\n",
           [writes[i] stringValue].UTF8String, [writes[i + 1] stringValue].UTF8String);
    callbacks[i + 1](denied);
    Check(Error(b) && b.error == denied && Pending(a), @"second completed first");
    callbacks[i](nil);
    Check(Success(a) && Error(b), @"both independently terminal");
    center.applicationState = UIApplicationStateInactive;
    Read(2, 2);
    center.applicationState = UIApplicationStateBackground;
    Read(12, 12);
    center.applicationState = UIApplicationStateActive;
    Read(4, 4);
    badge = (NSInteger)1 << 62;
    ExpectError(@"inc", 0x1p62, @"signed addition overflow");
    badge = -2;
    ExpectError(@"get", 0, @"unknown negative count");
    ExpectError(@"inc", 1, @"unknown negative count");
    ExpectError(@"dec", 1, @"unknown negative count");
    Replace(NotifeeCoreUtil.class, @selector(notifeeUIApplication), ^id(id) {
      return nil;
    });
    ExpectError(@"get", 0, @"missing UIApplication");
    ExpectError(@"inc", 1, @"missing UIApplication");
    ExpectError(@"dec", 1, @"missing UIApplication");
    return failures ? 1 : 0;
  }
}
