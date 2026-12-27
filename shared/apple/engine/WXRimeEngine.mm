// BSD 3-Clause License. Copyright (c) 2026, Wanxiang IME contributors.
#import "WXRimeEngine.h"
#include <rime_api.h>
#include <mutex>

NSString *const WXRimeEngineMessageNotification = @"WXRimeEngineMessageNotification";
NSString *const WXRimeMessageSessionIDKey = @"session_id";
NSString *const WXRimeMessageTypeKey = @"type";
NSString *const WXRimeMessageValueKey = @"value";

@implementation WXCandidateItem
@end

@implementation WXSchemaItem
@end

@implementation WXSnapshot
- (instancetype)init {
    self = [super init];
    if (self) {
        _preedit = @"";
        _candidates = @[];
    }
    return self;
}
@end

static RimeApi *WXApi(void) {
    static RimeApi *api = nullptr;
    static std::once_flag once;
    std::call_once(once, [] { api = rime_get_api(); });
    return api;
}

static NSString *WXString(const char *s) {
    return s ? [NSString stringWithUTF8String:s] ?: @"" : @"";
}

static void WXNotificationTrampoline(void *context, RimeSessionId sessionId,
                                     const char *messageType, const char *messageValue) {
    (void)context;
    NSString *type = messageType ? [NSString stringWithUTF8String:messageType] : nil;
    NSString *value = messageValue ? [NSString stringWithUTF8String:messageValue] : @"";
    NSNumber *sid = @(sessionId);
    dispatch_async(dispatch_get_main_queue(), ^{
        NSMutableDictionary *info = [@{WXRimeMessageSessionIDKey: sid} mutableCopy];
        if (type) info[WXRimeMessageTypeKey] = type;
        info[WXRimeMessageValueKey] = value ?: @"";
        [[NSNotificationCenter defaultCenter] postNotificationName:WXRimeEngineMessageNotification
                                                            object:nil
                                                          userInfo:info];
    });
}

@implementation WXRimeEngine {
    NSRecursiveLock *_lock;
    BOOL _setup;
    BOOL _initialized;
}

+ (instancetype)sharedEngine {
    static WXRimeEngine *engine;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        engine = [[WXRimeEngine alloc] init];
    });
    return engine;
}

- (instancetype)init {
    self = [super init];
    if (self) {
        _lock = [[NSRecursiveLock alloc] init];
        _setup = NO;
        _initialized = NO;
    }
    return self;
}

+ (NSRange)utf16RangeForByteStart:(int)byteStart byteEnd:(int)byteEnd inPreedit:(NSString *)preedit {
    NSData *bytes = [preedit dataUsingEncoding:NSUTF8StringEncoding];
    NSUInteger length = bytes.length;
    NSUInteger start = byteStart < 0 ? 0 : MIN((NSUInteger)byteStart, length);
    NSUInteger end = byteEnd < 0 ? 0 : MIN((NSUInteger)byteEnd, length);
    if (end < start) end = start;
    NSString *prefix = [[NSString alloc] initWithBytes:bytes.bytes length:start encoding:NSUTF8StringEncoding];
    NSString *selected = [[NSString alloc] initWithBytes:(const char *)bytes.bytes + start
                                                  length:end - start encoding:NSUTF8StringEncoding];
    if (!prefix || !selected) {
        return NSMakeRange(0, 0);
    }
    return NSMakeRange(prefix.length, selected.length);
}

+ (NSUInteger)utf16CaretForByteOffset:(int)byteOffset inPreedit:(NSString *)preedit {
    NSData *bytes = [preedit dataUsingEncoding:NSUTF8StringEncoding];
    NSUInteger offset = byteOffset < 0 ? 0 : MIN((NSUInteger)byteOffset, bytes.length);
    NSString *prefix = [[NSString alloc] initWithBytes:bytes.bytes length:offset encoding:NSUTF8StringEncoding];
    return prefix ? prefix.length : 0;
}

