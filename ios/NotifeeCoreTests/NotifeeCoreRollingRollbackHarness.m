#import <Foundation/Foundation.h>
#import <UserNotifications/UserNotifications.h>
#import <objc/runtime.h>

#import "NotifeeCore.h"
#import "NotifeeCoreDelegateHolder.h"
#import "NotifeeCoreUtil.h"

@interface NotifeeCore (RollingTest)
+ (void)topUpRollingTimestampTriggersWithCompletion:(notifeeMethodVoidBlock)completion;
@end

static NSString *const storageKey = @"app.notifee.core.rollingTimestampTriggers.v1";
static NSString *scenario;
static int checks, failures;
static long long start;

static void Check(BOOL ok, NSString *what) {
  checks++;
  if (!ok) {
    failures++;
    fprintf(stderr, "FAIL %s: %s\n", scenario.UTF8String, what.UTF8String);
  }
}

// Intercept only the rolling key. The real core owns validation, sanitization,
// serialization and deserialization. Read the backing value directly in tests.
@interface RollingDefaults : NSUserDefaults
@property(copy) id value;
@property NSUInteger reads, writes;
@property(copy) NSSet<NSNumber *> *dropWrites;
@property BOOL overrideInitialRead, overrideReadback;
@property(copy) id (^rewrite)(NSData *data);
@property(copy) id readValue;
@end

@implementation RollingDefaults
- (id)objectForKey:(NSString *)key {
  if (![key isEqual:storageKey]) return [super objectForKey:key];
  _reads++;
  if (_overrideInitialRead && _reads == 1) return _readValue;
  if (_overrideReadback && _writes == 1) {
    _overrideReadback = NO;
    return _readValue;
  }
  return _value;
}
- (void)setObject:(id)value forKey:(NSString *)key {
  if (![key isEqual:storageKey]) return [super setObject:value forKey:key];
  _writes++;
  if ([_dropWrites containsObject:@(_writes)]) return;
  self.value = _rewrite && _writes == 1 ? _rewrite(value) : value;
}
- (void)removeObjectForKey:(NSString *)key {
  if (![key isEqual:storageKey]) return [super removeObjectForKey:key];
  [self setObject:nil forKey:key];
}
@end

// Round-trip snapshots through the framework so a mutable dictionary or
// content object shared with the caller cannot make a rollback appear to pass.
static UNNotificationRequest *Detached(UNNotificationRequest *request) {
  NSError *error = nil;
  NSData *data = [NSKeyedArchiver archivedDataWithRootObject:request
                                       requiringSecureCoding:YES
                                                       error:&error];
  UNNotificationRequest *copy =
      [NSKeyedUnarchiver unarchivedObjectOfClass:UNNotificationRequest.class
                                        fromData:data
                                           error:&error];
  if (!copy) {
    NSLog(@"Request archive failed %@", error);
    exit(2);
  }
  return copy;
}

@interface Shown : NSObject
@property(strong) UNNotificationRequest *request;
@property(strong) NSDate *date;
@end
@implementation Shown
@end

@interface RollingCenter : NSObject
@property(strong) Shown *shown;
@property(weak) id delegate;
@property(strong) NSMutableDictionary<NSString *, UNNotificationRequest *> *pending;
@property(strong) NSMutableArray<NSString *> *adds, *removes;
@property(strong) NSMutableArray<NSNumber *> *callbacks;
@property(strong) NSMutableArray<dispatch_block_t> *waiting;
@property(copy) NSSet<NSNumber *> *failAdds;
@property BOOL reverse, delayLast;
@property(copy) NSString *keepIdentifier;
@property NSUInteger dropRemoval, removalCalls;
@property(strong) NSMutableArray<NSNumber *> *readSizes;
@property BOOL deferVerification;
@property(copy) dispatch_block_t finishVerification;
@end

@implementation RollingCenter
- (void)getDeliveredNotificationsWithCompletionHandler:(void (^)(NSArray *))completion {
  completion(self.shown ? @[ self.shown ] : @[]);
}
- (void)removeDeliveredNotificationsWithIdentifiers:(NSArray *)ids {
  if ([ids containsObject:self.shown.request.identifier]) self.shown = nil;
}
- (void)getPendingNotificationRequestsWithCompletionHandler:(void (^)(NSArray *))completion {
  NSMutableArray *requests = [NSMutableArray array];
  for (UNNotificationRequest *request in self.pending.allValues)
    [requests addObject:Detached(request)];
  [self.readSizes addObject:@(requests.count)];
  if (self.deferVerification && self.readSizes.count == 2 && !self.adds.count) {
    // Let every add callback finish before returning this pre-add snapshot.
    self.finishVerification = ^{
      completion(requests);
    };
    return;
  }
  completion(requests);
}
- (void)removeAllPendingNotificationRequests {
  [self removePendingNotificationRequestsWithIdentifiers:self.pending.allKeys];
}
- (void)removePendingNotificationRequestsWithIdentifiers:(NSArray *)ids {
  [self.removes addObjectsFromArray:ids];
  if (++_removalCalls == _dropRemoval) return;
  for (NSString *identifier in ids)
    if (![identifier isEqual:self.keepIdentifier]) [self.pending removeObjectForKey:identifier];
}
- (void)addNotificationRequest:(UNNotificationRequest *)request
         withCompletionHandler:(notifeeMethodVoidBlock)completion {
  [self.adds addObject:request.identifier];
  NSNumber *index = @(self.adds.count);
  NSError *error = nil;
  if ([self.failAdds containsObject:index]) {
    error = [NSError errorWithDomain:@"test.add"
                                code:index.integerValue
                            userInfo:@{NSLocalizedDescriptionKey : @"injected add failure"}];
  } else {
    self.pending[request.identifier] = Detached(request);
  }

  // Defer all completions until the main queue has submitted the batch.
  NSMutableArray *callbacks = self.callbacks;
  __weak RollingCenter *weakCenter = self;
  [self.waiting addObject:^{
    [callbacks addObject:index];
    RollingCenter *center = weakCenter;
    dispatch_block_t verification = nil;
    if (center.finishVerification && callbacks.count == center.adds.count) {
      verification = center.finishVerification;
      center.finishVerification = nil;
    }
    completion(error);
    if (verification) verification();
  }];
  if (self.waiting.count == 1) {
    dispatch_async(dispatch_get_main_queue(), ^{
      NSArray *batch = self.waiting.copy;
      [self.waiting removeAllObjects];
      for (dispatch_block_t callback in self.reverse ? batch.reverseObjectEnumerator : batch) {
        if (self.delayLast && callback == batch.lastObject) {
          dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 10 * NSEC_PER_MSEC),
                         dispatch_get_main_queue(), callback);
        } else {
          callback();
        }
      }
    });
  }
}
@end

static RollingDefaults *store;
static RollingCenter *center;

static void ResetFaults(void) {
  store.reads = store.writes = 0;
  store.overrideInitialRead = store.overrideReadback = NO;
  store.rewrite = nil;
  store.dropWrites = nil;
  store.readValue = nil;
  center.readSizes = [NSMutableArray array];
  center.deferVerification = NO;
  center.adds = [NSMutableArray array];
  center.removes = [NSMutableArray array];
  center.callbacks = [NSMutableArray array];
  center.failAdds = nil;
  center.reverse = center.delayLast = NO;
  center.dropRemoval = center.removalCalls = 0;
  center.keepIdentifier = nil;
  [NotifeeCoreDelegateHolder.instance.pendingEvents removeAllObjects];
}

static void AddExternalRequests(int first, int end) {
  for (int i = first; i < end; i++) {
    NSString *key = [NSString stringWithFormat:@"external-%d", i];
    UNMutableNotificationContent *content = [UNMutableNotificationContent new];
    content.body = key;
    content.userInfo = @{@"untouched" : @(i)};
    center.pending[key] = [UNNotificationRequest
        requestWithIdentifier:key
                      content:content
                      trigger:[UNTimeIntervalNotificationTrigger triggerWithTimeInterval:3600 + i
                                                                                 repeats:NO]];
  }
}

