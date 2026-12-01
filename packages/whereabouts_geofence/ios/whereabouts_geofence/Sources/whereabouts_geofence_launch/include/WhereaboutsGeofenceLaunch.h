#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/// Calls `+[WhereaboutsGeofencePlugin applicationDidLaunch]` when the app has
/// finished launching, also when iOS launches it in the background for a
/// region event and no Flutter engine (and so no plugin registration) runs.
@interface WhereaboutsGeofenceLaunch : NSObject
@end

NS_ASSUME_NONNULL_END
