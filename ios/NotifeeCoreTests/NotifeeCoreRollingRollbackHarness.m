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

@interface RollingCenter : NSObject
@property(weak) id delegate;
@property(strong) NSMutableDictionary<NSString *, UNNotificationRequest *> *pending;
@property(strong) NSMutableArray<NSString *> *adds, *removes;
@property(strong) NSMutableArray<NSNumber *> *callbacks;
@property(strong) NSMutableArray<dispatch_block_t> *waiting;
@property(copy) NSSet<NSNumber *> *failAdds;
@property BOOL reverse, delayLast;
@property NSUInteger dropRemoval, removalCalls;
@property NSUInteger reads;
@end

@implementation RollingCenter
- (void)getPendingNotificationRequestsWithCompletionHandler:(void (^)(NSArray *))completion {
  self.reads++;
  NSMutableArray *requests = [NSMutableArray array];
  for (UNNotificationRequest *request in self.pending.allValues)
    [requests addObject:Detached(request)];
  completion(requests);
}
- (void)removePendingNotificationRequestsWithIdentifiers:(NSArray *)ids {
  [self.removes addObjectsFromArray:ids];
  if (++_removalCalls != _dropRemoval) [self.pending removeObjectsForKeys:ids];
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
  [self.waiting addObject:^{
    [callbacks addObject:index];
    completion(error);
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
  center.reads = 0;
  center.adds = [NSMutableArray array];
  center.removes = [NSMutableArray array];
  center.callbacks = [NSMutableArray array];
  center.failAdds = nil;
  center.reverse = center.delayLast = NO;
  center.dropRemoval = center.removalCalls = 0;
  [NotifeeCoreDelegateHolder.instance.pendingEvents removeAllObjects];
}

static void Begin(NSString *name) {
  scenario = name;
  store.value = nil;
  ResetFaults();
  center.pending = [NSMutableDictionary dictionary];
  // Leave nine slots. These unrelated requests have their own content and trigger.
  for (int i = 0; i < 51; i++) {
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
          @"storage error");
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
    Check(center.adds.count == 9 && !center.removes.count && center.reads == 1 &&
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
  Check([store.value isEqual:original] && Count(@"A") == 9 && Count(@"C") == 3 && center.reads == 2,
        @"failed removal checked, other requests restored");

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
    TestReadFailures();
    TestStaleSeries(@"stale-top-up", YES, NO);
    TestStaleSeries(@"stale-refresh", NO, NO);
    TestStaleSeries(@"stale-refresh-drop", NO, YES);
    TestStalePayload();
    TestCompensation();
    TestNormalization();
    printf("RESULT %d checks, %d failures\n", checks, failures);
    return failures ? 1 : 0;
  }
}
