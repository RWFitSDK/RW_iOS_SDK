#import "RWRawRecordingPlayer.h"
#import <AudioToolbox/AudioToolbox.h>
#import <AVFoundation/AVFoundation.h>

// Decode fixed 40-byte / 20-ms Opus packets through AudioQueue. No Ogg or PCM temporary file.
@implementation RWRawRecordingPlayer {
    AudioQueueRef _queue;
    FILE *_input;
    BOOL _eof;
    BOOL _sessionActive;
    NSUInteger _generation;
    dispatch_queue_t _worker, _events;
    NSUInteger _request, _activeRequest; // UI token vs. the token owned by the audio worker.
}
- (instancetype)init {
    if ((self=[super init])) {
        _worker=dispatch_queue_create("recording.playback",DISPATCH_QUEUE_SERIAL);
        _events=dispatch_queue_create("recording.audioqueue.callbacks",DISPATCH_QUEUE_SERIAL);
    }
    return self;
}
- (void)dispose {
    ++_generation;
    AudioQueueRef q=_queue; _queue=NULL;
    if (q) { AudioQueueStop(q,true); AudioQueueDispose(q,true); }
    if (_input) { fclose(_input); _input=NULL; }
    if (_sessionActive) {
        _sessionActive = NO;
        NSError *error = nil;
        if (![AVAudioSession.sharedInstance setActive:NO withOptions:AVAudioSessionSetActiveOptionNotifyOthersOnDeactivation error:&error])
            NSLog(@"Recording playback session deactivation failed: %@", error);
    }
}
- (void)stop { ++_request; dispatch_async(_worker,^{ [self dispose]; }); }
- (void)dealloc { [self dispose]; }
- (void)finish:(BOOL)ok {
    NSUInteger request=_activeRequest; [self dispose];
    dispatch_async(dispatch_get_main_queue(),^{ if (request==self->_request && self.finished) self.finished(ok); });
}
- (BOOL)fill:(AudioQueueBufferRef)buf {
    size_t n=fread(buf->mAudioData,1,buf->mAudioDataBytesCapacity,_input);
    if (ferror(_input) || n%40) return NO;
    _eof=feof(_input);
    if (!n) return YES;
    buf->mAudioDataByteSize=(UInt32)n;
    buf->mPacketDescriptionCount=(UInt32)n/40;
    for (UInt32 i=0;i<n/40;i++) buf->mPacketDescriptions[i]=(AudioStreamPacketDescription){i*40,960,40};
    return AudioQueueEnqueueBuffer(_queue,buf,0,NULL)==noErr;
}
- (void)waitForDrain:(NSUInteger)generation {
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW,100*NSEC_PER_MSEC),_worker,^{
        if (self->_generation!=generation) return;
        UInt32 running=0, size=sizeof(running);
        OSStatus err=AudioQueueGetProperty(self->_queue,kAudioQueueProperty_IsRunning,&running,&size);
        if (err || !running) [self finish:err==noErr]; else [self waitForDrain:generation];
    });
}
- (void)play:(NSString *)path {
    NSUInteger request=++_request;
    dispatch_async(_worker,^{ self->_activeRequest=request; [self begin:path]; });
}
- (void)begin:(NSString *)path {
    [self dispose]; _eof=NO;
    NSUInteger token=_generation;
    _input=fopen(path.fileSystemRepresentation,"rb");
    UInt64 len=[[NSFileManager.defaultManager attributesOfItemAtPath:path error:nil] fileSize];
    if (!_input || !len || len%40) { [self finish:NO]; return; }
    AVAudioSession *session = AVAudioSession.sharedInstance;
    NSError *error = nil;
    if (![session setCategory:AVAudioSessionCategoryPlayback mode:AVAudioSessionModeDefault options:0 error:&error] ||
        ![session setActive:YES error:&error]) {
        NSLog(@"Recording playback session activation failed: %@", error);
        [self finish:NO]; return;
    }
    _sessionActive = YES;
    AudioStreamBasicDescription fmt={.mSampleRate=48000,.mFormatID=kAudioFormatOpus,.mFramesPerPacket=960,.mChannelsPerFrame=1};
    __weak typeof(self) weakSelf=self;
    __block BOOL draining=NO;
    OSStatus err=AudioQueueNewOutputWithDispatchQueue(&_queue,&fmt,0,_events,^(AudioQueueRef q,AudioQueueBufferRef buf) {
        typeof(self) owner=weakSelf;
        if (!owner) return;
        // Start/stop can wait for an AudioQueue callback. Never run them on its callback queue.
        dispatch_async(owner->_worker,^{
            if (owner->_generation!=token || draining) return;
            if (!owner->_eof && ![owner fill:buf]) { draining=YES; [owner finish:NO]; return; }
            if (owner->_eof) {
                draining=YES;
                if (AudioQueueStop(q,false)!=noErr) [owner finish:NO];
                else [owner waitForDrain:token];
            }
        });
    });
    for (int i=0;i<3 && !_eof && err==noErr;i++) {
        AudioQueueBufferRef buf=NULL;
        err=AudioQueueAllocateBufferWithPacketDescriptions(_queue,40*10,10,&buf);
        if (!err && ![self fill:buf]) err=-1;
    }
    if (err || AudioQueueStart(_queue,NULL)) [self finish:NO];
}
@end
