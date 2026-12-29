/**
 * Copyright (c) 2016-present Invertase Limited & Contributors
 *
 * Licensed under the Apache License, Version 2.0 (the "License");
 * you may not use this library except in compliance with the License.
 * You may obtain a copy of the License at
 *
 *   http://www.apache.org/licenses/LICENSE-2.0
 *
 * Unless required by applicable law or agreed to in writing, software
 * distributed under the License is distributed on an "AS IS" BASIS,
 * WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied.
 * See the License for the specific language governing permissions and
 * limitations under the License.
 *
 */

#import <UIKit/UIKit.h>
#import <dispatch/dispatch.h>
#include <math.h>

#import "Intents/Intents.h"
#import "NotifeeCore+UNUserNotificationCenter.h"
#import "NotifeeCore.h"
#import "NotifeeCoreDelegateHolder.h"
#import "NotifeeCoreExtensionHelper.h"
#import "NotifeeCoreFcmIdentity.h"
#import "NotifeeCoreUtil.h"

@interface NotifeeCoreUNUserNotificationCenter (Internal)
- (void)rechainUserNotificationCenterDelegate;
- (void)readInitialNotification:(notifeeMethodNSDictionaryBlock)block;
@end

@interface NotifeeCoreUtil (RollingRebalance)
+ (NSMutableDictionary *)rollingTimestampTriggersWithSnapshot:(id *)snapshot;
+ (BOOL)persistRollingTimestampTriggers:(NSDictionary *)records previousSnapshot:(id)snapshot;
@end

static NSString *const kNotifeeRollingPublicId = @"notifee_rolling_public_id";
static NSString *const kNotifeeRollingOccurrenceMs = @"notifee_rolling_occurrence_ms";
static NSString *const kNotifeeRollingInternalId = @"notifee_rolling_internal_id";
static NSString *const kNotifeeRollingInternalIdPrefix = @"__notifee_rolling__";
static NSString *const kNotifeeCoreErrorDomain = @"app.notifee.core";

typedef NS_ENUM(NSInteger, NotifeeCoreRollingErrorCode) {
  NotifeeCoreRollingErrorCodeInvalidTrigger = 1,
  NotifeeCoreRollingErrorCodeBudgetExceeded = 2,
  NotifeeCoreRollingErrorCodeStorageFailed = 3,
};

@implementation NotifeeCore

+ (dispatch_queue_t)rollingTimestampQueue {
  static dispatch_queue_t queue;
  static dispatch_once_t onceToken;
  dispatch_once(&onceToken, ^{
    queue = dispatch_queue_create("app.notifee.core.rollingTimestamp", DISPATCH_QUEUE_SERIAL);
  });
  return queue;
}

+ (NSError *)rollingTimestampErrorWithCode:(NotifeeCoreRollingErrorCode)code
                                   message:(NSString *)message {
  return [NSError errorWithDomain:kNotifeeCoreErrorDomain
                             code:code
                         userInfo:@{NSLocalizedDescriptionKey : message}];
}

+ (NSNumber *)currentTimestampMs {
  return @((long long)llround([[NSDate date] timeIntervalSince1970] * 1000.0));
}

+ (void)resolveBlock:(notifeeMethodVoidBlock)block withError:(NSError *)error {
  dispatch_async(dispatch_get_main_queue(), ^{
    block(error);
  });
}

+ (NSArray<UNNotificationRequest *> *)pendingNotificationRequests:
    (UNUserNotificationCenter *)center {
  __block NSArray<UNNotificationRequest *> *pendingRequests = @[];
  dispatch_semaphore_t semaphore = dispatch_semaphore_create(0);

  [center getPendingNotificationRequestsWithCompletionHandler:^(
              NSArray<UNNotificationRequest *> *_Nonnull requests) {
    pendingRequests = requests != nil ? requests : @[];
    dispatch_semaphore_signal(semaphore);
  }];

  dispatch_semaphore_wait(semaphore, DISPATCH_TIME_FOREVER);
  return pendingRequests;
}

+ (NSArray<UNNotification *> *)deliveredNotifications:(UNUserNotificationCenter *)center {
  __block NSArray<UNNotification *> *deliveredNotifications = @[];
  dispatch_semaphore_t semaphore = dispatch_semaphore_create(0);

  [center getDeliveredNotificationsWithCompletionHandler:^(
              NSArray<UNNotification *> *_Nonnull notifications) {
    deliveredNotifications = notifications != nil ? notifications : @[];
    dispatch_semaphore_signal(semaphore);
  }];

  dispatch_semaphore_wait(semaphore, DISPATCH_TIME_FOREVER);
  return deliveredNotifications;
}

+ (NSString *)rollingPublicIdForNotification:(NSDictionary *)notification {
  NSString *publicId = notification[@"id"];
  if (![publicId isKindOfClass:NSString.class] || [publicId length] == 0) {
    return nil;
  }

  return publicId;
}

+ (BOOL)isPotentialRollingInternalNotificationId:(NSString *)notificationId {
  return [notificationId isKindOfClass:NSString.class] &&
         [notificationId hasPrefix:kNotifeeRollingInternalIdPrefix];
}

+ (NSString *)rollingPublicIdForRequest:(UNNotificationRequest *)request {
  NSString *identifier = request.identifier;
  NSString *mappedPublicId = [NotifeeCoreUtil rollingPublicIdFromInternalNotificationId:identifier];
  if ([mappedPublicId isKindOfClass:NSString.class] && [mappedPublicId length] > 0) {
    return mappedPublicId;
  }

  if ([self isPotentialRollingInternalNotificationId:identifier]) {
    NSString *metadataPublicId = request.content.userInfo[kNotifeeRollingPublicId];
    if ([metadataPublicId isKindOfClass:NSString.class] && [metadataPublicId length] > 0) {
      return metadataPublicId;
    }

    NSDictionary *notification = request.content.userInfo[kNotifeeUserInfoNotification];
    if ([notification isKindOfClass:NSDictionary.class]) {
      NSString *payloadPublicId = notification[@"id"];
      if ([payloadPublicId isKindOfClass:NSString.class] && [payloadPublicId length] > 0) {
        return payloadPublicId;
      }
    }
  }

  return nil;
}

+ (NSString *)publicIdentifierForRequest:(UNNotificationRequest *)request {
  NSString *rollingPublicId = [self rollingPublicIdForRequest:request];
  if (rollingPublicId != nil) {
    return rollingPublicId;
  }

  NSString *fcmLogicalId = NotifeeFcmLogicalIdForRequest(request);
  if (fcmLogicalId != nil) {
    return fcmLogicalId;
  }

  NSString *identifier = request.identifier;
  if ([self isPotentialRollingInternalNotificationId:identifier]) {
    return nil;
  }

  return identifier;
}

+ (void)addString:(NSString *)string toOrderedSet:(NSMutableOrderedSet<NSString *> *)orderedSet {
  if ([string isKindOfClass:NSString.class] && [string length] > 0) {
    [orderedSet addObject:string];
  }
}

+ (NSMutableOrderedSet<NSString *> *)
    rollingIdentifiersForPublicId:(NSString *)publicId
                  pendingRequests:(NSArray<UNNotificationRequest *> *)pendingRequests
                           record:(NSDictionary *)record {
  NSMutableOrderedSet<NSString *> *identifiers = [NSMutableOrderedSet orderedSet];

  NSArray *scheduledIds = record[@"scheduledIds"];
  if ([scheduledIds isKindOfClass:NSArray.class]) {
    for (id scheduledId in scheduledIds) {
      [self addString:scheduledId toOrderedSet:identifiers];
    }
  }

  for (UNNotificationRequest *request in pendingRequests) {
    NSString *identifier = request.identifier;
    if ([identifier isEqualToString:publicId]) {
      [self addString:identifier toOrderedSet:identifiers];
      continue;
    }

    NSString *mappedPublicId =
        [NotifeeCoreUtil rollingPublicIdFromInternalNotificationId:identifier];
    if ([mappedPublicId isEqualToString:publicId]) {
      [self addString:identifier toOrderedSet:identifiers];
    }
  }

  return identifiers;
}

+ (NSMutableOrderedSet<NSString *> *)
    rollingDeliveredIdentifiersForPublicId:(NSString *)publicId
                    deliveredNotifications:(NSArray<UNNotification *> *)deliveredNotifications
                                    record:(NSDictionary *)record {
  NSMutableOrderedSet<NSString *> *identifiers = [NSMutableOrderedSet orderedSet];
  NSMutableArray<UNNotificationRequest *> *requests = [NSMutableArray array];
  for (UNNotification *notification in deliveredNotifications) {
    [requests addObject:notification.request];
  }
  for (NSString *physicalId in NotifeeFcmIdentifiersForLogicalId(requests, publicId)) {
    [self addString:physicalId toOrderedSet:identifiers];
  }
  BOOL removeDirectIdentifier = NotifeeShouldRemoveDirectIdentifierForLogicalId(requests, publicId);

  NSArray *scheduledIds = record[@"scheduledIds"];
  if ([scheduledIds isKindOfClass:NSArray.class]) {
    for (id scheduledId in scheduledIds) {
      [self addString:scheduledId toOrderedSet:identifiers];
    }
  }

  for (UNNotification *notification in deliveredNotifications) {
    UNNotificationRequest *request = notification.request;
    NSString *identifier = request.identifier;
    if (removeDirectIdentifier && [identifier isEqualToString:publicId]) {
      [self addString:identifier toOrderedSet:identifiers];
      continue;
    }

    NSString *mappedPublicId = [self rollingPublicIdForRequest:request];
    if ([mappedPublicId isEqualToString:publicId]) {
      [self addString:identifier toOrderedSet:identifiers];
    }
  }

  return identifiers;
}

// Removal has no completion handler. Verify it before committing records and
// leave only confirmed removals in the set used to compensate a partial failure.
+ (NSError *)verifyRemovedIdentifiers:(NSMutableOrderedSet<NSString *> *)removed
                              pending:(NSArray<UNNotificationRequest *> *)pending {
  NSUInteger expected = removed.count;
  for (UNNotificationRequest *request in pending) {
    [removed removeObject:request.identifier];
  }
  if (removed.count == expected) return nil;
  return [self rollingTimestampErrorWithCode:NotifeeCoreRollingErrorCodeStorageFailed
                                     message:@"NotifeeCore: Previous requests still pending."];
}

