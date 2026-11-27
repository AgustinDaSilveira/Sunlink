#import <UIKit/UIKit.h>

@interface MouseSettingsViewController : UIViewController

@property(nonatomic, copy) void (^onDone)(void);
@property(nonatomic, copy) void (^applySettings)(void);

+ (UINavigationController *)navigationControllerWithHostCursorControl:(NSNumber *)hostCursorControl
                                                                  done:(void (^)(void))onDone
                                                                 apply:(void (^)(void))apply
                                                     toggleStockCursor:(BOOL (^)(void))toggleStockCursor;

@end
