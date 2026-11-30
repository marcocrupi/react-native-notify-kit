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

#import "NotifeeCore.h"
#import "NotifeeCoreUtil.h"

#include <stdio.h>
#include <stdlib.h>

@interface NotifeeCore (TimestampTriggerHarness)
+ (UNCalendarNotificationTrigger *)rollingOneShotTriggerForOccurrenceMs:(NSNumber *)occurrenceMs;
@end

static NSUInteger checks;
static NSUInteger failures;

static void Check(BOOL condition, NSString *label, NSString *detail) {
  checks++;
  if (!condition) {
    failures++;
  }
  printf("%s %s (%s)\n", condition ? "PASS" : "FAIL", label.UTF8String, detail.UTF8String);
}

static void Require(BOOL condition, NSString *detail) {
  if (!condition) {
    fprintf(stderr, "SETUP %s\n", detail.UTF8String);
    exit(2);
  }
}

static NSTimeZone *TimeZone(NSString *name) {
  NSTimeZone *zone = [NSTimeZone timeZoneWithName:name];
  Require(zone != nil, [@"unknown zone " stringByAppendingString:name]);
  return zone;
}

static void CheckEnvironment(NSString *zone, NSString *calendar) {
  NSCalendar *current = NSCalendar.currentCalendar;
  NSString *actualZone = current.timeZone.name;
  NSString *actualCalendar = current.calendarIdentifier;
  NSString *detail = [NSString stringWithFormat:@"current zone=%@ calendar=%@, expected %@/%@",
                                                actualZone, actualCalendar, zone, calendar];
  Require([actualZone isEqualToString:zone] && [actualCalendar isEqualToString:calendar], detail);
  printf("ENV %s\n", detail.UTF8String);
}

static NSDate *WholeSecond(NSNumber *timestamp) {
  return [NSDate dateWithTimeIntervalSince1970:timestamp.longLongValue / 1000];
}

static NSDictionary *TimestampPayload(NSNumber *timestamp, NotifeeCoreRepeatFrequency frequency) {
  return @{
    @"type" : @(NotifeeCoreTriggerTypeTimestamp),
    @"timestamp" : timestamp,
    @"repeatFrequency" : @(frequency),
  };
}

static UNCalendarNotificationTrigger *CalendarTrigger(NSDictionary *payload) {
  UNNotificationTrigger *trigger = [NotifeeCoreUtil triggerFromDictionary:payload];
  return [trigger isKindOfClass:UNCalendarNotificationTrigger.class]
             ? (UNCalendarNotificationTrigger *)trigger
             : nil;
}

static UNCalendarNotificationTrigger *OneOff(NSNumber *timestamp) {
  return CalendarTrigger(TimestampPayload(timestamp, NotifeeCoreRepeatFrequencyNone));
}

static void CheckDate(UNCalendarNotificationTrigger *trigger, NSDate *expected, NSString *label) {
  NSDate *actual = trigger.nextTriggerDate;
  Check([actual isEqualToDate:expected], label,
        [NSString stringWithFormat:@"expected=%@ actual=%@", expected, actual]);
}

static void CheckOneOff(UNCalendarNotificationTrigger *trigger, NSNumber *timestamp,
                        NSString *label) {
  CheckDate(trigger, WholeSecond(timestamp), [label stringByAppendingString:@" instant"]);
  NSDateComponents *components = trigger.dateComponents;
  NSCalendar *calendar = components.calendar;
  NSTimeZone *gmt = [NSTimeZone timeZoneForSecondsFromGMT:0];
  Check(trigger != nil && !trigger.repeats &&
            [calendar.calendarIdentifier isEqualToString:NSCalendarIdentifierGregorian] &&
            [calendar.timeZone isEqualToTimeZone:gmt] &&
            [components.timeZone isEqualToTimeZone:gmt],
        [label stringByAppendingString:@" fixed components"],
        [NSString stringWithFormat:@"calendar=%@ calendar zone=%@ component zone=%@ repeat=%d",
                                   calendar.calendarIdentifier, calendar.timeZone.name,
                                   components.timeZone.name, trigger.repeats]);
}

static void WriteArchive(NSString *path) {
  NSNumber *timestamp = @(((long long)NSDate.date.timeIntervalSince1970 + 21 * 86400) * 1000 + 789);
  UNCalendarNotificationTrigger *trigger = OneOff(timestamp);
  CheckOneOff(trigger, timestamp, @"fresh one-off with fractional milliseconds");

  UNMutableNotificationContent *content = [UNMutableNotificationContent new];
  content.userInfo = @{@"expectedTimestamp" : timestamp};
  UNNotificationRequest *request = [UNNotificationRequest requestWithIdentifier:@"absolute-time"
                                                                        content:content
                                                                        trigger:trigger];
  NSError *error = nil;
  NSData *data = [NSKeyedArchiver archivedDataWithRootObject:request
                                       requiringSecureCoding:YES
                                                       error:&error];
  Require(data != nil, [NSString stringWithFormat:@"could not archive request: %@", error]);
  BOOL written = [data writeToFile:path options:NSDataWritingAtomic error:&error];
  Require(written, [NSString stringWithFormat:@"could not write archive: %@", error]);
}