+ (NSError *)verifyRemovedIdentifiers:(NSMutableOrderedSet<NSString *> *)removed
                               center:(UNUserNotificationCenter *)center {
  if (!removed.count) return nil;
  return [self verifyRemovedIdentifiers:removed pending:[self pendingNotificationRequests:center]];
}

+ (UNCalendarNotificationTrigger *)rollingOneShotTriggerForOccurrenceMs:(NSNumber *)occurrenceMs {
  NSDate *date = [NSDate dateWithTimeIntervalSince1970:([occurrenceMs doubleValue] / 1000.0)];
  NSDateComponents *components = [[NSCalendar currentCalendar]
      components:NSCalendarUnitYear | NSCalendarUnitMonth | NSCalendarUnitDay | NSCalendarUnitHour |
                 NSCalendarUnitMinute | NSCalendarUnitSecond
        fromDate:date];

  return [UNCalendarNotificationTrigger triggerWithDateMatchingComponents:components repeats:NO];
}

+ (UNMutableNotificationContent *)rollingContentFromContent:(UNMutableNotificationContent *)content
                                                   publicId:(NSString *)publicId
                                               occurrenceMs:(NSNumber *)occurrenceMs
                                                 internalId:(NSString *)internalId {
  UNMutableNotificationContent *rollingContent = [content mutableCopy];
  NSMutableDictionary *userInfo = [rollingContent.userInfo mutableCopy];
  userInfo[kNotifeeRollingPublicId] = publicId;
  userInfo[kNotifeeRollingOccurrenceMs] = occurrenceMs;
  userInfo[kNotifeeRollingInternalId] = internalId;
  rollingContent.userInfo = userInfo;

  return rollingContent;
}

+ (UNMutableNotificationContent *)
    triggerNotificationContentForNotification:(NSDictionary *)notification
                                      trigger:(NSDictionary *)trigger {
  UNMutableNotificationContent *content = [self buildNotificationContent:notification
                                                             withTrigger:trigger];

  if (@available(iOS 15.0, *)) {
    if (notification[@"ios"][@"communicationInfo"] != nil) {
      INSendMessageIntent *intent = [NotifeeCoreUtil
          generateSenderIntentForCommunicationNotification:notification[@"ios"]
                                                                       [@"communicationInfo"]];

      INInteraction *interaction = [[INInteraction alloc] initWithIntent:intent response:nil];
      interaction.direction = INInteractionDirectionIncoming;
      [interaction donateInteractionWithCompletion:^(NSError *donateError) {
        if (donateError)
          NSLog(@"NotifeeCore: Could not donate interaction for communication notification: %@",
                donateError);
      }];

      NSError *contentUpdateError = nil;
      UNNotificationContent *updatedContent =
          [content contentByUpdatingWithProvider:intent error:&contentUpdateError];
      if (contentUpdateError) {
        NSLog(@"NotifeeCore: Could not update notification content with communication intent: %@",
              contentUpdateError);
      } else if (updatedContent != nil) {
        content = [updatedContent mutableCopy];
      }
    }
  }

  return content;
}

+ (UNNotificationRequest *)rollingNotificationRequestForPublicId:(NSString *)publicId
                                                    occurrenceMs:(NSNumber *)occurrenceMs
                                                         content:
                                                             (UNMutableNotificationContent *)content
                                                           error:(NSError **)error {
  NSString *internalId = [NotifeeCoreUtil rollingInternalNotificationIdForPublicId:publicId
                                                                      occurrenceMs:occurrenceMs];
  if (internalId == nil) {
    if (error != nil) {
      *error =
          [self rollingTimestampErrorWithCode:NotifeeCoreRollingErrorCodeInvalidTrigger
                                      message:@"NotifeeCore: Failed to create rolling timestamp "
                                              @"notification identifier."];
    }
    return nil;
  }

  UNMutableNotificationContent *rollingContent = [self rollingContentFromContent:content
                                                                        publicId:publicId
                                                                    occurrenceMs:occurrenceMs
                                                                      internalId:internalId];
  return [UNNotificationRequest
      requestWithIdentifier:internalId
                    content:rollingContent
                    trigger:[self rollingOneShotTriggerForOccurrenceMs:occurrenceMs]];
}

+ (void)removeRollingPendingRequestsForIds:(NSArray<NSString *> *)identifiers
                                    center:(UNUserNotificationCenter *)center {
  if ([identifiers count] > 0) {
    [center removePendingNotificationRequestsWithIdentifiers:identifiers];
  }
}

+ (NSMutableSet<NSString *> *)pendingIdentifierSetFromRequests:
    (NSArray<UNNotificationRequest *> *)pendingRequests {
  NSMutableSet<NSString *> *identifiers = [NSMutableSet set];
  for (UNNotificationRequest *request in pendingRequests) {
    NSString *identifier = request.identifier;
    if ([identifier isKindOfClass:NSString.class] && [identifier length] > 0) {
      [identifiers addObject:identifier];
    }
  }
  return identifiers;
}

+ (NSComparisonResult)compareRollingRebalanceState:(NSDictionary *)firstState
                                        otherState:(NSDictionary *)secondState {
  return [firstState[@"publicId"] compare:secondState[@"publicId"]];
}

+ (NSError *)nativeStartErrorForRequest:(UNNotificationRequest *)request {
  if (!request.trigger.repeats) return nil;
  NSDictionary *trigger = request.content.userInfo[kNotifeeUserInfoTrigger];
  NSDate *start =
      [NSDate dateWithTimeIntervalSince1970:[trigger[@"timestamp"] longLongValue] / 1000];
  NSDate *next = [(UNCalendarNotificationTrigger *)request.trigger nextTriggerDate];
  if ([next isEqualToDate:start] && start.timeIntervalSinceNow > 0) return nil;
  return [self rollingTimestampErrorWithCode:NotifeeCoreRollingErrorCodeInvalidTrigger
                                     message:@"NotifeeCore: iosSchedulingMode 'native' requires "
                                             @"timestamp to be the next calendar occurrence."];
}

+ (NSError *)scheduleRollingNotificationRequests:(NSArray<UNNotificationRequest *> *)requests
                                          center:(UNUserNotificationCenter *)center
                           successfulIdentifiers:(NSMutableSet<NSString *> *)successfulIdentifiers
                                   directRequest:(UNNotificationRequest *)directRequest
                               verifyingRemovals:(NSMutableOrderedSet<NSString *> *)removed {
  if ([requests count] == 0) {
    return [self verifyRemovedIdentifiers:removed center:center];
  }

  dispatch_group_t group = dispatch_group_create();
  NSObject *scheduleLock = [[NSObject alloc] init];
  __block NSError *scheduleError = nil;

  for (__unused UNNotificationRequest *request in requests) {
    dispatch_group_enter(group);
  }

  // Retired identifiers are disjoint from all planned adds. Request the smaller
  // snapshot immediately after removal and wait for both before commit or rollback.
  __block NSError *removalError = nil;
  if (removed.count) {
    dispatch_group_enter(group);
    [center getPendingNotificationRequestsWithCompletionHandler:^(NSArray *pending) {
      removalError = [self verifyRemovedIdentifiers:removed pending:pending];
      dispatch_group_leave(group);
    }];
  }

  dispatch_async(dispatch_get_main_queue(), ^{
    for (UNNotificationRequest *request in requests) {
      // Time can pass while preparing the plan or waiting for the main queue.
      // Original requests restored by compensation have no new start constraint.
      if (request == directRequest) {
        NSError *startError = [self nativeStartErrorForRequest:request];
        if (startError) {
          @synchronized(scheduleLock) {
            if (!scheduleError) scheduleError = startError;
          }
          dispatch_group_leave(group);
          continue;
        }
      }
      [center addNotificationRequest:request
               withCompletionHandler:^(NSError *_Nullable error) {
                 @synchronized(scheduleLock) {
                   if (error != nil && scheduleError == nil) {
                     scheduleError = error;
                   } else if (error == nil && successfulIdentifiers != nil) {
                     [successfulIdentifiers addObject:request.identifier];
                   }
                 }
                 dispatch_group_leave(group);
               }];
    }
  });

  dispatch_group_wait(group, DISPATCH_TIME_FOREVER);
  return scheduleError ?: removalError;
}

+ (NSArray<NSMutableDictionary *> *)rollingRebalanceStatesFromRecords:(NSDictionary *)records
                                                                nowMs:(NSNumber *)nowMs
                                                     requiredPublicId:(NSString *)requiredPublicId
                                                                error:(NSError **)error {
  NSMutableArray<NSMutableDictionary *> *states = [NSMutableArray array];
  BOOL foundRequiredPublicId = requiredPublicId == nil;

  for (id key in records) {
    if (![key isKindOfClass:NSString.class] || [key length] == 0) {
      continue;
    }

    NSString *publicId = key;
    BOOL isRequiredPublicId = [publicId isEqualToString:requiredPublicId];
    if (isRequiredPublicId) {
      foundRequiredPublicId = YES;
    }

    NSDictionary *record = records[publicId];
    NSDictionary *notification = record[@"notification"];
    NSDictionary *trigger = record[@"trigger"];
    if (![notification isKindOfClass:NSDictionary.class] ||
        ![trigger isKindOfClass:NSDictionary.class] ||
        ![NotifeeCoreUtil isRollingTimestampTrigger:trigger]) {
      if (isRequiredPublicId && error != nil) {
        *error = [self
            rollingTimestampErrorWithCode:NotifeeCoreRollingErrorCodeInvalidTrigger
                                  message:@"NotifeeCore: Rolling timestamp trigger requires a "
                                          @"valid notification and trigger record."];
        return nil;
      }
      continue;
    }

    NSArray<NSNumber *> *firstOccurrence =
        [NotifeeCoreUtil rollingTimestampOccurrencesFromTrigger:trigger nowMs:nowMs maxCount:1];
    NSNumber *firstOccurrenceMs = [firstOccurrence firstObject];
    NSString *firstInternalId =
        [NotifeeCoreUtil rollingInternalNotificationIdForPublicId:publicId
                                                     occurrenceMs:firstOccurrenceMs];
    if (firstOccurrenceMs == nil || firstInternalId == nil) {
      if (isRequiredPublicId && error != nil) {
        *error =
            [self rollingTimestampErrorWithCode:NotifeeCoreRollingErrorCodeInvalidTrigger
                                        message:@"NotifeeCore: Rolling timestamp trigger did not "
                                                @"produce any future occurrences."];
        return nil;
      }
      continue;
    }

    NSNumber *createdAt = record[@"createdAtMs"];
    if (![createdAt isKindOfClass:NSNumber.class]) {
      createdAt = nowMs;
    }

    NSMutableDictionary *state = [NSMutableDictionary dictionary];
    state[@"publicId"] = publicId;
    state[@"notification"] = notification;
    state[@"trigger"] = trigger;
    state[@"createdAtMs"] = createdAt;
    state[@"quota"] = @0;
    [states addObject:state];
  }

  if (!foundRequiredPublicId) {
    if (error != nil) {
      *error = [self rollingTimestampErrorWithCode:NotifeeCoreRollingErrorCodeInvalidTrigger
                                           message:@"NotifeeCore: Rolling timestamp trigger "
                                                   @"record was not found for rebalance."];
    }
    return nil;
  }

  [states
      sortUsingComparator:^NSComparisonResult(NSDictionary *firstState, NSDictionary *secondState) {
        return [self compareRollingRebalanceState:firstState otherState:secondState];
      }];

  return states;
}

