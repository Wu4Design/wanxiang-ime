// BSD 3-Clause License. Copyright (c) 2026, Wanxiang IME contributors.
#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

// Manages scheme files and deployment artifacts in a shared root directory.
// Host App writes/deploys; Keyboard Extension only reads and starts sessions.
@interface WXWorkspace : NSObject

// Root defaults to App Group container when entitled, otherwise sandbox Application Support.
- (instancetype)initWithRootDirectory:(NSString *)rootDirectory distributionCodeName:(NSString *)codeName;
+ (instancetype)sharedWorkspace;

@property (nonatomic, readonly, copy) NSString *rootDirectory;
@property (nonatomic, readonly, copy) NSString *sharedDataDirectory; // <root>/Shared (yaml/dicts/lua)
@property (nonatomic, readonly, copy) NSString *userDataDirectory;   // <root>/UserData (build/userdb/model)
@property (nonatomic, readonly, copy) NSString *distributionCodeName;

- (BOOL)isWorkspaceReady;          // marker file + deploy token exist and build dir exists
- (nullable NSString *)deployToken; // changes on each successful deployment; keyboard reloads sessions

// Host App only: copy bundled rime-data into shared root atomically, then run Rime deployment.
// Never call this from a keyboard extension (memory budget / Jetsam).
- (BOOL)prepareAndDeployBundledSchemeAt:(NSString *)bundledRimeDataDir
                                  force:(BOOL)force
                                  error:(NSError * _Nullable * _Nullable)error;

// Host App only: ensure scheme files are synced without necessarily compiling.
- (BOOL)prepareSharedDataFromBundledDir:(NSString *)bundledRimeDataDir error:(NSError * _Nullable * _Nullable)error;

- (void)syncUserData;

@end

NS_ASSUME_NONNULL_END
