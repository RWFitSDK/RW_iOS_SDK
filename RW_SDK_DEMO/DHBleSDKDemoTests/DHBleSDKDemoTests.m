//
//  DHBleSDKDemoTests.m
//  DHBleSDKDemoTests
//
//  Created by DHS on 2022/6/23.
//

#import <XCTest/XCTest.h>
#import <DHBleSDK/DHBleSDK.h>
#import "../DHBleSDKDemo/Utils/DHProgressHUD.h"
#import "../DHBleSDKDemo/Controllers/RWActigraphyController.h"
#import "../DHBleSDKDemo/Controllers/RWHealthHomeController.h"
#import "../DHBleSDKDemo/Managers/DHBluetoothManager.h"
#import "../DHBleSDKDemo/Controllers/NewHomeController.h"
#import "../DHBleSDKDemo/Controllers/RingRecording/RWRecordingDownload.h"
#import "../DHBleSDKDemo/Controllers/RingRecording/RWRawRecordingPlayer.h"
#import "../DHBleSDKDemo/Controllers/RingRecording/RecordingViewController.h"

// In-memory peripheral; files and CRC calculations use the production coordinator.
static NSString *recordTestDir;
static BOOL recordExists, recordDeleteFails, recordHold;
static int recordTransfers, recordDeletes, recordCancels, recordHeads;
static UInt32 recordRequestedOffset, recordFileID;
static BOOL secondRecording;
static void (^recordHeld)(int,id);
static BOOL interruptAfterPrefix;
static XCTestExpectation *recordCancelled;
static void (^recordLateChunk)(NSDictionary *);
@interface RWRecordingTestPeer : DHBleCommand
@end
@implementation RWRecordingTestPeer
+ (id)recordingPeer { return self; }
+ (void)downloadAllRecordFiles:(NSURL *)dir progress:(DHRecordProgress)p fileReady:(DHRecordFileReady)r finished:(DHRecordFinished)f {
    [super downloadAllRecordFiles:dir progress:p fileReady:r finished:^(DHRecordDownloadStatus s,int c,NSDictionary *head){
        f(s,c,head);
        if (s==DHRecordDownloadCancelled) [recordCancelled fulfill];
    }];
}
+ (void)recordHead:(void(^)(int,id))f {
    recordHeads++;
    if (recordHold) { recordHeld=f; return; }
    f(0,recordExists ? @{@"fileCount":@(secondRecording ? 2 : 1),@"fileCrc16":@0xbb3d,@"firstFile":@{@"fileId":@(recordFileID),@"fileSize":@9,@"timestamp":@1234,@"duration":@1}} : @{@"fileCount":@0});
}
+ (void)recordStream:(UInt32)i offset:(UInt32)o chunk:(void(^)(NSDictionary *))chunk block:(void(^)(int,id))f {
    recordTransfers++; recordRequestedOffset=o;
    NSData *all=[@"123456789" dataUsingEncoding:NSUTF8StringEncoding];
    if (interruptAfterPrefix) {
        recordLateChunk=chunk; recordHeld=f;
        chunk(@{@"fileId":@(i),@"fileSize":@9,@"chunkOffset":@0,@"chunkData":[all subdataWithRange:NSMakeRange(0,4)]});
        return;
    }
    chunk(@{@"fileId":@(i),@"fileSize":@9,@"chunkOffset":@(o),@"chunkData":[all subdataWithRange:NSMakeRange(o,9-o)]}); f(0,@9);
}
+ (void)cancelRecordStream { recordCancels++; }
+ (dispatch_block_t)enqueueRecordDelete:(UInt64)i block:(void(^)(int,id))f {
    recordDeletes++;
    if (i!=recordFileID || recordDeleteFails) f(-1,nil);
    else { recordExists=secondRecording; secondRecording=NO; recordFileID++; f(0,@0); }
    return nil;
}
@end
@interface RWRecordingTestDownload : RWRecordingDownload
@end
@implementation RWRecordingTestDownload
+ (NSString *)directory { return recordTestDir; }
+ (Class)peer { return RWRecordingTestPeer.class; }
@end
@interface RWRecordingLifecyclePage : RecordingViewController
@property NSUInteger refreshCount;
@end
@implementation RWRecordingLifecyclePage
- (void)refresh { self.refreshCount++; [[self valueForKey:@"batch"] refresh]; }
@end
@interface RWRecordingDemoTests : XCTestCase
@property RWRecordingTestDownload *batch;
@end
@implementation RWRecordingDemoTests
- (void)setUp {
    recordTestDir=[NSTemporaryDirectory() stringByAppendingPathComponent:NSUUID.UUID.UUIDString];
    [NSFileManager.defaultManager createDirectoryAtPath:recordTestDir withIntermediateDirectories:YES attributes:nil error:nil];
    recordExists=YES; recordDeleteFails=recordHold=interruptAfterPrefix=NO; recordDeletes=recordTransfers=recordCancels=0;
    recordRequestedOffset=UINT32_MAX; recordFileID=42; secondRecording=NO; self.batch=[RWRecordingTestDownload new]; [self.batch refresh];
}
- (void)tearDown {
    [self.batch cancel]; recordHeld=nil; recordLateChunk=nil;
    [NSFileManager.defaultManager removeItemAtPath:recordTestDir error:nil];
    [NSUserDefaults.standardUserDefaults removeObjectForKey:@"42_9_bb3d.bin"];
}
- (NSString *)file:(NSString *)ext { return [recordTestDir stringByAppendingPathComponent:[@"42_9_bb3d" stringByAppendingPathExtension:ext]]; }
- (void)runDownload {
    XCTestExpectation *e=[self expectationWithDescription:@"batch finished"];
    __weak RWRecordingDownload *batch=self.batch;
    self.batch.changed=^{ if (!batch.busy) [e fulfill]; };
    [self.batch start]; [self waitForExpectationsWithTimeout:4 handler:nil]; self.batch.changed=nil;
}
- (void)testManualStartResumeAndRetryOnlyDeletion {
    XCTAssertEqual(recordTransfers,0);
    [@"1234" writeToFile:[self file:@"part"] atomically:YES encoding:NSUTF8StringEncoding error:nil];
    recordDeleteFails=YES; [self runDownload];
    XCTAssertEqual(recordRequestedOffset,4u);
    XCTAssertEqualObjects([NSString stringWithContentsOfFile:[self file:@"bin"] encoding:NSUTF8StringEncoding error:nil],@"123456789");
    XCTAssertFalse([NSFileManager.defaultManager fileExistsAtPath:[self file:@"part"]]);
    recordDeleteFails=NO; [self runDownload];
    XCTAssertEqual(recordTransfers,1); XCTAssertEqual(recordDeletes,2); XCTAssertEqual(self.batch.remaining,0);
}
- (void)testBadCompletedPartRestartsButBadCacheNeverDeletesDeviceFile {
    [@"bad bytes" writeToFile:[self file:@"bin"] atomically:YES encoding:NSUTF8StringEncoding error:nil];
    [self runDownload]; XCTAssertEqual(recordDeletes,0); XCTAssertEqual(recordTransfers,0);
    [NSFileManager.defaultManager moveItemAtPath:[self file:@"bin"] toPath:[self file:@"part"] error:nil];
    [self runDownload]; XCTAssertEqual(recordTransfers,1); XCTAssertEqual(recordRequestedOffset,0u); XCTAssertEqual(recordDeletes,1);
}
- (void)testConflictingCountRetriesOnlyOnceAndCancelledQueryDoesNothing {
    recordHold=YES; [self.batch refresh]; [self.batch countPushed:2];
    NSDictionary *old=@{@"fileCount":@0}; recordHeld(0,old); recordHeld(0,old);
    XCTAssertTrue(self.batch.needsRefresh); XCTAssertFalse(self.batch.busy); XCTAssertNil(self.batch.head);
    [self.batch refresh]; [self.batch cancel]; recordHeld(0,old); XCTAssertEqual(self.batch.remaining,-1);
    recordHold=NO; [self.batch refresh]; XCTAssertFalse(self.batch.needsRefresh); XCTAssertEqual(self.batch.remaining,1);
}
- (void)testBatchMovesToNextFileAndReportsBothLocalURLsBeforeDeleting {
    secondRecording=YES;
    XCTestExpectation *done=[self expectationWithDescription:@"two recordings"];
    NSMutableArray *files=[NSMutableArray array]; NSMutableArray *starts=[NSMutableArray array];
    [RWRecordingTestPeer downloadAllRecordFiles:[NSURL fileURLWithPath:recordTestDir] progress:^(NSDictionary *head, UInt64 bytes) {
        if (!bytes) [starts addObject:head[@"firstFile"][@"fileId"]];
    } fileReady:^(NSDictionary *head, NSURL *file) {
        XCTAssertEqual(recordDeletes,files.count);
        [files addObject:file];
        XCTAssertEqualObjects(head[@"fileCount"], files.count==1 ? @2 : @1);
    } finished:^(DHRecordDownloadStatus s,int c,NSDictionary *failed) {
        XCTAssertEqual(s,DHRecordDownloadCompleted); XCTAssertEqual(c,0); XCTAssertNil(failed);
        XCTAssertEqualObjects(starts,(@[@42,@43])); XCTAssertEqual(recordDeletes,2); XCTAssertEqual(files.count,2u);
        for (NSURL *file in files) XCTAssertEqualObjects([NSString stringWithContentsOfURL:file encoding:NSUTF8StringEncoding error:NULL],@"123456789");
        [done fulfill];
    }];
    [self waitForExpectationsWithTimeout:3 handler:nil];
}
- (void)testReadyCanCancelWithoutDeletingAndDuplicateStartDoesNotReplaceOwner {
    XCTestExpectation *done=[self expectationWithDescription:@"cancel from ready"];
    NSURL *dir=[NSURL fileURLWithPath:recordTestDir isDirectory:YES];
    __block NSUInteger readyCount=0;
    [RWRecordingTestPeer downloadAllRecordFiles:dir progress:^(NSDictionary *f,UInt64 bytes) {
        XCTAssertEqualObjects(f[@"firstFile"][@"fileId"],@42);
    } fileReady:^(NSDictionary *f,NSURL *url) {
        XCTAssertTrue([NSFileManager.defaultManager fileExistsAtPath:url.path]); readyCount++;
        [RWRecordingTestPeer cancelRecordDownload];
    } finished:^(DHRecordDownloadStatus s,int c,NSDictionary *failed){
        XCTAssertEqual(s,DHRecordDownloadCancelled); XCTAssertNil(failed); XCTAssertEqual(readyCount,1u);
        XCTAssertEqual(recordDeletes,0); [done fulfill];
    }];
    __block BOOL rejected=NO;
    [RWRecordingTestPeer downloadAllRecordFiles:dir progress:^(NSDictionary *f,UInt64 n){XCTFail();}
        fileReady:^(NSDictionary *f,NSURL *url){XCTFail();} finished:^(DHRecordDownloadStatus s,int c,NSDictionary *f){
            rejected=YES; XCTAssertEqual(s,DHRecordDownloadFailed); XCTAssertEqual(c,SendState_DuplicateSend); XCTAssertNil(f);
        }];
    XCTAssertTrue(rejected); [self waitForExpectationsWithTimeout:3 handler:nil];
}
- (void)testRawOpusPlaysFixedFramesWithoutCreatingAnotherFile {
    // Standard 20 ms Opus silence packet, padded to the device's fixed 40 bytes.
    UInt8 frame[40]={0xfb,0x41,35,0xff,0xfe};
    NSMutableData *raw=[NSMutableData data];
    for (int i=0;i<35;i++) [raw appendBytes:frame length:sizeof frame];
    NSString *path=[self file:@"bin"]; XCTAssertTrue([raw writeToFile:path atomically:YES]);
    XCTestExpectation *e=[self expectationWithDescription:@"audio drained"];
    RWRawRecordingPlayer *p=[RWRawRecordingPlayer new];
    p.finished=^(BOOL ok){XCTAssertTrue(ok); [e fulfill];};
    [p play:path]; [self waitForExpectationsWithTimeout:6 handler:nil]; [p stop];
    XCTAssertEqual([NSFileManager.defaultManager contentsOfDirectoryAtPath:recordTestDir error:nil].count,1u);
}
- (void)startAndWaitForPrefix {
    XCTestExpectation *e=[self expectationWithDescription:@"prefix written"];
    self.batch.changed=^{ if (self.batch.percent==44) [e fulfill]; };
    interruptAfterPrefix=YES; [self.batch start];
    [self waitForExpectationsWithTimeout:3 handler:nil]; self.batch.changed=nil;
}
- (void)testLeavingMidTransferKeepsOnlyThePrefixAndIgnoresLateCallbacks {
    [self startAndWaitForPrefix];
    recordCancelled=[self expectationWithDescription:@"partial file closed"]; [self.batch cancel];
    [self waitForExpectationsWithTimeout:3 handler:nil]; recordCancelled=nil;
    XCTAssertEqual(recordCancels,1);
    recordLateChunk(@{@"fileSize":@9,@"chunkOffset":@4,@"chunkData":[@"56789" dataUsingEncoding:NSUTF8StringEncoding]});
    recordHeld(0,@9);
    XCTAssertEqualObjects([NSString stringWithContentsOfFile:[self file:@"part"] encoding:NSUTF8StringEncoding error:nil],@"1234");
    XCTAssertFalse([NSFileManager.defaultManager fileExistsAtPath:[self file:@"bin"]]); XCTAssertEqual(recordDeletes,0);
    interruptAfterPrefix=NO; [self.batch refresh]; XCTAssertEqual(recordTransfers,1);
    [self runDownload]; XCTAssertEqual(recordRequestedOffset,4u); XCTAssertEqual(recordDeletes,1);
}
- (void)testManualCancelWaitsForFinishedBeforeQueryAndContinue {
    [self startAndWaitForPrefix]; int heads=recordHeads;
    recordCancelled=[self expectationWithDescription:@"SDK released batch"];
    [self.batch requestCancel]; [self.batch requestCancel]; [self.batch refresh]; [self.batch start];
    XCTAssertTrue(self.batch.cancelling); XCTAssertTrue(self.batch.busy);
    XCTAssertEqual(recordHeads,heads); XCTAssertEqual(recordCancels,1); XCTAssertEqual(recordTransfers,1);
    [self waitForExpectationsWithTimeout:3 handler:nil]; recordCancelled=nil;
    XCTAssertFalse(self.batch.cancelling); XCTAssertFalse(self.batch.busy); XCTAssertTrue(self.batch.retry);
    XCTAssertEqual(recordHeads,heads+1);
    interruptAfterPrefix=NO; [self runDownload]; XCTAssertEqual(recordRequestedOffset,4u);
}
- (void)testLeavingWhileManualCancellationPendingDoesNotRefreshOrCancelAgain {
    [self startAndWaitForPrefix]; int heads=recordHeads;
    recordCancelled=[self expectationWithDescription:@"SDK released after leaving"];
    [self.batch requestCancel]; [self.batch cancel];
    [self waitForExpectationsWithTimeout:3 handler:nil]; recordCancelled=nil;
    XCTAssertEqual(recordHeads,heads); XCTAssertEqual(recordCancels,1);
    XCTAssertFalse(self.batch.busy); XCTAssertFalse(self.batch.cancelling); XCTAssertNil(self.batch.head);
}
- (void)testBackgroundCancelsOnceAndForegroundDoesNotDownload {
    RWRecordingLifecyclePage *page=[RWRecordingLifecyclePage new];
    [page loadViewIfNeeded]; [page setValue:self.batch forKey:@"batch"];
    [page viewWillAppear:NO];
    NSNotificationCenter *nc=NSNotificationCenter.defaultCenter;
    [nc postNotificationName:UIApplicationWillEnterForegroundNotification object:nil];
    NSUInteger queries=page.refreshCount;
    [self startAndWaitForPrefix]; recordCancelled=[self expectationWithDescription:@"background download closed"];
    [nc postNotificationName:UIApplicationDidEnterBackgroundNotification object:nil];
    [nc postNotificationName:UIApplicationDidEnterBackgroundNotification object:nil];
    [self waitForExpectationsWithTimeout:3 handler:nil]; recordCancelled=nil;
    XCTAssertEqual(recordCancels,1);
    recordLateChunk(@{@"fileSize":@9,@"chunkOffset":@4,@"chunkData":[@"56789" dataUsingEncoding:NSUTF8StringEncoding]});
    recordHeld(0,@9);
    XCTAssertEqualObjects([NSString stringWithContentsOfFile:[self file:@"part"] encoding:NSUTF8StringEncoding error:nil],@"1234");
    XCTAssertEqual(recordDeletes,0);
    [nc postNotificationName:UIApplicationWillEnterForegroundNotification object:nil];
    [nc postNotificationName:UIApplicationWillEnterForegroundNotification object:nil];
    XCTAssertEqual(page.refreshCount,queries+1); XCTAssertEqual(recordTransfers,1); XCTAssertTrue(self.batch.retry);
    [page viewWillDisappear:NO];
    [nc postNotificationName:UIApplicationWillEnterForegroundNotification object:nil];
    XCTAssertEqual(page.refreshCount,queries+1);
}
- (void)testProgressTracksCurrentFileAndDistinguishesCompletionFromEmptyRefresh {
    [self startAndWaitForPrefix];
    XCTAssertEqual(self.batch.percent,44); XCTAssertTrue(self.batch.downloading);
    [self.batch countPushed:2]; XCTAssertEqual(self.batch.remaining,2); XCTAssertEqual(self.batch.percent,44);
    recordCancelled=[self expectationWithDescription:@"cancel completed"];
    [self.batch cancel]; XCTAssertEqual(self.batch.percent,0);
    [self waitForExpectationsWithTimeout:3 handler:nil]; recordCancelled=nil;
    interruptAfterPrefix=NO; [self.batch refresh]; [self runDownload];
    XCTAssertEqual(recordRequestedOffset,4u); XCTAssertEqual(self.batch.percent,0);
    XCTAssertEqualObjects(self.batch.message,NSLocalizedString(@"Download complete",nil));
    [self.batch refresh]; XCTAssertEqualObjects(self.batch.message,NSLocalizedString(@"No pending recordings",nil));
}
- (void)testPlaybackPageRequiresATapAndStopsWhenBackgrounded {
    NSString *path=[self file:@"bin"]; XCTAssertTrue([[NSMutableData dataWithLength:400] writeToFile:path atomically:YES]);
    UIViewController *page=[NSClassFromString(@"RWRecordingPlaybackController") new];
    [page setValue:path forKey:@"path"]; [page loadViewIfNeeded]; [page viewWillAppear:NO];
    UIButton *toggle=[page valueForKey:@"toggle"];
    XCTAssertNotNil(toggle); XCTAssertTrue(toggle.enabled); XCTAssertFalse([[page valueForKey:@"playing"] boolValue]);
    [toggle sendActionsForControlEvents:UIControlEventTouchUpInside]; XCTAssertTrue([[page valueForKey:@"playing"] boolValue]);
    [NSNotificationCenter.defaultCenter postNotificationName:UIApplicationDidEnterBackgroundNotification object:nil];
    XCTAssertFalse([[page valueForKey:@"playing"] boolValue]);
    [page viewWillDisappear:NO];
}
- (void)testPageListsOnlyCompletedLocalFilesNewestDateFirst {
    NSString *older=[recordTestDir stringByAppendingPathComponent:@"99.bin"], *newer=[self file:@"bin"];
    for (NSString *p in @[older,newer,[self file:@"part"]]) XCTAssertTrue([NSData.data writeToFile:p atomically:YES]);
    [NSFileManager.defaultManager setAttributes:@{NSFileModificationDate:[NSDate dateWithTimeIntervalSince1970:1]} ofItemAtPath:older error:nil];
    [NSFileManager.defaultManager createDirectoryAtPath:[recordTestDir stringByAppendingPathComponent:@"dir.bin"] withIntermediateDirectories:NO attributes:nil error:nil];
    RWRecordingLifecyclePage *page=[RWRecordingLifecyclePage new]; [page loadViewIfNeeded]; [page setValue:self.batch forKey:@"batch"];
    [page viewWillAppear:NO];
    XCTAssertEqualObjects([page valueForKey:@"files"],(@[newer,older]));
    [page viewWillDisappear:NO];
}
@end

