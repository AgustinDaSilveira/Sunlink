#import <UIKit/UIKit.h>

@interface MouseSettingsViewController : UIViewController

@property(nonatomic, copy) void (^onDone)(void);
@property(nonatomic, copy) void (^applySettings)(void);
// Set during a stream that shows on-screen controls: opens their editor once this sheet closes.
@property(nonatomic, copy) void (^editOnScreenControls)(void);
// Set during a stream without on-screen controls: says why they cannot be arranged.
@property(nonatomic, copy) NSString *onScreenControlsNote;

+ (UINavigationController *)navigationControllerWithHostCursorControl:(NSNumber *)hostCursorControl
                                                                  done:(void (^)(void))onDone
                                                                 apply:(void (^)(void))apply
                                                     toggleStockCursor:(BOOL (^)(void))toggleStockCursor;

@end
