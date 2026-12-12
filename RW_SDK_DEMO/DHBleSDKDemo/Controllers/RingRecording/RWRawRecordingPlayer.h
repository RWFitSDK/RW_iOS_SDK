#import <Foundation/Foundation.h>
@interface RWRawRecordingPlayer : NSObject
@property (nonatomic, copy) void (^finished)(BOOL success);
- (void)play:(NSString *)path;
- (void)stop;
@end