static void Begin(NSString *name) {
  scenario = name;
  store.value = nil;
  ResetFaults();
  center.pending = [NSMutableDictionary dictionary];
  // Leave nine slots. These unrelated requests have their own content and trigger.
  AddExternalRequests(0, 51);
}

static NSDictionary *Records(void) {
  if (!store.value) return @{};
  if ([store.value isKindOfClass:NSDictionary.class]) return store.value;
  return [NSJSONSerialization JSONObjectWithData:store.value options:0 error:nil];
}

static NSDictionary *Snapshot(void) {
  NSMutableDictionary *snapshot = [NSMutableDictionary dictionary];
  for (UNNotificationRequest *request in center.pending.allValues) {
    UNNotificationContent *content = request.content;
    UNNotificationTrigger *trigger = request.trigger;
    id timing = [trigger isKindOfClass:UNCalendarNotificationTrigger.class]
                    ? (id)[(UNCalendarNotificationTrigger *)trigger dateComponents]
                    : @([(UNTimeIntervalNotificationTrigger *)trigger timeInterval]);
    snapshot[request.identifier] = @[
      content.title ?: NSNull.null, content.body ?: NSNull.null,
      content.threadIdentifier ?: NSNull.null, content.userInfo, NSStringFromClass(trigger.class),
      @(trigger.repeats), timing
    ];
  }
  return snapshot;
}

static NSUInteger Count(NSString *title) {
  NSUInteger result = 0;
  for (UNNotificationRequest *request in center.pending.allValues)
    if ([request.content.title isEqual:title]) result++;
  return result;
}

static NSDictionary *Payload(NSString *key, NSString *title) {
  return @{
    @"id" : key,
    @"title" : title,
    @"body" : [@"body-" stringByAppendingString:title],
    @"data" : @{@"version" : title},
    @"ios" : @{@"threadId" : key}
  };
}

static NSDictionary *Trigger(long long timestamp, NSInteger frequency) {
  return @{@"type" : @0, @"timestamp" : @(timestamp), @"repeatFrequency" : @(frequency)};
}

// Exercise public creation and the lifecycle top-up, including the actual
// delegate holder. Drain the main queue once more after completion.
static void Run(NSDictionary *notification, NSDictionary *trigger, NSInteger expectedCode) {
  __block int completions = 0;
  __block BOOL done = NO;
  __block NSError *result;
  notifeeMethodVoidBlock completed = ^(NSError *error) {
    Check(++completions == 1, @"duplicate completion");
    Check(center.callbacks.count == center.adds.count, @"completion before last callback");
    result = error;
    dispatch_async(dispatch_get_main_queue(), ^{
      done = YES;
    });
  };
  if (notification)
    [NotifeeCore createTriggerNotification:notification withTrigger:trigger withBlock:completed];
  else
    [NotifeeCore topUpRollingTimestampTriggersWithCompletion:completed];
  NSDate *deadline = [NSDate dateWithTimeIntervalSinceNow:10];
  while (!done && deadline.timeIntervalSinceNow > 0)
    [NSRunLoop.currentRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.002]];
  if (!done) {
    fprintf(stderr, "TIMEOUT %s\n", scenario.UTF8String);
    exit(2);
  }
  Check(
      completions == 1 && center.waiting.count == 0 && center.callbacks.count == center.adds.count,
      @"completion after all callbacks");
  // Positive codes are injected native errors. -3 is the public storage error.
  if (expectedCode > 0) {
    Check([result.domain isEqual:@"test.add"] && result.code == expectedCode &&
              [result.localizedDescription isEqual:@"injected add failure"],
          @"primary add error");
  } else if (expectedCode < 0) {
    Check([result.domain isEqual:@"app.notifee.core"] && result.code == -expectedCode,
          @"expected core error code");
  } else {
    Check(result == nil, @"unexpected error");
  }
  NSArray *events = NotifeeCoreDelegateHolder.instance.pendingEvents;
  BOOL created = notification && !expectedCode;
  Check(events.count == (created ? 1u : 0u) &&
            (!created ||
             ([events[0][@"type"] integerValue] == NotifeeCoreEventTypeTriggerNotificationCreated &&
              [events[0][@"detail"][@"notification"][@"title"] isEqual:notification[@"title"]])),
        @"TRIGGER_NOTIFICATION_CREATED count and payload");
  printf("%s %s error=%s/%ld events=%lu adds=%lu removes=%lu A=%lu B=%lu C=%lu records=%lu "
         "stored=%s\n",
         scenario.UTF8String, notification ? "create" : "top-up", result.domain.UTF8String ?: "-",
         (long)result.code, events.count, center.adds.count, center.removes.count, Count(@"A"),
         Count(@"B"), Count(@"C"), Records().count,
         [Records()[@"a"][@"notification"][@"title"] UTF8String] ?: "-");
}

static void Create(NSString *key, NSString *title, long long timestamp, NSInteger expected) {
  Run(Payload(key, title), Trigger(timestamp, NotifeeCoreRepeatFrequencyHourly), expected);
}

static void CheckSeries(NSString *key, NSString *title, long long timestamp, NSUInteger count) {
  NSDictionary *record = Records()[key];
  NSDictionary *payload = Payload(key, title);
  NSDictionary *trigger = Trigger(timestamp, NotifeeCoreRepeatFrequencyHourly);
  NSArray *ids = record[@"scheduledIds"];
  BOOL ok = [record[@"notification"] isEqual:payload] && [record[@"trigger"] isEqual:trigger] &&
            [record[@"publicId"] isEqual:key] && [record[@"createdAtMs"] longLongValue] > 0 &&
            ids.count == count && [NSSet setWithArray:ids].count == count && Count(title) == count;
  for (NSString *identifier in ids) {
    UNNotificationRequest *request = center.pending[identifier];
    NSDictionary *info = request.content.userInfo;
    NSNumber *ms = info[@"notifee_rolling_occurrence_ms"];
    ok &= [request.content.title isEqual:title] &&
          [request.content.body isEqual:payload[@"body"]] &&
          [request.content.threadIdentifier isEqual:key] && [info[@"version"] isEqual:title] &&
          [info[kNotifeeUserInfoNotification] isEqual:payload] &&
          [info[kNotifeeUserInfoTrigger] isEqual:trigger] &&
          [info[@"notifee_rolling_public_id"] isEqual:key] &&
          [info[@"notifee_rolling_internal_id"] isEqual:identifier] &&
          [ms isEqual:[NotifeeCoreUtil rollingOccurrenceMsFromInternalNotificationId:identifier]] &&
          [request.trigger isKindOfClass:UNCalendarNotificationTrigger.class] &&
          !request.trigger.repeats &&
          llround([(UNCalendarNotificationTrigger *)request.trigger nextTriggerDate]
                      .timeIntervalSince1970 *
                  1000) == ms.longLongValue;
  }
  Check(ok && [record[@"lastScheduledOccurrenceMs"]
                  isEqual:[NotifeeCoreUtil
                              rollingOccurrenceMsFromInternalNotificationId:ids.lastObject]],
        @"full stored record and matching pending requests");
}

static void Seed(NSString *name) {
  Begin(name);
  Create(@"a", @"A", start, 0);
  CheckSeries(@"a", @"A", start, 9);
  ResetFaults();
}

static void Restored(NSDictionary *pending, id value) {
  Check([Snapshot() isEqual:pending], @"original pending contents, triggers and identifiers");
  Check(store.value == value || [store.value isEqual:value], @"original backing storage");
}