@interface NewHomeController (RriDemoTests)
- (void)rebuildVisibleFunctionIndexes;
- (void)showRriRawDataActionsFromSourceView:(UIView *)sourceView;
- (void)controlRriRaw:(UInt8)outputType;
- (void)getRriRawHistory;
- (NSString *)rriHistoryText:(NSArray<NSDictionary *> *)records;
- (void)sensorRawStopNotification:(NSNotification *)note;
- (void)requestRriHistory:(void(^)(int, id))completion dataBlock:(void(^)(int, int, id))dataBlock;
- (void)updateDetailText:(NSString *)text section:(NSInteger)section sourceRow:(NSInteger)row;
@end

@interface RWRriDemoCapture : NewHomeController
@property (nonatomic, strong) UIViewController *capturedAlert;
@property (nonatomic, copy) NSString *capturedDetail;
@property (nonatomic, assign) NSInteger capturedRow;
@property (nonatomic, copy) void(^historyCompletion)(int, id);
@property (nonatomic, copy) void(^historyData)(int, int, id);
@end
@implementation RWRriDemoCapture
- (void)presentViewController:(UIViewController *)controller animated:(BOOL)animated completion:(void(^)(void))completion {
    self.capturedAlert = controller;
    if (completion) completion();
}
- (void)updateDetailText:(NSString *)text section:(NSInteger)section sourceRow:(NSInteger)row {
    self.capturedDetail = text; self.capturedRow = row;
}
- (void)requestRriHistory:(void(^)(int, id))completion dataBlock:(void(^)(int, int, id))dataBlock {
    self.historyCompletion = completion; self.historyData = dataBlock;
}
@end

