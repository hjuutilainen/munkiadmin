//
//  MACreateNewCategoryController.m
//  MunkiAdmin
//
//  Created by Hannes Juutilainen on 22.4.2014.
//
//

#import "MARequestStringValueController.h"

@interface MARequestStringValueController ()

@end

@implementation MARequestStringValueController

- (id)initWithWindow:(NSWindow *)window
{
    self = [super initWithWindow:window];
    if (self) {
        [self setDefaultValues];
    }
    return self;
}

- (void)setDefaultValues
{
    self.okButtonTitle = NSLocalizedString(@"OK", @"OK button default value");
    self.cancelButtonTitle = NSLocalizedString(@"Cancel", @"Cancel button default value");
    self.stringValue = nil;
    self.titleText = @"";
    self.labelText = NSLocalizedString(@"Title:", @"Label text default value");;
    self.windowTitleText = @"Window";
    self.descriptionText = @"";
}

- (void)windowDidLoad
{
    [super windowDidLoad];
}

- (NSModalResponse)runModalSheetForWindow:(NSWindow *)parentWindow
{
    NSWindow *window = [self window];
    if (parentWindow == nil || parentWindow.attachedSheet != nil) {
        [window center];
        return [NSApp runModalForWindow:window];
    }
    /*
     The modal session keeps the caller's synchronous flow: it returns
     when okAction: or cancelAction: stops it.
     */
    [parentWindow beginSheet:window completionHandler:nil];
    return [NSApp runModalForWindow:window];
}

- (void)endWithResponse:(NSModalResponse)response
{
    NSWindow *window = [self window];
    if (window.sheetParent != nil) {
        [window.sheetParent endSheet:window returnCode:response];
    } else {
        [window orderOut:nil];
    }
    [NSApp stopModalWithCode:response];
}

- (IBAction)okAction:(id)sender
{
    [self endWithResponse:NSModalResponseOK];
}

- (IBAction)cancelAction:(id)sender
{
    [self endWithResponse:NSModalResponseCancel];
}

@end
