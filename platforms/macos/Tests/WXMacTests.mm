// BSD 3-Clause License. Copyright (c) 2026, Wanxiang IME contributors.
#import <XCTest/XCTest.h>
#import "WXRimeEngine.h"
#import "WXRimeKeyMap.h"
#import "WXModelDownloader.h"

@interface WXMacTests : XCTestCase
@end

@implementation WXMacTests

- (void)testKeyMappingModifiersAndSpecialKeys {
    XCTAssertEqual([WXRimeKeyMap modifierMaskFromFlags:NSEventModifierFlagShift], WXShiftMask);
    XCTAssertEqual([WXRimeKeyMap modifierMaskFromFlags:NSEventModifierFlagCommand], WXSuperMask);
    XCTAssertEqual(WXSuperMask, 1 << 26);
    XCTAssertEqual(WXReleaseMask, 1 << 30);
    XCTAssertEqual([WXRimeKeyMap modifierKeysymForKeyCode:56], 0xffe1); // kVK_Shift
    XCTAssertEqual([WXRimeKeyMap modifierKeysymForKeyCode:55], 0xffeb); // kVK_Command
    XCTAssertEqual([WXRimeKeyMap rimeKeysymForKeyCode:51 characters:nil charactersIgnoringModifiers:nil], 0xff08); // Backspace
    XCTAssertEqual([WXRimeKeyMap rimeKeysymForKeyCode:36 characters:@"\r" charactersIgnoringModifiers:nil], 0xff0d); // Return
    XCTAssertEqual([WXRimeKeyMap rimeKeysymForKeyCode:126 characters:nil charactersIgnoringModifiers:nil], 0xff53); // Right arrow
}

- (void)testUTF8ByteOffsetsToUTF16Ranges {
    NSString *s = @"a你b";
    // bytes: 'a'(0) + '你'(1..4) + 'b'(4..5)
    NSRange r = [WXRimeEngine utf16RangeForByteStart:1 byteEnd:4 inPreedit:s];
    XCTAssertEqual(r.location, (NSUInteger)1);
    XCTAssertEqual(r.length, (NSUInteger)1);
    NSRange after = [WXRimeEngine utf16RangeForByteStart:4 byteEnd:5 inPreedit:s];
    XCTAssertEqual(after.location, (NSUInteger)2);
    XCTAssertEqual(after.length, (NSUInteger)1);
}

- (void)testModelHeaderValidation {
    NSString *path = [NSTemporaryDirectory() stringByAppendingPathComponent:@"test-model.dlm"];
    NSMutableData *valid = [NSMutableData dataWithBytes:"Rime::EvoGrammar/2\0padding" length:25];
    [valid appendData:[NSMutableData dataWithLength:20 * 1024 * 1024]];
    [valid writeToFile:path atomically:YES];
    XCTAssertTrue([WXModelDownloader isValidModelFileAtPath:path minimumBytes:1024]);
    NSData *bad = [@"not a model file................................................................................" dataUsingEncoding:NSUTF8StringEncoding];
    NSMutableData *badBuf = [bad mutableCopy];
    [badBuf appendData:[NSMutableData dataWithLength:20 * 1024 * 1024]];
    [badBuf writeToFile:path atomically:YES];
    XCTAssertFalse([WXModelDownloader isValidModelFileAtPath:path minimumBytes:1024]);
    [[NSFileManager defaultManager] removeItemAtPath:path error:nil];
}

- (void)testEngineDeployAndTypingSmoke {
    NSString *shared = [[NSBundle bundleForClass:self.class] resourceURL].path;
    shared = [shared stringByAppendingPathComponent:@"rime-data"];
    if (![[NSFileManager defaultManager] fileExistsAtPath:[shared stringByAppendingPathComponent:@"default.yaml"]]) {
        NSString *env = NSProcessInfo.processInfo.environment[@"WANXIANG_TEST_SCHEME_DIR"];
        if (env.length) shared = env;
    }
    if (![[NSFileManager defaultManager] fileExistsAtPath:[shared stringByAppendingPathComponent:@"default.yaml"]]) {
        XCTSkip(@"rime-data resources not staged");
        return;
    }
    NSString *root = [NSTemporaryDirectory() stringByAppendingPathComponent:[@"wx-rime-test-" stringByAppendingString:NSUUID.UUID.UUIDString]];
    NSString *user = [root stringByAppendingPathComponent:@"user"];
    NSString *log = [root stringByAppendingPathComponent:@"log"];
    NSError *err = nil;
    WXRimeEngine *engine = WXRimeEngine.sharedEngine;
    XCTAssertTrue([engine setupWithSharedDataDir:shared userDataDir:user logDir:log distributionCodeName:@"wanxiang-ime-macos-test" version:@"0.0.1" error:&err], @"%@", err);
    XCTAssertTrue([engine initializeEngine:&err], @"%@", err);
    XCTAssertTrue([engine runDeploymentFullCheck:NO error:&err], @"%@", err);

    RimeSessionId sid = [engine createSession];
    XCTAssertTrue(sid != 0);
    const char *seq = [@"nihao" UTF8String];
    for (int i = 0; seq[i]; ++i) {
        [engine processKeyCode:(int)(unsigned char)seq[i] mask:0 session:sid];
    }
    WXSnapshot *snap = [engine snapshotForSession:sid];
    XCTAssertNotNil(snap);
    XCTAssertTrue(snap.candidates.count > 0 || snap.preedit.length > 0, @"Expected candidates or preedit for nihao");
    if (snap.candidates.count > 0) {
        [engine selectCandidateOnCurrentPage:0 session:sid];
        NSString *commit = [engine consumeCommitForSession:sid];
        XCTAssertTrue(commit.length > 0);
    }
    [engine destroySession:sid];
    [engine finalizeEngine];
    [[NSFileManager defaultManager] removeItemAtPath:root error:nil];
}

@end