@interface RWRriDemoTests : XCTestCase
@property (nonatomic, strong) DeviceFuncV2Model *savedMenu;
@end
@implementation RWRriDemoTests
- (void)setUp {
    [super setUp];
    self.savedMenu = [DHBluetoothManager shareInstance].deviceFuncV2Model;
    [DHBluetoothManager shareInstance].deviceFuncV2Model = [DeviceFuncV2Model new];
}
- (void)tearDown {
    [DHBluetoothManager shareInstance].deviceFuncV2Model = self.savedMenu;
    [super tearDown];
}
- (void)drainMainQueue {
    XCTestExpectation *done = [self expectationWithDescription:@"RRI UI update"];
    dispatch_async(dispatch_get_main_queue(), ^{ [done fulfill]; });
    [self waitForExpectations:@[done] timeout:2];
}
- (NSDictionary *)rriRecord {
    return @{@"sensorType": @5, @"sequence": @65535, @"count": @3,
             @"timestamp": @1795075200, @"rriDataList": @[@800, @1000, @4294967295ULL]};
}
- (void)testRriEntryUsesItsOwnCapabilityWithoutChangingPpgEntry {
    NewHomeController *page = [NewHomeController new];
    DeviceFuncV2Model *menu = [DHBluetoothManager shareInstance].deviceFuncV2Model;
    for (NSUInteger bits = 0; bits < 4; bits++) {
        menu.isSupportSensorRawPPG = (bits & 1) != 0;
        menu.isSupportSensorRawRRI = (bits & 2) != 0;
        [page rebuildVisibleFunctionIndexes];
        NSArray *rows = [page valueForKey:@"visibleHealthIndexes"];
        XCTAssertEqual([rows containsObject:@22], menu.isSupportSensorRawPPG);
        XCTAssertEqual([rows containsObject:@28], menu.isSupportSensorRawRRI);
    }
    [DHBluetoothManager shareInstance].deviceFuncV2Model = nil;
    [page rebuildVisibleFunctionIndexes];
    XCTAssertFalse([[page valueForKey:@"visibleHealthIndexes"] containsObject:@28]);
}
- (void)testRriActionsContainStartStopAndHistory {
    [DHBluetoothManager shareInstance].deviceFuncV2Model.isSupportSensorRawRRI = YES;
    RWRriDemoCapture *page = [RWRriDemoCapture new];
    [page showRriRawDataActionsFromSourceView:[UIView new]];
    UIAlertController *alert = (UIAlertController *)page.capturedAlert;
    XCTAssertEqual(alert.actions.count, 4u);
    XCTAssertTrue([alert.title containsString:@"RRI"]);
}
- (void)testUnsupportedRriDoesNotRequestHistoryOrPresentActions {
    RWRriDemoCapture *page = [RWRriDemoCapture new];
    [page getRriRawHistory];
    XCTAssertNil(page.historyCompletion);
    XCTAssertNil(page.historyData);
    [page showRriRawDataActionsFromSourceView:[UIView new]];
    XCTAssertNil(page.capturedAlert);
}
- (void)testHistoryShowsUnsignedValuesTimestampAndActualSampleCountOnlyAfterCompletion {
    [DHBluetoothManager shareInstance].deviceFuncV2Model.isSupportSensorRawRRI = YES;
    RWRriDemoCapture *page = [RWRriDemoCapture new];
    [page getRriRawHistory];
    page.historyData(0, 100, @[@{@"sensorType": @1, @"ppgData": @[@7]}, [self rriRecord]]);
    XCTAssertNil(page.capturedAlert);
    page.historyCompletion(0, nil);
    [self drainMainQueue];
    XCTAssertEqual(page.capturedRow, 28);
    XCTAssertTrue([page.capturedDetail containsString:@"1"]);
    XCTAssertTrue([page.capturedDetail containsString:@"3"]);
    NSString *text = [(UIAlertController *)page.capturedAlert message];
    XCTAssertTrue([text containsString:@"[800, 1000, 4294967295] ms"]);
    XCTAssertTrue([text containsString:@"seq=65535"]);
    XCTAssertTrue([text containsString:@"2026-11-"]);
}
- (void)testHistoryFailureDoesNotShowSuccessAndEmptyHistoryIsNormal {
    [DHBluetoothManager shareInstance].deviceFuncV2Model.isSupportSensorRawRRI = YES;
    RWRriDemoCapture *page = [RWRriDemoCapture new];
    [page getRriRawHistory];
    page.historyData(4, 100, nil);
    page.historyCompletion(4, nil);
    [self drainMainQueue];
    XCTAssertNil(page.capturedAlert);
    XCTAssertTrue([page.capturedDetail containsString:@"4"]);
    [page getRriRawHistory];
    page.historyData(0, 100, @[]);
    page.historyCompletion(0, nil);
    [self drainMainQueue];
    XCTAssertTrue([page.capturedDetail containsString:@"0"]);
    XCTAssertTrue([(UIAlertController *)page.capturedAlert message].length > 0);
}
- (void)testStopReasonsUpdateRriCellWithoutChangingSleepOrPpgRouting {
    RWRriDemoCapture *page = [RWRriDemoCapture new];
    [page setValue:@16 forKey:@"sensorRawControlType"];
    for (NSNumber *reason in @[@1, @2, @(SendState_NotWorn)]) {
        [page sensorRawStopNotification:[NSNotification notificationWithName:BluetoothNotificationHealthRingSenorStopChange
            object:nil userInfo:@{@"reason": reason}]];
        XCTAssertEqual(page.capturedRow, 28);
        XCTAssertTrue(page.capturedDetail.length > 0);
    }
    XCTAssertTrue([page.capturedDetail containsString:@"未佩戴"] || [page.capturedDetail containsString:@"not worn"]);
    [page setValue:@2 forKey:@"sensorRawControlType"];
    [page sensorRawStopNotification:[NSNotification notificationWithName:BluetoothNotificationHealthRingSenorStopChange
        object:nil userInfo:@{@"reason": @2}]];
    XCTAssertEqual(page.capturedRow, 22);
    [self drainMainQueue];
}
@end

