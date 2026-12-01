#import "WhereaboutsGeofenceLaunch.h"

#import <UIKit/UIKit.h>
#import <objc/message.h>

@implementation WhereaboutsGeofenceLaunch

+ (void)load {
  // +load runs before main(); the notification comes once the app delegate's
  // application:didFinishLaunchingWithOptions: has returned. iOS delivers
  // region events to a location manager delegate set up at that point.
  [[NSNotificationCenter defaultCenter]
      addObserverForName:UIApplicationDidFinishLaunchingNotification
                  object:nil
                   queue:nil
              usingBlock:^(NSNotification *note) {
                // The plugin is Swift, in another module: found at run time.
                Class plugin = NSClassFromString(@"WhereaboutsGeofencePlugin");
                SEL selector = NSSelectorFromString(@"applicationDidLaunch");
                if ([plugin respondsToSelector:selector]) {
                  ((void (*)(id, SEL))objc_msgSend)(plugin, selector);
                }
              }];
}

@end