+ (BOOL)prepareRollingRebalanceDesiredSchedulesForStates:(NSArray<NSMutableDictionary *> *)states
                                                   nowMs:(NSNumber *)nowMs
                                                 pending:(NSDictionary *)pending
                                         refreshPublicId:(NSString *)refreshPublicId
                                      requestsToSchedule:(NSMutableArray *)requestsToSchedule
                                                   error:(NSError **)error {
  for (NSMutableDictionary *state in states) {
    NSInteger quota = [state[@"quota"] integerValue];
    if (quota <= 0) {
      continue;
    }

    NSString *publicId = state[@"publicId"];
    NSDictionary *notification = state[@"notification"];
    NSDictionary *trigger = state[@"trigger"];
    NSArray<NSNumber *> *occurrences =
        [NotifeeCoreUtil rollingTimestampOccurrencesFromTrigger:trigger nowMs:nowMs maxCount:quota];
    if ([occurrences count] == 0) {
      if (error != nil) {
        *error =
            [self rollingTimestampErrorWithCode:NotifeeCoreRollingErrorCodeInvalidTrigger
                                        message:@"NotifeeCore: Rolling timestamp trigger did not "
                                                @"produce any future occurrences."];
      }
      return NO;
    }

    BOOL refresh = [publicId isEqualToString:refreshPublicId];
    UNMutableNotificationContent *content = nil;
    NSMutableOrderedSet<NSString *> *desiredIds = [NSMutableOrderedSet orderedSet];
    NSNumber *lastScheduledOccurrence = nil;

    for (NSNumber *occurrenceMs in occurrences) {
      if ([desiredIds count] >= (NSUInteger)quota) {
        break;
      }

      NSString *identifier =
          [NotifeeCoreUtil rollingInternalNotificationIdForPublicId:publicId
                                                       occurrenceMs:occurrenceMs];
      if (!identifier) {
        if (error) {
          *error = [self rollingTimestampErrorWithCode:NotifeeCoreRollingErrorCodeInvalidTrigger
                                               message:@"NotifeeCore: Invalid rolling identifier."];
        }
        return NO;
      }
      if ([desiredIds containsObject:identifier]) continue;
      [desiredIds addObject:identifier];
      lastScheduledOccurrence = occurrenceMs;

      // Retained requests already own their content (including attachments).
      // An explicit refresh must still replace every occurrence of that series.
      if (!refresh && pending[identifier]) continue;
      if (!content) {
        content = [self triggerNotificationContentForNotification:notification trigger:trigger];
      }
      UNNotificationRequest *request = [self rollingNotificationRequestForPublicId:publicId
                                                                      occurrenceMs:occurrenceMs
                                                                           content:content
                                                                             error:error];
      if (!request) return NO;
      [requestsToSchedule addObject:request];
    }

    if ([desiredIds count] == 0 || lastScheduledOccurrence == nil) {
      if (error != nil) {
        *error =
            [self rollingTimestampErrorWithCode:NotifeeCoreRollingErrorCodeInvalidTrigger
                                        message:@"NotifeeCore: Rolling timestamp trigger did not "
                                                @"produce any future occurrences."];
      }
      return NO;
    }

    NSMutableDictionary *updatedRecord = [NSMutableDictionary dictionary];
    updatedRecord[@"publicId"] = publicId;
    updatedRecord[@"notification"] = notification;
    updatedRecord[@"trigger"] = trigger;
    updatedRecord[@"scheduledIds"] = [desiredIds array];
    updatedRecord[@"lastScheduledOccurrenceMs"] = lastScheduledOccurrence;
    updatedRecord[@"createdAtMs"] = state[@"createdAtMs"];

    state[@"desiredIds"] = desiredIds;
    state[@"updatedRecord"] = updatedRecord;
  }

  return YES;
}

+ (void)rollbackRollingRebalanceWithRemovedIds:(NSOrderedSet<NSString *> *)removedIds
                         successfulIdentifiers:(NSSet<NSString *> *)successfulIdentifiers
                              originalRequests:
                                  (NSDictionary<NSString *, UNNotificationRequest *> *)originals
                                        center:(UNUserNotificationCenter *)center {
  NSMutableSet<NSString *> *newIds = [NSMutableSet set];
  NSMutableArray<UNNotificationRequest *> *restore = [NSMutableArray array];
  for (NSString *identifier in removedIds) {
    [restore addObject:originals[identifier]];
  }
  // An add with an existing identifier replaced the original request in place.
  // Only successful adds absent from the pre-rebalance snapshot are new.
  for (NSString *identifier in successfulIdentifiers) {
    UNNotificationRequest *original = originals[identifier];
    if (original) {
      [restore addObject:original];
    } else {
      [newIds addObject:identifier];
    }
  }

  [self removeRollingPendingRequestsForIds:newIds.allObjects center:center];
  NSError *restoreError = [self scheduleRollingNotificationRequests:restore
                                                             center:center
                                              successfulIdentifiers:nil
                                                      directRequest:nil
                                                  verifyingRemovals:nil];
  if (restoreError) {
    NSLog(@"NotifeeCore: Failed to restore rolling requests (%@ %ld).", restoreError.domain,
          (long)restoreError.code);
  }
  // Removal has no completion handler. Check it only on the failure path.
  if (newIds.count) {
    NSArray *pending = [self pendingNotificationRequests:center];
    if ([[self pendingIdentifierSetFromRequests:pending] intersectsSet:newIds]) {
      NSLog(@"NotifeeCore: New requests still pending after rolling rollback.");
    }
  }
}

+ (BOOL)rollingRequest:(UNNotificationRequest *)request disjointFromDirectId:(NSString *)directId {
  NSDictionary *info = request.content.userInfo;
  NSString *publicId = info[kNotifeeRollingPublicId];
  NSString *internalId =
      [NotifeeCoreUtil rollingInternalNotificationIdForPublicId:publicId
                                                   occurrenceMs:info[kNotifeeRollingOccurrenceMs]];
  NSDictionary *notification = info[kNotifeeUserInfoNotification];
  NSDictionary *trigger = info[kNotifeeUserInfoTrigger];
  return [request.identifier isEqual:internalId] &&
         [internalId isEqual:info[kNotifeeRollingInternalId]] && ![publicId isEqual:directId] &&
         [notification isKindOfClass:NSDictionary.class] &&
         [publicId isEqual:notification[@"id"]] &&
         [request.trigger isKindOfClass:UNCalendarNotificationTrigger.class] &&
         !request.trigger.repeats && [NotifeeCoreUtil isRollingTimestampTrigger:trigger] &&
         (!trigger[@"iosSchedulingMode"] || [trigger[@"iosSchedulingMode"] isEqual:@"rolling"]);
}

+ (NSMutableDictionary *)rollingRecordsForRebalanceWithPendingRequests:
                             (NSArray<UNNotificationRequest *> *)pendingRequests
                                                              directId:(NSString *)directId
                                                              snapshot:(id *)snapshot {
  NSMutableDictionary *records = [NotifeeCoreUtil rollingTimestampTriggersWithSnapshot:snapshot];
  if (records && records.count == 0) {
    // Termination before the first record write can leave pending occurrences.
    // Only an unrelated direct add can proceed without rebalancing them, after
    // both reads confirmed the key is absent and every identity agrees.
    BOOL hasOrphans = NO;
    for (UNNotificationRequest *request in pendingRequests) {
      if (![self isPotentialRollingInternalNotificationId:request.identifier]) continue;
      if (!directId || !snapshot || *snapshot ||
          ![self rollingRequest:request disjointFromDirectId:directId])
        return nil;
      hasOrphans = YES;
    }
    if (hasOrphans && pendingRequests.count >= (NSUInteger)[NotifeeCoreUtil rollingPendingBudget] &&
        ![[self pendingIdentifierSetFromRequests:pendingRequests] containsObject:directId]) {
      return nil;
    }
  }
  return records;
}

