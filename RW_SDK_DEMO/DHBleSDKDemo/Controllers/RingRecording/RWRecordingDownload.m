#import "RWRecordingDownload.h"
#import <DHBleSDK/DHBleCommand.h>

@implementation RWRecordingDownload {
    NSUInteger _token, _revision;
    BOOL _download, _afterCompletion;
}
+ (NSString *)directory {
    return [NSSearchPathForDirectoriesInDomains(NSDocumentDirectory,NSUserDomainMask,YES).firstObject stringByAppendingPathComponent:@"Recording"];
}
+ (Class)peer { return DHBleCommand.class; }
- (BOOL)isDownloading { return _download; }
- (instancetype)init { if ((self=[super init])) { _remaining=-1; _message=@""; } return self; }
- (void)display:(NSString *)s { _message=s; if (_changed) _changed(); }
- (void)requestCancel {
    if (!_download || _cancelling) return;
    _cancelling=YES;
    [[self.class peer] cancelRecordDownload];
    if (_cancelling) [self display:NSLocalizedString(@"Cancelling download…",nil)];
}
- (void)cancel {
    ++_token;
    if (_download) { _retry=YES; if (!_cancelling) [[self.class peer] cancelRecordDownload]; }
    _busy=_download=_cancelling=_afterCompletion=NO; _head=nil; _protectedPath=nil; _remaining=-1; _percent=0;
}
- (void)countPushed:(NSInteger)n {
    _revision++; _remaining=n;
    if (!_busy && !n) _head=nil;
    if (!_busy && !_needsRefresh && n>0 && !_head) { [self refresh]; return; }
    if (_changed) _changed();
}
- (void)refresh {
    if (_busy) return;
    _busy=YES; ++_token; [self query:_revision retry:YES];
}
- (void)query:(NSUInteger)revision retry:(BOOL)retry {
    NSUInteger t=_token;
    [self display:NSLocalizedString(@"Querying first recording…",nil)];
    [[self.class peer] getRecordFirstFileInfo:^(int code,id info) {
        if (t!=self->_token) return;
        if (code || ![info isKindOfClass:NSDictionary.class]) {
            self->_afterCompletion=self->_busy=NO; self->_head=nil;
            [self display:[NSString stringWithFormat:NSLocalizedString(@"rw_record_failed",nil),code]]; return;
        }
        NSInteger n=[info[@"fileCount"] integerValue];
        if (revision!=self->_revision && n!=self->_remaining) {
            if (retry) [self query:revision retry:NO];
            else { self->_head=nil; self->_afterCompletion=self->_busy=NO; self->_needsRefresh=YES; [self display:NSLocalizedString(@"Recording count changed. Tap Refresh.",nil)]; }
            return;
        }
        self->_busy=self->_needsRefresh=NO; self->_remaining=n; self->_head=info[@"firstFile"];
        if (!n) self->_retry=NO;
        BOOL completed=self->_afterCompletion; self->_afterCompletion=NO;
        [self display:NSLocalizedString(n ? @"Ready to download" : completed ? @"Download complete" : @"No pending recordings",nil)];
    }];
}
- (void)start {
    if (_busy || !_head || _needsRefresh) return;
    NSUInteger t=++_token; _busy=_download=YES;
    [self display:NSLocalizedString(@"Querying first recording…",nil)];
    if (t!=_token) return;
    [[self.class peer] downloadAllRecordFiles:[NSURL fileURLWithPath:[self.class directory] isDirectory:YES]
        progress:^(NSDictionary *info,UInt64 bytes){
            if (t!=self->_token) return;
            self->_head=info[@"firstFile"]; self->_remaining=[info[@"fileCount"] integerValue];
            UInt64 size=[self.head[@"fileSize"] unsignedLongLongValue];
            self->_percent=size ? 100*bytes/size : 0;
            self->_protectedPath=[[self.class directory] stringByAppendingPathComponent:[self filename:info]];
            [self display:[NSString stringWithFormat:NSLocalizedString(@"rw_record_progress",nil),(double)self->_percent]];
        } fileReady:^(NSDictionary *info,NSURL *url){
            if (t!=self->_token) return;
            self->_protectedPath=url.path;
            [NSUserDefaults.standardUserDefaults setObject:info[@"firstFile"][@"duration"] forKey:url.lastPathComponent];
            [self display:NSLocalizedString(@"Confirming device deletion…",nil)];
        } finished:^(DHRecordDownloadStatus status,int code,NSDictionary *failed){
            if (t!=self->_token) return;
            self->_busy=self->_download=self->_cancelling=NO; self->_protectedPath=nil; self->_percent=0;
            self->_retry=status!=DHRecordDownloadCompleted;
            if (status==DHRecordDownloadCompleted) {
                self->_head=nil; self->_afterCompletion=YES; [self refresh];
            } else if (status==DHRecordDownloadCancelled) {
                self->_head=nil; [self refresh];
            } else if (code==DHRecordCountChanged) {
                self->_head=nil; self->_needsRefresh=YES; [self display:NSLocalizedString(@"Recording count changed. Tap Refresh.",nil)];
            } else {
                self->_head=failed[@"firstFile"];
                if (failed) self->_remaining=[failed[@"fileCount"] integerValue];
                if (code==DHRecordInvalidLocalFile) [self display:NSLocalizedString(@"Invalid local recording. Delete the local copy and retry.",nil)];
                else if (code==DHRecordCRCMismatch) [self display:NSLocalizedString(@"CRC mismatch. Device recording retained.",nil)];
                else [self display:[NSString stringWithFormat:NSLocalizedString(@"rw_record_failed",nil),code]];
            }
        }];
}
- (NSString *)filename:(NSDictionary *)info {
    NSDictionary *f=info[@"firstFile"];
    return [NSString stringWithFormat:@"%@_%@_%04x.bin",f[@"fileId"],f[@"fileSize"],[info[@"fileCrc16"] unsignedIntValue]];
}
@end