static UNNotificationRequest *ReadArchive(NSString *path) {
  NSError *error = nil;
  NSData *data = [NSData dataWithContentsOfFile:path options:0 error:&error];
  Require(data != nil, [NSString stringWithFormat:@"could not read archive: %@", error]);
  UNNotificationRequest *request =
      [NSKeyedUnarchiver unarchivedObjectOfClass:UNNotificationRequest.class
                                        fromData:data
                                           error:&error];
  NSNumber *timestamp = request.content.userInfo[@"expectedTimestamp"];
  Require([request.identifier isEqualToString:@"absolute-time"] &&
              [timestamp isKindOfClass:NSNumber.class] &&
              [WholeSecond(timestamp) timeIntervalSinceNow] > 0,
          [NSString stringWithFormat:@"could not recover future fixture from archive: %@", error]);
  return request;
}

static void CheckArchivedRequest(UNNotificationRequest *request, NSString *label) {
  UNNotificationTrigger *trigger = request.trigger;
  CheckOneOff([trigger isKindOfClass:UNCalendarNotificationTrigger.class]
                  ? (UNCalendarNotificationTrigger *)trigger
                  : nil,
              request.content.userInfo[@"expectedTimestamp"], label);
}

static void CheckRepeatedTravel(UNNotificationRequest *request) {
  NSArray<NSString *> *route =
      @[ @"Asia/Beirut", @"America/New_York", @"Asia/Tokyo", @"Asia/Dubai", @"Asia/Damascus" ];
  NSNumber *timestamp = request.content.userInfo[@"expectedTimestamp"];
  UNCalendarNotificationTrigger *live = OneOff(timestamp);
  NSDate *date = WholeSecond(timestamp);
  NSInteger previousOffset = [NSCalendar.currentCalendar.timeZone secondsFromGMTForDate:date];
  BOOL wentEast = NO;
  BOOL wentWest = NO;
  for (NSString *name in route) {
    NSTimeZone *zone = TimeZone(name);
    NSTimeZone.defaultTimeZone = zone;
    CheckEnvironment(name, NSCalendarIdentifierGregorian);
    NSInteger offset = [zone secondsFromGMTForDate:date];
    wentEast |= offset > previousOffset;
    wentWest |= offset < previousOffset;
    previousOffset = offset;
    CheckOneOff(live, timestamp, @"armed before repeated travel");
    CheckArchivedRequest(request, @"decoded before repeated travel");
    CheckOneOff(OneOff(timestamp), timestamp, @"armed after travel");
  }
  Require(wentEast && wentWest, @"travel route must change the UTC offset in both directions");
}

static void CheckDST(NSString *zoneName, NSString *beforeOffsetZoneName) {
  NSTimeZone *zone = TimeZone(zoneName);
  NSCalendar *local = [[NSCalendar alloc] initWithCalendarIdentifier:NSCalendarIdentifierGregorian];
  local.timeZone = zone;
  NSDate *cursor = [NSDate dateWithTimeIntervalSinceNow:2 * 86400];
  NSDate *fold = nil;
  NSDate *gap = nil;
  NSInteger foldWidth = 0;
  NSInteger gapWidth = 0;
  for (NSUInteger i = 0; i < 4 && (fold == nil || gap == nil); i++) {
    NSDate *transition = [zone nextDaylightSavingTimeTransitionAfterDate:cursor];
    Require(transition != nil, [@"no future DST transition for " stringByAppendingString:zoneName]);
    NSInteger before = [zone secondsFromGMTForDate:[transition dateByAddingTimeInterval:-1]];
    NSInteger after = [zone secondsFromGMTForDate:transition];
    if (after < before && fold == nil) {
      fold = transition;
      foldWidth = before - after;
    }
    if (after > before && gap == nil) {
      gap = transition;
      gapWidth = after - before;
    }
    cursor = [transition dateByAddingTimeInterval:1];
  }
  Require(fold != nil && gap != nil, @"expected both a fold and a gap");
  NSDate *first = [fold dateByAddingTimeInterval:-foldWidth / 2];
  NSDate *second = [fold dateByAddingTimeInterval:foldWidth / 2];
  NSCalendarUnit fields = NSCalendarUnitYear | NSCalendarUnitMonth | NSCalendarUnitDay |
                          NSCalendarUnitHour | NSCalendarUnitMinute | NSCalendarUnitSecond;
  Require([[local components:fields fromDate:first] isEqual:[local components:fields
                                                                     fromDate:second]],
          @"fall-back fixture must have identical local components");
  Require([second timeIntervalSinceDate:first] == foldWidth && first.timeIntervalSinceNow > 0,
          @"both fall-back occurrences must be distinct and in the future");

  NSNumber *firstMs = @((long long)first.timeIntervalSince1970 * 1000);
  NSNumber *secondMs = @((long long)second.timeIntervalSince1970 * 1000);
  CheckOneOff(OneOff(firstMs), firstMs, @"fall-back first occurrence");
  CheckOneOff(OneOff(secondMs), secondMs, @"fall-back second occurrence");

  NSDate *beforeGap = [gap dateByAddingTimeInterval:-gapWidth / 2];
  NSDate *afterGap = [gap dateByAddingTimeInterval:gapWidth / 2];
  NSNumber *beforeMs = @((long long)beforeGap.timeIntervalSince1970 * 1000);
  NSNumber *afterMs = @((long long)afterGap.timeIntervalSince1970 * 1000);
  CheckOneOff(OneOff(beforeMs), beforeMs, @"spring-forward before gap");
  CheckOneOff(OneOff(afterMs), afterMs, @"spring-forward after gap");

  // At afterGap the source zone still has the pre-transition offset. Its wall time
  // lies inside the destination's skipped interval.
  NSTimeZone *sourceZone = TimeZone(beforeOffsetZoneName);
  Require([sourceZone secondsFromGMTForDate:afterGap] == [zone secondsFromGMTForDate:beforeGap],
          @"source local time must fall in the destination gap");
  NSTimeZone.defaultTimeZone = sourceZone;
  CheckEnvironment(beforeOffsetZoneName, NSCalendarIdentifierGregorian);
  UNCalendarNotificationTrigger *fromGapWallTime = OneOff(afterMs);
  NSTimeZone.defaultTimeZone = zone;
  CheckEnvironment(zoneName, NSCalendarIdentifierGregorian);
  CheckOneOff(fromGapWallTime, afterMs, @"travel into spring-forward gap");
}

