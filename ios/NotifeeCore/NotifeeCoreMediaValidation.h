#import <AVFoundation/AVFoundation.h>
#import <Foundation/Foundation.h>
#import <ImageIO/ImageIO.h>
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>
#include <fcntl.h>
#include <unistd.h>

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

// RFC 9110 sections 14.4 and 15.3.7. Neither downloader assembles ranges.
// Scan ASCII digits only, rejecting signs, junk and integer overflow.
static inline BOOL NotifeeCoreReadDecimal(const char **cursor, uint64_t *value) {
  const char *p = *cursor;
  uint64_t n = 0;
  while (*p >= '0' && *p <= '9') {
    unsigned digit = *p++ - '0';
    if (n > (UINT64_MAX - digit) / 10) return NO;
    n = n * 10 + digit;
  }
  if (p == *cursor) return NO;
  *cursor = p;
  *value = n;
  return YES;
}

static inline BOOL NotifeeCoreCompleteRange(NSHTTPURLResponse *http, uint64_t fileSize) {
  if ([http.MIMEType.lowercaseString isEqualToString:@"multipart/byteranges"]) return NO;
  NSString *range = [http valueForHTTPHeaderField:@"Content-Range"];
  const char *p = range.UTF8String;
  if (!p || strncasecmp(p, "bytes ", 6) != 0) return NO;
  p += 6;
  uint64_t first, last, total;
  if (!NotifeeCoreReadDecimal(&p, &first) || *p++ != '-' || !NotifeeCoreReadDecimal(&p, &last) ||
      *p++ != '/' || !NotifeeCoreReadDecimal(&p, &total) || *p || first != 0 || !total ||
      last != total - 1)
    return NO;

  NSString *length = [http valueForHTTPHeaderField:@"Content-Length"];
  if (length) {
    p = length.UTF8String;
    uint64_t declared;
    if (!p || !NotifeeCoreReadDecimal(&p, &declared) || *p || declared != total) return NO;
  }
  // With content coding the range describes encoded octets, while the file
  // can contain decoded data. Require confirmation in the same units.
  NSString *coding = [http valueForHTTPHeaderField:@"Content-Encoding"];
  if (coding.length && [coding caseInsensitiveCompare:@"identity"] != NSOrderedSame)
    return length != nil;
  return fileSize == total;
}

static inline NSError *NotifeeCoreDownloadedFileError(NSString *path, NSURLResponse *response) {
  NSDictionary *attributes =
      path.length ? [NSFileManager.defaultManager attributesOfItemAtPath:path error:NULL] : nil;
  if (![attributes.fileType isEqual:NSFileTypeRegular]) {
    return [NSError errorWithDomain:NSURLErrorDomain code:NSURLErrorFileDoesNotExist userInfo:nil];
  }
  if (attributes.fileSize == 0) {
    return [NSError errorWithDomain:NSURLErrorDomain code:NSURLErrorZeroByteResource userInfo:nil];
  }
  if ([response isKindOfClass:NSHTTPURLResponse.class] &&
      ((NSHTTPURLResponse *)response).statusCode == 206 &&
      !NotifeeCoreCompleteRange((NSHTTPURLResponse *)response, attributes.fileSize)) {
    return [NSError errorWithDomain:NSURLErrorDomain
                               code:NSURLErrorBadServerResponse
                           userInfo:@{
                             @"statusCode" : @206
                           }];
  }
  return nil;
}

// ImageIO can report a complete frame even halfway through a PNG IDAT.
// Walk only chunk headers (PNG section 5), skipping payloads and tolerating
// bytes after IEND. Bound the work on unusually fragmented images and defer
// to the decoder when this additional check is inconclusive.
static inline BOOL NotifeeCorePNGIsTruncated(NSURL *url) {
  int fd = open(url.fileSystemRepresentation, O_RDONLY);
  if (fd < 0) return NO;
  off_t size = lseek(fd, 0, SEEK_END);
  off_t offset = 8;  // signature already recognized by ImageIO
  BOOL truncated = NO;
  for (int i = 0; size >= 0 && i < 1024; ++i) {
    if (size - offset < 12) {
      truncated = YES;
      break;
    }
    uint32_t header[2];
    if (pread(fd, header, sizeof(header), offset) != sizeof(header)) break;
    uint32_t length = CFSwapInt32BigToHost(header[0]);
    if (length > size - offset - 12) {
      truncated = YES;
      break;
    }
    if (memcmp(&header[1], "IEND", 4) == 0) {
      truncated = length != 0;
      break;
    }
    offset += (off_t)length + 12;
  }
  close(fd);
  return truncated;
}

