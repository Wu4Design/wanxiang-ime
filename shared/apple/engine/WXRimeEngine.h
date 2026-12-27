// BSD 3-Clause License. Copyright (c) 2026, Wanxiang IME contributors.
#import <Foundation/Foundation.h>
#include <rime_api.h>

NS_ASSUME_NONNULL_BEGIN

FOUNDATION_EXPORT NSString *const WXRimeEngineMessageNotification;
FOUNDATION_EXPORT NSString *const WXRimeMessageSessionIDKey;
FOUNDATION_EXPORT NSString *const WXRimeMessageTypeKey;
FOUNDATION_EXPORT NSString *const WXRimeMessageValueKey;

@interface WXCandidateItem : NSObject
@property (nonatomic, assign) NSInteger index; // zero-based index on current page
@property (nonatomic, copy) NSString *text;
@property (nonatomic, copy, nullable) NSString *comment;
@property (nonatomic, copy) NSString *label;
@end

@interface WXSchemaItem : NSObject
@property (nonatomic, copy) NSString *schemaId;
@property (nonatomic, copy) NSString *name;
@end

@interface WXSnapshot : NSObject
@property (nonatomic, copy) NSString *preedit;
@property (nonatomic, assign) NSRange selectionRangeUTF16; // selected segment in preedit
@property (nonatomic, assign) NSUInteger caretPositionUTF16; // caret position in preedit UTF-16 units
@property (nonatomic, copy, nullable) NSString *commitPreview;
@property (nonatomic, copy) NSArray<WXCandidateItem *> *candidates;
@property (nonatomic, assign) NSInteger highlightedIndex; // index on current page
@property (nonatomic, assign) NSInteger pageNumber;
@property (nonatomic, assign) NSInteger pageSize;
@property (nonatomic, assign) BOOL isLastPage;
@property (nonatomic, copy, nullable) NSString *schemaId;
@property (nonatomic, copy, nullable) NSString *schemaName;
@property (nonatomic, assign) BOOL isAsciiMode;
@property (nonatomic, assign) BOOL isComposing;
@end

// Pure Foundation wrapper around librime-evo's C API. Shared by macOS and iOS.
@interface WXRimeEngine : NSObject

+ (instancetype)sharedEngine;

// Static C strings helper for tests/verification of UTF-8 byte ranges.
+ (NSRange)utf16RangeForByteStart:(int)byteStart byteEnd:(int)byteEnd inPreedit:(NSString *)preedit;
+ (NSUInteger)utf16CaretForByteOffset:(int)byteOffset inPreedit:(NSString *)preedit;

- (BOOL)setupWithSharedDataDir:(NSString *)sharedDataDir
                  userDataDir:(NSString *)userDataDir
                      logDir:(NSString *)logDir
         distributionCodeName:(NSString *)distributionCodeName
                    version:(NSString *)version
                      error:(NSError * _Nullable * _Nullable)error;

- (BOOL)isSetup;
- (BOOL)isInitialized;
- (BOOL)initializeEngine:(NSError * _Nullable * _Nullable)error;

// Blocking deployment/maintenance; call on a background queue.
- (BOOL)runDeploymentFullCheck:(BOOL)fullCheck error:(NSError * _Nullable * _Nullable)error;
- (BOOL)runTask:(NSString *)taskName;
- (void)deployConfigFile:(NSString *)fileName versionKey:(NSString *)versionKey;

// Session lifecycle and input.
- (RimeSessionId)createSession;
- (BOOL)destroySession:(RimeSessionId)sessionId;
- (BOOL)sessionExists:(RimeSessionId)sessionId;
- (BOOL)processKeyCode:(int)keycode mask:(int)mask session:(RimeSessionId)sessionId;
- (BOOL)commitCompositionForSession:(RimeSessionId)sessionId;
- (void)clearCompositionForSession:(RimeSessionId)sessionId;
- (NSString * _Nullable)consumeCommitForSession:(RimeSessionId)sessionId;
- (NSString * _Nullable)rawInputForSession:(RimeSessionId)sessionId;

// State snapshots and candidate actions.
- (nullable WXSnapshot *)snapshotForSession:(RimeSessionId)sessionId;
- (BOOL)selectCandidateOnCurrentPage:(NSInteger)index session:(RimeSessionId)sessionId;
- (BOOL)highlightCandidateOnCurrentPage:(NSInteger)index session:(RimeSessionId)sessionId;
- (BOOL)changePageBackward:(BOOL)backward session:(RimeSessionId)sessionId;

// Options and schema switching.
- (void)setOption:(NSString *)option value:(BOOL)value session:(RimeSessionId)sessionId;
- (BOOL)getOption:(NSString *)option session:(RimeSessionId)sessionId;
- (nullable NSString *)getStateLabelForOption:(NSString *)option state:(BOOL)state session:(RimeSessionId)sessionId;
- (NSArray<WXSchemaItem *> *)schemaList;
- (BOOL)selectSchema:(NSString *)schemaId session:(RimeSessionId)sessionId;
- (void)syncUserData;
- (void)finalizeEngine;

@end

NS_ASSUME_NONNULL_END
