#import <Foundation/Foundation.h>

// NSURLSession follows redirects and can deliver a complete file even for an HTTP error.
static inline NSError *NotifeeCoreHTTPError(NSURLResponse *response) {
  if (![response isKindOfClass:NSHTTPURLResponse.class]) return nil;
  NSInteger status = ((NSHTTPURLResponse *)response).statusCode;
  if (status >= 200 && status < 300) return nil;
  return [NSError errorWithDomain:NSURLErrorDomain
                             code:NSURLErrorBadServerResponse
                         userInfo:@{
                           @"statusCode" : @(status)
                         }];
}

static inline NSError *NotifeeCoreDownloadedFileError(NSString *path) {
  NSDictionary *attributes =
      path.length ? [NSFileManager.defaultManager attributesOfItemAtPath:path error:NULL] : nil;
  if (![attributes.fileType isEqual:NSFileTypeRegular]) {
    return [NSError errorWithDomain:NSURLErrorDomain code:NSURLErrorFileDoesNotExist userInfo:nil];
  }
  if (attributes.fileSize == 0) {
    return [NSError errorWithDomain:NSURLErrorDomain code:NSURLErrorZeroByteResource userInfo:nil];
  }
  return nil;
}
