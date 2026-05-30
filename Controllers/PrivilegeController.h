#import <AppKit/AppKit.h>
#import "../Managers/PMCommandRunner.h"

@interface PrivilegeController : NSObject
{
    IBOutlet NSWindow *privilegeWindow;
    IBOutlet NSTextField *titleTextField;
    IBOutlet NSTextField *messageTextField;
    IBOutlet NSTextField *operationTextField;
    IBOutlet NSTextField *targetTextField;
    IBOutlet NSTextField *commandTextField;
    IBOutlet NSPopUpButton *methodPopUpButton;
    IBOutlet NSButton *rememberForSessionButton;
    IBOutlet NSButton *cancelButton;
    IBOutlet NSButton *continueButton;

@private
    NSInteger _modalResult;
    PMCommandPrivilegeMode _selectedPrivilegeMode;
    BOOL _rememberForSession;
}

- (NSInteger)runModalForOperation:(NSString *)operation
                           target:(NSString *)target
                          command:(NSString *)command
                    defaultMode:(PMCommandPrivilegeMode)defaultMode;

- (PMCommandPrivilegeMode)selectedPrivilegeMode;
- (BOOL)rememberForSession;

- (IBAction)cancelPrivilegeRequest:(id)sender;
- (IBAction)continuePrivilegeRequest:(id)sender;

@end
