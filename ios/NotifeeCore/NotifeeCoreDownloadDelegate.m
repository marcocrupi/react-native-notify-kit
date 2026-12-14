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

#import "NotifeeCoreDownloadDelegate.h"

@interface NotifeeCoreDownloadDelegate ()
@property(readwrite, getter=isDone) BOOL done;
@end

@implementation NotifeeCoreDownloadDelegate
@synthesize error, response, done;

- (void)URLSession:(NSURLSession *)session
          dataTask:(NSURLSessionDataTask *)dataTask
    didReceiveData:(NSData *)data {
  if (error) return;
  NSError *writeError = nil;
  if (![outputHandle writeData:data error:&writeError]) {
    error = writeError;
    [dataTask cancel];
  }
}

- (void)URLSession:(NSURLSession *)session
              dataTask:(NSURLSessionDataTask *)dataTask
    didReceiveResponse:(NSURLResponse *)aResponse
     completionHandler:(void (^)(NSURLSessionResponseDisposition))completionHandler {
  response = aResponse;
  long long expectedLength = response.expectedContentLength;
  if (expectedLength > MAX_DOWNLOAD_ATTACHMENT_SIZE) {  // Cancel download task if attachment is
                                                        // more than allowed
    completionHandler(NSURLSessionResponseCancel);
    return;
  }
  completionHandler(NSURLSessionResponseAllow);
}

// Callbacks run on the session's serial delegate queue. Publish through the atomic
// accessor only after the staging file and the task result are final.
- (void)finishWithError:(NSError *)taskError {
  if (self.isDone) return;
  NSError *closeError = nil;
  [outputHandle closeAndReturnError:&closeError];
  error = error ?: taskError ?: closeError;
  self.done = YES;
}

- (void)URLSession:(NSURLSession *)session didBecomeInvalidWithError:(NSError *)anError {
  [self finishWithError:anError];
}

- (void)URLSession:(NSURLSession *)session
                    task:(NSURLSessionTask *)task
    didCompleteWithError:(NSError *)anError {
  [self finishWithError:anError];
}

- (id)initWithFilePath:(NSString *)path {
  if (self = [super init]) {
    // Only the creator of this staging file may remove it on failure.
    if (![[NSData data] writeToFile:path options:NSDataWritingWithoutOverwriting error:NULL]) {
      return nil;
    }
    outputHandle = [NSFileHandle fileHandleForWritingAtPath:path];
    if (!outputHandle) {
      [NSFileManager.defaultManager removeItemAtPath:path error:NULL];
      return nil;
    }
  }
  return self;
}
@end
