#import <Foundation/Foundation.h>

// Main-thread coordinator. Only CRC reads use a background queue.
@interface RWRecordingDownload : NSObject
@property (nonatomic, copy) void (^changed)(void);
@property (nonatomic, copy, readonly) NSDictionary *head;
@property (nonatomic, readonly) NSInteger remaining;
@property (nonatomic, readonly) NSInteger percent;
@property (nonatomic, readonly) BOOL busy, retry, needsRefresh;
@property (nonatomic, readonly, getter=isDownloading) BOOL downloading;
@property (nonatomic, readonly, getter=isCancelling) BOOL cancelling;
@property (nonatomic, copy, readonly) NSString *message, *protectedPath;
+ (NSString *)directory;
- (void)refresh;
- (void)start;
- (void)requestCancel; // Stay on page until the SDK finishes.
- (void)cancel;
- (void)countPushed:(NSInteger)count;
@end