- (BOOL)setupWithSharedDataDir:(NSString *)sharedDataDir
                  userDataDir:(NSString *)userDataDir
                      logDir:(NSString *)logDir
         distributionCodeName:(NSString *)distributionCodeName
                    version:(NSString *)version
                      error:(NSError **)error {
    [_lock lock];
    @try {
        NSFileManager *fm = NSFileManager.defaultManager;
        for (NSString *dir in @[sharedDataDir, userDataDir, logDir]) {
            if (![fm createDirectoryAtPath:dir withIntermediateDirectories:YES attributes:nil error:error]) {
                return NO;
            }
        }
        RimeApi *api = WXApi();
        if (!api || !api->setup) {
            if (error) *error = [self errorWithMessage:@"rime_get_api() returned an incomplete API table"];
            return NO;
        }
        RIME_STRUCT(RimeTraits, traits);
        traits.shared_data_dir = sharedDataDir.fileSystemRepresentation;
        traits.user_data_dir = userDataDir.fileSystemRepresentation;
        traits.distribution_name = "Wanxiang IME";
        traits.distribution_code_name = distributionCodeName.UTF8String;
        traits.distribution_version = version.UTF8String;
        traits.app_name = "rime.wanxiang-ime.apple";
        traits.min_log_level = 1; // WARNING
        traits.log_dir = logDir.fileSystemRepresentation;
        api->setup(&traits);
        if (api->set_notification_handler) {
            api->set_notification_handler(WXNotificationTrampoline, nullptr);
        }
        _setup = YES;
        return YES;
    } @finally {
        [_lock unlock];
    }
}

- (NSError *)errorWithMessage:(NSString *)message {
    return [NSError errorWithDomain:@"org.wanxiang.ime.rime"
                              code:1
                          userInfo:@{NSLocalizedDescriptionKey: message ?: @"Rime error"}];
}

- (BOOL)isSetup {
    [_lock lock];
    BOOL value = _setup;
    [_lock unlock];
    return value;
}

- (BOOL)isInitialized {
    [_lock lock];
    BOOL value = _initialized;
    [_lock unlock];
    return value;
}

- (BOOL)initializeEngine:(NSError **)error {
    [_lock lock];
    @try {
        if (!_setup) {
            if (error) *error = [self errorWithMessage:@"setupWithSharedDataDir must run before initialize"];
            return NO;
        }
        if (_initialized) return YES;
        RimeApi *api = WXApi();
        if (!api->initialize) return NO;
        api->initialize(NULL);
        _initialized = YES;
        return YES;
    } @finally {
        [_lock unlock];
    }
}

- (BOOL)runDeploymentFullCheck:(BOOL)fullCheck error:(NSError **)error {
    [_lock lock];
    @try {
        if (!_initialized && ![self initializeEngine:error]) return NO;
        RimeApi *api = WXApi();
        // Load levers/deployer modules so installation_update and levers tasks exist.
        if (api->deployer_initialize && RIME_API_AVAILABLE(api, deployer_initialize)) {
            api->deployer_initialize(nullptr);
        }
        if (api->run_task) api->run_task("installation_update");
        if (!api->start_maintenance || !api->join_maintenance_thread) {
            if (error) *error = [self errorWithMessage:@"Deployment API unavailable"];
            return NO;
        }
        Bool started = api->start_maintenance(fullCheck ? True : False);
        if (started) api->join_maintenance_thread();
        if (RIME_API_AVAILABLE(api, deployment_has_other_failure) && api->deployment_has_other_failure()) {
            if (error) *error = [self errorWithMessage:@"Deployment reported maintenance failure"];
            return NO;
        }
        if (!started) {
            // Nothing needed maintenance; still verify installation metadata exists.
            if (api->run_task) api->run_task("installation_update");
        }
        return YES;
    } @finally {
        [_lock unlock];
    }
}

- (BOOL)runTask:(NSString *)taskName {
    [_lock lock];
    BOOL ok = NO;
    RimeApi *api = WXApi();
    if (_initialized && api->run_task) ok = api->run_task(taskName.UTF8String) == True;
    [_lock unlock];
    return ok;
}

- (void)deployConfigFile:(NSString *)fileName versionKey:(NSString *)versionKey {
    [_lock lock];
    RimeApi *api = WXApi();
    if (_initialized && api->deploy_config_file) {
        api->deploy_config_file(fileName.UTF8String, versionKey.UTF8String);
    }
    [_lock unlock];
}

- (RimeSessionId)createSession {
    [_lock lock];
    RimeApi *api = WXApi();
    RimeSessionId sid = (_initialized && api->create_session) ? api->create_session() : 0;
    [_lock unlock];
    return sid;
}

- (BOOL)destroySession:(RimeSessionId)sessionId {
    if (!sessionId) return NO;
    [_lock lock];
    RimeApi *api = WXApi();
    BOOL ok = (_initialized && api->destroy_session) ? api->destroy_session(sessionId) == True : NO;
    [_lock unlock];
    return ok;
}

- (BOOL)sessionExists:(RimeSessionId)sessionId {
    if (!sessionId) return NO;
    [_lock lock];
    RimeApi *api = WXApi();
    BOOL ok = (_initialized && api->find_session) ? api->find_session(sessionId) == True : NO;
    [_lock unlock];
    return ok;
}