+ (BOOL)rebalanceRollingTimestampTriggerRecords:(NSDictionary *)records
                               previousSnapshot:(id)storageSnapshot
                                         center:(UNUserNotificationCenter *)center
                                pendingRequests:(NSArray<UNNotificationRequest *> *)pendingRequests
                                          nowMs:(NSNumber *)nowMs
                                refreshPublicId:(NSString *)refreshPublicId
                                  directRequest:(UNNotificationRequest *)directRequest
                                          error:(NSError **)error {
  if (!records) {
    if (error) {
      *error = [self rollingTimestampErrorWithCode:NotifeeCoreRollingErrorCodeStorageFailed
                                           message:@"NotifeeCore: Failed to read rolling timestamp "
                                                   @"trigger records."];
    }
    return NO;
  }
  if (!refreshPublicId && !directRequest && !records.count) return YES;

  NSError *stateError = nil;
  NSArray<NSMutableDictionary *> *states = [self rollingRebalanceStatesFromRecords:records
                                                                             nowMs:nowMs
                                                                  requiredPublicId:refreshPublicId
                                                                             error:&stateError];
  if (states == nil) {
    if (error != nil) {
      *error = stateError;
    }
    return NO;
  }

  NSMutableDictionary<NSString *, UNNotificationRequest *> *pendingRequestByIdentifier =
      [NSMutableDictionary dictionary];
  NSMutableOrderedSet<NSString *> *rollingPendingIdentifiers = [NSMutableOrderedSet orderedSet];
  NSMutableOrderedSet<NSString *> *replacementPendingIdentifiers = [NSMutableOrderedSet orderedSet];
  // A direct replacement keeps its public identifier. Apple replaces that
  // request in place, so reserve the slot only once and keep the original for rollback.
  NSInteger nonRollingPendingCount = directRequest ? 1 : 0;

  for (UNNotificationRequest *request in pendingRequests) {
    NSString *identifier = request.identifier;
    if (![identifier isKindOfClass:NSString.class] || [identifier length] == 0) {
      continue;
    }

    pendingRequestByIdentifier[identifier] = request;
    if ([self isPotentialRollingInternalNotificationId:identifier]) {
      [rollingPendingIdentifiers addObject:identifier];
    } else if ([identifier isEqualToString:refreshPublicId]) {
      [replacementPendingIdentifiers addObject:identifier];
    } else if (![identifier isEqualToString:directRequest.identifier]) {
      nonRollingPendingCount += 1;
    }
  }

  // A series may have exhausted its pending window. Even with zero remaining
  // series the direct request still needs a physical slot.
  NSInteger rollingBudget = [NotifeeCoreUtil rollingPendingBudget] - nonRollingPendingCount;

  if ((NSInteger)[states count] > rollingBudget) {
    if (error != nil) {
      *error = [self
          rollingTimestampErrorWithCode:NotifeeCoreRollingErrorCodeBudgetExceeded
                                message:@"NotifeeCore: iOS rolling timestamp trigger budget "
                                        @"cannot allocate one occurrence per active trigger."];
    }
    return NO;
  }

  NSInteger targetPerTrigger = [NotifeeCoreUtil rollingTargetPerTrigger];
  NSInteger remainingBudget = rollingBudget;
  for (NSMutableDictionary *state in states) {
    state[@"quota"] = @1;
    remainingBudget -= 1;
  }

  BOOL allocatedAdditionalSlot = YES;
  while (remainingBudget > 0 && allocatedAdditionalSlot) {
    allocatedAdditionalSlot = NO;
    for (NSMutableDictionary *state in states) {
      if (remainingBudget <= 0) {
        break;
      }

      NSInteger quota = [state[@"quota"] integerValue];
      if (quota >= targetPerTrigger) {
        continue;
      }

      state[@"quota"] = @(quota + 1);
      remainingBudget -= 1;
      allocatedAdditionalSlot = YES;
    }
  }

  NSMutableArray<UNNotificationRequest *> *requestsToSchedule = [NSMutableArray array];
  NSError *planError = nil;
  if (![self prepareRollingRebalanceDesiredSchedulesForStates:states
                                                        nowMs:nowMs
                                                      pending:pendingRequestByIdentifier
                                              refreshPublicId:refreshPublicId
                                           requestsToSchedule:requestsToSchedule
                                                        error:&planError]) {
    if (error != nil) {
      *error = planError;
    }
    return NO;
  }

  NSMutableOrderedSet<NSString *> *desiredIdentifiers = [NSMutableOrderedSet orderedSet];
  NSMutableDictionary *updatedRecords = [NSMutableDictionary dictionary];
  for (NSMutableDictionary *state in states) {
    NSOrderedSet<NSString *> *stateDesiredIds = state[@"desiredIds"];
    [desiredIdentifiers unionOrderedSet:stateDesiredIds];

    NSString *publicId = state[@"publicId"];
    NSDictionary *updatedRecord = state[@"updatedRecord"];
    if (publicId != nil && updatedRecord != nil) {
      updatedRecords[publicId] = updatedRecord;
    }
  }

  if (refreshPublicId != nil && updatedRecords[refreshPublicId] == nil) {
    if (error != nil) {
      *error = [self
          rollingTimestampErrorWithCode:NotifeeCoreRollingErrorCodeInvalidTrigger
                                message:@"NotifeeCore: Rolling timestamp trigger did not produce "
                                        @"any future occurrences."];
    }
    return NO;
  }

  NSMutableOrderedSet<NSString *> *identifiersToRemove = [NSMutableOrderedSet orderedSet];
  for (NSString *identifier in rollingPendingIdentifiers) {
    if (![desiredIdentifiers containsObject:identifier]) {
      [identifiersToRemove addObject:identifier];
    }
  }
  [identifiersToRemove unionOrderedSet:replacementPendingIdentifiers];

  if (directRequest) [requestsToSchedule addObject:directRequest];
  [self removeRollingPendingRequestsForIds:[identifiersToRemove array] center:center];

  NSMutableSet<NSString *> *successfulScheduledIdentifiers = [NSMutableSet set];
  NSError *rebalanceError =
      [self scheduleRollingNotificationRequests:requestsToSchedule
                                         center:center
                          successfulIdentifiers:successfulScheduledIdentifiers
                                  directRequest:directRequest
                              verifyingRemovals:directRequest ? nil : identifiersToRemove];
  if (directRequest && !rebalanceError) {
    rebalanceError = [self verifyRemovedIdentifiers:identifiersToRemove center:center];
  }
  if (!rebalanceError && ![NotifeeCoreUtil persistRollingTimestampTriggers:updatedRecords
                                                          previousSnapshot:storageSnapshot]) {
    rebalanceError =
        [self rollingTimestampErrorWithCode:NotifeeCoreRollingErrorCodeStorageFailed
                                    message:@"NotifeeCore: Failed to persist rolling timestamp "
                                            @"trigger records after rebalance."];
  }
  if (rebalanceError) {
    [self rollbackRollingRebalanceWithRemovedIds:identifiersToRemove
                           successfulIdentifiers:successfulScheduledIdentifiers
                                originalRequests:pendingRequestByIdentifier
                                          center:center];
    if (error) *error = rebalanceError;
    return NO;
  }

  return YES;
}

+ (void)topUpRollingTimestampTriggersWithCompletion:(void (^)(NSError *error))completion {
  dispatch_async([self rollingTimestampQueue], ^{
    UNUserNotificationCenter *center = [UNUserNotificationCenter currentNotificationCenter];
    NSNumber *nowMs = [self currentTimestampMs];
    NSArray<UNNotificationRequest *> *pendingRequests = [self pendingNotificationRequests:center];
    id storageSnapshot = nil;
    NSDictionary *records = [self rollingRecordsForRebalanceWithPendingRequests:pendingRequests
                                                                       directId:nil
                                                                       snapshot:&storageSnapshot];
    NSError *topUpError = nil;

    [self rebalanceRollingTimestampTriggerRecords:records
                                 previousSnapshot:storageSnapshot
                                           center:center
                                  pendingRequests:pendingRequests
                                            nowMs:nowMs
                                  refreshPublicId:nil
                                    directRequest:nil
                                            error:&topUpError];

    if (completion != nil) {
      dispatch_async(dispatch_get_main_queue(), ^{
        completion(topUpError);
      });
    }
  });
}

// Called on rollingTimestampQueue, also used by top-up and cancellation.
+ (NSError *)scheduleTimestampNotification:(NSDictionary *)notification
                                   trigger:(NSDictionary *)trigger
                                    center:(UNUserNotificationCenter *)center {
  NSString *publicId = [self rollingPublicIdForNotification:notification];
  if (!publicId) {
    return [self rollingTimestampErrorWithCode:NotifeeCoreRollingErrorCodeInvalidTrigger
                                       message:@"NotifeeCore: Timestamp trigger requires an id."];
  }

  BOOL repeating = [NotifeeCoreUtil isRollingTimestampTrigger:trigger];
  BOOL native = [trigger[@"iosSchedulingMode"] isEqual:@"native"];
  if (native && (!repeating ||
                 [trigger[@"repeatFrequency"] integerValue] == NotifeeCoreRepeatFrequencyMonthly ||
                 (trigger[@"repeatInterval"] && ![trigger[@"repeatInterval"] isEqual:@1]))) {
    return [self rollingTimestampErrorWithCode:NotifeeCoreRollingErrorCodeInvalidTrigger
                                       message:@"NotifeeCore: iosSchedulingMode 'native' requires "
                                               @"HOURLY, DAILY or WEEKLY with repeatInterval 1."];
  }
  // JS normalizes one-off timestamps to NONE. An invalid recurrence must
  // never fall through to a repeating calendar request without native opt-in.
  if (!repeating && ![trigger[@"repeatFrequency"] isEqual:@(NotifeeCoreRepeatFrequencyNone)]) {
    return [self rollingTimestampErrorWithCode:NotifeeCoreRollingErrorCodeInvalidTrigger
                                       message:@"NotifeeCore: Repeating triggers require a "
                                               @"timestamp in whole milliseconds and valid "
                                               @"repeatFrequency and repeatInterval values."];
  }

  NSArray *pending = [self pendingNotificationRequests:center];
  id snapshot = nil;
  BOOL rolling = repeating && !native;
  NSMutableDictionary *records =
      [self rollingRecordsForRebalanceWithPendingRequests:pending
                                                 directId:rolling ? nil : publicId
                                                 snapshot:&snapshot];
  NSNumber *nowMs = [self currentTimestampMs];
  UNNotificationRequest *direct = nil;
  if (rolling) {
    records[publicId] = @{
      @"publicId" : publicId,
      @"notification" : notification,
      @"trigger" : trigger,
      @"scheduledIds" : @[],
      @"createdAtMs" : nowMs
    };
  } else {
    if ([self isPotentialRollingInternalNotificationId:publicId]) {
      return [self rollingTimestampErrorWithCode:NotifeeCoreRollingErrorCodeInvalidTrigger
                                         message:@"NotifeeCore: The __notifee_rolling__ prefix "
                                                 @"is reserved for internal occurrences."];
    }
    UNNotificationTrigger *unTrigger = [NotifeeCoreUtil triggerFromDictionary:trigger];
    if (!unTrigger) {
      return [self rollingTimestampErrorWithCode:NotifeeCoreRollingErrorCodeInvalidTrigger
                                         message:@"NotifeeCore: Invalid timestamp trigger."];
    }
    UNNotificationContent *content = [self triggerNotificationContentForNotification:notification
                                                                             trigger:trigger];
    direct = [UNNotificationRequest requestWithIdentifier:publicId
                                                  content:content
                                                  trigger:unTrigger];
    NSError *startError = [self nativeStartErrorForRequest:direct];
    if (startError) return startError;
    if (records && !records[publicId]) {
      // A replacement consumes no additional slot. Coordinate new requests
      // with rolling windows, preserving the existing one-off-only path.
      BOOL needsSlot = (native || records.count) &&
                       pending.count >= (NSUInteger)[NotifeeCoreUtil rollingPendingBudget] &&
                       ![[self pendingIdentifierSetFromRequests:pending] containsObject:publicId];
      if (!needsSlot) {
        return [self scheduleRollingNotificationRequests:@[ direct ]
                                                  center:center
                                   successfulIdentifiers:nil
                                           directRequest:direct
                                       verifyingRemovals:nil];
      }
      if (!records.count) {
        return [self
            rollingTimestampErrorWithCode:NotifeeCoreRollingErrorCodeBudgetExceeded
                                  message:@"NotifeeCore: No pending slot for native trigger."];
      }
    }
    [records removeObjectForKey:publicId];
  }

  NSError *error = nil;
  [self rebalanceRollingTimestampTriggerRecords:records
                               previousSnapshot:snapshot
                                         center:center
                                pendingRequests:pending
                                          nowMs:nowMs
                                refreshPublicId:direct ? nil : publicId
                                  directRequest:direct
                                          error:&error];
  return error;
}

