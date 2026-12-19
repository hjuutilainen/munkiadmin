//
//  MACreateNewCategoryController.h
//  MunkiAdmin
//
//  Created by Hannes Juutilainen on 22.4.2014.
//
//

#import <Cocoa/Cocoa.h>

@interface MARequestStringValueController : NSWindowController

@property (strong) NSString *titleText;
@property (strong) NSString *descriptionText;
@property (strong) NSString *labelText;
@property (strong) NSString *stringValue;
@property (strong) NSString *windowTitleText;
@property (strong) NSString *okButtonTitle;
@property (strong) NSString *cancelButtonTitle;

- (void)setDefaultValues;

/*
 Shows the panel as a sheet on parentWindow and returns NSModalResponseOK
 or NSModalResponseCancel once it is closed, like runModalForWindow:.
 Without a parent window, or when it already has a sheet, the panel is a
 centered modal window instead.
 */
- (NSModalResponse)runModalSheetForWindow:(NSWindow *)parentWindow;

- (IBAction)okAction:(id)sender;
- (IBAction)cancelAction:(id)sender;

@end