static void TestRefresh(void) {
  for (NSNumber *failed in @[ @1, @2, @5, @9 ]) {
    Seed([@"refresh-" stringByAppendingString:failed.stringValue]);
    NSDictionary *pending = Snapshot();
    id original = store.value;
    center.failAdds = [NSSet setWithObject:failed];
    center.reverse = failed.intValue == 5;
    center.delayLast = failed.intValue == 1;
    Create(@"a", @"B", start, failed.integerValue);
    if (center.reverse) Check([center.callbacks.firstObject isEqual:@9], @"reverse delivery");
    Check(store.writes == 0 && !center.removes.count, @"no storage or deletion on failed refresh");
    Restored(pending, original);

    ResetFaults();
    Run(nil, nil, 0);
    Check(!center.adds.count && !center.removes.count && [Snapshot() isEqual:pending],
          @"top-up preserves A without rescheduling");
    CheckSeries(@"a", @"A", start, 9);
    ResetFaults();
    Create(@"a", @"B", start, 0);
    CheckSeries(@"a", @"B", start, 9);
    Check(center.adds.count == 9 && !center.removes.count && center.readSizes.count == 1 &&
              store.reads == 3 && store.writes == 1,
          @"success operation counts");
  }
}

static void TestStorage(void) {
  Seed(@"lost-write-same-keys");
  // Include native-only metadata which cannot be reconstructed from the record.
  NSString *key = [Records()[@"a"][@"scheduledIds"] firstObject];
  UNNotificationRequest *request = center.pending[key];
  UNMutableNotificationContent *content = [request.content mutableCopy];
  NSMutableDictionary *info = [content.userInfo mutableCopy];
  info[@"native"] = @{@"only" : @[ @1, @2 ]};
  content.userInfo = info;
  content.threadIdentifier = @"native-thread";
  center.pending[key] = [UNNotificationRequest requestWithIdentifier:key
                                                             content:content
                                                             trigger:request.trigger];
  NSDictionary *pending = Snapshot();
  id original = store.value;
  store.dropWrites = [NSSet setWithObject:@1];
  Create(@"a", @"B", start, -3);
  Restored(pending, original);

  Seed(@"stale-read-same-keys");
  pending = Snapshot();
  original = store.value;
  store.overrideReadback = YES;
  store.readValue = original;
  Create(@"a", @"B", start, -3);
  Restored(pending, original);

  Seed(@"missing-read-new-ids");
  pending = Snapshot();
  original = store.value;
  store.overrideReadback = YES;
  Create(@"a", @"B", start + 300000, -3);
  Restored(pending, original);

  Seed(@"lost-write-new-series");
  pending = Snapshot();
  original = store.value;
  store.dropWrites = [NSSet setWithObject:@1];
  Create(@"b", @"C", start, -3);
  Restored(pending, original);
}

static void TestMembershipChanges(void) {
  Seed(@"change-time");
  NSDictionary *pending = Snapshot();
  id original = store.value;
  center.failAdds = [NSSet setWithObject:@4];
  Create(@"a", @"B", start + 300000, 4);
  Restored(pending, original);
  Check(center.removes.count == 17 && center.adds.count >= 4 &&
            ![center.removes containsObject:center.adds[3]],
        @"remove nine originals and only eight successful new IDs");
  ResetFaults();
  Create(@"a", @"B", start + 300000, 0);
  CheckSeries(@"a", @"B", start + 300000, 9);
  Check(Count(@"A") == 0 && center.pending.count == 60, @"old IDs gone");

  Seed(@"quota");
  pending = Snapshot();
  original = store.value;
  center.failAdds = [NSSet setWithObject:@2];
  Create(@"b", @"C", start, 2);
  Restored(pending, original);
  Check(center.removes.count == 7 && center.adds.count == 8,
        @"restore four displaced A only, remove three C");

  // Advance one hour. The first occurrence leaves, four overlap, one enters.
  // Keep the four requests of the second series untouched.
  for (NSNumber *fault in @[ @2, @(-3) ]) {
    Seed(fault.intValue > 0 ? @"mixed-add" : @"mixed-store");
    Create(@"b", @"C", start, 0);
    CheckSeries(@"a", @"A", start, 5);
    CheckSeries(@"b", @"C", start, 4);
    pending = Snapshot();
    original = store.value;
    ResetFaults();
    if (fault.intValue > 0)
      center.failAdds = [NSSet setWithObject:fault];
    else
      store.dropWrites = [NSSet setWithObject:@1];
    Create(@"a", @"B", start + 3600000, fault.integerValue);
    Restored(pending, original);
    Check(center.removes.count == 2 && center.adds.count == (fault.intValue > 0 ? 9u : 10u),
          @"only the displaced and successfully replaced requests are restored");
    for (NSString *key in Records()[@"b"][@"scheduledIds"])
      Check(![center.adds containsObject:key] && ![center.removes containsObject:key],
            @"other series not rewritten");
  }

  Seed(@"top-up-growth");
  [center.pending removeObjectForKey:@"external-0"];
  pending = Snapshot();
  original = store.value;
  store.dropWrites = [NSSet setWithObject:@1];
  Run(nil, nil, -3);
  Restored(pending, original);
  ResetFaults();
  Run(nil, nil, 0);
  CheckSeries(@"a", @"A", start, 10);
}

static void TestDirect(void) {
  for (NSNumber *fault in @[ @3, @(-3), @0 ]) {
    Begin(@"direct-to-rolling");
    Run(Payload(@"a", @"A"), Trigger(start, NotifeeCoreRepeatFrequencyNone), 0);
    Check(center.pending[@"a"] != nil && !store.value, @"direct request exists");
    NSDictionary *pending = Snapshot();
    ResetFaults();
    if (fault.intValue > 0) center.failAdds = [NSSet setWithObject:fault];
    if (fault.intValue < 0) store.overrideReadback = YES;
    Create(@"a", @"B", start, fault.integerValue);
    if (fault.intValue) {
      Restored(pending, nil);
    } else {
      Check(!center.pending[@"a"], @"direct request removed");
      CheckSeries(@"a", @"B", start, 9);
    }
  }
}

static void TestRollingToOneOff(void) {
  for (NSNumber *fault in @[ @0, @1, @(-3) ]) {
    Seed(@"rolling-to-one-off");
    NSDictionary *pending = Snapshot();
    id original = store.value;
    if (fault.intValue > 0) center.failAdds = [NSSet setWithObject:fault];
    if (fault.intValue < 0) store.dropWrites = [NSSet setWithObject:@1];
    Run(Payload(@"a", @"B"), Trigger(start, NotifeeCoreRepeatFrequencyNone), fault.integerValue);
    if (fault.intValue) {
      Restored(pending, original);
      continue;
    }
    for (int i = 0; i < 2; i++) {
      Check(!store.value && Count(@"A") == 0 && Count(@"B") == 1 && center.pending.count == 52 &&
                [center.pending[@"a"].content.title isEqual:@"B"] &&
                !center.pending[@"a"].trigger.repeats,
            @"one direct B, no stale record or occurrences before and after top-up");
      if (i == 0) {
        ResetFaults();
        Run(nil, nil, 0);
      }
    }
  }

  Seed(@"rolling-to-one-off-other-series");
  Create(@"b", @"C", start, 0);
  NSDictionary *pending = Snapshot();
  id original = store.value;
  ResetFaults();
  center.reverse = center.delayLast = YES;
  center.failAdds = [NSSet setWithObject:@2];
  Run(Payload(@"a", @"B"), Trigger(start, -1), 2);
  Restored(pending, original);
  ResetFaults();
  Run(Payload(@"a", @"B"), Trigger(start, -1), 0);
  CheckSeries(@"b", @"C", start, 8);
  Check(!Records()[@"a"] && !Count(@"A") && Count(@"B") == 1, @"retired A only");
}

static void Drain(BOOL (^finished)(void)) {
  NSDate *deadline = [NSDate dateWithTimeIntervalSinceNow:10];
  while (!finished() && deadline.timeIntervalSinceNow > 0)
    [NSRunLoop.currentRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.002]];
  if (!finished()) {
    fprintf(stderr, "TIMEOUT %s\n", scenario.UTF8String);
    exit(2);
  }
}

