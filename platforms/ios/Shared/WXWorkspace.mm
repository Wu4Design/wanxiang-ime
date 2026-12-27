// BSD 3-Clause License. Copyright (c) 2026, Wanxiang IME contributors.
#import "WXWorkspace.h"
#import "WXRimeEngine.h"

static NSString *const WXDeployMarkerFile = @".wanxiang-deployed";

@implementation WXWorkspace {
    NSString *_codeName;
}

+ (instancetype)sharedWorkspace {
    static WXWorkspace *ws;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        NSString *root = [self defaultSharedRootDirectory];
        ws = [[WXWorkspace alloc] initWithRootDirectory:root distributionCodeName:@"wanxiang-ime-ios"];
    });
    return ws;
}

+ (NSString *)appGroupIdentifier {
    NSString *group = [[NSBundle mainBundle] objectForInfoDictionaryKey:@"WXAppGroupIdentifier"];
    if ([group hasPrefix:@"$("]) return nil; // unexpanded build variable during unsigned tests
    return group.length ? group : nil;
}

+ (NSString *)defaultSharedRootDirectory {
    NSString *group = [self appGroupIdentifier];
    NSFileManager *fm = NSFileManager.defaultManager;
    NSURL *groupURL = group.length ? [fm containerURLForSecurityApplicationGroupIdentifier:group] : nil;
    NSURL *baseURL = groupURL ?: [fm URLForDirectory:NSApplicationSupportDirectory
                                            inDomain:NSUserDomainMask
                                   appropriateForURL:nil
                                              create:YES
                                               error:nil];
    return [[baseURL.path stringByAppendingPathComponent:@"WanxiangRime"]
            stringByStandardizingPath];
}

- (instancetype)initWithRootDirectory:(NSString *)rootDirectory distributionCodeName:(NSString *)codeName {
    self = [super init];
    if (self) {
        _rootDirectory = rootDirectory;
        _sharedDataDirectory = [rootDirectory stringByAppendingPathComponent:@"Shared"];
        _userDataDirectory = [rootDirectory stringByAppendingPathComponent:@"UserData"];
        _codeName = codeName;
    }
    return self;
}

- (NSString *)distributionCodeName { return _codeName; }

- (NSString *)logDirectoryForProcess {
    NSString *dir = [self.rootDirectory stringByAppendingPathComponent:@"Logs"];
    return dir;
}

- (NSString *)markerPath {
    return [self.userDataDirectory stringByAppendingPathComponent:WXDeployMarkerFile];
}

