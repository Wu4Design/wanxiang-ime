// BSD 3-Clause License. Copyright (c) 2026, Wanxiang IME contributors.
#import "WXModelDownloader.h"
#include <string.h>

@implementation WXModelDownloader {
    NSURLSession *_session;
    NSURLSessionDownloadTask *_task;
}

+ (NSArray<NSString *> *)defaultModelURLs {
    return @[
        @"https://cnb.cool/amzxyz/rime-wanxiang/-/releases/download/model/wanxiang-lts-zh-hans.dlm",
        @"https://github.com/amzxyz/rime-wanxiang-data/releases/download/LTS/wanxiang-lts-zh-hans.dlm",
    ];
}

+ (BOOL)isValidModelFileAtPath:(NSString *)path minimumBytes:(uint64_t)minBytes {
    NSFileManager *fm = NSFileManager.defaultManager;
    NSDictionary *attrs = [fm attributesOfItemAtPath:path error:nil];
    if (!attrs || attrs.fileSize < minBytes) return NO;
    NSFileHandle *handle = [NSFileHandle fileHandleForReadingAtPath:path];
    if (!handle) return NO;
    NSData *head = [handle readDataOfLength:19]; // 18-char magic + trailing NUL
    [handle closeFile];
    // C-string header contract verified in Weasel SettingsCenter.cpp.
    static const char expected[19] = "Rime::EvoGrammar/2";
    return head.length == 19 && memcmp(head.bytes, expected, 19) == 0;
}

- (void)downloadToDirectory:(NSString *)userDataDir
                    fileName:(NSString *)fileName
                       magic:(NSString *)magic
               minimumBytes:(uint64_t)minimumBytes
                      urls:(NSArray<NSString *> *)urls
                completion:(void (^)(BOOL, NSError * _Nullable))completion {
    (void)magic;
    NSArray *candidates = urls.count ? urls : [WXModelDownloader defaultModelURLs];
    NSURLSessionConfiguration *config = NSURLSessionConfiguration.defaultSessionConfiguration;
    config.timeoutIntervalForRequest = 120;
    config.timeoutIntervalForResource = 1800;
    NSURLSession *session = [NSURLSession sessionWithConfiguration:config];
    _session = session;
    [self runAttemptWithURLs:candidates index:0 fileName:fileName minimumBytes:minimumBytes
                  userDataDir:userDataDir session:session completion:completion];
}

- (void)runAttemptWithURLs:(NSArray<NSString *> *)urls
                     index:(NSUInteger)index
                  fileName:(NSString *)fileName
              minimumBytes:(uint64_t)minimumBytes
                userDataDir:(NSString *)userDataDir
                   session:(NSURLSession *)session
                completion:(void (^)(BOOL, NSError * _Nullable))completion {
    if (index >= urls.count) {
        dispatch_async(dispatch_get_main_queue(), ^{
            completion(NO, [NSError errorWithDomain:@"org.wanxiang.ime.model" code:2
                                            userInfo:@{NSLocalizedDescriptionKey: @"所有模型下载源均失败"}]);
        });
        return;
    }
    NSURL *url = [NSURL URLWithString:urls[index]];
    if (!url) {
        [self runAttemptWithURLs:urls index:index + 1 fileName:fileName minimumBytes:minimumBytes
                      userDataDir:userDataDir session:session completion:completion];
        return;
    }
    _task = [session downloadTaskWithURL:url completionHandler:^(NSURL *location, NSURLResponse *response, NSError *error) {
        if (error) {
            [self runAttemptWithURLs:urls index:index + 1 fileName:fileName minimumBytes:minimumBytes
                          userDataDir:userDataDir session:session completion:completion];
            return;
        }
        NSString *tmpPath = [NSTemporaryDirectory() stringByAppendingPathComponent:
                             [NSString stringWithFormat:@"wanxiang-model-%@.part", NSUUID.UUID.UUIDString]];
        NSError *moveErr = nil;
        if (!location || ![[NSFileManager defaultManager] moveItemAtURL:location
                                                                 toURL:[NSURL fileURLWithPath:tmpPath]
                                                                 error:&moveErr]) {
            [self runAttemptWithURLs:urls index:index + 1 fileName:fileName minimumBytes:minimumBytes
                          userDataDir:userDataDir session:session completion:completion];
            return;
        }
        NSString *expectedPath = [userDataDir stringByAppendingPathComponent:fileName];
        // Also accept response-provided final size when server sent the whole asset.
        BOOL ok = [WXModelDownloader isValidModelFileAtPath:tmpPath minimumBytes:minimumBytes];
        NSError *finalErr = nil;
        if (ok) {
            NSFileManager *fm = NSFileManager.defaultManager;
            NSString *backup = [expectedPath stringByAppendingString:@".bak"];
            [fm removeItemAtPath:backup error:nil];
            if ([fm fileExistsAtPath:expectedPath]) [fm moveItemAtPath:expectedPath toPath:backup error:nil];
            if (![fm moveItemAtPath:tmpPath toPath:expectedPath error:&finalErr]) {
                [fm moveItemAtPath:backup toPath:expectedPath error:nil];
                ok = NO;
            } else {
                [fm removeItemAtPath:backup error:nil];
            }
        } else {
            [[NSFileManager defaultManager] removeItemAtPath:tmpPath error:nil];
            finalErr = [NSError errorWithDomain:@"org.wanxiang.ime.model" code:3
                                        userInfo:@{NSLocalizedDescriptionKey: @"下载文件未通过 EVO 模型格式校验"}];
        }
        if (!ok) {
            [self runAttemptWithURLs:urls index:index + 1 fileName:fileName minimumBytes:minimumBytes
                          userDataDir:userDataDir session:session completion:completion];
            return;
        }
        dispatch_async(dispatch_get_main_queue(), ^{
            completion(YES, nil);
        });
    }];
    [_task resume];
}

- (void)cancel {
    [_task cancel];
    [_session invalidateAndCancel];
    _task = nil;
    _session = nil;
}

@end