// A nil selection means clear all. A nil record update means no series changed.
+ (NSError *)cancelPendingRequests:(NSArray<UNNotificationRequest *> *)pending
                       identifiers:(NSOrderedSet<NSString *> *)selection
                    updatedRecords:(NSDictionary *)records
                  previousSnapshot:(id)snapshot
                            center:(UNUserNotificationCenter *)center {
  NSMutableDictionary *originals = [NSMutableDictionary dictionary];
  NSMutableOrderedSet *removed = [NSMutableOrderedSet orderedSet];
  for (UNNotificationRequest *request in pending) {
    if (!selection || [selection containsObject:request.identifier]) {
      originals[request.identifier] = request;
      [removed addObject:request.identifier];
    }
  }

  if (selection) {
    [self removeRollingPendingRequestsForIds:selection.array center:center];
  } else {
    [center removeAllPendingNotificationRequests];
  }
  NSError *error = [self verifyRemovedIdentifiers:removed center:center];
  if (!error && records &&
      ![NotifeeCoreUtil persistRollingTimestampTriggers:records previousSnapshot:snapshot]) {
    error =
        [self rollingTimestampErrorWithCode:NotifeeCoreRollingErrorCodeStorageFailed
                                    message:@"NotifeeCore: Failed to cancel timestamp records."];
  }
  if (error) {
    [self rollbackRollingRebalanceWithRemovedIds:removed
                           successfulIdentifiers:nil
                                originalRequests:originals
                                          center:center];
  }
  return error;
}

+ (void)cancelRollingNotificationsWithIds:(NSArray<NSString *> *)ids
                     withNotificationType:(NSInteger)notificationType
                                    block:(notifeeMethodVoidBlock)block {
  UNUserNotificationCenter *center = [UNUserNotificationCenter currentNotificationCenter];
  BOOL cancelDisplayed = notificationType == NotifeeCoreNotificationTypeDisplayed ||
                         notificationType == NotifeeCoreNotificationTypeAll;
  BOOL cancelTrigger = notificationType == NotifeeCoreNotificationTypeTrigger ||
                       notificationType == NotifeeCoreNotificationTypeAll;

  NSMutableOrderedSet<NSString *> *publicIds = [NSMutableOrderedSet orderedSet];
  for (id notificationId in ids) {
    [self addString:notificationId toOrderedSet:publicIds];
  }

  if (!cancelDisplayed && !cancelTrigger) {
    block(nil);
    return;
  }

  dispatch_async([self rollingTimestampQueue], ^{
    id snapshot = nil;
    NSMutableDictionary *records =
        [NotifeeCoreUtil rollingTimestampTriggersWithSnapshot:cancelTrigger ? &snapshot : nil];
    NSUInteger originalCount = records.count;
    NSArray<UNNotification *> *deliveredNotifications =
        cancelDisplayed ? [self deliveredNotifications:center] : @[];
    NSArray<UNNotificationRequest *> *pendingRequests =
        cancelTrigger ? [self pendingNotificationRequests:center] : @[];
    NSMutableOrderedSet<NSString *> *deliveredIdentifiersToRemove =
        [NSMutableOrderedSet orderedSet];
    NSMutableOrderedSet<NSString *> *pendingIdentifiersToRemove = [NSMutableOrderedSet orderedSet];

    for (NSString *publicId in publicIds) {
      NSDictionary *record = records[publicId];

      if (cancelDisplayed) {
        NSMutableOrderedSet<NSString *> *rollingDeliveredIdentifiers =
            [self rollingDeliveredIdentifiersForPublicId:publicId
                                  deliveredNotifications:deliveredNotifications
                                                  record:record];
        [deliveredIdentifiersToRemove unionOrderedSet:rollingDeliveredIdentifiers];
        NSMutableArray<UNNotificationRequest *> *requests = [NSMutableArray array];
        for (UNNotification *notification in deliveredNotifications) {
          [requests addObject:notification.request];
        }
        if (NotifeeShouldRemoveDirectIdentifierForLogicalId(requests, publicId)) {
          [self addString:publicId toOrderedSet:deliveredIdentifiersToRemove];
        }
      }

      if (cancelTrigger) {
        NSMutableOrderedSet<NSString *> *rollingPendingIdentifiers =
            [self rollingIdentifiersForPublicId:publicId
                                pendingRequests:pendingRequests
                                         record:record];
        [pendingIdentifiersToRemove unionOrderedSet:rollingPendingIdentifiers];
        [self addString:publicId toOrderedSet:pendingIdentifiersToRemove];
        [records removeObjectForKey:publicId];
      }
    }

    if (cancelTrigger) {
      if (!records) {
        [self
            resolveBlock:block
               withError:[self
                             rollingTimestampErrorWithCode:NotifeeCoreRollingErrorCodeStorageFailed
                                                   message:@"NotifeeCore: Failed to read timestamp "
                                                           @"records."]];
        return;
      }
      NSError *error = [self cancelPendingRequests:pendingRequests
                                       identifiers:pendingIdentifiersToRemove
                                    updatedRecords:records.count == originalCount ? nil : records
                                  previousSnapshot:snapshot
                                            center:center];
      if (error) {
        [self resolveBlock:block withError:error];
        return;
      }
    }
    if ([deliveredIdentifiersToRemove count] > 0) {
      [center removeDeliveredNotificationsWithIdentifiers:[deliveredIdentifiersToRemove array]];
    }
    [self resolveBlock:block withError:nil];
  });
}

#pragma mark - Library Methods

+ (void)setCoreDelegate:(id<NotifeeCoreDelegate>)coreDelegate {
  [NotifeeCoreDelegateHolder instance].delegate = coreDelegate;
}

/**
 * Cancel a currently displayed or pending trigger notification.
 *
 * @param notificationId NSString id of the notification to cancel
 * @param block notifeeMethodVoidBlock
 */
+ (void)cancelNotification:(NSString *)notificationId
      withNotificationType:(NSInteger)notificationType
                 withBlock:(notifeeMethodVoidBlock)block {
  [self cancelRollingNotificationsWithIds:notificationId ? @[ notificationId ] : @[]
                     withNotificationType:notificationType
                                    block:block];
}

/**
 * Cancel all currently displayed or pending trigger notifications.
 *
 * @param notificationType NSInteger
 * @param block notifeeMethodVoidBlock
 */
+ (void)cancelAllNotifications:(NSInteger)notificationType withBlock:(notifeeMethodVoidBlock)block {
  UNUserNotificationCenter *center = [UNUserNotificationCenter currentNotificationCenter];

  if (notificationType != NotifeeCoreNotificationTypeTrigger &&
      notificationType != NotifeeCoreNotificationTypeAll) {
    if (notificationType == NotifeeCoreNotificationTypeDisplayed)
      [center removeAllDeliveredNotifications];
    block(nil);
    return;
  }

  dispatch_async([self rollingTimestampQueue], ^{
    id snapshot = nil;
    if (![NotifeeCoreUtil rollingTimestampTriggersWithSnapshot:&snapshot]) {
      [self
          resolveBlock:block
             withError:[self rollingTimestampErrorWithCode:NotifeeCoreRollingErrorCodeStorageFailed
                                                   message:@"NotifeeCore: Failed to read timestamp "
                                                           @"records."]];
      return;
    }
    NSError *error = [self cancelPendingRequests:[self pendingNotificationRequests:center]
                                     identifiers:nil
                                  updatedRecords:@{}
                                previousSnapshot:snapshot
                                          center:center];
    if (!error && notificationType == NotifeeCoreNotificationTypeAll)
      [center removeAllDeliveredNotifications];
    [self resolveBlock:block withError:error];
  });
}

/**
 * Cancel currently displayed or pending trigger notifications by ids.
 *
 * @param notificationType NSInteger
 * @param ids NSInteger
 * @param block notifeeMethodVoidBlock
 */
+ (void)cancelAllNotificationsWithIds:(NSInteger)notificationType
                              withIds:(NSArray<NSString *> *)ids
                            withBlock:(notifeeMethodVoidBlock)block {
  [self cancelRollingNotificationsWithIds:ids withNotificationType:notificationType block:block];
}

