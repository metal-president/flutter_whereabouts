#import "WhereaboutsTrackingAlwaysLaunch.h"

#import <UIKit/UIKit.h>
#import <objc/message.h>

@implementation WhereaboutsTrackingAlwaysLaunch

+ (void)load {
  // +load runs before main(); the notification comes once the app delegate's
  // application:didFinishLaunchingWithOptions: has returned. iOS delivers
  // location events to a location manager set up at that point.
  [[NSNotificationCenter defaultCenter]
      addObserverForName:UIApplicationDidFinishLaunchingNotification
                  object:nil
                   queue:nil
              usingBlock:^(NSNotification *note) {
                // The plugin is Swift, in another module: found at run time.
                Class plugin = NSClassFromString(@"WhereaboutsTrackingAlwaysPlugin");
                SEL selector = NSSelectorFromString(@"applicationDidLaunch");
                if ([plugin respondsToSelector:selector]) {
                  ((void (*)(id, SEL))objc_msgSend)(plugin, selector);
                }
              }];
}

@end