@interface NewHomeController (BatteryDisplayTests)
- (void)protocolPushNotification:(NSNotification *)note;
- (void)displayBattery:(DHBatteryInfoModel *)model source:(NSString *)source;
- (void)updateDetailText:(NSString *)text section:(NSInteger)section sourceRow:(NSInteger)row;
@end
@interface RWBatteryDisplayCapture : NewHomeController
@property NSString *batteryText;
@property NSInteger batterySection;
@property NSInteger batteryRow;
@end
@implementation RWBatteryDisplayCapture
- (void)updateDetailText:(NSString *)text section:(NSInteger)section sourceRow:(NSInteger)row {
    self.batteryText = text; self.batterySection = section; self.batteryRow = row;
}
@end
@interface RWBatteryDisplayTests : XCTestCase
@end
@implementation RWBatteryDisplayTests
- (void)testChargingAndUnpluggedPushUpdateExistingBatteryItem {
    RWBatteryDisplayCapture *page = [RWBatteryDisplayCapture new];
    BOOL chinese = [[[NSLocale preferredLanguages] firstObject] hasPrefix:@"zh"];
    for (NSNumber *status in @[@1, @0]) {
        DHBatteryInfoModel *model = [DHBatteryInfoModel new]; model.battery = 25; model.status = status.integerValue;
        NSNotification *note = [NSNotification notificationWithName:BluetoothNotificationProtocolPush object:nil
            userInfo:@{@"dataType": @(DHDevicePushTypePower), @"dataValue": model}];
        [page protocolPushNotification:note];
        NSString *label = status.integerValue == 1 ? (chinese ? @"充电中" : @"Charging") : (chinese ? @"未充电" : @"Not charging");
        XCTAssertEqualObjects(page.batteryText, [@"25% · " stringByAppendingString:label]);
        XCTAssertEqual(page.batterySection, 0); XCTAssertEqual(page.batteryRow, 4);
    }
}
- (void)testQueryUsesSameBatteryDisplayAndUnknownStateIsNotShownAsUnplugged {
    RWBatteryDisplayCapture *page = [RWBatteryDisplayCapture new];
    DHBatteryInfoModel *model = [DHBatteryInfoModel new]; model.battery = 50; model.status = 2;
    [page displayBattery:model source:@"query"];
    XCTAssertTrue([page.batteryText hasPrefix:@"50% · "]);
    XCTAssertTrue([page.batteryText containsString:@"2"]);
    XCTAssertFalse([page.batteryText containsString:@"未充电"]);
    XCTAssertFalse([page.batteryText containsString:@"Not charging"]);
}
@end

