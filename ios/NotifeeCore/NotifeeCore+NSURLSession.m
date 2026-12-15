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

#import "NotifeeCore+NSURLSession.h"
#import "NotifeeCoreDownloadDelegate.h"
#import "NotifeeCoreMediaValidation.h"

static NSTimeInterval const kNotifeeAttachmentDownloadTimeoutInterval = 25.0;

@implementation NotifeeCoreNSURLSession

+ (NSURLSessionConfiguration *)attachmentDownloadSessionConfiguration {
  NSURLSessionConfiguration *config = [NSURLSessionConfiguration defaultSessionConfiguration];
  config.timeoutIntervalForRequest = kNotifeeAttachmentDownloadTimeoutInterval;
  config.timeoutIntervalForResource = kNotifeeAttachmentDownloadTimeoutInterval;
  return config;
}

+ (nullable NSString *)fileExtensionFromSuggestedFilename:(nullable NSString *)suggestedFilename {
  NSString *suggestedPathExtension = [suggestedFilename pathExtension];
  if (suggestedPathExtension.length == 0) {
    return nil;
  }

  return [NSString stringWithFormat:@".%@", suggestedPathExtension];
}

+ (NSString *)downloadItemAtURL:(NSURL *)url toFile:(NSString *)localPath error:(NSError **)error {
  NSMutableURLRequest *request = [[NSMutableURLRequest alloc] initWithURL:url];
  request.timeoutInterval = kNotifeeAttachmentDownloadTimeoutInterval;

  NotifeeCoreDownloadDelegate *delegate =
      [[NotifeeCoreDownloadDelegate alloc] initWithFilePath:localPath];

  if (!delegate) {
    if (error)
      *error = [NSError errorWithDomain:NSURLErrorDomain
                                   code:NSURLErrorCannotCreateFile
                               userInfo:nil];
    return nil;
  }

  NSURLSession *session =
      [NSURLSession sessionWithConfiguration:[self attachmentDownloadSessionConfiguration]
                                    delegate:delegate
                               delegateQueue:nil];

  NSURLSessionDataTask *task = [session dataTaskWithRequest:request];

  [task resume];

  [session finishTasksAndInvalidate];

  while (![delegate isDone]) {
    [[NSRunLoop currentRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:1.0]];
  }

  NSError *failure = delegate.error ?: NotifeeCoreHTTPError(delegate.response)
                                   ?: NotifeeCoreDownloadedFileError(localPath, delegate.response);
  if (failure) {
    [NSFileManager.defaultManager removeItemAtPath:localPath error:NULL];
    if (error) *error = failure;
    return nil;
  }

  return delegate.response.suggestedFilename;
}

@end