static void Cancel(NSArray *ids, BOOL failure) {
  __block int completed = 0;
  notifeeMethodVoidBlock callback = ^(NSError *error) {
    Check(center.callbacks.count == center.adds.count, @"cancel awaits all compensations");
    Check(failure ? ([error.domain isEqual:@"app.notifee.core"] && error.code == 3) : !error,
          @"expected cancellation result");
    completed++;
  };
  if (!ids)
    [NotifeeCore cancelAllNotifications:NotifeeCoreNotificationTypeTrigger withBlock:callback];
  else if (ids.count == 1)
    [NotifeeCore cancelNotification:ids[0]
               withNotificationType:NotifeeCoreNotificationTypeTrigger
                          withBlock:callback];
  else
    [NotifeeCore cancelAllNotificationsWithIds:NotifeeCoreNotificationTypeTrigger
                                       withIds:ids
                                     withBlock:callback];
  Drain(^BOOL {
    return completed > 0;
  });
  Check(completed == 1, @"one cancel completion");
}

static void TestCancel(void) {
  for (id ids in @[ @[ @"a" ], @[ @"a", @"a", @"b" ], NSNull.null ]) {
    Seed(@"cancel-drop-write");
    Create(@"b", @"C", start, 0);
    NSDictionary *pending = Snapshot();
    id original = store.value;
    ResetFaults();
    store.dropWrites = [NSSet setWithObject:@1];
    Cancel(ids == NSNull.null ? nil : ids, YES);
    Restored(pending, original);
    ResetFaults();
    Cancel(ids == NSNull.null ? nil : ids, NO);
    Run(nil, nil, 0);
    Check(!Count(@"A") && !Records()[@"a"], @"no resurrection");
    if (ids == NSNull.null) {
      Check(!center.pending.count && !store.value, @"total cancellation");
    } else if ([ids count] == 1) {
      CheckSeries(@"b", @"C", start, 9);
    } else {
      Check(center.pending.count == 51 && !store.value, @"multi cancellation");
    }
  }

  Begin(@"concurrent-create-top-up-cancel");
  center.delayLast = YES;
  NSMutableArray *order = [NSMutableArray array];
  [NotifeeCore createTriggerNotification:Payload(@"a", @"A")
                             withTrigger:Trigger(start, 0)
                               withBlock:^(NSError *error) {
                                 Check(!error, @"create before cancel");
                                 [order addObject:@"create"];
                               }];
  [NotifeeCore topUpRollingTimestampTriggersWithCompletion:^(NSError *error) {
    Check(!error, @"overlapping top-up");
    [order addObject:@"top-up"];
  }];
  [NotifeeCore cancelNotification:@"a"
             withNotificationType:NotifeeCoreNotificationTypeTrigger
                        withBlock:^(NSError *error) {
                          Check(!error, @"overlapping cancel");
                          [order addObject:@"cancel"];
                        }];
  Drain(^BOOL {
    return order.count == 3;
  });
  Check(([order isEqual:@[ @"create", @"top-up", @"cancel" ]]) && !store.value && !Count(@"A"),
        @"serial dispatch preserves submission order even with late callbacks");
}

static NSMutableDictionary *Native(long long ms, NSInteger frequency) {
  NSMutableDictionary *trigger = Trigger(ms, frequency).mutableCopy;
  trigger[@"iosSchedulingMode"] = @"native";
  return trigger;
}

static void RejectWithOrphans(NSDictionary *notification, NSDictionary *trigger) {
  NSDictionary *pending = Snapshot();
  id original = store.value;
  Run(notification, trigger, -3);
  Restored(pending, original);
  Check(!store.writes && !center.adds.count && !center.removalCalls,
        @"reject ambiguous plan before any mutation");
  ResetFaults();
}

static void TestInterruptedCreation(void) {
  Begin(@"interrupted-first-rolling");
  [center.pending removeAllObjects];
  NSDictionary *native = Native(start, 2);
  NSDictionary *oneOff = Trigger(start, -1);
  NSDictionary *weekly = Trigger(start, 2);
  NSDictionary *series = Payload(@"series/%", @"A");
  NSDictionary *unrelated = Payload(@"other", @"B");
  for (NSString *key in @[ @"n1", @"n2", @"n3", @"n4" ]) {
    ResetFaults();
    Run(Payload(key, key), native, 0);
  }
  NSDictionary *directs = Snapshot();
  ResetFaults();
  Run(series, weekly, 0);
  Check(center.pending.count == 36 && Count(@"A") == 32, @"four native and 32 rolling pending");
  NSString *key = [Records()[series[@"id"]][@"scheduledIds"] lastObject];
  id record = store.value;
  // Model termination after system registration and before the first record write.
  store.value = nil;
  ResetFaults();
  NSDictionary *orphaned = Snapshot();
  RejectWithOrphans(nil, nil);
  RejectWithOrphans(series, weekly);
  RejectWithOrphans(unrelated, weekly);
  RejectWithOrphans(series, oneOff);
  RejectWithOrphans(series, native);
  store.overrideInitialRead = YES;
  store.readValue = record;
  RejectWithOrphans(unrelated, oneOff);
  store.value = record;
  store.overrideInitialRead = YES;
  RejectWithOrphans(unrelated, native);
  store.value = @{};
  RejectWithOrphans(unrelated, oneOff);
  store.value = [@"{" dataUsingEncoding:NSUTF8StringEncoding];
  RejectWithOrphans(unrelated, oneOff);
  store.value = nil;

  UNNotificationRequest *original = center.pending[key];
  for (NSDictionary *bad in @[
         @{@"notifee_rolling_public_id" : @"other"},
         @{@"notifee_rolling_internal_id" : @"mismatch"},
         @{@"notifee_rolling_occurrence_ms" : @1}, @{kNotifeeUserInfoNotification : unrelated},
         @{kNotifeeUserInfoNotification : @"invalid"}, @{kNotifeeUserInfoTrigger : native}
       ]) {
    UNMutableNotificationContent *content = [original.content mutableCopy];
    NSMutableDictionary *info = content.userInfo.mutableCopy;
    [info addEntriesFromDictionary:bad];
    content.userInfo = info;
    center.pending[key] = [UNNotificationRequest requestWithIdentifier:key
                                                               content:content
                                                               trigger:original.trigger];
    RejectWithOrphans(unrelated, oneOff);
  }
  center.pending[key] = original;
  center.failAdds = [NSSet setWithObject:@1];
  Run(unrelated, oneOff, 1);
  Restored(orphaned, nil);
  ResetFaults();
  Run(unrelated, oneOff, 0);
  Check(center.pending.count == 37 && Count(@"B") == 1 && !store.writes && store.reads == 2 &&
            !center.removalCalls && center.adds.count == 1,
        @"disjoint one-off occupies one slot without touching the rolling store");
  ResetFaults();
  Cancel(@[ @"other" ], NO);
  Restored(orphaned, nil);
  ResetFaults();
  AddExternalRequests(0, 24);
  RejectWithOrphans(unrelated, oneOff);
  RejectWithOrphans(unrelated, native);
  Run(Payload(@"n1", @"updated"), native, 0);
  Check(Count(@"updated") == 1 && center.pending.count == 60 && center.adds.count == 1 &&
            !store.writes && !center.removalCalls,
        @"a direct replacement reuses its slot at capacity");
  ResetFaults();
  Run(Payload(@"n1", @"n1"), native, 0);
  for (int i = 0; i < 24; i++)
    [center.pending removeObjectForKey:[NSString stringWithFormat:@"external-%d", i]];
  Restored(orphaned, nil);
  ResetFaults();
  Cancel(@[ series[@"id"] ], NO);
  Restored(directs, nil);
  ResetFaults();
  Run(series, weekly, 0);
  Check([Snapshot() isEqual:orphaned] && Records().count == 1, @"explicit cancellation and retry");
  ResetFaults();
  Run(nil, nil, 0);
  Check([Snapshot() isEqual:orphaned] && !center.adds.count && !center.removes.count,
        @"top-up preserves all series after explicit recovery");
}