@interface RWActigraphyController (DemoTests)
- (NSString *)boundDeviceIdentifier;
- (BOOL)canSync;
- (void)syncRecords;
- (void)connectionStateChanged:(NSNotification *)notification;
- (void)requestRecords:(void(^)(int code, NSArray<DHActigraphySyncModel *> * _Nullable records))completion;
@end

@interface RWHealthHomeController (ActigraphyDemoTests)
- (void)rebuildHealthItems;
- (void)collectionView:(UICollectionView *)view didSelectItemAtIndexPath:(NSIndexPath *)indexPath;
- (UICollectionViewCell *)collectionView:(UICollectionView *)view cellForItemAtIndexPath:(NSIndexPath *)indexPath;
@end

@interface RWActigraphyDemoCapture : RWActigraphyController
@property (nonatomic, assign) BOOL ready;
@property (nonatomic, copy) NSString *mockIdentifier;
@property (nonatomic, assign) NSInteger requests;
@property (nonatomic, copy) void(^pending)(int code, NSArray *records);
@end

@implementation RWActigraphyDemoCapture
- (NSString *)boundDeviceIdentifier { return self.mockIdentifier ?: @"ring-a"; }
- (BOOL)canSync { return self.ready; }
- (void)requestRecords:(void(^)(int code, NSArray<DHActigraphySyncModel *> * _Nullable records))completion {
    self.requests++;
    self.pending = completion;
}
@end