// Ask ImageIO to read the first frame from the original file, ignoring any
// embedded preview. Bound the output and avoid caching a full decoded image.
// This is a readability check, not validation of every frame or trailing byte.
static inline BOOL NotifeeCoreReadableImage(NSURL *url) {
  NSDictionary *options = @{
    (__bridge NSString *)kCGImageSourceShouldCache : @NO,
    (__bridge NSString *)kCGImageSourceCreateThumbnailFromImageAlways : @YES,
    (__bridge NSString *)kCGImageSourceThumbnailMaxPixelSize : @32
  };
  CFDictionaryRef settings = (__bridge CFDictionaryRef)options;
  CGImageSourceRef source = CGImageSourceCreateWithURL((__bridge CFURLRef)url, settings);
  if (!source) return NO;
  CFStringRef type = CGImageSourceGetType(source);
  BOOL truncated = type && CFEqual(type, (__bridge CFStringRef)UTTypePNG.identifier) &&
                   NotifeeCorePNGIsTruncated(url);
  CGImageRef frame = NULL;
  if (!truncated && CGImageSourceGetCount(source)) {
    NSDictionary *properties =
        CFBridgingRelease(CGImageSourceCopyPropertiesAtIndex(source, 0, settings));
    uint64_t width =
        [properties[(__bridge NSString *)kCGImagePropertyPixelWidth] unsignedLongLongValue];
    uint64_t height =
        [properties[(__bridge NSString *)kCGImagePropertyPixelHeight] unsignedLongLongValue];
    // Even a small thumbnail may decode a large source. Above one megapixel
    // use a lazy, uncached frame instead of forcing pixel decompression.
    if (width && height && width <= 1024 * 1024 / height)
      frame = CGImageSourceCreateThumbnailAtIndex(source, 0, settings);
    else
      frame = CGImageSourceCreateImageAtIndex(source, 0, settings);
  }
  BOOL readable = frame && CGImageSourceGetStatus(source) == kCGImageStatusComplete &&
                  CGImageSourceGetStatusAtIndex(source, 0) == kCGImageStatusComplete;
  if (frame) CGImageRelease(frame);
  CFRelease(source);
  return readable;
}

static inline BOOL NotifeeCoreReadableAttachment(NSURL *url, NSString *type) {
  UTType *resolved = [UTType typeWithIdentifier:type];
  if ([resolved conformsToType:UTTypeImage]) return NotifeeCoreReadableImage(url);
  if (![resolved conformsToType:UTTypeAudiovisualContent]) return YES;

  // AVFoundation selects a demuxer partly by filename. Do not veto a type
  // hint that overrides it, or formats the local reader does not support.
  UTType *extensionType = [UTType typeWithFilenameExtension:url.pathExtension];
  if (![resolved isEqual:extensionType]) return YES;
#if __IPHONE_OS_VERSION_MAX_ALLOWED >= 260000 || __MAC_OS_X_VERSION_MAX_ALLOWED >= 260000
  if (@available(iOS 26.0, macOS 26.0, *)) {
    if (![AVURLAsset.audiovisualContentTypes containsObject:resolved]) return YES;
  } else
#endif
  {
    if (![AVURLAsset.audiovisualTypes containsObject:type]) return YES;
  }

  // This is the promoted local file. Inspect its track table only and never
  // follow references outside the container. A readable image may have been
  // served under a misleading audiovisual filename.
  AVURLAsset *asset = [AVURLAsset
      URLAssetWithURL:url
              options:@{
                AVURLAssetReferenceRestrictionsKey : @(AVAssetReferenceRestrictionForbidAll)
              }];
  return asset.tracks.count > 0 || NotifeeCoreReadableImage(url);
}
