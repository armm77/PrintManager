#import <AppKit/AppKit.h>
#import "Controllers/PrintManagerController.h"
#import "Models/PMMemory.h"

int main(int argc, const char **argv)
{
    @autoreleasepool {
        NSApplication *app = [NSApplication sharedApplication];
        PrintManagerController *controller = [[PrintManagerController alloc] init];
        [app setDelegate:controller];

        BOOL loaded = [NSBundle loadNibNamed:@"PrintManager" owner:controller];
        if (!loaded) {
            NSLog(@"Unable to load PrintManager.gorm. Verify that Resources/PrintManager.gorm is installed in the application bundle.");
        }

        [app run];
        PM_RELEASE(controller);
    }
    return 0;
}