@interface RWActigraphyDemoTests : XCTestCase
@property (nonatomic, strong) RWActigraphyDemoCapture *controller;
@end

@implementation RWActigraphyDemoTests
- (void)setUp {
    [super setUp];
    self.controller = [[RWActigraphyDemoCapture alloc] init];
    self.controller.ready = YES;
    self.controller.mockIdentifier = @"ring-a";
    [self.controller loadViewIfNeeded];
}
- (void)tearDown {
    self.controller.pending = nil;
    self.controller = nil;
    [super tearDown];
}
- (DHActigraphySyncModel *)record:(int64_t)time values:(NSArray *)values {
    DHActigraphySyncModel *record = [[DHActigraphySyncModel alloc] init];
    record.timestamp = time;
    record.validCount = values.count;
    record.activityCounts = values;
    return record;
}
- (void)testEntryDoesNotSyncAutomaticallyAndEmptyHintUsesDetailButton {
    XCTAssertEqual(self.controller.requests, 0);
    UITableViewCell *cell = [self.controller tableView:self.controller.tableView cellForRowAtIndexPath:[NSIndexPath indexPathForRow:0 inSection:0]];
    XCTAssertEqualObjects(cell.textLabel.text, NSLocalizedString(@"rw_actigraphy_empty", nil));
    XCTAssertNil(cell.detailTextLabel.text);
}
- (void)testBusyDisablesButtonAndSuccessUpdatesRecordsOnce {
    __block NSInteger updates = 0;
    self.controller.onRecordsUpdated = ^(NSArray *records) { updates++; XCTAssertEqual(records.count, 2u); };
    [self.controller syncRecords];
    [self.controller syncRecords];
    XCTAssertEqual(self.controller.requests, 1);
    XCTAssertFalse([[self.controller valueForKey:@"syncButton"] isEnabled]);
    XCTAssertTrue([[self.controller valueForKey:@"spinner"] isAnimating]);
    self.controller.pending(0, @[[self record:900 values:@[@358]], [self record:1800 values:@[@1, @2]]]);
    XCTAssertEqual(updates, 1);
    XCTAssertEqual(self.controller.records.firstObject.timestamp, 1800);
    XCTAssertTrue([[self.controller valueForKey:@"syncButton"] isEnabled]);
    XCTAssertFalse([[self.controller valueForKey:@"spinner"] isAnimating]);
    [self.controller syncRecords];
    XCTAssertEqual(self.controller.requests, 2);
}
- (void)testValuesUseBracketsAndCommaSeparatedList {
    [self.controller syncRecords];
    self.controller.pending(0, @[[self record:900 values:@[@358]], [self record:1800 values:@[@1, @65535, @0]]]);
    UITableViewCell *first = [self.controller tableView:self.controller.tableView cellForRowAtIndexPath:[NSIndexPath indexPathForRow:0 inSection:0]];
    UITableViewCell *second = [self.controller tableView:self.controller.tableView cellForRowAtIndexPath:[NSIndexPath indexPathForRow:1 inSection:0]];
    XCTAssertEqualObjects(first.detailTextLabel.text, @"activityCounts: [1, 65535, 0]");
    XCTAssertTrue([first.textLabel.text containsString:@"3/30"]);
    XCTAssertEqualObjects(second.detailTextLabel.text, @"activityCounts: [358]");
    XCTAssertEqual(first.detailTextLabel.numberOfLines, 0);
}
- (void)testFailurePreservesExistingDataAndAllowsRetry {
    [self.controller syncRecords];
    self.controller.pending(0, @[[self record:900 values:@[@358]]]);
    [self.controller syncRecords];
    self.controller.pending(3, nil);
    XCTAssertEqual(self.controller.records.count, 1u);
    XCTAssertTrue([[self.controller valueForKey:@"statusLabel"] text].length > 0);
    XCTAssertTrue([[self.controller valueForKey:@"syncButton"] isEnabled]);
    XCTAssertFalse([[self.controller valueForKey:@"spinner"] isAnimating]);
}
- (void)testUnavailableDeviceDoesNotStartSync {
    self.controller.ready = NO;
    [self.controller syncRecords];
    XCTAssertEqual(self.controller.requests, 0);
    XCTAssertFalse([[self.controller valueForKey:@"syncButton"] isEnabled]);
    XCTAssertFalse([[self.controller valueForKey:@"spinner"] isAnimating]);
}
- (void)testFullGroupUsesMultilineSelfSizingRow {
    NSMutableArray *values = [NSMutableArray array];
    for (NSUInteger i = 0; i < 30; i++) [values addObject:@65535];
    self.controller.view.frame = CGRectMake(0, 0, 390, 844);
    [self.controller syncRecords];
    self.controller.pending(0, @[[self record:1800 values:values], [self record:900 values:@[@358]]]);
    [self.controller.tableView layoutIfNeeded];
    CGFloat fullHeight = [self.controller.tableView rectForRowAtIndexPath:[NSIndexPath indexPathForRow:0 inSection:0]].size.height;
    CGFloat shortHeight = [self.controller.tableView rectForRowAtIndexPath:[NSIndexPath indexPathForRow:1 inSection:0]].size.height;
    XCTAssertGreaterThan(fullHeight, shortHeight);
}
- (void)testDisconnectIgnoresOldCallbackAndReconnectCanRetry {
    [self.controller syncRecords];
    void(^oldCompletion)(int, NSArray *) = self.controller.pending;
    self.controller.ready = NO;
    [self.controller connectionStateChanged:nil];
    XCTAssertFalse([[self.controller valueForKey:@"spinner"] isAnimating]);
    XCTAssertFalse([[self.controller valueForKey:@"syncButton"] isEnabled]);
    self.controller.ready = YES;
    [self.controller connectionStateChanged:nil];
    [self.controller syncRecords];
    oldCompletion(0, @[[self record:900 values:@[@358]]]);
    XCTAssertEqual(self.controller.records.count, 0u);
    XCTAssertTrue([[self.controller valueForKey:@"spinner"] isAnimating]);
    self.controller.pending(0, @[]);
    XCTAssertFalse([[self.controller valueForKey:@"spinner"] isAnimating]);
    XCTAssertTrue([[self.controller valueForKey:@"syncButton"] isEnabled]);
}
- (void)testSwitchDeviceDropsResultsAndDoesNotSyncWrongDevice {
    [self.controller syncRecords];
    self.controller.mockIdentifier = @"ring-b";
    [self.controller connectionStateChanged:nil];
    self.controller.pending(0, @[[self record:900 values:@[@358]]]);
    XCTAssertEqual(self.controller.records.count, 0u);
    [self.controller syncRecords];
    XCTAssertEqual(self.controller.requests, 1);
    XCTAssertFalse([[self.controller valueForKey:@"syncButton"] isEnabled]);
}
- (void)testHomeCapabilityGateAndCachedPageAreIndependentOfHealthData {
    DHBluetoothManager *bluetooth = [DHBluetoothManager shareInstance];
    DeviceFuncV2Model *saved = bluetooth.deviceFuncV2Model;
    @try {
        DeviceFuncV2Model *menu = [[DeviceFuncV2Model alloc] init];
        menu.isDataTypeActivity = YES;
        bluetooth.deviceFuncV2Model = menu;
        RWHealthHomeController *home = [[RWHealthHomeController alloc] init];
        [home loadViewIfNeeded];
        NSArray *items = [home valueForKey:@"healthItems"];
        XCTAssertFalse([[items valueForKey:@"id"] containsObject:@"actigraphy"]);
        menu.isSupportActigraphy = YES;
        [home rebuildHealthItems];
        items = [home valueForKey:@"healthItems"];
        NSArray *ids = [items valueForKey:@"id"];
        XCTAssertTrue([ids containsObject:@"step"]);
        NSUInteger index = [ids indexOfObject:@"actigraphy"];
        XCTAssertNotEqual(index, NSNotFound);
        NSIndexPath *path = [NSIndexPath indexPathForItem:index inSection:0];
        UICollectionView *collection = [home valueForKey:@"collectionView"];
        [home collectionView:collection didSelectItemAtIndexPath:path];
        RWActigraphyController *detail = [home valueForKey:@"actigraphyController"];
        [detail setValue:@[[self record:900 values:@[@358]]] forKey:@"records"];
        [[home valueForKey:@"healthValues"] removeAllObjects];
        [[home valueForKey:@"healthRecords"] removeAllObjects];
        [home collectionView:collection didSelectItemAtIndexPath:path];
        XCTAssertEqual(detail, [home valueForKey:@"actigraphyController"]);
        XCTAssertEqual(detail.records.count, 1u);
        UICollectionViewCell *cell = [home collectionView:collection cellForItemAtIndexPath:path];
        NSString *expected = [NSString stringWithFormat:NSLocalizedString(@"rw_actigraphy_groups", nil), 1UL];
        XCTAssertEqualObjects([[cell valueForKey:@"valueLabel"] text], expected);
        menu.isSupportActigraphy = NO;
        [home rebuildHealthItems];
        XCTAssertFalse([[[home valueForKey:@"healthItems"] valueForKey:@"id"] containsObject:@"actigraphy"]);
    } @finally {
        bluetooth.deviceFuncV2Model = saved;
    }
}
@end

