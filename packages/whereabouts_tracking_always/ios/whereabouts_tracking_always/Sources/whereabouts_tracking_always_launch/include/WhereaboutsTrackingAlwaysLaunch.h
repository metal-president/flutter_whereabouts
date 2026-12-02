#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/// Calls `+[WhereaboutsTrackingAlwaysPlugin applicationDidLaunch]` when the app
/// has finished launching, also when iOS launches it in the background for a
/// significant location change and no Flutter engine (and so no plugin
/// registration) runs.
@interface WhereaboutsTrackingAlwaysLaunch : NSObject
@end

NS_ASSUME_NONNULL_END