+ (void)getDisplayedNotifications:(notifeeMethodNSArrayBlock)block {
  UNUserNotificationCenter *center = [UNUserNotificationCenter currentNotificationCenter];
  NSMutableArray *triggerNotifications = [[NSMutableArray alloc] init];
  [center getDeliveredNotificationsWithCompletionHandler:^(
              NSArray<UNNotification *> *_Nonnull deliveredNotifications) {
    for (UNNotification *deliveredNotification in deliveredNotifications) {
      UNNotificationRequest *request = deliveredNotification.request;
      NSString *notificationId = [self publicIdentifierForRequest:request];
      if (notificationId == nil) {
        continue;
      }

      NSMutableDictionary *triggerNotification = [NSMutableDictionary dictionary];
      triggerNotification[@"id"] = notificationId;

      triggerNotification[@"date"] =
          [NotifeeCoreUtil convertToTimestamp:deliveredNotification.date];
      triggerNotification[@"notification"] = request.content.userInfo[kNotifeeUserInfoNotification];
      triggerNotification[@"trigger"] = request.content.userInfo[kNotifeeUserInfoTrigger];

      if (triggerNotification[@"notification"] == nil) {
        // parse remote notification
        triggerNotification[@"notification"] = [NotifeeCoreUtil parseUNNotificationRequest:request];
      }

      NSString *rollingPublicId = [self rollingPublicIdForRequest:request];
      NSDictionary *notification = triggerNotification[@"notification"];
      if (rollingPublicId != nil && [notification isKindOfClass:NSDictionary.class]) {
        NSMutableDictionary *publicNotification = [notification mutableCopy];
        publicNotification[@"id"] = rollingPublicId;
        triggerNotification[@"notification"] = publicNotification;
      }

      NSString *fcmLogicalId = NotifeeFcmLogicalIdForRequest(request);
      if (fcmLogicalId != nil && [notification isKindOfClass:NSDictionary.class]) {
        NSMutableDictionary *publicNotification = [notification mutableCopy];
        publicNotification[@"id"] = fcmLogicalId;
        triggerNotification[@"notification"] = publicNotification;
      }

      [triggerNotifications addObject:triggerNotification];
    }
    block(nil, triggerNotifications);
  }];
}

+ (void)getTriggerNotifications:(notifeeMethodNSArrayBlock)block {
  UNUserNotificationCenter *center = [UNUserNotificationCenter currentNotificationCenter];

  [center getPendingNotificationRequestsWithCompletionHandler:^(
              NSArray<UNNotificationRequest *> *_Nonnull requests) {
    NSDictionary *rollingRecords = [NotifeeCoreUtil getRollingTimestampTriggers];
    NSMutableSet<NSString *> *rollingPublicIds = [NSMutableSet set];
    NSMutableArray *triggerNotifications = [[NSMutableArray alloc] init];

    for (id publicId in rollingRecords) {
      if (![publicId isKindOfClass:NSString.class]) {
        continue;
      }

      NSDictionary *record = rollingRecords[publicId];
      NSDictionary *notification = record[@"notification"];
      NSDictionary *trigger = record[@"trigger"];
      if (![notification isKindOfClass:NSDictionary.class] ||
          ![trigger isKindOfClass:NSDictionary.class]) {
        continue;
      }

      NSMutableDictionary *triggerNotification = [NSMutableDictionary dictionary];
      triggerNotification[@"notification"] = notification;
      triggerNotification[@"trigger"] = trigger;
      [triggerNotifications addObject:triggerNotification];
      [rollingPublicIds addObject:publicId];
    }

    for (UNNotificationRequest *request in requests) {
      NSString *rollingPublicId =
          [NotifeeCoreUtil rollingPublicIdFromInternalNotificationId:request.identifier];
      if (rollingPublicId != nil) {
        continue;
      }

      if ([rollingPublicIds containsObject:request.identifier]) {
        continue;
      }

      NSMutableDictionary *triggerNotification = [NSMutableDictionary dictionary];

      triggerNotification[@"notification"] = request.content.userInfo[kNotifeeUserInfoNotification];
      triggerNotification[@"trigger"] = request.content.userInfo[kNotifeeUserInfoTrigger];

      [triggerNotifications addObject:triggerNotification];
    }

    block(nil, triggerNotifications);
  }];
}

/**
 * Retrieve a NSArray of pending UNNotificationRequest for the application.
 * Resolves a NSArray of UNNotificationRequest identifiers.
 *
 * @param block notifeeMethodNSArrayBlock
 */
+ (void)getTriggerNotificationIds:(notifeeMethodNSArrayBlock)block {
  UNUserNotificationCenter *center = [UNUserNotificationCenter currentNotificationCenter];
  [center getPendingNotificationRequestsWithCompletionHandler:^(
              NSArray<UNNotificationRequest *> *_Nonnull requests) {
    NSMutableOrderedSet<NSString *> *ids = [NSMutableOrderedSet orderedSet];

    for (UNNotificationRequest *request in requests) {
      NSString *notificationId = request.identifier;
      NSString *rollingPublicId =
          [NotifeeCoreUtil rollingPublicIdFromInternalNotificationId:notificationId];
      [self addString:(rollingPublicId != nil ? rollingPublicId : notificationId) toOrderedSet:ids];
    }

    NSDictionary *rollingRecords = [NotifeeCoreUtil getRollingTimestampTriggers];
    for (id publicId in rollingRecords) {
      [self addString:publicId toOrderedSet:ids];
    }

    block(nil, [ids array]);
  }];
}

/**
 * Display a local notification immediately.
 *
 * @param notification NSDictionary representation of
 * UNMutableNotificationContent
 * @param block notifeeMethodVoidBlock
 */
+ (void)displayNotification:(NSDictionary *)notification withBlock:(notifeeMethodVoidBlock)block {
  [[NotifeeCoreUNUserNotificationCenter instance] rechainUserNotificationCenterDelegate];

  dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0), ^{
    UNMutableNotificationContent *content = [self buildNotificationContent:notification
                                                               withTrigger:nil];

    UNUserNotificationCenter *center = [UNUserNotificationCenter currentNotificationCenter];

    NSMutableDictionary *notificationDetail = [notification mutableCopy];
    notificationDetail[@"remote"] = @NO;

    if (@available(iOS 15.0, *)) {
      if (notification[@"ios"][@"communicationInfo"] != nil) {
        INSendMessageIntent *intent = [NotifeeCoreUtil
            generateSenderIntentForCommunicationNotification:notification[@"ios"]
                                                                         [@"communicationInfo"]];

        // Use the intent to initialize the interaction.
        INInteraction *interaction = [[INInteraction alloc] initWithIntent:intent response:nil];
        interaction.direction = INInteractionDirectionIncoming;
        [interaction donateInteractionWithCompletion:^(NSError *donateError) {
          if (donateError)
            NSLog(@"NotifeeCore: Could not donate interaction for communication notification: %@",
                  donateError);
        }];

        NSError *contentUpdateError = nil;
        UNNotificationContent *updatedContent =
            [content contentByUpdatingWithProvider:intent error:&contentUpdateError];
        if (contentUpdateError) {
          NSLog(@"NotifeeCore: Could not update notification content with communication intent: %@",
                contentUpdateError);
        } else if (updatedContent != nil) {
          content = [updatedContent mutableCopy];
        }
      }
    }

    UNNotificationRequest *request =
        [UNNotificationRequest requestWithIdentifier:notification[@"id"]
                                             content:content
                                             trigger:nil];

    dispatch_async(dispatch_get_main_queue(), ^{
      NSObject *completionLock = [NSObject new];
      __block BOOL completed = NO;
      [center addNotificationRequest:request
               withCompletionHandler:^(NSError *error) {
                 @synchronized(completionLock) {
                   if (completed) return;
                   completed = YES;
                 }
                 if (error == nil) {
                   // Each immediate request has its own completion. willPresent can
                   // arrive before or after it, including while the app is inactive.
                   dispatch_async(dispatch_get_main_queue(), ^{
                     BOOL isApplicationActive = NO;
                     if (![NotifeeCoreUtil isAppExtension]) {
                       UIApplication *application =
                           (UIApplication *)[NotifeeCoreUtil notifeeUIApplication];
                       if (application != nil) {
                         isApplicationActive =
                             application.applicationState == UIApplicationStateActive;
                       }
                     }
                     // Preserve the foreground payload and the background remote flag.
                     [[NotifeeCoreDelegateHolder instance] didReceiveNotifeeCoreEvent:@{
                       @"type" : @(NotifeeCoreEventTypeDelivered),
                       @"detail" : @{
                         @"notification" : isApplicationActive ? notification : notificationDetail,
                       }
                     }];
                   });
                 }
                 block(error);
               }];
    });
  });
}

/* Create a trigger notification .
 *
 * @param notification NSDictionary representation of
 * UNMutableNotificationContent
 * @param block notifeeMethodVoidBlock
 */
+ (void)createTriggerNotification:(NSDictionary *)notification
                      withTrigger:(NSDictionary *)trigger
                        withBlock:(notifeeMethodVoidBlock)block {
  [[NotifeeCoreUNUserNotificationCenter instance] rechainUserNotificationCenterDelegate];

  // Enqueue immediately so a later cancel or refresh cannot overtake preparation.
  dispatch_async([self rollingTimestampQueue], ^{
    UNUserNotificationCenter *center = [UNUserNotificationCenter currentNotificationCenter];
    NSError *error = nil;
    id mode = trigger[@"iosSchedulingMode"];
    BOOL timestamp = [trigger[@"type"] isEqual:@(NotifeeCoreTriggerTypeTimestamp)];
    if (mode && (!timestamp || (![mode isEqual:@"native"] && ![mode isEqual:@"rolling"]))) {
      error = [self rollingTimestampErrorWithCode:NotifeeCoreRollingErrorCodeInvalidTrigger
                                          message:@"NotifeeCore: Expected 'rolling' or 'native' "
                                                  @"for timestamp iosSchedulingMode."];
    } else if (timestamp) {
      error = [self scheduleTimestampNotification:notification trigger:trigger center:center];
    } else {
      UNNotificationTrigger *unTrigger = [NotifeeCoreUtil triggerFromDictionary:trigger];
      if (!unTrigger) {
        [self resolveBlock:block withError:nil];
        return;
      }
      UNNotificationContent *content = [self triggerNotificationContentForNotification:notification
                                                                               trigger:trigger];
      UNNotificationRequest *request =
          [UNNotificationRequest requestWithIdentifier:notification[@"id"]
                                               content:content
                                               trigger:unTrigger];
      error = [self scheduleRollingNotificationRequests:@[ request ]
                                                 center:center
                                  successfulIdentifiers:nil
                                          directRequest:nil
                                      verifyingRemovals:nil];
    }
    dispatch_async(dispatch_get_main_queue(), ^{
      if (!error) {
        NSMutableDictionary *detail = [notification mutableCopy];
        detail[@"remote"] = @NO;
        [[NotifeeCoreDelegateHolder instance] didReceiveNotifeeCoreEvent:@{
          @"type" : @(NotifeeCoreEventTypeTriggerNotificationCreated),
          @"detail" : @{@"notification" : detail}
        }];
      }
      block(error);
    });
  });
}