@interface DHBleSDKDemoTests : XCTestCase

@end

@implementation DHBleSDKDemoTests

- (void)testHUDDismissesEvenWhenItsWindowIsNoLongerKey {
    [DHProgressHUD showStatus:@"Syncing"];
    UIView *hud = nil;
    for (UIWindowScene *scene in UIApplication.sharedApplication.connectedScenes) {
        for (UIView *view in scene.keyWindow.subviews) {
            if ([view isKindOfClass:NSClassFromString(@"MBProgressHUD")]) hud = view;
        }
    }
    UIWindow *original = hud.window;
    XCTAssertNotNil(original);
    if (!original) return;
    UIWindow *other = [[UIWindow alloc] initWithWindowScene:original.windowScene];
    other.rootViewController = [UIViewController new];
    @try {
        [other makeKeyAndVisible];
        XCTAssertFalse(original.isKeyWindow);
        [DHProgressHUD dismiss];
        [self expectationForPredicate:[NSPredicate predicateWithFormat:@"superview == nil"] evaluatedWithObject:hud handler:nil];
        [self waitForExpectationsWithTimeout:3 handler:nil];
    } @finally {
        other.hidden = YES;
        [original makeKeyWindow];
    }
}

- (void)testScanAppearanceDisplaysSizeAndSupportsWrappingAndCellReuse {
    Class cellClass = NSClassFromString(@"RWScanDeviceCell");
    Class modelClass = NSClassFromString(@"RWScanDeviceCellModel");
    XCTAssertNotNil(cellClass);
    XCTAssertNotNil(modelClass);
    UITableViewCell *cell = [[cellClass alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:@"size-test"];
    NSObject *model = [[modelClass alloc] init];
    [model setValue:@"Ring" forKey:@"leftTitle"];
    [model setValue:@"70" forKey:@"subTitle"];
    [model setValue:@"有屏戒指 · 银色 · 9号" forKey:@"deviceFormText"];
    [cell setValue:model forKey:@"model"];
    UILabel *label = [cell valueForKey:@"deviceFormLabel"];
    XCTAssertEqualObjects(label.text, @"有屏戒指 · 银色 · 9号");
    XCTAssertEqual(label.numberOfLines, 0);
    XCTAssertFalse(label.hidden);
    [model setValue:@"" forKey:@"deviceFormText"];
    [cell setValue:model forKey:@"model"];
    XCTAssertTrue(label.hidden);
    XCTAssertEqualObjects(label.text, @"");
}

- (void)setUp {
    // Put setup code here. This method is called before the invocation of each test method in the class.
}

- (void)tearDown {
    // Put teardown code here. This method is called after the invocation of each test method in the class.
}

- (void)testExample {
    // This is an example of a functional test case.
    // Use XCTAssert and related functions to verify your tests produce the correct results.
}

- (void)testPerformanceExample {
    // This is an example of a performance test case.
    [self measureBlock:^{
        // Put the code you want to measure the time of here.
    }];
}

@end