static void TestExhaustedWindow(void) {
  Begin(@"exhausted-window");
  AddExternalRequests(51, 59);
  Create(@"a", @"A", start, 0);
  CheckSeries(@"a", @"A", start, 1);
  // Model delivery of the last pending occurrence. The record remains until top-up.
  [center.pending removeObjectForKey:Records()[@"a"][@"scheduledIds"][0]];
  AddExternalRequests(59, 60);
  NSDictionary *pending = Snapshot();
  id original = store.value;
  ResetFaults();
  NSDictionary *native = Native(start - 300000, 1);
  Run(Payload(@"a", @"B"), native, -2);
  Restored(pending, original);
  Check(center.pending.count == 60 && !center.adds.count && !center.removes.count && !store.writes,
        @"an exhausted series has no slot to release");
  [center.pending removeObjectForKey:@"external-59"];
  ResetFaults();
  Run(Payload(@"a", @"B"), native, 0);
  Check(center.pending.count == 60 && center.pending[@"a"].trigger.repeats && !store.value,
        @"conversion can consume the last free slot");
}

static void TestCancellationRemoval(void) {
  long long ms = ((long long)NSDate.date.timeIntervalSince1970 + 300) * 1000;
  for (id target in @[ @[ @"a" ], @[ @"a", @"b" ], NSNull.null ]) {
    NSArray *ids = target == NSNull.null ? nil : target;
    for (NSDictionary *trigger in @[ Trigger(start, 0), Native(ms, 1) ]) {
      Begin(@"cancel-lost-removal");
      Run(Payload(@"a", @"A"), trigger, 0);
      ResetFaults();
      Run(Payload(@"b", @"B"), Trigger(ms, -1), 0);
      NSDictionary *pending = Snapshot();
      id original = store.value;
      ResetFaults();
      center.dropRemoval = 1;
      Cancel(ids, YES);
      Restored(pending, original);
      Check(!store.writes && !center.adds.count, @"ignored cancellation has no side effects");
      ResetFaults();
      Cancel(ids, NO);
      Run(nil, nil, 0);
      Check(!store.value && !Count(@"A") && Count(@"B") == (ids.count == 1 ? 1u : 0u) &&
                center.pending.count == (ids ? 51 + Count(@"B") : 0),
            @"retry clears only the targets without resurrection");
    }
    Seed(@"cancel-partial-removal");
    if (ids.count != 1) {
      Run(Payload(@"b", @"B"), Native(ms, 0), 0);
      ResetFaults();
    }
    NSDictionary *pending = Snapshot();
    id original = store.value;
    center.keepIdentifier = Records()[@"a"][@"scheduledIds"][0];
    center.reverse = center.delayLast = YES;
    Cancel(ids, YES);
    Restored(pending, original);
    Check(!store.writes && center.adds.count && ![center.adds containsObject:center.keepIdentifier],
          @"restore only requests actually removed, including other targets of clear-all");
    ResetFaults();
    Run(Payload(@"z", @"C"), Trigger(ms, -1), 0);
    Check(Count(@"C") == 1 && Count(@"A") && Records()[@"a"], @"unrelated creation still works");
  }
}

static void TestRollingRetirement(void) {
  Seed(@"rolling-lost-retirement");
  NSDictionary *pending = Snapshot();
  id original = store.value;
  center.dropRemoval = 1;
  center.reverse = center.delayLast = YES;
  Create(@"a", @"B", start + 300000, -3);
  Restored(pending, original);
  Check(!store.writes, @"do not commit while previous occurrences remain");
  ResetFaults();
  Run(nil, nil, 0);
  CheckSeries(@"a", @"A", start, 9);
  ResetFaults();
  Create(@"a", @"B", start + 300000, 0);
  CheckSeries(@"a", @"B", start + 300000, 9);
  Check(!Count(@"A") && center.pending.count == 60, @"refresh retry retains quota");

  for (NSNumber *error in @[ @(-3), @2 ]) {
    Seed(@"partial-trim-late-verification");
    pending = Snapshot();
    original = store.value;
    center.keepIdentifier = [Records()[@"a"][@"scheduledIds"] lastObject];
    center.deferVerification = center.reverse = center.delayLast = YES;
    if (error.intValue > 0) center.failAdds = [NSSet setWithObject:error];
    Create(@"b", @"C", start, error.integerValue);
    Restored(pending, original);
    Check(!store.writes && !center.finishVerification &&
              ([center.readSizes isEqual:@[ @60, @57, @60 ]]),
          @"wait for late partial trim before commit or compensation");
    Check(center.adds.count == 7 && ![center.adds containsObject:center.keepIdentifier],
          @"restore only the three confirmed removals even when an add fails");
  }
}

static void TestInvalidRecurrence(void) {
  long long ms = ((long long)NSDate.date.timeIntervalSince1970 + 300) * 1000;
  for (NSNumber *explicitMode in @[ @YES, @NO ]) {
    Seed(@"invalid-rolling-recurrence");
    NSDictionary *pending = Snapshot();
    id original = store.value;
    NSMutableDictionary *trigger = Trigger(ms, 0).mutableCopy;
    if (explicitMode.boolValue) trigger[@"iosSchedulingMode"] = @"rolling";
    trigger[@"repeatInterval"] = @2;
    trigger[@"timestamp"] = @(ms + 0.5);
    Run(Payload(@"a", @"B"), trigger, -1);
    Restored(pending, original);
    Check(!center.adds.count && !center.removes.count && !store.writes,
          @"invalid recurrence cannot fall through to a direct repeat");
    ResetFaults();
    trigger[@"timestamp"] = @(ms);
    Run(Payload(@"a", @"B"), trigger, 0);
    NSArray *ids = Records()[@"a"][@"scheduledIds"];
    Check(!center.pending[@"a"] && ids.count == 9 &&
              [center.pending[ids[1]].content.userInfo[@"notifee_rolling_occurrence_ms"]
                  longLongValue] == ms + 7200000 &&
              [Records()[@"a"][@"trigger"] isEqual:trigger],
          @"representable recurrence preserves interval and payload");
  }
  Begin(@"fractional-one-off");
  NSMutableDictionary *oneOff = Trigger(ms, -1).mutableCopy;
  oneOff[@"timestamp"] = @(ms + 0.5);
  Run(Payload(@"a", @"A"), oneOff, 0);
  UNCalendarNotificationTrigger *t = (id)center.pending[@"a"].trigger;
  Check(!t.repeats && t.nextTriggerDate.timeIntervalSince1970 == ms / 1000,
        @"one-off retains absolute whole-second semantics");
}

static void CheckPublic(NSDictionary *notification, NSDictionary *trigger) {
  __block int done = 0;
  [NotifeeCore getTriggerNotificationIds:^(NSError *error, NSArray *ids) {
    Check(!error && [ids isEqual:@[ notification[@"id"] ]], @"only public id");
    done++;
  }];
  [NotifeeCore getTriggerNotifications:^(NSError *error, NSArray *requests) {
    Check(!error && requests.count == 1 && [requests[0][@"notification"] isEqual:notification] &&
              [requests[0][@"trigger"] isEqual:trigger],
          @"enumerated public payload and trigger");
    done++;
  }];
  Drain(^BOOL {
    return done == 2;
  });
}