- (BOOL)processKeyCode:(int)keycode mask:(int)mask session:(RimeSessionId)sessionId {
    if (!sessionId) return NO;
    [_lock lock];
    RimeApi *api = WXApi();
    BOOL ok = (_initialized && api->process_key) ? api->process_key(sessionId, keycode, mask) == True : NO;
    [_lock unlock];
    return ok;
}

- (BOOL)commitCompositionForSession:(RimeSessionId)sessionId {
    if (!sessionId) return NO;
    [_lock lock];
    RimeApi *api = WXApi();
    BOOL ok = (_initialized && api->commit_composition) ? api->commit_composition(sessionId) == True : NO;
    [_lock unlock];
    return ok;
}

- (void)clearCompositionForSession:(RimeSessionId)sessionId {
    if (!sessionId) return;
    [_lock lock];
    RimeApi *api = WXApi();
    if (_initialized && api->clear_composition) api->clear_composition(sessionId);
    [_lock unlock];
}

- (NSString *)consumeCommitForSession:(RimeSessionId)sessionId {
    if (!sessionId) return nil;
    [_lock lock];
    NSString *text = nil;
    RimeApi *api = WXApi();
    if (_initialized && api->get_commit && api->free_commit) {
        RIME_STRUCT(RimeCommit, commit);
        if (api->get_commit(sessionId, &commit)) {
            if (commit.text) text = WXString(commit.text);
            api->free_commit(&commit);
        }
    }
    [_lock unlock];
    return text;
}

- (NSString *)rawInputForSession:(RimeSessionId)sessionId {
    if (!sessionId) return nil;
    [_lock lock];
    NSString *text = nil;
    RimeApi *api = WXApi();
    if (_initialized && api->get_input) {
        const char *raw = api->get_input(sessionId);
        if (raw) text = WXString(raw);
    }
    [_lock unlock];
    return text;
}

- (WXSnapshot *)snapshotForSession:(RimeSessionId)sessionId {
    if (!sessionId) return nil;
    [_lock lock];
    WXSnapshot *snapshot = nil;
    RimeApi *api = WXApi();
    if (!_initialized || !api->get_status || !api->get_context) {
        [_lock unlock];
        return nil;
    }
    RIME_STRUCT(RimeStatus, status);
    RIME_STRUCT(RimeContext, context);
    BOOL gotStatus = api->get_status(sessionId, &status) == True;
    BOOL gotContext = api->get_context(sessionId, &context) == True;
    if (gotStatus || gotContext) {
        snapshot = [[WXSnapshot alloc] init];
        if (gotStatus) {
            snapshot.schemaId = status.schema_id ? WXString(status.schema_id) : nil;
            snapshot.schemaName = status.schema_name ? WXString(status.schema_name) : nil;
            snapshot.isAsciiMode = status.is_ascii_mode == True;
            snapshot.isComposing = status.is_composing == True;
        }
        if (gotContext) {
            NSString *preedit = context.composition.preedit ? WXString(context.composition.preedit) : @"";
            snapshot.preedit = preedit;
            snapshot.selectionRangeUTF16 = [WXRimeEngine utf16RangeForByteStart:context.composition.sel_start
                                                                        byteEnd:context.composition.sel_end
                                                                     inPreedit:preedit];
            snapshot.caretPositionUTF16 = [WXRimeEngine utf16CaretForByteOffset:context.composition.cursor_pos
                                                                      inPreedit:preedit];
            snapshot.commitPreview = context.commit_text_preview ? WXString(context.commit_text_preview) : nil;
            RimeMenu *menu = &context.menu;
            snapshot.pageNumber = menu->page_no;
            snapshot.pageSize = menu->page_size;
            snapshot.isLastPage = menu->is_last_page == True;
            snapshot.highlightedIndex = menu->highlighted_candidate_index;
            NSMutableArray<WXCandidateItem *> *items = [NSMutableArray arrayWithCapacity:menu->num_candidates];
            for (int i = 0; i < menu->num_candidates; ++i) {
                WXCandidateItem *item = [[WXCandidateItem alloc] init];
                item.index = i;
                item.text = WXString(menu->candidates[i].text);
                item.comment = menu->candidates[i].comment ? WXString(menu->candidates[i].comment) : nil;
                if (context.select_labels && context.select_labels[i]) {
                    item.label = WXString(context.select_labels[i]);
                } else if (menu->select_keys && menu->select_keys[i]) {
                    item.label = [NSString stringWithFormat:@"%c", menu->select_keys[i]];
                } else {
                    item.label = [NSString stringWithFormat:@"%d", i + 1];
                }
                [items addObject:item];
            }
            snapshot.candidates = items;
        }
    }
    if (gotContext && api->free_context) api->free_context(&context);
    if (gotStatus && api->free_status) api->free_status(&status);
    [_lock unlock];
    return snapshot;
}