static void CheckRepeatingAnchors(void) {
  NSNumber *timestamp = @(((long long)NSDate.date.timeIntervalSince1970 + 6 * 3600) * 1000);
  NSDictionary *dailyPayload = TimestampPayload(timestamp, NotifeeCoreRepeatFrequencyDaily);
  Check([NotifeeCoreUtil isRollingTimestampTrigger:dailyPayload] &&
            ![NotifeeCoreUtil
                isRollingTimestampTrigger:TimestampPayload(timestamp,
                                                           NotifeeCoreRepeatFrequencyNone)],
        @"routing", @"DAILY uses rolling, NONE uses one-off");
  UNCalendarNotificationTrigger *daily = CalendarTrigger(dailyPayload);
  UNCalendarNotificationTrigger *rolling =
      [NotifeeCore rollingOneShotTriggerForOccurrenceMs:timestamp];
  Check(daily != nil && daily.repeats && daily.dateComponents.timeZone == nil &&
            daily.dateComponents.calendar == nil &&
            daily.dateComponents.day == NSDateComponentUndefined,
        @"legacy DAILY shape", @"floating daily time with repeats enabled");
  Check(rolling != nil && !rolling.repeats && rolling.dateComponents.timeZone == nil &&
            rolling.dateComponents.calendar == nil &&
            rolling.dateComponents.day != NSDateComponentUndefined,
        @"rolling one-shot shape", @"floating occurrence with repeats disabled");
  NSDate *initial = WholeSecond(timestamp);
  CheckDate(daily, initial, @"legacy DAILY in Tokyo");
  CheckDate(rolling, initial, @"rolling one-shot in Tokyo");

  NSTimeZone.defaultTimeZone = TimeZone(@"Asia/Dubai");
  CheckEnvironment(@"Asia/Dubai", NSCalendarIdentifierGregorian);
  NSDate *shifted = [initial dateByAddingTimeInterval:5 * 3600];
  CheckDate(daily, shifted, @"legacy DAILY follows Dubai wall time");
  CheckDate(rolling, shifted, @"rolling one-shot follows Dubai wall time");
}

int main(int argc, const char *argv[]) {
  @autoreleasepool {
    Require(argc >= 6, @"expected -AppleLocale LOCALE MODE ZONE CALENDAR [ARG]");
    NSString *mode = @(argv[3]);
    NSString *zone = @(argv[4]);
    NSString *calendar = @(argv[5]);
    CheckEnvironment(zone, calendar);
    if ([mode isEqualToString:@"anchors"]) {
      CheckRepeatingAnchors();
    } else {
      Require(argc == 7, @"expected archive path or DST source zone");
      NSString *argument = @(argv[6]);
      if ([mode isEqualToString:@"write"]) {
        WriteArchive(argument);
      } else if ([mode isEqualToString:@"read"]) {
        CheckArchivedRequest(ReadArchive(argument), @"decoded one-off in fresh process");
      } else if ([mode isEqualToString:@"travel"]) {
        CheckRepeatedTravel(ReadArchive(argument));
      } else if ([mode isEqualToString:@"dst"]) {
        CheckDST(zone, argument);
      } else {
        Require(NO, [@"unknown mode " stringByAppendingString:mode]);
      }
    }
    printf("RESULT %lu checks, %lu failures\n", (unsigned long)checks, (unsigned long)failures);
    return failures == 0 ? 0 : 1;
  }
}
