#import "RecordingViewController.h"
#import "RWRecordingDownload.h"
#import "RWRawRecordingPlayer.h"
#import <DHBleSDK/DHBleCommand.h>
#import <DHBleSDK/DHBleCommandEnums.h>

#define TXT(key) NSLocalizedString(key,nil)
@interface RWRecordingPlaybackController : UIViewController
@property (nonatomic, copy) NSString *path;
@end
@implementation RWRecordingPlaybackController {
    RWRawRecordingPlayer *_player;
    UIButton *_toggle;
    UILabel *_state;
    BOOL _playing;
}
- (void)viewDidLoad {
    [super viewDidLoad];
    self.title=TXT(@"Play original"); self.view.backgroundColor=UIColor.systemBackgroundColor;
    UILabel *file=[UILabel new]; file.numberOfLines=0; file.text=self.path.lastPathComponent;
    _state=[UILabel new]; _toggle=[UIButton buttonWithType:UIButtonTypeSystem];
    [_toggle addTarget:self action:@selector(togglePlayback) forControlEvents:UIControlEventTouchUpInside];
    UIStackView *stack=[[UIStackView alloc] initWithArrangedSubviews:@[file,_state,_toggle]];
    stack.axis=UILayoutConstraintAxisVertical; stack.spacing=12; [self.view addSubview:stack];
    [stack mas_makeConstraints:^(MASConstraintMaker *m){ m.top.equalTo(self.view.mas_safeAreaLayoutGuideTop).offset(16); m.left.equalTo(self.view.mas_safeAreaLayoutGuideLeft).offset(16); m.right.equalTo(self.view.mas_safeAreaLayoutGuideRight).offset(-16); }];
    _player=[RWRawRecordingPlayer new]; __weak typeof(self) weakSelf=self;
    _player.finished=^(BOOL ok){ [weakSelf showPlaying:NO status:ok ? @"Ready" : @"Cannot play this recording"]; };
    BOOL exists=[NSFileManager.defaultManager fileExistsAtPath:self.path]; _toggle.enabled=exists;
    [self showPlaying:NO status:exists ? @"Ready" : @"Recording file not found"];
}
- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(stopPlayback:) name:UIApplicationDidEnterBackgroundNotification object:nil];
    if (self.view.window.windowScene) [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(stopPlayback:) name:UISceneDidEnterBackgroundNotification object:self.view.window.windowScene];
}
- (void)viewWillDisappear:(BOOL)animated {
    [super viewWillDisappear:animated]; [NSNotificationCenter.defaultCenter removeObserver:self]; [self stopPlayback:nil];
}
- (void)showPlaying:(BOOL)playing status:(NSString *)key {
    _playing=playing; _state.text=TXT(key); [_toggle setTitle:TXT(playing ? @"Stop playback":@"Play original") forState:UIControlStateNormal];
}
- (void)togglePlayback {
    if (_playing) { [self stopPlayback:nil]; return; }
    [self showPlaying:YES status:@"Playing original"]; [_player play:self.path];
}
- (void)stopPlayback:(NSNotification *)note {
    if (_playing) { [_player stop]; [self showPlaying:NO status:@"Ready"]; }
}
@end