- (BOOL)selectCandidateOnCurrentPage:(NSInteger)index session:(RimeSessionId)sessionId {
    if (!sessionId || index < 0) return NO;
    [_lock lock];
    RimeApi *api = WXApi();
    BOOL ok = (_initialized && api->select_candidate_on_current_page) &&
              api->select_candidate_on_current_page(sessionId, (size_t)index) == True;
    [_lock unlock];
    return ok;
}

- (BOOL)highlightCandidateOnCurrentPage:(NSInteger)index session:(RimeSessionId)sessionId {
    if (!sessionId || index < 0) return NO;
    [_lock lock];
    RimeApi *api = WXApi();
    BOOL ok = NO;
    if (_initialized && RIME_API_AVAILABLE(api, highlight_candidate_on_current_page)) {
        ok = api->highlight_candidate_on_current_page(sessionId, (size_t)index) == True;
    }
    [_lock unlock];
    return ok;
}

- (BOOL)changePageBackward:(BOOL)backward session:(RimeSessionId)sessionId {
    if (!sessionId) return NO;
    [_lock lock];
    RimeApi *api = WXApi();
    BOOL ok = NO;
    if (_initialized && RIME_API_AVAILABLE(api, change_page)) {
        ok = api->change_page(sessionId, backward ? True : False) == True;
    }
    [_lock unlock];
    return ok;
}

- (void)setOption:(NSString *)option value:(BOOL)value session:(RimeSessionId)sessionId {
    if (!sessionId) return;
    [_lock lock];
    RimeApi *api = WXApi();
    if (_initialized && api->set_option) api->set_option(sessionId, option.UTF8String, value ? True : False);
    [_lock unlock];
}

- (BOOL)getOption:(NSString *)option session:(RimeSessionId)sessionId {
    if (!sessionId) return NO;
    [_lock lock];
    RimeApi *api = WXApi();
    BOOL ok = (_initialized && api->get_option) ? api->get_option(sessionId, option.UTF8String) == True : NO;
    [_lock unlock];
    return ok;
}

- (NSString *)getStateLabelForOption:(NSString *)option state:(BOOL)state session:(RimeSessionId)sessionId {
    if (!sessionId) return nil;
    [_lock lock];
    NSString *label = nil;
    RimeApi *api = WXApi();
    if (_initialized && api->get_state_label) {
        const char *raw = api->get_state_label(sessionId, option.UTF8String, state ? True : False);
        if (raw) label = WXString(raw);
    }
    [_lock unlock];
    return label;
}

- (NSArray<WXSchemaItem *> *)schemaList {
    [_lock lock];
    NSMutableArray<WXSchemaItem *> *result = [NSMutableArray array];
    RimeApi *api = WXApi();
    if (_initialized && api->get_schema_list && api->free_schema_list) {
        RimeSchemaList list = {};
        if (api->get_schema_list(&list)) {
            for (size_t i = 0; i < list.size; ++i) {
                WXSchemaItem *item = [[WXSchemaItem alloc] init];
                item.schemaId = list.list[i].schema_id ? WXString(list.list[i].schema_id) : @"";
                item.name = list.list[i].name ? WXString(list.list[i].name) : item.schemaId;
                [result addObject:item];
            }
            api->free_schema_list(&list);
        }
    }
    [_lock unlock];
    return result;
}

- (BOOL)selectSchema:(NSString *)schemaId session:(RimeSessionId)sessionId {
    if (!schemaId.length) return NO;
    [_lock lock];
    RimeApi *api = WXApi();
    BOOL ok = (_initialized && api->select_schema) && sessionId &&
              api->select_schema(sessionId, schemaId.UTF8String) == True;
    [_lock unlock];
    return ok;
}

- (void)syncUserData {
    [_lock lock];
    RimeApi *api = WXApi();
    if (_initialized && api->sync_user_data) api->sync_user_data();
    [_lock unlock];
}

- (void)finalizeEngine {
    [_lock lock];
    RimeApi *api = WXApi();
    if (_initialized && api->finalize) {
        if (api->cleanup_all_sessions) api->cleanup_all_sessions();
        api->finalize();
        _initialized = NO;
    }
    [_lock unlock];
}

@end
