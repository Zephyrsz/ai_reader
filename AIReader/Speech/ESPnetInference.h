#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN
@interface ESPnetInference : NSObject
- (nullable instancetype)initWithEncoder:(NSString *)encoder decoder:(NSString *)decoder error:(NSError **)error;
- (nullable NSData *)waveForTokens:(NSArray<NSNumber *> *)tokens rate:(double)rate error:(NSError **)error;
@end
NS_ASSUME_NONNULL_END