/**
 * Builds a UNMutableNotificationContent from a NSDictionary.
 *
 * @param notification NSDictionary representation of UNNotificationContent
 */

+ (UNMutableNotificationContent *)buildNotificationContent:(NSDictionary *)notification
                                               withTrigger:(NSDictionary *)trigger {
  NSDictionary *iosDict = notification[@"ios"];
  UNMutableNotificationContent *content = [[UNMutableNotificationContent alloc] init];

  // title
  if (notification[@"title"] != nil) {
    content.title = notification[@"title"];
  }

  // subtitle
  if (notification[@"subtitle"] != nil) {
    content.subtitle = notification[@"subtitle"];
  }

  // body
  if (notification[@"body"] != nil) {
    content.body = notification[@"body"];
  }

  NSMutableDictionary *userInfo = [[NSMutableDictionary alloc] init];

  // data
  if (notification[@"data"] != nil) {
    userInfo = [notification[@"data"] mutableCopy];
  }

  // attach a copy of the original notification payload into the data object,
  // for internal use
  userInfo[kNotifeeUserInfoNotification] = [notification mutableCopy];
  if (trigger != nil) {
    userInfo[kNotifeeUserInfoTrigger] = [trigger mutableCopy];
  }

  content.userInfo = userInfo;

  // badgeCount - nil is an acceptable value so no need to check key existence
  content.badge = iosDict[@"badgeCount"];

  // categoryId
  if (iosDict[@"categoryId"] != nil && iosDict[@"categoryId"] != [NSNull null]) {
    content.categoryIdentifier = iosDict[@"categoryId"];
  }

  // launchImageName
  if (iosDict[@"launchImageName"] != nil && iosDict[@"launchImageName"] != [NSNull null]) {
    content.launchImageName = iosDict[@"launchImageName"];
  }

  // interruptionLevel
  if (@available(iOS 15.0, *)) {
    if (iosDict[@"interruptionLevel"] != nil) {
      if ([iosDict[@"interruptionLevel"] isEqualToString:@"passive"]) {
        content.interruptionLevel = UNNotificationInterruptionLevelPassive;
      } else if ([iosDict[@"interruptionLevel"] isEqualToString:@"active"]) {
        content.interruptionLevel = UNNotificationInterruptionLevelActive;
      } else if ([iosDict[@"interruptionLevel"] isEqualToString:@"timeSensitive"]) {
        content.interruptionLevel = UNNotificationInterruptionLevelTimeSensitive;
      } else if ([iosDict[@"interruptionLevel"] isEqualToString:@"critical"]) {
        content.interruptionLevel = UNNotificationInterruptionLevelCritical;
      }
    }
  }

  // critical, criticalVolume, sound
  if (iosDict[@"critical"] != nil && iosDict[@"critical"] != [NSNull null]) {
    UNNotificationSound *notificationSound;
    BOOL criticalSound = [iosDict[@"critical"] boolValue];
    NSNumber *criticalSoundVolume = iosDict[@"criticalVolume"];
    NSString *soundName = iosDict[@"sound"] != nil ? iosDict[@"sound"] : @"default";

    if ([soundName isEqualToString:@"default"]) {
      if (criticalSound) {
        if (@available(iOS 12.0, *)) {
          if (criticalSoundVolume != nil) {
            notificationSound = [UNNotificationSound
                defaultCriticalSoundWithAudioVolume:[criticalSoundVolume floatValue]];
          } else {
            notificationSound = [UNNotificationSound defaultCriticalSound];
          }
        } else {
          notificationSound = [UNNotificationSound defaultSound];
        }
      } else {
        notificationSound = [UNNotificationSound defaultSound];
      }
    } else {
      if (criticalSound) {
        if (@available(iOS 12.0, *)) {
          if (criticalSoundVolume != nil) {
            notificationSound =
                [UNNotificationSound criticalSoundNamed:soundName
                                        withAudioVolume:[criticalSoundVolume floatValue]];
          } else {
            notificationSound = [UNNotificationSound criticalSoundNamed:soundName];
          }
        } else {
          notificationSound = [UNNotificationSound soundNamed:soundName];
        }
      } else {
        notificationSound = [UNNotificationSound soundNamed:soundName];
      }
    }
    content.sound = notificationSound;
  } else if (iosDict[@"sound"] != nil) {
    UNNotificationSound *notificationSound;
    NSString *soundName = iosDict[@"sound"];

    if ([soundName isEqualToString:@"default"]) {
      notificationSound = [UNNotificationSound defaultSound];
    } else {
      notificationSound = [UNNotificationSound soundNamed:soundName];
    }

    content.sound = notificationSound;

  }  // critical, criticalVolume, sound

  // threadId
  if (iosDict[@"threadId"] != nil) {
    content.threadIdentifier = iosDict[@"threadId"];
  }

  if (@available(iOS 13.0, *)) {
    // targetContentId
    if (iosDict[@"targetContentId"] != nil) {
      content.targetContentIdentifier = iosDict[@"targetContentId"];
    }
  }

  // Ignore downloading attachments here if remote notifications via NSE
  BOOL remote = [notification[@"remote"] boolValue];

  if (iosDict[@"attachments"] != nil && !remote) {
    content.attachments =
        [NotifeeCoreUtil notificationAttachmentsFromDictionaryArray:iosDict[@"attachments"]];
  }

  return content;
}

+ (void)getNotificationCategories:(notifeeMethodNSArrayBlock)block {
  UNUserNotificationCenter *center = [UNUserNotificationCenter currentNotificationCenter];
  [center getNotificationCategoriesWithCompletionHandler:^(
              NSSet<UNNotificationCategory *> *categories) {
    NSMutableArray<NSDictionary *> *categoriesArray = [[NSMutableArray alloc] init];

    for (UNNotificationCategory *notificationCategory in categories) {
      NSMutableDictionary *categoryDictionary = [NSMutableDictionary dictionary];

      categoryDictionary[@"id"] = notificationCategory.identifier;
      categoryDictionary[@"allowInCarPlay"] =
          @(((notificationCategory.options & UNNotificationCategoryOptionAllowInCarPlay) != 0));

      if (@available(iOS 11.0, *)) {
        categoryDictionary[@"hiddenPreviewsShowTitle"] =
            @(((notificationCategory.options &
                UNNotificationCategoryOptionHiddenPreviewsShowTitle) != 0));
        categoryDictionary[@"hiddenPreviewsShowSubtitle"] =
            @(((notificationCategory.options &
                UNNotificationCategoryOptionHiddenPreviewsShowSubtitle) != 0));
        if (notificationCategory.hiddenPreviewsBodyPlaceholder != nil) {
          categoryDictionary[@"hiddenPreviewsBodyPlaceholder"] =
              notificationCategory.hiddenPreviewsBodyPlaceholder;
        }
      } else {
        categoryDictionary[@"hiddenPreviewsShowTitle"] = @(NO);
        categoryDictionary[@"hiddenPreviewsShowSubtitle"] = @(NO);
      }

      if (@available(iOS 12.0, *)) {
        if (notificationCategory.categorySummaryFormat != nil) {
          categoryDictionary[@"summaryFormat"] = notificationCategory.categorySummaryFormat;
        }
      }

      categoryDictionary[@"allowAnnouncement"] = @(NO);

      categoryDictionary[@"actions"] =
          [NotifeeCoreUtil notificationActionsToDictionaryArray:notificationCategory.actions];
      categoryDictionary[@"intentIdentifiers"] =
          [NotifeeCoreUtil intentIdentifiersFromStringArray:notificationCategory.intentIdentifiers];

      [categoriesArray addObject:categoryDictionary];
    }

    block(nil, categoriesArray);
  }];
}

/**
 * Builds and replaces the existing notification categories on
 * UNUserNotificationCenter
 *
 * @param categories NSArray<NSDictionary *> *
 * @param block notifeeMethodVoidBlock
 */
+ (void)setNotificationCategories:(NSArray<NSDictionary *> *)categories
                        withBlock:(notifeeMethodVoidBlock)block {
  NSMutableSet *UNNotificationCategories = [[NSMutableSet alloc] init];

  for (NSDictionary *categoryDictionary in categories) {
    UNNotificationCategory *category;

    NSString *id = categoryDictionary[@"id"];
    NSString *summaryFormat = categoryDictionary[@"summaryFormat"];
    NSString *bodyPlaceHolder = categoryDictionary[@"hiddenPreviewsBodyPlaceholder"];

    NSArray<UNNotificationAction *> *actions =
        [NotifeeCoreUtil notificationActionsFromDictionaryArray:categoryDictionary[@"actions"]];
    NSArray<NSString *> *intentIdentifiers =
        [NotifeeCoreUtil intentIdentifiersFromNumberArray:categoryDictionary[@"intentIdentifiers"]];

    UNNotificationCategoryOptions options = UNNotificationCategoryOptionCustomDismissAction;

    if ([categoryDictionary[@"allowInCarPlay"] isEqual:@(YES)]) {
      options |= UNNotificationCategoryOptionAllowInCarPlay;
    }

    if (@available(iOS 11.0, *)) {
      if ([categoryDictionary[@"hiddenPreviewsShowTitle"] isEqual:@(YES)]) {
        options |= UNNotificationCategoryOptionHiddenPreviewsShowTitle;
      }

      if ([categoryDictionary[@"hiddenPreviewsShowSubtitle"] isEqual:@(YES)]) {
        options |= UNNotificationCategoryOptionHiddenPreviewsShowSubtitle;
      }
    }

    if (@available(iOS 12.0, *)) {
      category = [UNNotificationCategory categoryWithIdentifier:id
                                                        actions:actions
                                              intentIdentifiers:intentIdentifiers
                                  hiddenPreviewsBodyPlaceholder:bodyPlaceHolder
                                          categorySummaryFormat:summaryFormat
                                                        options:options];
    } else if (@available(iOS 11.0, *)) {
      category = [UNNotificationCategory categoryWithIdentifier:id
                                                        actions:actions
                                              intentIdentifiers:intentIdentifiers
                                  hiddenPreviewsBodyPlaceholder:bodyPlaceHolder
                                                        options:options];
    } else {
      category = [UNNotificationCategory categoryWithIdentifier:id
                                                        actions:actions
                                              intentIdentifiers:intentIdentifiers
                                                        options:options];
    }

    [UNNotificationCategories addObject:category];
  }

  UNUserNotificationCenter *center = [UNUserNotificationCenter currentNotificationCenter];
  [center setNotificationCategories:UNNotificationCategories];
  block(nil);
}

