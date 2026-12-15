#import <React/RCTBridgeModule.h>

@interface RCT_EXTERN_MODULE(SmokeMessaging, NSObject)
RCT_EXTERN_METHOD(next : (RCTPromiseResolveBlock)resolve rejecter : (RCTPromiseRejectBlock)reject)
RCT_EXTERN_METHOD(claim : (NSString *)identifier resolver : (RCTPromiseResolveBlock)resolve rejecter
                  : (RCTPromiseRejectBlock)reject)
RCT_EXTERN_METHOD(finish : (NSString *)identifier result : (NSString *)result)
RCT_EXTERN_METHOD(registration : (RCTPromiseResolveBlock)resolve rejecter
                  : (RCTPromiseRejectBlock)reject)
@end