@interface RecordingViewController () <UITableViewDataSource,UITableViewDelegate>
@end
@implementation RecordingViewController {
    RWRecordingDownload *_batch;
    UILabel *_status, *_first, *_message, *_stats;
    UIButton *_record, *_real, *_refresh, *_download, *_format;
    UIProgressView *_progress;
    UIStackView *_header;
    UITableView *_table;
    NSArray<NSString *> *_files;
    NSString *_listed;
    NSDictionary *_device;
    BOOL _visible, _controlBusy, _queryingStatus, _formatting;
    int _statusError;
    NSUInteger _epoch, _packets, _bytes;
}
- (UILabel *)label {
    UILabel *l=[UILabel new]; l.numberOfLines=0; l.font=[UIFont preferredFontForTextStyle:UIFontTextStyleSubheadline]; return l;
}
- (UIButton *)button:(NSString *)title action:(SEL)action {
    UIButton *b=[UIButton buttonWithType:UIButtonTypeSystem]; [b setTitle:TXT(title) forState:UIControlStateNormal];
    [b addTarget:self action:action forControlEvents:UIControlEventTouchUpInside]; return b;
}
- (UIStackView *)row:(NSArray *)buttons {
    UIStackView *s=[[UIStackView alloc] initWithArrangedSubviews:buttons]; s.distribution=UIStackViewDistributionFillEqually;
    [s.heightAnchor constraintGreaterThanOrEqualToConstant:42].active=YES; return s;
}
- (void)viewDidLoad {
    [super viewDidLoad]; self.title=TXT(@"rw_recording"); self.view.backgroundColor=UIColor.systemBackgroundColor;
    self.navigationItem.largeTitleDisplayMode=UINavigationItemLargeTitleDisplayModeNever;
    _batch=[RWRecordingDownload new];
    __weak typeof(self) weakSelf=self;
    _batch.changed=^{ [weakSelf render]; };
    _status=[self label]; _first=[self label]; _message=[self label]; _stats=[self label];
    _record=[self button:@"rw_record_start" action:@selector(toggle:)];
    _real=[self button:@"Realtime recording" action:@selector(toggle:)];
    _refresh=[self button:@"Refresh" action:@selector(refresh)];
    _download=[self button:@"rw_record_download" action:@selector(download)];
    _format=[self button:@"rw_record_format" action:@selector(format)];
    _format.tintColor=UIColor.systemRedColor;
    _stats.text=TXT(@"Waiting for realtime audio");
    _progress=[[UIProgressView alloc] initWithProgressViewStyle:UIProgressViewStyleDefault];
    _header=[[UIStackView alloc] initWithArrangedSubviews:@[_status,[self row:@[_record,_format]],[self row:@[_real]],_stats,_first,
        [self row:@[_refresh,_download]],_message,_progress]];
    _header.axis=UILayoutConstraintAxisVertical; _header.spacing=5;
    _header.layoutMarginsRelativeArrangement=YES; _header.layoutMargins=UIEdgeInsetsMake(8,16,12,16);
    _table=[[UITableView alloc] initWithFrame:CGRectZero style:UITableViewStyleInsetGrouped];
    _table.dataSource=self; _table.delegate=self; [self.view addSubview:_table];
    _table.tableHeaderView=_header;
    [_table mas_makeConstraints:^(MASConstraintMaker *m){m.top.equalTo(self.view.mas_safeAreaLayoutGuideTop);m.left.right.equalTo(self.view);m.bottom.equalTo(self.view.mas_safeAreaLayoutGuideBottom);}];
}
- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews]; CGFloat w=_table.bounds.size.width;
    if (!w) return;
    CGFloat h=ceil([_header systemLayoutSizeFittingSize:CGSizeMake(w,0) withHorizontalFittingPriority:UILayoutPriorityRequired verticalFittingPriority:UILayoutPriorityFittingSizeLevel].height);
    if (_header.frame.size.height!=h || _header.frame.size.width!=w) { _header.frame=CGRectMake(0,0,w,h); _table.tableHeaderView=_header; }
}
- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(push:) name:BluetoothNotificationProtocolPush object:nil];
    [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(connection:) name:BluetoothNotificationConnectStateChange object:nil];
    NSNotificationCenter *nc=NSNotificationCenter.defaultCenter;
    [nc addObserver:self selector:@selector(background:) name:UIApplicationDidEnterBackgroundNotification object:nil];
    [nc addObserver:self selector:@selector(foreground:) name:UIApplicationWillEnterForegroundNotification object:nil];
    if (self.view.window.windowScene) {
        [nc addObserver:self selector:@selector(background:) name:UISceneDidEnterBackgroundNotification object:self.view.window.windowScene];
        [nc addObserver:self selector:@selector(foreground:) name:UISceneWillEnterForegroundNotification object:self.view.window.windowScene];
    }
    if (UIApplication.sharedApplication.applicationState!=UIApplicationStateBackground) [self foreground:nil];
}
- (void)foreground:(NSNotification *)note {
    if (_visible) return;
    _visible=YES; [self reloadFiles];
    [self refresh];
}
- (void)viewWillDisappear:(BOOL)animated {
    [super viewWillDisappear:animated]; [NSNotificationCenter.defaultCenter removeObserver:self];
    [self background:nil];
}
- (void)background:(NSNotification *)note {
    if (!_visible) return;
    _visible=NO; ++_epoch;
    [_batch cancel]; _queryingStatus=_controlBusy=_formatting=NO; _device=nil;
}
- (void)connection:(NSNotification *)n {
    if (!_visible) return;
    if (![DHBleCentralManager isConnected]) {
        ++_epoch; [_batch cancel]; _device=nil; _queryingStatus=_controlBusy=_formatting=NO; [self render];
    } else [self refresh];
}
- (void)push:(NSNotification *)n {
    if (!_visible) return;
    NSDictionary *info=n.userInfo[@"dataValue"]; NSInteger type=[n.userInfo[@"dataType"] integerValue];
    if (![info isKindOfClass:NSDictionary.class]) return;
    if (type==DHDevicePushTypeRecordStatus) {
        _device=info;
        if (info[@"fileCount"]) [_batch countPushed:[info[@"fileCount"] integerValue]];
        [self render];
    } else if (type==DHDevicePushTypeRecordRealtimeData) {
        _packets++; _bytes+=[info[@"audioData"] length];
        [self showStats:info[@"sequence"]];
    }
}
- (void)showStats:(NSNumber *)sequence {
    _stats.text=[NSString stringWithFormat:TXT(@"Realtime: %lu packets · %lu bytes · sequence %@"),(unsigned long)_packets,(unsigned long)_bytes,sequence ?: @"—"];
    [self.view setNeedsLayout];
}
- (void)queryStatus {
    if (_queryingStatus || ![DHBleCentralManager isConnected]) return;
    _queryingStatus=YES; _statusError=0; [self render];
    NSUInteger t=_epoch;
    [DHBleCommand getRecordStatus:^(int code,id data){
        if (t!=self->_epoch || !self->_visible) return;
        if (!code && [data isKindOfClass:NSDictionary.class]) self->_device=data;
        else { self->_device=nil; self->_statusError=code ?: -1; }
        self->_queryingStatus=NO;
        [self render];
    }];
}
- (void)refresh {
    if ([DHBleCentralManager isConnected]) { [self queryStatus]; [_batch refresh]; }
    [self render];
}
- (void)download {
    if (_batch.isDownloading) [_batch requestCancel];
    else [_batch start];
}
- (void)toggle:(UIButton *)sender {
    if (_controlBusy || !_device) return;
    _controlBusy=YES; [self render]; NSUInteger t=_epoch;
    BOOL start=![_device[@"isRecording"] boolValue];
    void (^done)(int,id)=^(int code,id data){
        if (t!=self->_epoch) return;
        self->_controlBusy=NO; [self render];
        if (code) [self notice:[NSString stringWithFormat:TXT(@"rw_record_failed"),code]];
        [self queryStatus];
    };
    BOOL realtime=(sender==_real);
    if (realtime && start) { _packets=_bytes=0; [self showStats:nil]; }
    if (realtime) [DHBleCommand recordRealtimeControl:start block:done];
    else [DHBleCommand recordControl:start block:done];
}
- (void)render {
    if (!_visible) return;
    BOOL connected=[DHBleCentralManager isConnected], recording=[_device[@"isRecording"] boolValue], realtime=[_device[@"realtime"] boolValue];
    _status.text=!connected ? TXT(@"rw_record_disconnected") : !_device ? TXT(@"rw_record_querying") :
        [NSString stringWithFormat:TXT(@"rw_record_status"),TXT(recording ? @"rw_record_active":@"rw_record_idle"),
         [_device[@"duration"] integerValue],[self size:_device[@"remainingCapacity"]],[self size:_device[@"totalCapacity"]]];
    if (connected && !_device && _statusError) _status.text=[NSString stringWithFormat:TXT(@"rw_record_failed"),_statusError];
    if (recording && [_device[@"startTime"] doubleValue]>0) _status.text=[_status.text stringByAppendingFormat:@" · %@",[self date:_device[@"startTime"]]];
    if (_device && connected) _status.text=[_status.text stringByAppendingFormat:@"\n%@",TXT(recording && realtime ? @"Mode: realtime recording":@"Mode: file recording")];
    [_record setTitle:TXT(recording ? @"rw_record_stop":@"rw_record_start") forState:UIControlStateNormal];
    [_real setTitle:TXT(recording && realtime ? @"Stop realtime":@"Realtime recording") forState:UIControlStateNormal];
    _record.enabled=connected && _device && !_controlBusy && !_formatting;
    _real.enabled=connected && _device && !_controlBusy && !_formatting && !(recording && !realtime);
    _format.enabled=connected && !_batch.busy && !_formatting;
    _refresh.enabled=connected && !_formatting && !_queryingStatus && !_batch.isCancelling && (!_batch.busy || _batch.isDownloading);
    _download.enabled=!_batch.isCancelling && (_batch.isDownloading || (_format.enabled && _batch.head && _batch.remaining>0 && !_batch.needsRefresh));
    [_download setTitle:TXT(_batch.isCancelling ? @"Cancelling download…" : _batch.isDownloading ? @"Cancel download" : (_batch.retry ? @"Continue download":@"rw_record_download")) forState:UIControlStateNormal];
    NSDictionary *f=_batch.head;
    _first.text=[NSString stringWithFormat:TXT(@"Pending on device: %@"),_batch.remaining<0 ? @"—":@(_batch.remaining).stringValue];
    if (_batch.isDownloading && f) _first.text=[_first.text stringByAppendingString:TXT(@" (including current recording)")];
    if (f) _first.text=[_first.text stringByAppendingFormat:@"\nID: %@ · %@ · %@ s · %@",f[@"fileId"],[self date:f[@"timestamp"]],f[@"duration"],[self size:f[@"fileSize"]]];
    _message.text=connected ? _batch.message : TXT(@"rw_record_disconnected");
    _progress.progress=_batch.percent/100.f; [self.view setNeedsLayout];
    NSString *published=(_batch.protectedPath && [NSFileManager.defaultManager fileExistsAtPath:_batch.protectedPath]) ? _batch.protectedPath : nil;
    if (published && ![_listed isEqual:published]) [self reloadFiles];
    _listed=published;
}
- (NSString *)size:(NSNumber *)n { return [NSByteCountFormatter stringFromByteCount:n.longLongValue countStyle:NSByteCountFormatterCountStyleFile]; }
- (NSString *)date:(NSNumber *)n { return n.doubleValue>0 ? [NSDateFormatter localizedStringFromDate:[NSDate dateWithTimeIntervalSince1970:n.doubleValue] dateStyle:NSDateFormatterShortStyle timeStyle:NSDateFormatterMediumStyle] : @"—"; }
- (void)reloadFiles {
    NSMutableDictionary<NSString *,NSDate *> *dates=[NSMutableDictionary dictionary];
    NSString *dir=[_batch.class directory];
    for (NSString *s in [NSFileManager.defaultManager contentsOfDirectoryAtPath:dir error:nil]) {
        if (![s.pathExtension isEqual:@"bin"]) continue;
        NSString *p=[dir stringByAppendingPathComponent:s]; NSDictionary *a=[NSFileManager.defaultManager attributesOfItemAtPath:p error:nil];
        if ([a.fileType isEqual:NSFileTypeRegular]) dates[p]=a.fileModificationDate ?: NSDate.distantPast;
    }
    _files=[dates.allKeys sortedArrayUsingComparator:^NSComparisonResult(NSString *a,NSString *b){
        NSComparisonResult order=[dates[b] compare:dates[a]]; return order ?: [b localizedStandardCompare:a];
    }];
    [_table reloadData];
}
- (NSInteger)tableView:(UITableView *)v numberOfRowsInSection:(NSInteger)section { return _files.count; }
- (NSString *)tableView:(UITableView *)v titleForHeaderInSection:(NSInteger)section { return TXT(@"rw_record_local_files"); }
- (UITableViewCell *)tableView:(UITableView *)v cellForRowAtIndexPath:(NSIndexPath *)index {
    UITableViewCell *c=[v dequeueReusableCellWithIdentifier:@"file"] ?: [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:@"file"];
    NSString *p=_files[index.row]; NSDictionary *a=[NSFileManager.defaultManager attributesOfItemAtPath:p error:nil];
    NSNumber *duration=[NSUserDefaults.standardUserDefaults objectForKey:p.lastPathComponent] ?: @(a.fileSize/2000);
    c.textLabel.text=[NSString stringWithFormat:@"%@ · %@ s · %@",[self date:@(a.fileModificationDate.timeIntervalSince1970)],duration,[self size:a[NSFileSize]]];
    c.detailTextLabel.text=p.lastPathComponent; c.accessoryType=UITableViewCellAccessoryDisclosureIndicator; return c;
}
- (void)tableView:(UITableView *)v didSelectRowAtIndexPath:(NSIndexPath *)index {
    [v deselectRowAtIndexPath:index animated:YES]; NSString *p=_files[index.row];
    UIAlertController *s=[UIAlertController alertControllerWithTitle:p.lastPathComponent message:nil preferredStyle:UIAlertControllerStyleActionSheet];
    [s addAction:[UIAlertAction actionWithTitle:TXT(@"Play original") style:UIAlertActionStyleDefault handler:^(UIAlertAction *a){
        RWRecordingPlaybackController *player=[RWRecordingPlaybackController new]; player.path=p;
        [self.navigationController pushViewController:player animated:YES];
    }]];
    UIView *source=[v cellForRowAtIndexPath:index];
    [s addAction:[UIAlertAction actionWithTitle:TXT(@"Share original .bin") style:UIAlertActionStyleDefault handler:^(UIAlertAction *a){
        UIActivityViewController *share=[[UIActivityViewController alloc] initWithActivityItems:@[[NSURL fileURLWithPath:p]] applicationActivities:nil];
        [self present:share source:source];
    }]];
    if (![_batch.protectedPath isEqual:p]) [s addAction:[UIAlertAction actionWithTitle:TXT(@"rw_record_delete") style:UIAlertActionStyleDestructive handler:^(UIAlertAction *a){
        [self confirm:TXT(@"Delete local recording?") action:^{
            if ([self->_batch.protectedPath isEqual:p]) return;
            NSError *err=nil;
            if (![NSFileManager.defaultManager removeItemAtPath:p error:&err]) [self notice:err.localizedDescription];
            else [NSUserDefaults.standardUserDefaults removeObjectForKey:p.lastPathComponent];
            [self reloadFiles];
        }];
    }]];
    [s addAction:[UIAlertAction actionWithTitle:TXT(@"rw_record_cancel") style:UIAlertActionStyleCancel handler:nil]]; [self present:s source:source];
}
- (void)present:(UIViewController *)screen source:(UIView *)v {
    screen.popoverPresentationController.sourceView=v ?: self.view; screen.popoverPresentationController.sourceRect=(v ?: self.view).bounds;
    [self presentViewController:screen animated:YES completion:nil];
}
- (void)format {
    [self confirm:TXT(@"rw_record_format_warning") action:^{
        if (self->_batch.busy || self->_formatting) return;
        NSUInteger t=self->_epoch; self->_formatting=YES; [self render];
        [DHBleCommand formatRecordStorage:^(int code,id data){
            if (t!=self->_epoch) return;
            self->_formatting=NO;
            if (code || ![data isKindOfClass:NSNumber.class] || [data integerValue]) [self notice:TXT(@"Format failed")];
            [self refresh];
        }];
    }];
}
- (void)confirm:(NSString *)text action:(dispatch_block_t)action {
    UIAlertController *a=[UIAlertController alertControllerWithTitle:nil message:text preferredStyle:UIAlertControllerStyleAlert];
    [a addAction:[UIAlertAction actionWithTitle:TXT(@"rw_record_cancel") style:UIAlertActionStyleCancel handler:nil]];
    [a addAction:[UIAlertAction actionWithTitle:TXT(@"rw_record_confirm") style:UIAlertActionStyleDestructive handler:^(UIAlertAction *x){action();}]];
    [self presentViewController:a animated:YES completion:nil];
}
- (void)notice:(NSString *)text {
    UIAlertController *a=[UIAlertController alertControllerWithTitle:nil message:text preferredStyle:UIAlertControllerStyleAlert];
    [a addAction:[UIAlertAction actionWithTitle:TXT(@"rw_record_confirm") style:UIAlertActionStyleDefault handler:nil]];
    if (!self.presentedViewController) [self presentViewController:a animated:YES completion:nil];
}
@end