static void CheckDisplayed(NSDictionary *notification, NSDictionary *trigger) {
  Shown *shown = [Shown new];
  shown.request = center.pending.allValues.firstObject;
  shown.date = NSDate.date;
  center.shown = shown;
  NSDictionary *pending = Snapshot();
  id original = store.value;
  __block BOOL done = NO;
  [NotifeeCore getDisplayedNotifications:^(NSError *error, NSArray *items) {
    Check(!error && items.count == 1 && [items[0][@"id"] isEqual:notification[@"id"]] &&
              [items[0][@"notification"] isEqual:notification] &&
              [items[0][@"trigger"] isEqual:trigger],
          @"displayed public identity");
    done = YES;
  }];
  Drain(^BOOL {
    return done;
  });
  done = NO;
  [NotifeeCore cancelNotification:notification[@"id"]
             withNotificationType:NotifeeCoreNotificationTypeDisplayed
                        withBlock:^(NSError *error) {
                          Check(!error && !center.shown, @"cancel displayed only");
                          done = YES;
                        }];
  Drain(^BOOL {
    return done;
  });
  Restored(pending, original);
}

static void TestModes(void) {
  long long ms = ((long long)NSDate.date.timeIntervalSince1970 + 1800) * 1000 + 789;
  NSMutableDictionary *rolling = Trigger(ms, 2).mutableCopy;
  rolling[@"iosSchedulingMode"] = @"rolling";
  NSArray *modes = @[ rolling, Native(ms, 0), Trigger(ms, -1) ];
  for (id old in [modes arrayByAddingObject:NSNull.null]) {
    for (NSDictionary *next in modes) {
      Begin(@"mode-transition");
      [center.pending removeAllObjects];
      if (old != NSNull.null) Run(Payload(@"a", @"A"), old, 0);
      NSDictionary *pending = Snapshot();
      id original = store.value;
      ResetFaults();
      center.failAdds = [NSSet setWithObject:@1];
      center.reverse = center.delayLast = YES;
      Run(Payload(@"a", @"B"), next, 1);
      Restored(pending, original);
      if (old == rolling || next == rolling) {
        ResetFaults();
        store.dropWrites = [NSSet setWithObject:@1];
        Run(Payload(@"a", @"B"), next, -3);
        Restored(pending, original);
      }
      ResetFaults();
      Run(Payload(@"a", @"B"), next, 0);
      Check(!Count(@"A") && Count(@"B") == (next == rolling ? 32u : 1u) &&
                Records().count == (next == rolling ? 1u : 0u),
            @"no stale request or record");
      if (next != rolling) {
        UNCalendarNotificationTrigger *t = (id)center.pending[@"a"].trigger;
        Check([t isKindOfClass:UNCalendarNotificationTrigger.class] &&
                  t.repeats == [next[@"iosSchedulingMode"] isEqual:@"native"] &&
                  t.nextTriggerDate.timeIntervalSince1970 == ms / 1000,
              @"direct first match");
      }
      CheckPublic(Payload(@"a", @"B"), next);
      CheckDisplayed(Payload(@"a", @"B"), next);
      pending = Snapshot();
      ResetFaults();
      Run(nil, nil, 0);
      Check([pending isEqual:Snapshot()] && !center.adds.count, @"stable after top-up");
      Cancel(@[ @"a" ], NO);
      ResetFaults();
      Run(nil, nil, 0);
      Check(!center.pending.count && !store.value, @"cancel and top-up");
    }
  }

  for (NSInteger f = 0; f <= 2; f++) {
    Begin(@"native-frequency");
    NSMutableDictionary *trigger = Native(ms, f);
    if (f) trigger[@"repeatInterval"] = @1;
    Run(Payload(@"a", @"A"), trigger, 0);
    Check(center.adds.count == 1 && center.pending[@"a"].trigger.repeats && !store.writes,
          @"one repeating request, no rolling storage");
  }
  for (NSDictionary *change in @[
         @{@"iosSchedulingMode" : @"automatic"}, @{@"iosSchedulingMode" : NSNull.null},
         @{@"repeatFrequency" : @(-1)},
         @{@"repeatFrequency" : @3},
         @{@"repeatInterval" : @2},
         @{@"repeatInterval" : @0},
         @{@"repeatInterval" : @YES},
         @{@"timestamp" : @(ms + 3600000)},
         @{@"timestamp" : @(ms - 3600000)},
         @{@"repeatFrequency" : @2,
           @"timestamp" : @(ms + 7 * 86400000LL)}
       ]) {
    Seed(@"ineligible-native");
    NSDictionary *pending = Snapshot();
    id original = store.value;
    NSMutableDictionary *trigger = Native(ms, 0);
    [trigger addEntriesFromDictionary:change];
    Run(Payload(@"a", @"B"), trigger, -1);
    Restored(pending, original);
    Check(!center.adds.count && !center.removes.count && !store.writes,
          @"incompatible input must not mutate previous series");
  }

  Seed(@"native-reservation");
  Run(Payload(@"b", @"B"), Native(ms, 1), 0);
  CheckSeries(@"a", @"A", start, 8);
  Check(center.pending.count == 60 && center.pending[@"b"].trigger.repeats, @"native slot");
  ResetFaults();
  Run(Payload(@"b", @"C"), Native(ms, 2), 0);
  CheckSeries(@"a", @"A", start, 8);
  Check(center.pending.count == 60 && Count(@"C") == 1 && !Count(@"B"), @"reuse slot");

  ResetFaults();
  Run(Payload(@"d", @"D"), Trigger(ms, -1), 0);
  Check(center.pending.count == 60 && Count(@"A") == 7 && Count(@"C") == 1 && Count(@"D") == 1,
        @"one-off and native share rolling capacity");

  Begin(@"native-full");
  for (int i = 0; i < 9; i++) {
    ResetFaults();
    Run(Payload([NSString stringWithFormat:@"n%d", i], @"A"), Native(ms, 2), 0);
  }
  NSDictionary *pending = Snapshot();
  ResetFaults();
  Run(Payload(@"overflow", @"B"), Native(ms, 2), -2);
  Check(center.pending.count == 60 && !center.adds.count && !center.removes.count,
        @"no silent over-allocation or eviction");
  Restored(pending, nil);
}

// Count production factories, excluding archive decoding in the fake center.
static NSUInteger built, contents;
static void TestPreparation(void) {
  Method factory = class_getClassMethod(UNNotificationRequest.class,
                                        @selector(requestWithIdentifier:content:trigger:));
  Method content = class_getClassMethod(
      NotifeeCore.class, @selector(triggerNotificationContentForNotification:trigger:));
  IMP make = method_getImplementation(factory);
  IMP build = method_getImplementation(content);
  method_setImplementation(factory, imp_implementationWithBlock(^id(id cls, id key, id body, id t) {
                             built++;
                             return ((id(*)(id, SEL, id, id, id))make)(cls, method_getName(factory),
                                                                       key, body, t);
                           }));
  method_setImplementation(content, imp_implementationWithBlock(^id(id cls, id n, id t) {
                             contents++;
                             return ((id(*)(id, SEL, id, id))build)(cls, method_getName(content), n,
                                                                    t);
                           }));
  Begin(@"seven-weekly");
  [center.pending removeAllObjects];
  built = contents = 0;
  NSUInteger adds = 0, removes = 0, writes = 0, verified = 0;
  NSTimeInterval before = NSProcessInfo.processInfo.systemUptime;
  for (int i = 0; i < 7; i++) {
    ResetFaults();
    center.deferVerification = YES;
    NSString *key = [NSString stringWithFormat:@"weekly-%d", i];
    Run(Payload(key, key), Trigger(start + i * 86400000LL, 2), 0);
    Check(center.readSizes.count == (i ? 2u : 1u) && !center.finishVerification,
          @"one initial read and one completed verification per trim");
    if (i) verified += center.readSizes.lastObject.unsignedIntegerValue;
    adds += center.adds.count;
    removes += center.removes.count;
    writes += store.writes;
  }
  printf("PREPARE requests=%lu contents=%lu adds=%lu removes=%lu writes=%lu pending=%lu "
         "host_ms=%.2f\n",
         built, contents, adds, removes, writes, center.pending.count,
         (NSProcessInfo.processInfo.systemUptime - before) * 1000);
  Check(built == adds && contents == 7, @"only build requests to submit and their contents");
  Check(verified == 30 + 40 + 45 + 48 + 50 + 52,
        @"verify each trim before adding its new requests, excluding 95 extra entries");
  Check(adds == 127 && removes == 67 && writes == 7 && center.pending.count == 60,
        @"sorted ID registration counts");
  for (int i = 0; i < 7; i++) {
    NSString *key = [NSString stringWithFormat:@"weekly-%d", i];
    Check(Count(key) == (i < 4 ? 9u : 8u), @"unchanged seven series quota");
  }
  ResetFaults();
  built = contents = 0;
  Run(nil, nil, 0);
  Check(!built && !contents && !center.adds.count, @"stable top-up skips all factories");
  ResetFaults();
  Run(Payload(@"weekly-0", @"edited"), Trigger(start, 2), 0);
  Check(Count(@"edited") == 9 && built == 9 && contents == 1, @"explicit refresh rebuilds content");
  method_setImplementation(factory, make);
  method_setImplementation(content, build);
}

