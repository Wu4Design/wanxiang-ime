// BSD 3-Clause License. Copyright (c) 2026, Wanxiang IME contributors.
#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

@interface WXModelDownloader : NSObject

+ (BOOL)isValidModelFileAtPath:(NSString *)path minimumBytes:(uint64_t)minBytes;
+ (NSArray<NSString *> *)defaultModelURLs;

// Downloads to a temporary file, validates the EVO grammar header magic and size,
// then atomically replaces destinationPath. Calls completion on main queue.
- (void)downloadToDirectory:(NSString *)userDataDir
                    fileName:(NSString *)fileName
                       magic:(NSString *)magic
               minimumBytes:(uint64_t)minimumBytes
                      urls:(NSArray<NSString *> *)urls
                completion:(void (^)(BOOL success, NSError * _Nullable error))completion;

- (void)cancel;

@end

NS_ASSUME_NONNULL_END