/**
 * Request UNAuthorizationOptions for user notifications.
 * Resolves a NSDictionary representation of UNNotificationSettings.
 *
 * @param permissions NSDictionary
 * @param block NSDictionary block
 */
+ (void)requestPermission:(NSDictionary *)permissions
                withBlock:(notifeeMethodNSDictionaryBlock)block {
  [[NotifeeCoreUNUserNotificationCenter instance] rechainUserNotificationCenterDelegate];

  UNUserNotificationCenter *center = [UNUserNotificationCenter currentNotificationCenter];

  UNAuthorizationOptions options = UNAuthorizationOptionNone;

  if ([permissions[@"alert"] isEqual:@(YES)]) {
    options |= UNAuthorizationOptionAlert;
  }

  if ([permissions[@"badge"] isEqual:@(YES)]) {
    options |= UNAuthorizationOptionBadge;
  }

  if ([permissions[@"sound"] isEqual:@(YES)]) {
    options |= UNAuthorizationOptionSound;
  }

  if ([permissions[@"inAppNotificationSettings"] isEqual:@(YES)]) {
    if (@available(iOS 12.0, *)) {
      options |= UNAuthorizationOptionProvidesAppNotificationSettings;
    }
  }

  if ([permissions[@"provisional"] isEqual:@(YES)]) {
    if (@available(iOS 12.0, *)) {
      options |= UNAuthorizationOptionProvisional;
    }
  }

  if ([permissions[@"carPlay"] isEqual:@(YES)]) {
    options |= UNAuthorizationOptionCarPlay;
  }

  if ([permissions[@"criticalAlert"] isEqual:@(YES)]) {
    if (@available(iOS 12.0, *)) {
      options |= UNAuthorizationOptionCriticalAlert;
    }
  }

  id handler = ^(BOOL granted, NSError *_Nullable error) {
    if (error != nil) {
      block(error, nil);
      return;
    }

    [self getNotificationSettings:block];
  };

  [center requestAuthorizationWithOptions:options completionHandler:handler];
}

/**
 * Retrieve UNNotificationSettings for the application.
 * Resolves a NSDictionary representation of UNNotificationSettings.
 *
 * @param block NSDictionary block
 */
+ (void)getNotificationSettings:(notifeeMethodNSDictionaryBlock)block {
  UNUserNotificationCenter *center = [UNUserNotificationCenter currentNotificationCenter];

  [center
      getNotificationSettingsWithCompletionHandler:^(UNNotificationSettings *_Nonnull settings) {
        NSMutableDictionary *settingsDictionary = [NSMutableDictionary dictionary];
        NSMutableDictionary *iosDictionary = [NSMutableDictionary dictionary];

        // authorizationStatus
        NSNumber *authorizationStatus = @-1;
        if (settings.authorizationStatus == UNAuthorizationStatusNotDetermined) {
          authorizationStatus = @-1;
        } else if (settings.authorizationStatus == UNAuthorizationStatusDenied) {
          authorizationStatus = @0;
        } else if (settings.authorizationStatus == UNAuthorizationStatusAuthorized) {
          authorizationStatus = @1;
        }

        if (@available(iOS 12.0, *)) {
          if (settings.authorizationStatus == UNAuthorizationStatusProvisional) {
            authorizationStatus = @2;
          }
        }

        NSNumber *showPreviews = @-1;
        if (@available(iOS 11.0, *)) {
          if (settings.showPreviewsSetting == UNShowPreviewsSettingNever) {
            showPreviews = @0;
          } else if (settings.showPreviewsSetting == UNShowPreviewsSettingAlways) {
            showPreviews = @1;
          } else if (settings.showPreviewsSetting == UNShowPreviewsSettingWhenAuthenticated) {
            showPreviews = @2;
          }
        }

        if (@available(iOS 13.0, *)) {
          iosDictionary[@"announcement"] =
              [NotifeeCoreUtil numberForUNNotificationSetting:settings.announcementSetting];
        } else {
          iosDictionary[@"announcement"] = @-1;
        }

        if (@available(iOS 12.0, *)) {
          iosDictionary[@"criticalAlert"] =
              [NotifeeCoreUtil numberForUNNotificationSetting:settings.criticalAlertSetting];
        } else {
          iosDictionary[@"criticalAlert"] = @-1;
        }

        if (@available(iOS 12.0, *)) {
          iosDictionary[@"inAppNotificationSettings"] =
              settings.providesAppNotificationSettings ? @1 : @0;
        } else {
          iosDictionary[@"inAppNotificationSettings"] = @-1;
        }

        iosDictionary[@"showPreviews"] = showPreviews;
        iosDictionary[@"authorizationStatus"] = authorizationStatus;
        iosDictionary[@"alert"] =
            [NotifeeCoreUtil numberForUNNotificationSetting:settings.alertSetting];
        iosDictionary[@"badge"] =
            [NotifeeCoreUtil numberForUNNotificationSetting:settings.badgeSetting];
        iosDictionary[@"sound"] =
            [NotifeeCoreUtil numberForUNNotificationSetting:settings.soundSetting];
        iosDictionary[@"carPlay"] =
            [NotifeeCoreUtil numberForUNNotificationSetting:settings.carPlaySetting];
        iosDictionary[@"lockScreen"] =
            [NotifeeCoreUtil numberForUNNotificationSetting:settings.lockScreenSetting];
        iosDictionary[@"notificationCenter"] =
            [NotifeeCoreUtil numberForUNNotificationSetting:settings.notificationCenterSetting];

        settingsDictionary[@"authorizationStatus"] = authorizationStatus;
        settingsDictionary[@"ios"] = iosDictionary;

        block(nil, settingsDictionary);
      }];
}

+ (void)getInitialNotification:(notifeeMethodNSDictionaryBlock)block {
  [[NotifeeCoreUNUserNotificationCenter instance] rechainUserNotificationCenterDelegate];

  [[NotifeeCoreUNUserNotificationCenter instance] readInitialNotification:block];
}

static NSError *NotifeeBadgeError(NSString *message) {
  return [NSError errorWithDomain:@"app.notifee.badge"
                             code:2
                         userInfo:@{NSLocalizedDescriptionKey : message}];
}

+ (void)setBadgeCount:(NSInteger)count withBlock:(notifeeMethodVoidBlock)block {
  if ([NotifeeCoreUtil isAppExtension]) {
    block(nil);
    return;
  }
  if (@available(iOS 16.0, macOS 10.13, macCatalyst 16.0, tvOS 16.0, visionOS 1.0, *)) {
    NSObject *completionLock = [NSObject new];
    __block BOOL completed = NO;
    [[UNUserNotificationCenter currentNotificationCenter] setBadgeCount:count
                                                  withCompletionHandler:^(NSError *error) {
                                                    @synchronized(completionLock) {
                                                      if (completed) return;
                                                      completed = YES;
                                                    }
                                                    block(error);
                                                  }];
    return;
  }
  UIApplication *application = (UIApplication *)[NotifeeCoreUtil notifeeUIApplication];
  if (!application) {
    block(NotifeeBadgeError(@"UIApplication unavailable for badge update."));
    return;
  }
  // On iOS 15 use -1 to clear the badge without clearing delivered notifications.
  application.applicationIconBadgeNumber = count == 0 ? -1 : count;
  block(nil);
}

+ (void)getBadgeCount:(notifeeMethodNSIntegerBlock)block {
  if ([NotifeeCoreUtil isAppExtension]) {
    block(nil, 0);
    return;
  }
  UIApplication *application = (UIApplication *)[NotifeeCoreUtil notifeeUIApplication];
  NSInteger count = application.applicationIconBadgeNumber;
  if (!application || count < -1) {
    block(NotifeeBadgeError(@"Cannot read the application badge."), 0);
    return;
  }
  block(nil, count == -1 ? 0 : count);
}

+ (void)incrementBadgeCount:(NSInteger)incrementBy withBlock:(notifeeMethodVoidBlock)block {
  [self getBadgeCount:^(NSError *error, NSInteger current) {
    if (error) {
      block(error);
    } else if (incrementBy < 0 || incrementBy > NSIntegerMax - current) {
      block(NotifeeBadgeError(@"Badge increment is out of range."));
    } else {
      [self setBadgeCount:current + incrementBy withBlock:block];
    }
  }];
}

+ (void)decrementBadgeCount:(NSInteger)decrementBy withBlock:(notifeeMethodVoidBlock)block {
  [self getBadgeCount:^(NSError *error, NSInteger current) {
    if (error) {
      block(error);
    } else if (decrementBy < 0) {
      block(NotifeeBadgeError(@"Badge decrement is out of range."));
    } else {
      [self setBadgeCount:current > decrementBy ? current - decrementBy : 0 withBlock:block];
    }
  }];
}

+ (void)setNotificationConfig:(NSDictionary *)config withBlock:(notifeeMethodVoidBlock)block {
  if (config[@"ios"] != nil && config[@"ios"][@"handleRemoteNotifications"] != nil) {
    [NotifeeCoreUNUserNotificationCenter instance].shouldHandleRemoteNotifications =
        [config[@"ios"][@"handleRemoteNotifications"] boolValue];
  }
  [[NotifeeCoreUNUserNotificationCenter instance] rechainUserNotificationCenterDelegate];
  block(nil);
}

+ (nullable instancetype)notifeeUIApplication {
  return (NotifeeCore *)[NotifeeCoreUtil notifeeUIApplication];
};

+ (void)populateNotificationContent:(UNNotificationRequest *)request
                        withContent:(UNMutableNotificationContent *)content
                 withContentHandler:(void (^)(UNNotificationContent *_Nonnull))contentHandler {
  return [[NotifeeCoreExtensionHelper instance] populateNotificationContent:request
                                                                withContent:content
                                                         withContentHandler:contentHandler];
};

@end