static void TestBoundaries(void) {
  long long ms = ((long long)NSDate.date.timeIntervalSince1970 + 300) * 1000;
  for (NSDictionary *trigger in @[ Native(ms, 2), Trigger(ms, -1) ]) {
    Seed(@"lost-retirement");
    NSDictionary *pending = Snapshot();
    id original = store.value;
    center.dropRemoval = 1;
    Run(Payload(@"a", @"B"), trigger, -3);
    Restored(pending, original);
  }

  Begin(@"lost-direct-retirement");
  Run(Payload(@"a", @"A"), Native(ms, 1), 0);
  NSDictionary *pending = Snapshot();
  ResetFaults();
  center.dropRemoval = 1;
  Create(@"a", @"B", start, -3);
  Restored(pending, nil);

  Seed(@"physical-id-collision");
  NSString *internal = Records()[@"a"][@"scheduledIds"][0];
  pending = Snapshot();
  id original = store.value;
  Run(Payload(internal, @"B"), Native(ms, 0), -1);
  Restored(pending, original);

  Seed(@"time-passes-before-add");
  pending = Snapshot();
  original = store.value;
  Method method =
      class_getInstanceMethod(UNCalendarNotificationTrigger.class, @selector(nextTriggerDate));
  IMP next = method_getImplementation(method);
  __block int reads = 0;
  method_setImplementation(
      method, imp_implementationWithBlock(^NSDate *(UNCalendarNotificationTrigger *t) {
        NSDate *date = ((NSDate * (*)(id, SEL)) next)(t, @selector(nextTriggerDate));
        // Simulate the calendar rolling past the first occurrence between the two checks.
        return t.repeats && ++reads > 1 ? [date dateByAddingTimeInterval:3600] : date;
      }));
  Run(Payload(@"a", @"B"), Native(ms, 0), -1);
  method_setImplementation(method, next);
  Check(reads >= 2 && ![center.adds containsObject:@"a"], @"expiry detected at submission");
  Restored(pending, original);

  Seed(@"existing-mixed-state");
  UNMutableNotificationContent *old = [UNMutableNotificationContent new];
  old.title = @"obsolete";
  center.pending[@"a"] = [UNNotificationRequest
      requestWithIdentifier:@"a"
                    content:old
                    trigger:[NotifeeCoreUtil triggerFromDictionary:Trigger(ms, -1)]];
  pending = Snapshot();
  original = store.value;
  store.dropWrites = [NSSet setWithObject:@1];
  Run(Payload(@"a", @"B"), Native(ms, 2), -3);
  Restored(pending, original);
  ResetFaults();
  Run(Payload(@"a", @"B"), Native(ms, 2), 0);
  Check(Count(@"B") == 1 && !Count(@"A") && !Count(@"obsolete") && !store.value,
        @"explicit update retires both legacy physical representations");

  Begin(@"native-concurrent-refresh");
  center.delayLast = YES;
  __block int completed = 0;
  for (NSString *title in @[ @"A", @"B", @"C" ]) {
    [NotifeeCore createTriggerNotification:Payload(@"a", title)
                               withTrigger:Native(ms, 1)
                                 withBlock:^(NSError *error) {
                                   Check(!error, @"rapid update completion");
                                   completed++;
                                 }];
  }
  Drain(^BOOL {
    return completed == 3;
  });
  Check(!Count(@"A") && !Count(@"B") && Count(@"C") == 1 &&
            NotifeeCoreDelegateHolder.instance.pendingEvents.count == 3,
        @"last submitted wins");
}

static void TestReadFailures(void) {
  for (id bad in @[
         [NSNull null], [@"{" dataUsingEncoding:NSUTF8StringEncoding],
         @{@"a" : @{@"trigger" : @{}}}
       ]) {
    Seed(@"ambiguous-initial-read");
    NSDictionary *pending = Snapshot();
    id original = store.value;
    store.overrideInitialRead = YES;
    store.readValue = bad == NSNull.null ? nil : bad;
    Run(nil, nil, -3);
    Restored(pending, original);
    Check(!center.removes.count && !center.adds.count && !store.writes,
          @"no mutation on unreadable snapshot");
  }

  // All occurrences might already have fired when a transient nil hides a live record.
  for (NSNumber *topUp in @[ @YES, @NO ]) {
    Seed(topUp.boolValue ? @"missing-before-top-up" : @"missing-before-create");
    [center.pending removeObjectsForKeys:Records()[@"a"][@"scheduledIds"]];
    NSDictionary *pending = Snapshot();
    id original = store.value;
    store.overrideInitialRead = YES;
    if (topUp.boolValue)
      Run(nil, nil, -3);
    else
      Create(@"b", @"C", start, -3);
    Restored(pending, original);
    Check(!store.writes && !center.adds.count, @"no mutation on contradictory reads");
  }

  Seed(@"missing-with-pending");
  store.value = nil;
  NSDictionary *before = Snapshot();
  Run(nil, nil, -3);
  Restored(before, nil);
  Check(!store.writes && !center.removes.count, @"never delete unaccounted occurrences");

  Seed(@"partially-invalid");
  NSMutableDictionary *partial = Records().mutableCopy;
  partial[@"other"] = @{};
  store.value = partial;
  before = Snapshot();
  Run(nil, nil, -3);
  Restored(before, partial);
  Check(!store.writes && !center.removes.count, @"never drop partially decoded records");

  Begin(@"empty-top-up");
  Run(nil, nil, 0);
  Check(!store.writes && !center.adds.count, @"nothing to persist on empty top-up");

  Seed(@"invalid-read-create");
  NSDictionary *pending = Snapshot();
  id original = store.value;
  store.overrideInitialRead = YES;
  store.readValue = @"invalid";
  Create(@"b", @"C", start, -3);
  Restored(pending, original);
  Check(!center.removes.count && !center.adds.count && !store.writes,
        @"reject create before mutation");
}

static void CheckStaleInitialRead(NSData *stale, BOOL topUp, BOOL dropWrite) {
  NSDictionary *pending = Snapshot();
  NSData *original = store.value;
  NSDictionary *records = Records();
  Check(![stale isEqual:original], @"first read differs from backing storage");
  ResetFaults();
  store.overrideInitialRead = YES;
  store.readValue = stale;
  if (dropWrite) store.dropWrites = [NSSet setWithObject:@1];
  if (topUp)
    Run(nil, nil, -3);
  else
    Create(@"a", @"B", start, -3);
  Check(store.reads == 2 && !store.writes && !center.adds.count && !center.removalCalls,
        @"reject contradictory snapshots before any mutation");
  Restored(pending, original);

  ResetFaults();
  Run(nil, nil, 0);
  Check(!center.adds.count && !center.removalCalls && [Snapshot() isEqual:pending] &&
            [Records() isEqual:records],
        @"clean top-up preserves every series and payload");
}

