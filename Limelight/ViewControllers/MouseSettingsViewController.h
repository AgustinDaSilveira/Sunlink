#import <UIKit/UIKit.h>

@interface MouseSettingsViewController : UIViewController

@property(nonatomic, copy) void (^onDone)(void);
@property(nonatomic, copy) void (^applySettings)(void);

+ (UINavigationController *)navigationControllerWithDone:(void (^)(void))onDone
                                                  apply:(void (^)(void))apply;

@end
