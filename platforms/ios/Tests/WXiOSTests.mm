// BSD 3-Clause License. Copyright (c) 2026, Wanxiang IME contributors.
#import <XCTest/XCTest.h>
#import "WXRimeEngine.h"
#import "WXWorkspace.h"
#import "WXModelDownloader.h"

@interface WXiOSTests : XCTestCase
@end

@implementation WXiOSTests

- (void)testUTF8ByteOffsets {
    NSRange r = [WXRimeEngine utf16RangeForByteStart:1 byteEnd:4 inPreedit:@"a你b"];
    XCTAssertEqual(r.location, (NSUInteger)1);
    XCTAssertEqual(r.length, (NSUInteger)1);
}

- (void)testModelMagicHeader {
    NSString *path = [NSTemporaryDirectory() stringByAppendingPathComponent:@"ios-model-test.dlm"];
    NSMutableData *d = [NSMutableData dataWithBytes:"Rime::EvoGrammar/2\0payload" length:26];
    [d appendData:[NSMutableData dataWithLength:1024 * 1024]];
    [d writeToFile:path atomically:YES];
    XCTAssertTrue([WXModelDownloader isValidModelFileAtPath:path minimumBytes:1024]);
    [[NSFileManager defaultManager] removeItemAtPath:path error:nil];
}

- (void)testDeployAndTypingOnSimulator {
    NSString *bundled = [[NSBundle bundleForClass:self.class] resourceURL].path;
    bundled = [bundled stringByAppendingPathComponent:@"rime-data"];
    if (![[NSFileManager defaultManager] fileExistsAtPath:[bundled stringByAppendingPathComponent:@"default.yaml"]]) {
        XCTFail(@"Staged rime-data missing from test bundle resources");
        return;
    }
    NSString *root = [NSTemporaryDirectory() stringByAppendingPathComponent:[@"wx-ios-test-" stringByAppendingString:NSUUID.UUID.UUIDString]];
    WXWorkspace *ws = [[WXWorkspace alloc] initWithRootDirectory:root distributionCodeName:@"wanxiang-ime-ios-test"];
    XCTAssertFalse(ws.isWorkspaceReady);

    NSError *err = nil;
    BOOL ok = [ws prepareAndDeployBundledSchemeAt:bundled force:NO error:&err];
    XCTAssertTrue(ok, @"Deployment failed: %@", err);
    XCTAssertTrue(ws.isWorkspaceReady);
    XCTAssertTrue(ws.deployToken.length > 0);

    WXRimeEngine *engine = WXRimeEngine.sharedEngine;
    XCTAssertTrue(engine.isInitialized);
    RimeSessionId sid = [engine createSession];
    XCTAssertTrue(sid != 0);

    const char *seq = [@"nihao" UTF8String];
    for (int i = 0; seq[i]; ++i) [engine processKeyCode:(int)(unsigned char)seq[i] mask:0 session:sid];

    WXSnapshot *snap = [engine snapshotForSession:sid];
    XCTAssertNotNil(snap);
    XCTAssertTrue(snap.candidates.count > 0 || snap.preedit.length > 0);

    if (snap.candidates.count > 0) {
        [engine selectCandidateOnCurrentPage:0 session:sid];
        NSString *commit = [engine consumeCommitForSession:sid];
        XCTAssertTrue(commit.length > 0);
    }

    // ASCII option toggle works without deployment and with JIT disabled.
    [engine setOption:@"ascii_mode" value:YES session:sid];
    XCTAssertTrue([engine getOption:@"ascii_mode" session:sid]);

    [engine destroySession:sid];
    [engine finalizeEngine];
    [[NSFileManager defaultManager] removeItemAtPath:root error:nil];
}

@end