static void TestStaleSeries(NSString *name, BOOL topUp, BOOL dropWrite) {
  Seed(name);
  NSData *onlyA = store.value;
  Create(@"b", @"C", start, 0);
  Check(Records().count == 2, @"both records present");
  CheckSeries(@"a", @"A", start, 5);
  CheckSeries(@"b", @"C", start, 4);
  CheckStaleInitialRead(onlyA, topUp, dropWrite);
  ResetFaults();
  Create(@"a", @"B", start, 0);
  CheckSeries(@"a", @"B", start, 5);
  CheckSeries(@"b", @"C", start, 4);
}

static void TestStalePayload(void) {
  Seed(@"stale-same-ids-drop");
  NSData *oldPayload = store.value;
  NSArray *ids = Records()[@"a"][@"scheduledIds"];
  Create(@"a", @"C", start, 0);
  CheckSeries(@"a", @"C", start, 9);
  Check([Records()[@"a"][@"scheduledIds"] isEqual:ids], @"same identifiers after refresh");
  CheckStaleInitialRead(oldPayload, NO, YES);
  ResetFaults();
  Create(@"a", @"B", start, 0);
  CheckSeries(@"a", @"B", start, 9);
}

static void TestCompensation(void) {
  Seed(@"multiple-errors");
  NSDictionary *pending = Snapshot();
  id original = store.value;
  center.reverse = YES;
  center.failAdds = [NSSet setWithArray:@[ @2, @8 ]];
  Create(@"a", @"B", start, 8);
  Restored(pending, original);
  Check(center.adds.count == 16, @"restore seven successful replacements");

  Seed(@"restore-add-error");
  original = store.value;
  center.failAdds = [NSSet setWithArray:@[ @2, @10 ]];
  Create(@"a", @"B", start, 2);
  Check([store.value isEqual:original] && Count(@"A") == 8 && Count(@"B") == 1,
        @"one failed restoration, all other requests compensated");

  Seed(@"restore-remove-error");
  original = store.value;
  center.failAdds = [NSSet setWithObject:@2];
  center.dropRemoval = 2;
  Create(@"b", @"C", start, 2);
  Check([store.value isEqual:original] && Count(@"A") == 9 && Count(@"C") == 3 &&
            ([center.readSizes isEqual:@[ @60, @56, @63 ]]),
        @"check failed rollback removal after restoring all four trimmed requests");

  Seed(@"restore-storage-error");
  pending = Snapshot();
  store.overrideReadback = YES;
  store.dropWrites = [NSSet setWithObject:@2];
  Create(@"a", @"B", start, -3);
  Check([Snapshot() isEqual:pending] && [Records()[@"a"][@"notification"][@"title"] isEqual:@"B"] &&
            store.writes == 2 && store.reads >= 4,
        @"failed storage restoration verified");
}

static void TestNormalization(void) {
  Seed(@"equivalent-initial-json");
  NSDictionary *records = Records();
  store.overrideInitialRead = YES;
  store.readValue =
      [NSJSONSerialization dataWithJSONObject:records
                                      options:NSJSONWritingPrettyPrinted | NSJSONWritingSortedKeys
                                        error:nil];
  Check(![store.readValue isEqual:store.value], @"different JSON encodings");
  Run(nil, nil, 0);
  Check([Records() isEqual:records], @"accept equivalent nonempty JSON");
  CheckSeries(@"a", @"A", start, 9);

  Seed(@"equivalent-initial-legacy");
  NSDictionary *record = Records()[@"a"];
  store.value =
      @{@"a" : @{@"notification" : record[@"notification"], @"trigger" : record[@"trigger"]}};
  store.overrideInitialRead = YES;
  store.readValue = [NSJSONSerialization dataWithJSONObject:store.value options:0 error:nil];
  Run(nil, nil, 0);
  CheckSeries(@"a", @"A", start, 9);

  Seed(@"changed-boolean");
  NSDictionary *pending = Snapshot();
  id original = store.value;
  id (^numericFlag)(NSData *) = ^id(NSData *data) {
    NSDictionary *json = [NSJSONSerialization JSONObjectWithData:data
                                                         options:NSJSONReadingMutableContainers
                                                           error:nil];
    json[@"a"][@"notification"][@"flag"] = @1;
    return [NSJSONSerialization dataWithJSONObject:json options:0 error:nil];
  };
  store.rewrite = numericFlag;
  NSMutableDictionary *change = [Payload(@"a", @"B") mutableCopy];
  change[@"flag"] = @YES;
  Run(change, Trigger(start, NotifeeCoreRepeatFrequencyHourly), -3);
  Restored(pending, original);

  // Keep even createdAtMs identical: only the JSON type of one payload field differs.
  Begin(@"stale-initial-boolean");
  Run(change, Trigger(start, NotifeeCoreRepeatFrequencyHourly), 0);
  CheckStaleInitialRead(numericFlag(store.value), YES, NO);

  Seed(@"legacy-rollback");
  store.value = Records();
  original = store.value;
  pending = Snapshot();
  store.overrideReadback = YES;
  store.readValue = [@"{" dataUsingEncoding:NSUTF8StringEncoding];
  Create(@"a", @"B", start, -3);
  Restored(pending, original);

  Begin(@"normalization");
  NSMutableDictionary *payload = [Payload(@"a", @"A") mutableCopy];
  payload[@"extra"] = @[ @YES, @0.125, [NSData data], @{@"nested" : @"ok"} ];
  Create(@"b", @"C", start, 0);
  store.value = Records();  // Legacy dictionary input, not JSON bytes.
  ResetFaults();
  store.rewrite = ^id(NSData *data) {
    id json = [NSJSONSerialization JSONObjectWithData:data options:0 error:nil];
    return
        [NSJSONSerialization dataWithJSONObject:json
                                        options:NSJSONWritingPrettyPrinted | NSJSONWritingSortedKeys
                                          error:nil];
  };
  Run(payload, Trigger(start, NotifeeCoreRepeatFrequencyHourly), 0);
  Check(
      [Records()[@"a"][@"notification"][@"extra"] isEqual:@[ @YES, @0.125, @{@"nested" : @"ok"} ]],
      @"sanitized JSON persists without false rejection");
  CheckSeries(@"b", @"C", start, 4);
}

int main(void) {
  @autoreleasepool {
    setvbuf(stdout, NULL, _IOLBF, 0);
    store = [RollingDefaults new];
    center = [RollingCenter new];
    center.waiting = [NSMutableArray array];
    method_setImplementation(
        class_getClassMethod(NSUserDefaults.class, @selector(standardUserDefaults)),
        imp_implementationWithBlock(^id(id cls) {
          return store;
        }));
    method_setImplementation(
        class_getClassMethod(UNUserNotificationCenter.class, @selector(currentNotificationCenter)),
        imp_implementationWithBlock(^id(id cls) {
          return center;
        }));
    start = ((long long)NSDate.date.timeIntervalSince1970 + 86400) * 1000;
    TestRefresh();
    TestStorage();
    TestMembershipChanges();
    TestDirect();
    TestRollingToOneOff();
    TestCancel();
    TestReadFailures();
    TestStaleSeries(@"stale-top-up", YES, NO);
    TestStaleSeries(@"stale-refresh", NO, NO);
    TestStaleSeries(@"stale-refresh-drop", NO, YES);
    TestStalePayload();
    TestCompensation();
    TestNormalization();
    TestInterruptedCreation();
    TestExhaustedWindow();
    TestCancellationRemoval();
    TestRollingRetirement();
    TestInvalidRecurrence();
    TestBoundaries();
    TestPreparation();
    TestModes();
    printf("RESULT %d checks, %d failures\n", checks, failures);
    return failures ? 1 : 0;
  }
}