- (NSString *)deployToken {
    NSString *token = [NSString stringWithContentsOfFile:[self markerPath] encoding:NSUTF8StringEncoding error:nil];
    token = [token stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    return token.length ? token : nil;
}

- (BOOL)isWorkspaceReady {
    NSFileManager *fm = NSFileManager.defaultManager;
    if (![self deployToken]) return NO;
    if (![fm fileExistsAtPath:self.sharedDataDirectory]) return NO;
    if (![fm fileExistsAtPath:self.userDataDirectory]) return NO;
    // Rime puts compiled artifacts in <user>/build (staging) or shared build; accept either.
    NSString *stagingBuild = [self.userDataDirectory stringByAppendingPathComponent:@"build"];
    return [fm fileExistsAtPath:stagingBuild];
}

- (NSUserDefaults *)groupDefaults {
    NSString *group = [[self class] appGroupIdentifier];
    NSUserDefaults *defaults = group.length ? [[NSUserDefaults alloc] initWithSuiteName:group] : nil;
    return defaults ?: NSUserDefaults.standardUserDefaults;
}

- (BOOL)prepareSharedDataFromBundledDir:(NSString *)bundledRimeDataDir error:(NSError **)error {
    NSFileManager *fm = NSFileManager.defaultManager;
    if (![fm fileExistsAtPath:[bundledRimeDataDir stringByAppendingPathComponent:@"default.yaml"]]) {
        if (error) *error = [self errorWithMessage:[NSString stringWithFormat:@"Bundled rime-data missing at %@", bundledRimeDataDir]];
        return NO;
    }
    if (![fm createDirectoryAtPath:self.rootDirectory withIntermediateDirectories:YES attributes:nil error:error]) return NO;

    NSString *stagingDir = [self.rootDirectory stringByAppendingPathComponent:
                            [NSString stringWithFormat:@"Shared.tmp-%@", NSUUID.UUID.UUIDString]];
    [fm removeItemAtPath:stagingDir error:nil];
    if (![fm copyItemAtPath:bundledRimeDataDir toPath:stagingDir error:error]) return NO;

    // Remove stale deployment marker whenever scheme resources change so keyboard doesn't use old build blindly.
    [fm removeItemAtPath:[self markerPath] error:nil];

    NSString *oldDir = [self.rootDirectory stringByAppendingPathComponent:
                        [NSString stringWithFormat:@"Shared.old-%@", NSUUID.UUID.UUIDString]];
    BOOL hadOld = [fm fileExistsAtPath:self.sharedDataDirectory];
    if (hadOld && ![fm moveItemAtPath:self.sharedDataDirectory toPath:oldDir error:error]) {
        [fm removeItemAtPath:stagingDir error:nil];
        return NO;
    }
    BOOL moved = [fm moveItemAtPath:stagingDir toPath:self.sharedDataDirectory error:error];
    if (!moved) {
        if (hadOld) [fm moveItemAtPath:oldDir toPath:self.sharedDataDirectory error:nil];
        return NO;
    }
    if (hadOld) [fm removeItemAtPath:oldDir error:nil];
    return YES;
}

- (BOOL)prepareAndDeployBundledSchemeAt:(NSString *)bundledRimeDataDir
                                  force:(BOOL)force
                                  error:(NSError **)error {
    // Keyboard extension must never compile schemas in its Jetsam-limited process.
    NSString *extension = [[NSBundle mainBundle] objectForInfoDictionaryKey:@"CFBundlePackageType"];
    NSString *extPoint = [NSBundle mainBundle].infoDictionary[@"NSExtension"][@"NSExtensionPointIdentifier"];
    if (extPoint.length || [extension isEqualToString:@"XPC!"]) {
        if (error) *error = [self errorWithMessage:@"Deployment is forbidden inside an app extension process"];
        return NO;
    }

    NSFileManager *fm = NSFileManager.defaultManager;
    [fm createDirectoryAtPath:self.userDataDirectory withIntermediateDirectories:YES attributes:nil error:nil];

    if (force || ![self isWorkspaceReady] || ![self bundledSchemeMatchesShared:bundledRimeDataDir]) {
        if (![self prepareSharedDataFromBundledDir:bundledRimeDataDir error:error]) return NO;
    }

    WXRimeEngine *engine = WXRimeEngine.sharedEngine;
    NSString *version = [NSBundle.mainBundle objectForInfoDictionaryKey:@"CFBundleShortVersionString"] ?: @"0.1.36";
    if (![engine isSetup] && ![engine setupWithSharedDataDir:self.sharedDataDirectory
                                               userDataDir:self.userDataDirectory
                                                   logDir:[self logDirectoryForProcess]
                                      distributionCodeName:self.distributionCodeName
                                                 version:version
                                                   error:error]) {
        return NO;
    }
    if (![engine initializeEngine:error]) return NO;
    if (![engine runDeploymentFullCheck:force error:error]) return NO;

    NSString *token = [NSString stringWithFormat:@"%@-%@", [[self class] shortCommitFromDir:self.sharedDataDirectory], NSUUID.UUID.UUIDString];
    if (![token writeToFile:[self markerPath] atomically:YES encoding:NSUTF8StringEncoding error:error]) return NO;
    [fm createDirectoryAtPath:self.userDataDirectory withIntermediateDirectories:YES attributes:nil error:nil];
    [[self groupDefaults] setObject:token forKey:@"wanxiang_deploy_token"];
    [[self groupDefaults] synchronize];
    return [self isWorkspaceReady];
}

- (BOOL)bundledSchemeMatchesShared:(NSString *)bundledDir {
    NSString *a = [bundledDir stringByAppendingPathComponent:@"default.yaml"];
    NSString *b = [self.sharedDataDirectory stringByAppendingPathComponent:@"default.yaml"];
    NSData *da = [NSData dataWithContentsOfFile:a];
    NSData *db = [NSData dataWithContentsOfFile:b];
    return da && db && [da isEqualToData:db];
}

+ (NSString *)shortCommitFromDir:(NSString *)dir {
    (void)dir;
    return [NSString stringWithFormat:@"%ld", (long)[[NSDate date] timeIntervalSince1970]];
}

- (NSError *)errorWithMessage:(NSString *)msg {
    return [NSError errorWithDomain:@"org.wanxiang.ime.workspace" code:1 userInfo:@{NSLocalizedDescriptionKey: msg ?: @"workspace error"}];
}

- (void)syncUserData {
    [[WXRimeEngine sharedEngine] syncUserData];
}

@end
