//
//  AdvancedPackageEditor.m
//  MunkiAdmin
//
//  Created by Juutilainen Hannes on 19.12.2011.
//

#import "MAAdvancedPackageEditor.h"
#import "DataModelHeaders.h"
#import "MAMunkiAdmin_AppDelegate.h"
#import "MAMunkiRepositoryManager.h"
#import "MAMunkiOperation.h"
#import "MASelectPkginfoItemsWindow.h"
#import "MAPackageNameEditor.h"
#import "MAInstallsItemEditor.h"
#import "MACoreDataManager.h"
#import "MARequestStringValueController.h"
#import "MAIconEditor.h"
#import "MAArchitecturesChecklist.h"
#import "MACatalogsChecklist.h"
#import "MAChecklistBox.h"
#import "MAExternalScriptEditSession.h"
#import "MATableBox.h"
#import "CocoaLumberjack.h"


@interface MAPackageScriptSlot : NSObject
@property (copy) NSString *pkginfoKey;
@property (copy) NSString *tempProperty;
@property (copy) NSString *enabledProperty;
@property (strong) NSArray<NSTextView *> *textViews;
@property (strong) NSMutableArray<NSTextField *> *statusFields;
@property (strong) NSMutableArray<NSButton *> *editButtons;
// State when the external session started, used to tell an untouched
// external file from a real edit
@property (copy) NSString *externalSeedContents;
@property (copy) NSString *originalText;
@property (assign) BOOL originalEnabled;
@property (assign) BOOL enabledByExternalEdit;
@end

@implementation MAPackageScriptSlot
@end

static void *MAScriptEnabledObservationContext = &MAScriptEnabledObservationContext;

NSString * const MAPackageEditorTabBasicInfo = @"basicInfo";
NSString * const MAPackageEditorTabContents = @"contents";
NSString * const MAPackageEditorTabRequirements = @"requirements";
NSString * const MAPackageEditorTabInstallation = @"installation";
NSString * const MAPackageEditorTabBlockingApps = @"blockingApps";
NSString * const MAPackageEditorTabUninstall = @"uninstall";
NSString * const MAPackageEditorTabScripts = @"scripts";
NSString * const MAPackageEditorTabAlerts = @"alerts";
NSString * const MAPackageEditorTabAdvanced = @"advanced";

DDLogLevel ddLogLevel;

#define kMinSplitViewWidth      300.0f

@interface MAAdvancedPackageEditor () <MAExternalScriptEditSessionDelegate>
// Catalogs and supported architectures as checkboxes, shared with the
// package inspector
@property (strong) MACatalogsChecklist *catalogsChecklist;
@property (strong) MAArchitecturesChecklist *architecturesChecklist;
@property (strong) NSMutableDictionary<NSString *, MAExternalScriptEditSession *> *externalScriptSessions;
@property (strong) NSMutableDictionary<NSString *, MAPackageScriptSlot *> *scriptSlotsByKey;
@property (assign) BOOL observingScriptEnabledKeys;
@property (assign) BOOL applyingExternalScriptContents;
@property (strong) NSPopover *blockingApplicationsHelpPopover;
@end

@implementation MAAdvancedPackageEditor

/*
 macOS versions offered for minimum_os_version and maximum_os_version,
 newest first. Also used by the package inspector.
 */
+ (NSArray *)knownOSVersions
{
    NSSortDescriptor *osVersionSorter = [NSSortDescriptor sortDescriptorWithKey:nil
                                                                     ascending:NO 
                                                                      selector:@selector(localizedStandardCompare:)];
    
    NSArray *versions = @[@"10.5", @"10.5.8",
                          @"10.6", @"10.6.8",
                          @"10.7", @"10.7.5",
                          @"10.8", @"10.8.5",
                          @"10.9", @"10.9.5",
                          @"10.10", @"10.10.5",
                          @"10.11", @"10.11.6",
                          @"10.12", @"10.12.6",
                          @"10.13", @"10.13.6",
                          @"10.14", @"10.14.6",
                          @"10.15", @"10.15.7",
                          @"11.0", @"11.7.10",
                          @"12.0", @"12.7.6",
                          @"13.0", @"13.7.8",
                          @"14.0", @"14.8.9",
                          @"15.0", @"15.8.3",
                          @"26.0", @"26.7.3",
                          @"27.0", @"27.2.1"];
    return [versions sortedArrayUsingDescriptors:@[osVersionSorter]];
}

NSString *installsPboardType = @"installsPboardType";
NSString *itemsToCopyPboardType = @"itemsToCopyPboardType";
NSString *receiptsPboardType = @"receiptsPboardType";
NSString *installerChoicesXMLPboardType = @"installerChoicesXMLPboardType";
NSString *installerEnvironmentPboardType = @"installerEnvironmentPboardType";
NSString *stringObjectPboardType = @"stringObjectPboardType";


- (NSUndoManager*)windowWillReturnUndoManager:(NSWindow*)window
{
    if (!undoManager) {
        undoManager = [[NSUndoManager alloc] init];
    }
    return undoManager;
}


- (void)beginEditSessionWithObject:(PackageMO *)aPackage delegate:(id)modalDelegate
{
    [self beginEditSessionWithObject:aPackage delegate:modalDelegate tabIdentifier:nil];
}

- (void)beginEditSessionWithObject:(PackageMO *)aPackage delegate:(id)modalDelegate tabIdentifier:(NSString *)tabIdentifier
{
    self.pkginfoToEdit = aPackage;
    self.delegate = modalDelegate;
    
    /*
     Load the window first: windowDidLoad selects the first tab, and the
     modal session below blocks until the editor closes, so the tab has to
     be picked here.
     */
    [self window];
    NSInteger tabIndex = 0;
    if (tabIdentifier != nil) {
        NSInteger identifiedIndex = [self.mainTabView indexOfTabViewItemWithIdentifier:tabIdentifier];
        if (identifiedIndex != NSNotFound) {
            tabIndex = identifiedIndex;
        }
    }
    [self.mainTabView selectTabViewItemAtIndex:tabIndex];
    
    [self updateDatePickerTimeZone];
    
    [self setDefaultValuesFromPackage:self.pkginfoToEdit];
    
    [NSApp runModalForWindow:self.window];
}

- (void)packageNameEditorDidFinish:(id)sender returnCode:(NSModalResponse)returnCode object:(id)object
{
    NSManagedObjectContext *mainContext = [(MAMunkiAdmin_AppDelegate *)[NSApp delegate] managedObjectContext];
    [[mainContext undoManager] endUndoGrouping];
    if (returnCode == NSModalResponseOK) return;
    [[mainContext undoManager] undoNestedGroup];
}


- (void)renameCurrentPackage
{
    NSManagedObjectContext *mainContext = [(MAMunkiAdmin_AppDelegate *)[NSApp delegate] managedObjectContext];
    [[mainContext undoManager] beginUndoGrouping];
    self.packageNameEditor.packageToRename = self.pkginfoToEdit;
    [self.packageNameEditor configureRenameOperation];
    [self.window beginSheet:[self.packageNameEditor window] completionHandler:^(NSModalResponse returnCode) {
        [self packageNameEditorDidFinish:self.packageNameEditor returnCode:returnCode object:nil];
    }];
}

- (IBAction)renameCurrentPackageAction:(id)sender
{
    [self renameCurrentPackage];
}

- (void)addRequiresItemSheetDidEnd:(id)sheet returnCode:(NSModalResponse)returnCode object:(id)object
{
    DDLogVerbose(@"%@", NSStringFromSelector(_cmd));
    if (returnCode == NSModalResponseCancel) return;
    
    for (StringObjectMO *selectedItem in [pkginfoSelector selectionAsStringObjects]) {
        selectedItem.typeString = @"requires";
        [self.pkginfoToEdit addRequirementsObject:selectedItem];
    }
}

- (IBAction)addRequiresItemAction:(id)sender
{
    [self.window beginSheet:pkginfoSelector.window completionHandler:^(NSModalResponse returnCode) {
        [self addRequiresItemSheetDidEnd:self->pkginfoSelector returnCode:returnCode object:nil];
    }];
}

- (void)addUpdateForItemSheetDidEnd:(id)sheet returnCode:(NSModalResponse)returnCode object:(id)object
{
    DDLogVerbose(@"%@", NSStringFromSelector(_cmd));
    if (returnCode == NSModalResponseCancel) return;
    
    for (StringObjectMO *selectedItem in [pkginfoSelector selectionAsStringObjects]) {
        selectedItem.typeString = @"updateFor";
        [self.pkginfoToEdit addUpdateForObject:selectedItem];
    }
}

- (IBAction)addUpdateForItem:(id)sender
{
    [self.window beginSheet:pkginfoSelector.window completionHandler:^(NSModalResponse returnCode) {
        [self addUpdateForItemSheetDidEnd:self->pkginfoSelector returnCode:returnCode object:nil];
    }];
}

- (void)installsItemEditorDidFinish:(id)sender returnCode:(NSModalResponse)returnCode object:(id)object
{
    NSManagedObjectContext *mainContext = [(MAMunkiAdmin_AppDelegate *)[NSApp delegate] managedObjectContext];
    [[mainContext undoManager] endUndoGrouping];
    if (returnCode == NSModalResponseOK) return;
    [[mainContext undoManager] undoNestedGroup];
}

- (void)editInstallsItem
{
    if ([[self.installsItemsController selectedObjects] count] == 0) {
        return;
    }
    InstallsItemMO *selected = [[self.installsItemsController selectedObjects] objectAtIndex:0];
    if (!selected) {
        return;
    }
    [[[(MAMunkiAdmin_AppDelegate *)[NSApp delegate] managedObjectContext] undoManager] beginUndoGrouping];
    self.installsItemEditor.itemToEdit = selected;
    [self.window beginSheet:[self.installsItemEditor window] completionHandler:^(NSModalResponse returnCode) {
        [self installsItemEditorDidFinish:self.installsItemEditor returnCode:returnCode object:nil];
    }];
    [self.installsItemEditor updateVersionComparisonKeys];
    
    
}

- (void)installsItemDidFinish:(NSDictionary *)pkginfoPlist
{
    NSManagedObjectContext *moc = [(MAMunkiAdmin_AppDelegate *)[NSApp delegate] managedObjectContext];
	NSDictionary *installsItemProps = [[pkginfoPlist objectForKey:@"installs"] objectAtIndex:0];
	if (installsItemProps != nil) {
		DDLogDebug(@"Got new dictionary from makepkginfo");
        InstallsItemMO *newInstallsItem = [[MACoreDataManager sharedManager] createInstallsItemFromDictionary:installsItemProps inManagedObjectContext:moc];
        [self.pkginfoToEdit addInstallsItemsObject:newInstallsItem];
	} else {
		DDLogError(@"Error. Got nil from makepkginfo");
	}
    
}

- (IBAction)addInstallsItemFromDiskAction:(id)sender
{
    DDLogVerbose(@"%@", NSStringFromSelector(_cmd));
	if ([[MAMunkiRepositoryManager sharedManager] makepkginfoInstalled]) {
        MAMunkiAdmin_AppDelegate *appDelegate = (MAMunkiAdmin_AppDelegate *)[NSApp delegate];
		NSArray *filesToAdd = [appDelegate chooseFiles];
		if (filesToAdd) {
			DDLogDebug(@"Adding %lu installs items", (unsigned long)[filesToAdd count]);
			for (NSURL *fileToAdd in filesToAdd) {
				if (fileToAdd != nil) {
					MAMunkiOperation *theOp = [MAMunkiOperation installsItemFromURL:fileToAdd];
					theOp.delegate = self;
					[[appDelegate operationQueue] addOperation:theOp];
				}
			}
		}
	} else {
		DDLogError(@"Can't find %@", [[NSUserDefaults standardUserDefaults] stringForKey:@"makepkginfoPath"]);
	}
}

- (IBAction)createNewInstallsItem:(id)sender
{
    NSManagedObjectContext *moc = [(MAMunkiAdmin_AppDelegate *)[NSApp delegate] managedObjectContext];
    InstallsItemMO *newInstallsItem = [NSEntityDescription insertNewObjectForEntityForName:@"InstallsItem" inManagedObjectContext:moc];
    newInstallsItem.munki_path = @"/Applications/Application.app";
    newInstallsItem.munki_type = @"application";
    newInstallsItem.munki_CFBundleIdentifier = @"com.example.application";
    newInstallsItem.munki_CFBundleName = @"Application.app";
    newInstallsItem.munki_CFBundleShortVersionString = @"1.0";
    newInstallsItem.munki_CFBundleVersion = @"1001";
    newInstallsItem.munki_version_comparison_key = @"CFBundleShortVersionString";
    [self.pkginfoToEdit addInstallsItemsObject:newInstallsItem];
}


- (void)createNewCategory
{
    [self.createNewCategoryController setDefaultValues];
    self.createNewCategoryController.windowTitleText = NSLocalizedString(@"New Category", @"");
    self.createNewCategoryController.titleText = NSLocalizedString(@"New Category", @"");
    self.createNewCategoryController.okButtonTitle = NSLocalizedString(@"Create", @"");
    self.createNewCategoryController.labelText = NSLocalizedString(@"Name:", @"");
    self.createNewCategoryController.descriptionText = NSLocalizedString(@"Enter name for new category. The category is written in to the pkginfo files and empty categories will not be saved when MunkiAdmin quits.", @"");
    NSInteger result = [self.createNewCategoryController runModalSheetForWindow:self.window];
    
    if (result == NSModalResponseOK) {
        MACoreDataManager *cdManager = [MACoreDataManager sharedManager];
        MAMunkiAdmin_AppDelegate *appDelegate = (MAMunkiAdmin_AppDelegate *)[NSApp delegate];
        NSManagedObjectContext *mainContext = [appDelegate managedObjectContext];
        CategoryMO *newCategory = [cdManager createCategoryWithTitle:self.createNewCategoryController.stringValue
                                                                      inManagedObjectContext:mainContext];
        [self.categoriesArrayController prepareContent];
        
        if (newCategory != nil) {
            self.pkginfoToEdit.category = newCategory;
            self.pkginfoToEdit.hasUnstagedChangesValue = YES;
        }
        
        [cdManager configureSourceListCategoriesSection:mainContext];
        [appDelegate updateSourceList];
        
    }
    [self.createNewCategoryController setDefaultValues];
}

- (IBAction)createNewCategoryAction:(id)sender
{
    [self createNewCategory];
}


- (void)createNewDeveloper
{
    [self.createNewDeveloperController setDefaultValues];
    self.createNewDeveloperController.windowTitleText = NSLocalizedString(@"New Developer", @"");
    self.createNewDeveloperController.titleText = NSLocalizedString(@"New Developer", @"");
    self.createNewDeveloperController.okButtonTitle = NSLocalizedString(@"Create", @"");
    self.createNewDeveloperController.labelText = NSLocalizedString(@"Name:", @"");
    self.createNewDeveloperController.descriptionText = NSLocalizedString(@"Enter name for new developer. The developer is written in to the pkginfo files and empty developers will not be saved when MunkiAdmin quits.", @"");
    NSInteger result = [self.createNewDeveloperController runModalSheetForWindow:self.window];
    
    if (result == NSModalResponseOK) {
        MACoreDataManager *cdManager = [MACoreDataManager sharedManager];
        MAMunkiAdmin_AppDelegate *appDelegate = (MAMunkiAdmin_AppDelegate *)[NSApp delegate];
        NSManagedObjectContext *mainContext = [appDelegate managedObjectContext];
        DeveloperMO *newDeveloper = [cdManager createDeveloperWithTitle:self.createNewDeveloperController.stringValue
                                                                         inManagedObjectContext:mainContext];
        [self.developersArrayController prepareContent];
        
        if (newDeveloper != nil) {
            self.pkginfoToEdit.developer = newDeveloper;
            self.pkginfoToEdit.hasUnstagedChangesValue = YES;
        }
        [cdManager configureSourceListDevelopersSection:mainContext];
        [appDelegate updateSourceList];
    }
    
    [self.createNewDeveloperController setDefaultValues];
}

- (IBAction)createNewDeveloperAction:(id)sender
{
    [self createNewDeveloper];
}

# pragma mark -
# pragma mark Launch arguments (Munki 7.4 blocking_applications_with_launch_args)

- (StringObjectMO *)blockingApplicationForLaunchArguments
{
    NSArray *selected = [self.blockingApplicationsArrayController selectedObjects];
    return ([selected count] == 1) ? selected[0] : nil;
}

/*
 Show the launch arguments of the selected blocking application in a sheet.
 The arguments are edited directly, inside an undo group of their own:
 OK keeps the changes, to be saved or discarded together with the rest of
 the pkginfo, and Cancel undoes the group.

 The application name is edited through a copy and applied on OK.
 Binding the field straight to the selected application does not work:
 the list is sorted by name and re-sorts on every change, which resets
 the field while typing.
 */
- (IBAction)editLaunchArgumentsAction:(id)sender
{
    StringObjectMO *application = [self blockingApplicationForLaunchArguments];
    if (!application) {
        NSBeep();
        return;
    }
    self.temp_launch_args_application_name = application.title;
    NSManagedObjectContext *moc = application.managedObjectContext;
    [moc processPendingChanges];
    [[moc undoManager] beginUndoGrouping];
    [self.window beginSheet:self.launchArgumentsSheet completionHandler:nil];
}

- (void)endLaunchArgumentsSheetKeepingChanges:(BOOL)keepChanges
{
    // Commit an argument still being typed
    [self.launchArgumentsSheet makeFirstResponder:nil];
    StringObjectMO *application = [self blockingApplicationForLaunchArguments];
    NSManagedObjectContext *moc = [(MAMunkiAdmin_AppDelegate *)[NSApp delegate] managedObjectContext];
    [moc processPendingChanges];
    [[moc undoManager] endUndoGrouping];
    if (keepChanges) {
        NSString *newName = self.temp_launch_args_application_name;
        if ([newName length] > 0 && ![newName isEqualToString:application.title]) {
            application.title = newName;
        }
    } else {
        [[moc undoManager] undoNestedGroup];
        [self.launchArgumentsArrayController rearrangeObjects];
    }
    [application launchArgumentsDidChange];
    [self.window endSheet:self.launchArgumentsSheet];
}

- (IBAction)okLaunchArgumentsSheetAction:(id)sender
{
    [self endLaunchArgumentsSheetKeepingChanges:YES];
}

- (IBAction)cancelLaunchArgumentsSheetAction:(id)sender
{
    [self endLaunchArgumentsSheetKeepingChanges:NO];
}

/*
 The "?" button on the Blocking Apps tab. The explanation used to be a
 label above the list.
 */
- (IBAction)showBlockingApplicationsHelpAction:(id)sender
{
    if (self.blockingApplicationsHelpPopover.isShown) {
        [self.blockingApplicationsHelpPopover close];
        return;
    }
    if (self.blockingApplicationsHelpPopover == nil) {
        NSString *helpText = NSLocalizedString(@"Applications that must be quit before the item is installed.\n\n"
                                               "With Munki 7.4 or later, an application can also have launch arguments. When Managed Software Center quits the application for an update and the user chooses to reopen it, the arguments are passed to it. Double-click an application to edit its launch arguments.\n\n"
                                               "Applications with launch arguments are saved in blocking_applications_with_launch_args, the others in blocking_applications.",
                                               @"Package editor blocking applications help");
        NSString *linkText = NSLocalizedString(@"Launch arguments for relaunched applications", @"Package editor blocking applications help link");
        NSURL *linkURL = [NSURL URLWithString:@"https://github.com/munki/munki/wiki/Launch-arguments-for-relaunched-applications"];
        NSFont *font = [NSFont systemFontOfSize:[NSFont smallSystemFontSize]];
        NSMutableAttributedString *attributedHelp = [[NSMutableAttributedString alloc] initWithString:[helpText stringByAppendingString:@"\n\n"]
                                                                                           attributes:@{NSFontAttributeName: font,
                                                                                                        NSForegroundColorAttributeName: [NSColor labelColor]}];
        [attributedHelp appendAttributedString:[[NSAttributedString alloc] initWithString:linkText
                                                                               attributes:@{NSFontAttributeName: font,
                                                                                            NSLinkAttributeName: linkURL}]];

        /*
         A label shows links as plain text unless it is selectable, and
         only makes them clickable on the first click when it also allows
         editing text attributes.
         */
        NSTextField *label = [NSTextField wrappingLabelWithString:@""];
        label.translatesAutoresizingMaskIntoConstraints = NO;
        label.selectable = YES;
        label.allowsEditingTextAttributes = YES;
        label.attributedStringValue = attributedHelp;
        label.preferredMaxLayoutWidth = 340.0;

        NSView *content = [[NSView alloc] init];
        [content addSubview:label];
        [NSLayoutConstraint activateConstraints:@[
            [label.topAnchor constraintEqualToAnchor:content.topAnchor constant:14.0],
            [label.leadingAnchor constraintEqualToAnchor:content.leadingAnchor constant:14.0],
            [label.trailingAnchor constraintEqualToAnchor:content.trailingAnchor constant:-14.0],
            [label.bottomAnchor constraintEqualToAnchor:content.bottomAnchor constant:-14.0],
            [label.widthAnchor constraintEqualToConstant:340.0],
        ]];

        NSViewController *viewController = [[NSViewController alloc] init];
        viewController.view = content;
        NSPopover *popover = [[NSPopover alloc] init];
        popover.contentViewController = viewController;
        popover.behavior = NSPopoverBehaviorTransient;
        self.blockingApplicationsHelpPopover = popover;
    }
    NSView *button = sender;
    [self.blockingApplicationsHelpPopover showRelativeToRect:button.bounds ofView:button preferredEdge:NSRectEdgeMaxY];
}

- (void)selectAndEditLaunchArgument:(LaunchArgumentMO *)argument editing:(BOOL)beginEditing
{
    [self.launchArgumentsArrayController rearrangeObjects];
    [self.launchArgumentsArrayController setSelectedObjects:@[argument]];
    NSUInteger row = [[self.launchArgumentsArrayController arrangedObjects] indexOfObject:argument];
    if (row != NSNotFound) {
        [self.launchArgumentsTableView scrollRowToVisible:(NSInteger)row];
        if (beginEditing) {
            [self.launchArgumentsTableView editColumn:0 row:(NSInteger)row withEvent:nil select:YES];
        }
    }
}

/*
 Append a new, empty launch argument and start editing it. Arguments are
 ordered, so a new one always goes last.
 */
- (IBAction)addLaunchArgumentAction:(id)sender
{
    /*
     Commit an argument still being typed. Selecting the new row would
     otherwise end the edit and drop the text.
     */
    [self.launchArgumentsSheet makeFirstResponder:nil];
    StringObjectMO *application = [self blockingApplicationForLaunchArguments];
    if (!application) {
        return;
    }
    LaunchArgumentMO *newArgument = [NSEntityDescription insertNewObjectForEntityForName:@"LaunchArgument"
                                                                  inManagedObjectContext:application.managedObjectContext];
    newArgument.munki_argument = @"";
    newArgument.originalIndex = @([application nextLaunchArgumentIndex]);
    newArgument.blockingApplication = application;
    [self selectAndEditLaunchArgument:newArgument editing:YES];
}

/*
 Swap the selected argument with its neighbour. offset is -1 for up
 and 1 for down.
 */
- (void)moveSelectedLaunchArgumentBy:(NSInteger)offset
{
    [self.launchArgumentsSheet makeFirstResponder:nil];
    NSArray *arranged = [self.launchArgumentsArrayController arrangedObjects];
    LaunchArgumentMO *selected = [[self.launchArgumentsArrayController selectedObjects] firstObject];
    if (!selected) {
        return;
    }
    NSInteger row = (NSInteger)[arranged indexOfObject:selected];
    NSInteger otherRow = row + offset;
    if (otherRow < 0 || otherRow >= (NSInteger)[arranged count]) {
        NSBeep();
        return;
    }
    // Renumber first so that the indexes are unique, then swap
    [arranged enumerateObjectsUsingBlock:^(LaunchArgumentMO *argument, NSUInteger idx, BOOL *stop) {
        argument.originalIndex = @(idx);
    }];
    LaunchArgumentMO *other = arranged[(NSUInteger)otherRow];
    selected.originalIndex = @(otherRow);
    other.originalIndex = @(row);
    [self selectAndEditLaunchArgument:selected editing:NO];
}

- (IBAction)moveLaunchArgumentUpAction:(id)sender
{
    [self moveSelectedLaunchArgumentBy:-1];
}

- (IBAction)moveLaunchArgumentDownAction:(id)sender
{
    [self moveSelectedLaunchArgumentBy:1];
}


#pragma mark - External script editor

- (NSURL *)preferredExternalScriptEditorURL
{
    NSString *path = [[NSUserDefaults standardUserDefaults] stringForKey:MAExternalScriptEditorPathDefaultsKey];
    if (path.length == 0) {
        return nil;
    }
    if (![[NSFileManager defaultManager] fileExistsAtPath:path]) {
        return nil;
    }
    return [NSURL fileURLWithPath:path isDirectory:YES];
}

- (MAPackageScriptSlot *)makeSlotWithKey:(NSString *)key
                            tempProperty:(NSString *)tempProperty
                        enabledProperty:(NSString *)enabledProperty
                              textViews:(NSArray<NSTextView *> *)textViews
{
    MAPackageScriptSlot *slot = [[MAPackageScriptSlot alloc] init];
    slot.pkginfoKey = key;
    slot.tempProperty = tempProperty;
    slot.enabledProperty = enabledProperty;
    slot.textViews = textViews;
    slot.statusFields = [NSMutableArray array];
    slot.editButtons = [NSMutableArray array];
    return slot;
}

- (NSButton *)enableCheckboxForSlot:(MAPackageScriptSlot *)slot inView:(NSView *)host
{
    for (NSView *view in host.subviews) {
        if (![view isKindOfClass:[NSButton class]]) {
            continue;
        }
        NSDictionary *info = [view infoForBinding:NSValueBinding];
        if ([info[NSObservedKeyPathKey] isEqualToString:slot.enabledProperty]) {
            return (NSButton *)view;
        }
    }
    return nil;
}

- (void)installExternalEditorChromeForSlot:(MAPackageScriptSlot *)slot onTextView:(NSTextView *)textView
{
    NSScrollView *scrollView = textView.enclosingScrollView;
    NSView *host = scrollView.superview;
    if (!host) {
        return;
    }
    
    NSButton *button = [NSButton buttonWithTitle:NSLocalizedString(@"Edit in External Editor", @"")
                                          target:self
                                          action:@selector(editScriptInExternalEditorAction:)];
    button.translatesAutoresizingMaskIntoConstraints = NO;
    button.controlSize = NSControlSizeSmall;
    button.font = [NSFont systemFontOfSize:[NSFont smallSystemFontSize]];
    button.identifier = slot.pkginfoKey;
    
    NSTextField *status = [NSTextField labelWithString:@""];
    status.translatesAutoresizingMaskIntoConstraints = NO;
    status.font = [NSFont systemFontOfSize:[NSFont smallSystemFontSize]];
    status.textColor = [NSColor secondaryLabelColor];
    status.alignment = NSTextAlignmentRight;
    status.lineBreakMode = NSLineBreakByTruncatingMiddle;
    [status setContentCompressionResistancePriority:NSLayoutPriorityDefaultLow
                                     forOrientation:NSLayoutConstraintOrientationHorizontal];
    
    [host addSubview:status];
    [host addSubview:button];
    
    /*
     Each script view has its enable checkbox sitting on the top edge of the
     text view, with free space to its right. Put the button in that row,
     centered on the checkbox and aligned with the text view's right edge.
     The button is taller than the checkbox, so move the row down a little
     (clearing the uninstall method field above it in the uninstall views)
     and leave a gap between the row and the text view.
     */
    NSButton *checkbox = [self enableCheckboxForSlot:slot inView:host];
    CGFloat rowOffset = checkbox ? 4.0 : 0.0;
    if (checkbox) {
        NSRect checkboxFrame = checkbox.frame;
        checkboxFrame.origin.y -= rowOffset;
        checkbox.frame = checkboxFrame;
    }
    NSRect scrollFrame = scrollView.frame;
    scrollFrame.size.height -= rowOffset + 8.0;
    scrollView.frame = scrollFrame;
    NSMutableArray *constraints = [NSMutableArray arrayWithArray:@[
        [button.trailingAnchor constraintEqualToAnchor:scrollView.trailingAnchor],
        [status.trailingAnchor constraintEqualToAnchor:button.leadingAnchor constant:-8.0],
        [status.centerYAnchor constraintEqualToAnchor:button.centerYAnchor],
    ]];
    if (checkbox) {
        [constraints addObject:[button.centerYAnchor constraintEqualToAnchor:checkbox.centerYAnchor]];
        [constraints addObject:[status.leadingAnchor constraintGreaterThanOrEqualToAnchor:checkbox.trailingAnchor constant:8.0]];
    } else {
        DDLogError(@"No enable checkbox found for %@, placing the external editor button above the text view", slot.pkginfoKey);
        [constraints addObject:[button.bottomAnchor constraintEqualToAnchor:scrollView.topAnchor constant:-4.0]];
        [constraints addObject:[status.leadingAnchor constraintGreaterThanOrEqualToAnchor:scrollView.leadingAnchor]];
    }
    [NSLayoutConstraint activateConstraints:constraints];
    
    [slot.statusFields addObject:status];
    [slot.editButtons addObject:button];
}

- (void)buildScriptSlotsAndChrome
{
    self.scriptSlotsByKey = [NSMutableDictionary dictionary];
    self.externalScriptSessions = [NSMutableDictionary dictionary];
    
    NSArray *defs = @[
        @[@"preinstall_script", @"temp_preinstall_script", @"temp_preinstall_script_enabled", @[self.preinstallScriptTextView]],
        @[@"postinstall_script", @"temp_postinstall_script", @"temp_postinstall_script_enabled", @[self.postinstallScriptTextView]],
        @[@"preuninstall_script", @"temp_preuninstall_script", @"temp_preuninstall_script_enabled", @[self.preuninstallScriptTextView]],
        @[@"postuninstall_script", @"temp_postuninstall_script", @"temp_postuninstall_script_enabled", @[self.postuninstallScriptTextView]],
        @[@"uninstall_script", @"temp_uninstall_script", @"temp_uninstall_script_enabled",
          @[self.uninstallScriptTextView, self.uninstallScriptTextViewInMainTabView]],
        @[@"installcheck_script", @"temp_installcheck_script", @"temp_installcheck_script_enabled", @[self.installCheckScriptTextView]],
        @[@"uninstallcheck_script", @"temp_uninstallcheck_script", @"temp_uninstallcheck_script_enabled", @[self.uninstallCheckScriptTextView]],
        @[@"version_script", @"temp_version_script", @"temp_version_script_enabled", @[self.versionScriptTextView]],
        @[@"blocking_applications_quit_script", @"temp_blocking_applications_quit_script",
          @"temp_blocking_applications_quit_script_enabled", @[self.blockingApplicationsQuitScriptTextView]],
    ];
    
    for (NSArray *def in defs) {
        MAPackageScriptSlot *slot = [self makeSlotWithKey:def[0]
                                             tempProperty:def[1]
                                          enabledProperty:def[2]
                                                textViews:def[3]];
        self.scriptSlotsByKey[slot.pkginfoKey] = slot;
        for (NSTextView *tv in slot.textViews) {
            if (tv) {
                [self installExternalEditorChromeForSlot:slot onTextView:tv];
            }
        }
    }
    
    for (MAPackageScriptSlot *slot in self.scriptSlotsByKey.allValues) {
        [self addObserver:self
               forKeyPath:slot.enabledProperty
                  options:NSKeyValueObservingOptionNew | NSKeyValueObservingOptionOld
                  context:MAScriptEnabledObservationContext];
    }
    self.observingScriptEnabledKeys = YES;
}

- (MAPackageScriptSlot *)slotForSession:(MAExternalScriptEditSession *)session
{
    return self.scriptSlotsByKey[session.scriptKey];
}

- (void)setStatus:(NSString *)status forSlot:(MAPackageScriptSlot *)slot
{
    for (NSTextField *field in slot.statusFields) {
        field.stringValue = status ?: @"";
    }
}

- (void)lockTextViewsForSlot:(MAPackageScriptSlot *)slot
{
    for (NSTextView *tv in slot.textViews) {
        if (!tv) {
            continue;
        }
        if (self.window.firstResponder == tv ||
            ([self.window.firstResponder isKindOfClass:[NSTextView class]] &&
             [(NSTextView *)self.window.firstResponder delegate] == (id)tv)) {
            [self.window makeFirstResponder:self.window];
        }
        [tv unbind:NSEditableBinding];
        tv.editable = NO;
        tv.selectable = YES;
    }
}

- (void)unlockTextViewsForSlot:(MAPackageScriptSlot *)slot
{
    for (NSTextView *tv in slot.textViews) {
        if (!tv) {
            continue;
        }
        [tv bind:NSEditableBinding
        toObject:self
     withKeyPath:slot.enabledProperty
         options:nil];
    }
}

- (void)applyExternalScriptContents:(NSString *)contents forKey:(NSString *)key
{
    MAPackageScriptSlot *slot = self.scriptSlotsByKey[key];
    if (!slot || !contents) {
        return;
    }
    /*
     Only an actual edit in the external editor changes the script. If the
     file still holds what was written to it (for example the "#!/bin/bash"
     starter for an empty script), keep the text and checkbox as they were
     so that opening and closing the editor doesn't add a stub script.
     */
    NSCharacterSet *whitespace = [NSCharacterSet whitespaceAndNewlineCharacterSet];
    BOOL untouched = [[contents stringByTrimmingCharactersInSet:whitespace]
                      isEqualToString:[slot.externalSeedContents stringByTrimmingCharactersInSet:whitespace]];
    self.applyingExternalScriptContents = YES;
    if (untouched) {
        [self setValue:slot.originalText forKey:slot.tempProperty];
        if (slot.enabledByExternalEdit) {
            [self setValue:@(slot.originalEnabled) forKey:slot.enabledProperty];
            slot.enabledByExternalEdit = NO;
        }
    } else {
        [self setValue:contents forKey:slot.tempProperty];
        if (![[self valueForKey:slot.enabledProperty] boolValue]) {
            [self setValue:@YES forKey:slot.enabledProperty];
            slot.enabledByExternalEdit = YES;
        }
    }
    self.applyingExternalScriptContents = NO;
}

- (void)stopExternalScriptSessionForKey:(NSString *)key flush:(BOOL)flush
{
    MAExternalScriptEditSession *session = self.externalScriptSessions[key];
    if (!session) {
        return;
    }
    if (flush) {
        NSString *contents = [session readContentsNow];
        [self applyExternalScriptContents:contents forKey:key];
    }
    MAPackageScriptSlot *slot = self.scriptSlotsByKey[key];
    [session invalidate];
    [self.externalScriptSessions removeObjectForKey:key];
    if (slot) {
        [self unlockTextViewsForSlot:slot];
        [self setStatus:@"" forSlot:slot];
    }
}

- (void)stopAllExternalScriptSessions
{
    NSArray *keys = [self.externalScriptSessions.allKeys copy];
    for (NSString *key in keys) {
        [self stopExternalScriptSessionForKey:key flush:NO];
    }
}

- (void)flushExternalScriptSessionsToTempProperties
{
    for (MAExternalScriptEditSession *session in self.externalScriptSessions.allValues) {
        NSString *contents = [session readContentsNow];
        [self applyExternalScriptContents:contents forKey:session.scriptKey];
    }
}

- (BOOL)confirmProceedWithActiveExternalScriptSessions
{
    if (self.externalScriptSessions.count == 0) {
        return YES;
    }
    [self flushExternalScriptSessionsToTempProperties];
    NSAlert *alert = [[NSAlert alloc] init];
    alert.messageText = NSLocalizedString(@"Scripts are open in an external editor", @"");
    alert.informativeText = NSLocalizedString(@"Unsaved buffers in the external editor are not included. Only what has already been saved to disk will be kept.", @"");
    [alert addButtonWithTitle:NSLocalizedString(@"Continue", @"")];
    [alert addButtonWithTitle:NSLocalizedString(@"Go Back", @"")];
    return ([alert runModal] == NSAlertFirstButtonReturn);
}

- (void)editScriptInExternalEditorAction:(id)sender
{
    NSString *key = nil;
    if ([sender respondsToSelector:@selector(identifier)]) {
        key = [sender identifier];
    }
    MAPackageScriptSlot *slot = key.length ? self.scriptSlotsByKey[key] : nil;
    if (!slot) {
        DDLogError(@"editScriptInExternalEditorAction: unknown script key %@", key);
        return;
    }
    
    NSURL *preferredEditor = [self preferredExternalScriptEditorURL];
    
    MAExternalScriptEditSession *existing = self.externalScriptSessions[slot.pkginfoKey];
    if (existing) {
        if ([[NSFileManager defaultManager] fileExistsAtPath:existing.fileURL.path]) {
            [existing reopenInEditorWithApplicationURL:preferredEditor];
            NSString *name = existing.editorDisplayName ?: NSLocalizedString(@"external editor", @"");
            [self setStatus:[NSString stringWithFormat:NSLocalizedString(@"Open in %@", @""), name] forSlot:slot];
            return;
        }
        [self stopExternalScriptSessionForKey:slot.pkginfoKey flush:NO];
    }
    
    [self endEditingInWindow];
    
    NSString *body = [self valueForKey:slot.tempProperty] ?: @"";
    slot.originalText = [self valueForKey:slot.tempProperty];
    slot.originalEnabled = [[self valueForKey:slot.enabledProperty] boolValue];
    slot.enabledByExternalEdit = NO;
    if ([[body stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]] length] == 0) {
        body = @"#!/bin/bash\n";
    }
    slot.externalSeedContents = body;
    
    NSError *createError = nil;
    NSString *uniqueToken = self.pkginfoToEdit.relativePath.length
        ? self.pkginfoToEdit.relativePath
        : [[self.pkginfoToEdit.objectID URIRepresentation] absoluteString];
    MAExternalScriptEditSession *session =
        [[MAExternalScriptEditSession alloc] initWithScriptKey:slot.pkginfoKey
                                                      contents:body
                                                   packageName:self.pkginfoToEdit.munki_name
                                                packageVersion:self.pkginfoToEdit.munki_version
                                                   uniqueToken:uniqueToken
                                       preferredApplicationURL:preferredEditor
                                                         error:&createError];
    if (!session) {
        NSAlert *alert = [[NSAlert alloc] init];
        alert.messageText = NSLocalizedString(@"Could not create a temporary file for the script.", @"");
        if (createError.localizedDescription.length) {
            alert.informativeText = createError.localizedDescription;
        }
        [alert runModal];
        return;
    }
    
    session.delegate = self;
    self.externalScriptSessions[slot.pkginfoKey] = session;
    [self lockTextViewsForSlot:slot];
    
    NSError *openError = nil;
    if (![session startWatchingAndOpenEditorWithApplicationURL:preferredEditor error:&openError]) {
        [self.externalScriptSessions removeObjectForKey:slot.pkginfoKey];
        [session invalidate];
        [self unlockTextViewsForSlot:slot];
        NSAlert *alert = [[NSAlert alloc] init];
        alert.messageText = NSLocalizedString(@"Could not open the script in an external editor. Check that a default application is assigned for this file type.", @"");
        if (openError.localizedDescription.length) {
            alert.informativeText = openError.localizedDescription;
        }
        [alert runModal];
        return;
    }
    
    NSString *name = session.editorDisplayName ?: NSLocalizedString(@"external editor", @"");
    [self setStatus:[NSString stringWithFormat:NSLocalizedString(@"Open in %@", @""), name] forSlot:slot];
}

- (void)externalScriptEditSession:(MAExternalScriptEditSession *)session didReadFileContents:(NSString *)contents
{
    MAPackageScriptSlot *slot = [self slotForSession:session];
    if (!slot) {
        return;
    }
    [self applyExternalScriptContents:contents forKey:session.scriptKey];
    NSString *name = session.editorDisplayName ?: NSLocalizedString(@"external editor", @"");
    [self setStatus:[NSString stringWithFormat:NSLocalizedString(@"Open in %@", @""), name] forSlot:slot];
}

- (void)externalScriptEditSessionFileWasDeleted:(MAExternalScriptEditSession *)session
{
    NSString *key = session.scriptKey;
    MAPackageScriptSlot *slot = self.scriptSlotsByKey[key];
    [session invalidate];
    [self.externalScriptSessions removeObjectForKey:key];
    if (slot) {
        [self unlockTextViewsForSlot:slot];
        [self setStatus:NSLocalizedString(@"External file was deleted. In-app text was not changed.", @"") forSlot:slot];
    }
}

- (void)externalScriptEditSession:(MAExternalScriptEditSession *)session didFailToOpenWithError:(NSError *)error
{
    NSString *key = session.scriptKey;
    MAPackageScriptSlot *slot = self.scriptSlotsByKey[key];
    [self.externalScriptSessions removeObjectForKey:key];
    [session invalidate];
    if (slot) {
        [self unlockTextViewsForSlot:slot];
        [self setStatus:@"" forSlot:slot];
    }
    NSAlert *alert = [[NSAlert alloc] init];
    alert.messageText = NSLocalizedString(@"Could not open the script in an external editor. Check that a default application is assigned for this file type.", @"");
    if (error.localizedDescription.length) {
        alert.informativeText = error.localizedDescription;
    }
    [alert runModal];
}

- (void)externalScriptEditSession:(MAExternalScriptEditSession *)session didFailToReadWithError:(NSError *)error
{
    MAPackageScriptSlot *slot = [self slotForSession:session];
    if (slot) {
        [self setStatus:error.localizedDescription ?: NSLocalizedString(@"Could not read the external script file.", @"") forSlot:slot];
    }
}

- (void)observeValueForKeyPath:(NSString *)keyPath ofObject:(id)object change:(NSDictionary *)change context:(void *)context
{
    if (context != MAScriptEnabledObservationContext) {
        [super observeValueForKeyPath:keyPath ofObject:object change:change context:context];
        return;
    }
    // Unchecking a script stops its external editing session
    for (MAPackageScriptSlot *slot in self.scriptSlotsByKey.allValues) {
        if (![keyPath isEqualToString:slot.enabledProperty]) {
            continue;
        }
        BOOL oldValue = [change[NSKeyValueChangeOldKey] boolValue];
        BOOL newValue = [change[NSKeyValueChangeNewKey] boolValue];
        if (oldValue && !newValue && !self.applyingExternalScriptContents && self.externalScriptSessions[slot.pkginfoKey]) {
            [self stopExternalScriptSessionForKey:slot.pkginfoKey flush:NO];
        }
        return;
    }
}

- (void)commitChangesToCurrentPackage
{
    [self flushExternalScriptSessionsToTempProperties];
    
    /*
     Empty list of blocking applications. Either key can be the empty one:
     keep the key(s) that were empty when the pkginfo was read, and use an
     empty blocking_applications array when the option is newly selected.
     */
    if (self.temp_blocking_applications_include_empty) {
        for (StringObjectMO *blockApp in [self.pkginfoToEdit.blockingApplications copy]) {
            [self.pkginfoToEdit removeBlockingApplicationsObject:blockApp];
        }
        if (!self.pkginfoToEdit.hasEmptyBlockingApplicationsValue && !self.pkginfoToEdit.hasEmptyBlockingApplicationsWithLaunchArgsValue) {
            self.pkginfoToEdit.hasEmptyBlockingApplicationsValue = YES;
        }
    } else if ([self.pkginfoToEdit.blockingApplications count] == 0) {
        self.pkginfoToEdit.hasEmptyBlockingApplicationsValue = NO;
        self.pkginfoToEdit.hasEmptyBlockingApplicationsWithLaunchArgsValue = NO;
    }
    // Otherwise there are blocking applications and an empty key from the
    // file (for example an empty array next to a dictionary with items) is
    // kept as it was. It doesn't change what Munki does.
    
    // Scripts
    if (self.temp_preinstall_script_enabled) {
        if (self.temp_preinstall_script) {
            self.pkginfoToEdit.munki_preinstall_script = self.temp_preinstall_script;
        } else {
            self.pkginfoToEdit.munki_preinstall_script = @"";
        }
    } else {
        self.pkginfoToEdit.munki_preinstall_script = nil;
    }
    
    if (self.temp_postinstall_script_enabled) {
        if (self.temp_postinstall_script) {
            self.pkginfoToEdit.munki_postinstall_script = self.temp_postinstall_script;
        } else {
            self.pkginfoToEdit.munki_postinstall_script = @"";
        }
    } else {
        self.pkginfoToEdit.munki_postinstall_script = nil;
    }
    
    if (self.temp_postuninstall_script_enabled) {
        if (self.temp_postuninstall_script) {
            self.pkginfoToEdit.munki_postuninstall_script = self.temp_postuninstall_script;
        } else {
            self.pkginfoToEdit.munki_postuninstall_script = @"";
        }
    } else {
        self.pkginfoToEdit.munki_postuninstall_script = nil;
    }
    
    if (self.temp_preuninstall_script_enabled) {
        if (self.temp_preuninstall_script) {
            self.pkginfoToEdit.munki_preuninstall_script = self.temp_preuninstall_script;
        } else {
            self.pkginfoToEdit.munki_preuninstall_script = @"";
        }
    } else {
        self.pkginfoToEdit.munki_preuninstall_script = nil;
    }
    
    if (self.temp_uninstall_script_enabled) {
        if (self.temp_uninstall_script) {
            self.pkginfoToEdit.munki_uninstall_script = self.temp_uninstall_script;
        } else {
            self.pkginfoToEdit.munki_uninstall_script = @"";
        }
    } else {
        self.pkginfoToEdit.munki_uninstall_script = nil;
    }
    
    if (self.temp_installcheck_script_enabled) {
        if (self.temp_installcheck_script) {
            self.pkginfoToEdit.munki_installcheck_script = self.temp_installcheck_script;
        } else {
            self.pkginfoToEdit.munki_installcheck_script = @"";
        }
    } else {
        self.pkginfoToEdit.munki_installcheck_script = nil;
    }
    
    if (self.temp_uninstallcheck_script_enabled) {
        if (self.temp_uninstallcheck_script) {
            self.pkginfoToEdit.munki_uninstallcheck_script = self.temp_uninstallcheck_script;
        } else {
            self.pkginfoToEdit.munki_uninstallcheck_script = @"";
        }
    } else {
        self.pkginfoToEdit.munki_uninstallcheck_script = nil;
    }
    
    if (self.temp_version_script_enabled) {
        if (self.temp_version_script) {
            self.pkginfoToEdit.munki_version_script = self.temp_version_script;
        } else {
            self.pkginfoToEdit.munki_version_script = @"";
        }
    } else {
        self.pkginfoToEdit.munki_version_script = nil;
    }

    if (self.temp_blocking_applications_quit_script_enabled) {
        if (self.temp_blocking_applications_quit_script) {
            self.pkginfoToEdit.munki_blocking_applications_quit_script = self.temp_blocking_applications_quit_script;
        } else {
            self.pkginfoToEdit.munki_blocking_applications_quit_script = @"";
        }
    } else {
        self.pkginfoToEdit.munki_blocking_applications_quit_script = nil;
    }


    if (self.temp_force_install_after_date_enabled) {
        self.pkginfoToEdit.munki_force_install_after_date = self.temp_force_install_after_date;
    } else {
        self.pkginfoToEdit.munki_force_install_after_date = nil;
    }

    /*
     Clearing the combo box leaves an empty string behind. Treat that
     as "not set" so the key is removed instead of being written out as
     an empty value Munki would not understand.
     */
    if ([self.pkginfoToEdit.munki_RestartActionForUninstall length] == 0) {
        self.pkginfoToEdit.munki_RestartActionForUninstall = nil;
    }

    if (self.temp_download_on_low_data_enabled) {
        if ([self.temp_download_on_low_data length] > 0) {
            self.pkginfoToEdit.munki_download_on_low_data = self.temp_download_on_low_data;
        } else {
            self.pkginfoToEdit.munki_download_on_low_data = @"auto";
        }
    } else {
        self.pkginfoToEdit.munki_download_on_low_data = nil;
    }

    NSManagedObjectContext *mainContext = [(MAMunkiAdmin_AppDelegate *)[NSApp delegate] managedObjectContext];
    [mainContext refreshObject:self.pkginfoToEdit mergeChanges:YES];
}

- (void)endEditingInWindow
{
    /*
     From https://red-sweater.com/blog/229/stay-responsive
     
     Gracefully end all editing in our window (from Erik Buck).
     This will cause the user's changes to be committed.
     */
    
    id oldFirstResponder = [self.window firstResponder];
    if ((oldFirstResponder != nil) && [oldFirstResponder isKindOfClass:[NSTextView class]] && [(NSTextView *)oldFirstResponder isFieldEditor]) {
        // A field editor's delegate is the view we're editing
        oldFirstResponder = [oldFirstResponder delegate];
        if ([oldFirstResponder isKindOfClass:[NSResponder class]] == NO) {
            // Eh ... we'd better back off if
            // this thing isn't a responder at all
            oldFirstResponder = nil;
        }
    }
    
    if ([self.window makeFirstResponder:self.window]) {
        // All editing is now ended and delegate messages sent etc.
    } else {
        // For some reason the text object being edited will
        // not resign first responder status so force an
        /// end to editing anyway
        [self.window endEditingFor:nil];
    }
    
    // If we had a first responder before, restore it
    if (oldFirstResponder != nil) {
        [self.window makeFirstResponder:oldFirstResponder];
    }
}

- (void)saveAction:(id)sender
{
    DDLogVerbose(@"%@", NSStringFromSelector(_cmd));
    
    if (![self confirmProceedWithActiveExternalScriptSessions]) {
        return;
    }
    
    [self endEditingInWindow];
    [self commitChangesToCurrentPackage];
    [self stopAllExternalScriptSessions];
    
    [[self window] orderOut:sender];
    [NSApp stopModal];
    
    if ([self.delegate respondsToSelector:@selector(packageEditorDidFinish:returnCode:object:)]) {
        [self.delegate packageEditorDidFinish:self returnCode:NSModalResponseOK object:nil];
    }
}

- (void)cancelAction:(id)sender
{
    [self endEditingInWindow];
    [self stopAllExternalScriptSessions];
    
    [[self window] orderOut:sender];
    [NSApp stopModal];
    
    if ([self.delegate respondsToSelector:@selector(packageEditorDidFinish:returnCode:object:)]) {
        [self.delegate packageEditorDidFinish:self returnCode:NSModalResponseCancel object:nil];
    }
}

- (id)initWithWindow:(NSWindow *)window
{
    DDLogVerbose(@"%@", NSStringFromSelector(_cmd));
    self = [super initWithWindow:window];
    if (self) {
        // Initialization code here.
    }
    
    return self;
}

- (NSArray *)getItemsOfTypeFromPasteboard:(NSString *)pboardType
{
    NSPasteboard *pb = [NSPasteboard generalPasteboard];
    
    // Get the archived custom data from pasteboard
    NSData *archivedItems = [pb dataForType:pboardType];
    
    // Unarchive
    NSSet *allowedClasses = [NSSet setWithObjects:[NSArray class], [NSDictionary class], [NSString class], [NSNumber class], [NSNull class], [NSDate class], [NSData class], nil];
    NSArray *itemsFromPasteboard = [NSKeyedUnarchiver unarchivedObjectOfClasses:allowedClasses fromData:archivedItems error:nil];
    return itemsFromPasteboard;
}

- (void)copyItems:(NSArray *)items forType:(NSString *)pboardType
{
    // Copy the data to pasteboard
    NSPasteboard *pb = [NSPasteboard generalPasteboard];
    NSArray *pb_types = [NSArray arrayWithObjects:pboardType, NSPasteboardTypeString, nil];
    [pb declareTypes:pb_types owner:nil];
    NSData *archivedItems = [NSKeyedArchiver archivedDataWithRootObject:items requiringSecureCoding:YES error:nil];
    [pb setData:archivedItems forType:pboardType];
    
    // As a convenience, copy the data as a string too
    NSData *data;
    /*
    NSString *error;
    data = [NSPropertyListSerialization dataFromPropertyList:items
                                                      format:NSPropertyListXMLFormat_v1_0
                                            errorDescription:&error];
     */
    NSError *error = nil;
    data = [NSPropertyListSerialization dataWithPropertyList:items format:NSPropertyListXMLFormat_v1_0 options:0 error:&error];
    if (data) {
        NSString *str = [NSString stringWithUTF8String:[data bytes]];
        [pb setString:str forType:NSPasteboardTypeString];
    }
}


- (IBAction)paste:(id)sender
{    
    // Get the destination table view
    NSResponder *firstResponder;
    firstResponder = [[self window] firstResponder];
    
    MACoreDataManager *coreDataManager = [MACoreDataManager sharedManager];
    NSManagedObjectContext *mainMoc = [(MAMunkiAdmin_AppDelegate *)[NSApp delegate] managedObjectContext];
    
    // Create new objects based on the destination and pasteboard contents
    if (firstResponder == self.installsTableView) {
        for (NSDictionary *item in [self getItemsOfTypeFromPasteboard:installsPboardType]) {
            InstallsItemMO *newInstallsItem = [coreDataManager createInstallsItemFromDictionary:item inManagedObjectContext:mainMoc];
            [self.pkginfoToEdit addInstallsItemsObject:newInstallsItem];
        }
    } else if (firstResponder == self.receiptsTableView) {
        for (NSDictionary *item in [self getItemsOfTypeFromPasteboard:receiptsPboardType]) {
            ReceiptMO *newReceipt = [NSEntityDescription insertNewObjectForEntityForName:@"Receipt" inManagedObjectContext:mainMoc];
            newReceipt.munki_filename = [item objectForKey:@"filename"];
            newReceipt.munki_installed_size = [item objectForKey:@"installed_size"];
            newReceipt.munki_name = [item objectForKey:@"name"];
            newReceipt.munki_optional = [item objectForKey:@"optional"];
            newReceipt.munki_packageid = [item objectForKey:@"packageid"];
            newReceipt.munki_version = [item objectForKey:@"version"];
            [self.pkginfoToEdit addReceiptsObject:newReceipt];
        }
    } else if (firstResponder == self.itemsToCopyTableView) {
        for (NSDictionary *item in [self getItemsOfTypeFromPasteboard:itemsToCopyPboardType]) {
            ItemToCopyMO *newItemToCopy = [NSEntityDescription insertNewObjectForEntityForName:@"ItemToCopy" inManagedObjectContext:mainMoc];
            newItemToCopy.munki_destination_item = [item objectForKey:@"destination_item"];
            newItemToCopy.munki_destination_path = [item objectForKey:@"destination_path"];
            newItemToCopy.munki_group = [item objectForKey:@"group"];
            newItemToCopy.munki_mode = [item objectForKey:@"mode"];
            newItemToCopy.munki_source_item = [item objectForKey:@"source_item"];
            newItemToCopy.munki_user = [item objectForKey:@"user"];
            [self.pkginfoToEdit addItemsToCopyObject:newItemToCopy];
        }
    } else if (firstResponder == self.installerChoicesXMLTableView) {
        for (NSDictionary *item in [self getItemsOfTypeFromPasteboard:installerChoicesXMLPboardType]) {
            InstallerChoicesItemMO *newInstallerChoicesItem = [NSEntityDescription insertNewObjectForEntityForName:@"InstallerChoicesItem" inManagedObjectContext:mainMoc];
            newInstallerChoicesItem.munki_attributeSetting = [item objectForKey:@"attributeSetting"];
            newInstallerChoicesItem.munki_choiceAttribute = [item objectForKey:@"choiceAttribute"];
            newInstallerChoicesItem.munki_choiceIdentifier = [item objectForKey:@"choiceIdentifier"];
            [self.pkginfoToEdit addInstallerChoicesItemsObject:newInstallerChoicesItem];
        }
    } else if (firstResponder == self.blockingApplicationsTableView) {
        for (NSString *item in [self getItemsOfTypeFromPasteboard:stringObjectPboardType]) {
            StringObjectMO *newStringObject = [NSEntityDescription insertNewObjectForEntityForName:@"StringObject" inManagedObjectContext:mainMoc];
            newStringObject.title = item;
            newStringObject.typeString = @"package";
            [self.pkginfoToEdit addBlockingApplicationsObject:newStringObject];
        }
    }
}

- (IBAction)copy:(id)sender
{
    // Get the sending table view
    NSResponder *firstResponder;
    firstResponder = [[self window] firstResponder];
    
    if (firstResponder == self.installsTableView) {
        NSArray *selectedObjects = [[self.installsItemsController selectedObjects] valueForKeyPath:@"dictValueForSave"];
        [self copyItems:selectedObjects forType:installsPboardType];
    } else if (firstResponder == self.receiptsTableView) {
        NSArray *selectedObjects = [[self.receiptsArrayController selectedObjects] valueForKeyPath:@"dictValueForSave"];
        [self copyItems:selectedObjects forType:receiptsPboardType];
    } else if (firstResponder == self.itemsToCopyTableView) {
        NSArray *selectedObjects = [[self.itemsToCopyArrayController selectedObjects] valueForKeyPath:@"dictValueForSave"];
        [self copyItems:selectedObjects forType:itemsToCopyPboardType];
    } else if (firstResponder == self.installerChoicesXMLTableView) {
        NSArray *selectedObjects = [[self.installerChoicesArrayController selectedObjects] valueForKeyPath:@"dictValueForSave"];
        [self copyItems:selectedObjects forType:installerChoicesXMLPboardType];
    } else if (firstResponder == self.blockingApplicationsTableView) {
        NSArray *selectedObjects = [[self.blockingApplicationsArrayController selectedObjects] valueForKeyPath:@"title"];
        [self copyItems:selectedObjects forType:stringObjectPboardType];
    }
}

- (IBAction)cut:(id)sender
{
    // Get the sending table view
    NSResponder *firstResponder;
    firstResponder = [[self window] firstResponder];
    
    if (firstResponder == self.installsTableView) {
        NSArray *selectedObjects = [self.installsItemsController selectedObjects];
        NSArray *selectedObjectDicts = [[self.installsItemsController selectedObjects] valueForKeyPath:@"dictValueForSave"];
        [self copyItems:selectedObjectDicts forType:installsPboardType];
        for (InstallsItemMO *installsItem in selectedObjects) {
            [self.pkginfoToEdit removeInstallsItemsObject:installsItem];
        }
    } else if (firstResponder == self.receiptsTableView) {
        NSArray *selectedObjects = [self.receiptsArrayController selectedObjects];
        NSArray *selectedObjectDicts = [[self.receiptsArrayController selectedObjects] valueForKeyPath:@"dictValueForSave"];
        [self copyItems:selectedObjectDicts forType:receiptsPboardType];
        for (ReceiptMO *receipt in selectedObjects) {
            [self.pkginfoToEdit removeReceiptsObject:receipt];
        }
    } else if (firstResponder == self.itemsToCopyTableView) {
        NSArray *selectedObjects = [self.itemsToCopyArrayController selectedObjects];
        NSArray *selectedObjectDicts = [[self.itemsToCopyArrayController selectedObjects] valueForKeyPath:@"dictValueForSave"];
        [self copyItems:selectedObjectDicts forType:itemsToCopyPboardType];
        for (ItemToCopyMO *item in selectedObjects) {
            [self.pkginfoToEdit removeItemsToCopyObject:item];
        }
    } else if (firstResponder == self.installerChoicesXMLTableView) {        
        NSArray *selectedObjects = [self.installerChoicesArrayController selectedObjects];
        NSArray *selectedObjectDicts = [[self.installerChoicesArrayController selectedObjects] valueForKeyPath:@"dictValueForSave"];
        [self copyItems:selectedObjectDicts forType:installerChoicesXMLPboardType];
        for (InstallerChoicesItemMO *item in selectedObjects) {
            [self.pkginfoToEdit removeInstallerChoicesItemsObject:item];
        }
    } else if (firstResponder == self.blockingApplicationsTableView) {        
        NSArray *selectedObjects = [self.blockingApplicationsArrayController selectedObjects];
        NSArray *selectedObjectTitles = [[self.blockingApplicationsArrayController selectedObjects] valueForKeyPath:@"title"];
        [self copyItems:selectedObjectTitles forType:stringObjectPboardType];
        for (StringObjectMO *object in selectedObjects) {
            [self.pkginfoToEdit removeBlockingApplicationsObject:object];
        }
    }
}

- (nullable id<NSPasteboardWriting>)tableView:(NSTableView *)aTableView pasteboardWriterForRow:(NSInteger)row
{
    if (aTableView == self.installsTableView) {
        NSArray *selectedObjects = [[self.installsItemsController selectedObjects] valueForKeyPath:@"dictValueForSave"];
        [self copyItems:selectedObjects forType:installsPboardType];
        return [NSString string];
    }
    return nil;
}

- (BOOL)tableView:(NSTableView *)aTableView acceptDrop:(id < NSDraggingInfo >)info row:(NSInteger)row dropOperation:(NSTableViewDropOperation)operation
{
    NSPasteboard *pasteboard = [info draggingPasteboard];
    
    if (aTableView == self.installsTableView) {
        NSArray *classes = [NSArray arrayWithObject:[NSURL class]];
        NSDictionary *options = [NSDictionary dictionaryWithObject:[NSNumber numberWithBool:YES] forKey:NSPasteboardURLReadingFileURLsOnlyKey];
        NSArray *fileURLs = [pasteboard readObjectsForClasses:classes options:options];
        for (NSURL *url in fileURLs) {
            MAMunkiOperation *theOp = [MAMunkiOperation installsItemFromURL:url];
            theOp.delegate = self;
            [[(MAMunkiAdmin_AppDelegate *)[NSApp delegate] operationQueue] addOperation:theOp];
        }
        return YES;
    }
    return NO;
}


- (NSDragOperation)tableView:(NSTableView *)aTableView validateDrop:(id < NSDraggingInfo >)info proposedRow:(NSInteger)row proposedDropOperation:(NSTableViewDropOperation)operation
{
    NSPasteboard *pasteboard = [info draggingPasteboard];
    
    if (aTableView == self.installsTableView) {
        if ([[pasteboard types] containsObject:NSPasteboardTypeFileURL]) {
            // The drop should always target the whole table view
            [aTableView setDropRow:-1 dropOperation:NSTableViewDropOn];
            return NSDragOperationCopy;
        }
    }
    
    return NSDragOperationNone;
}

-(void)toggleColumn:(id)sender
{
	NSTableColumn *col = [sender representedObject];
	[col setHidden:![col isHidden]];
}

-(void)menuWillOpen:(NSMenu *)menu
{
	for (NSMenuItem *mi in menu.itemArray) {
		NSTableColumn *col = [mi representedObject];
		[mi setState:col.isHidden ? NSControlStateValueOff : NSControlStateValueOn];
	}
}

- (void)configureTableViews
{
    /*
     Create a contextual menu for customizing the installs item table columns
     */
    NSMenu *installsItemsHeaderMenu = [[NSMenu alloc] initWithTitle:@""];
    NSSortDescriptor *sortByHeaderString = [NSSortDescriptor sortDescriptorWithKey:@"headerCell.stringValue" ascending:YES selector:@selector(localizedStandardCompare:)];
    NSArray *tableColumnsSorted = [self.installsTableView.tableColumns sortedArrayUsingDescriptors:[NSArray arrayWithObject:sortByHeaderString]];
    for (NSTableColumn *aColumn in tableColumnsSorted) {
        NSString *menuItemTitle = [aColumn.headerCell stringValue];
        if ([menuItemTitle isEqualToString:@""]) {
            // Title is empty so this is the icon column
            menuItemTitle = NSLocalizedString(@"Icon", @"");
        }
        NSMenuItem *newMenuItem = [[NSMenuItem alloc] initWithTitle:menuItemTitle
                                                              action:@selector(toggleColumn:)
                                                       keyEquivalent:@""];
        newMenuItem.target = self;
        newMenuItem.representedObject = aColumn;
        [installsItemsHeaderMenu addItem:newMenuItem];
    }
    installsItemsHeaderMenu.delegate = self;
    self.installsTableView.headerView.menu = installsItemsHeaderMenu;
    
    [self.installsTableView registerForDraggedTypes:[NSArray arrayWithObjects:NSPasteboardTypeFileURL, nil]];
    [self.installsTableView setDelegate:self];
    [self.installsTableView setDataSource:self];
    
    
    /*
     Create a contextual menu for customizing the receipt items table columns
     */
    NSMenu *receiptsHeaderMenu = [[NSMenu alloc] initWithTitle:@""];
    NSArray *receiptsTableColumnsSorted = [self.receiptsTableView.tableColumns sortedArrayUsingDescriptors:[NSArray arrayWithObject:sortByHeaderString]];
    for (NSTableColumn *aColumn in receiptsTableColumnsSorted) {
        NSString *menuItemTitle = [aColumn.headerCell stringValue];
        if ([menuItemTitle isEqualToString:@""]) {
            // Title is empty so this is the icon column
            menuItemTitle = NSLocalizedString(@"Icon", @"");
        } else if ([menuItemTitle isEqualToString:@"Opt."]) {
            // Optional check box column
            menuItemTitle = NSLocalizedString(@"Optional", @"");
        }
        NSMenuItem *newMenuItem = [[NSMenuItem alloc] initWithTitle:menuItemTitle
                                                              action:@selector(toggleColumn:)
                                                       keyEquivalent:@""];
        newMenuItem.target = self;
        newMenuItem.representedObject = aColumn;
        [receiptsHeaderMenu addItem:newMenuItem];
    }
    receiptsHeaderMenu.delegate = self;
    self.receiptsTableView.headerView.menu = receiptsHeaderMenu;
    
    [self.receiptsTableView setDelegate:self];
    [self.receiptsTableView setDataSource:self];
    
    [self.itemsToCopyTableView setDelegate:self];
    [self.itemsToCopyTableView setDataSource:self];
    
    [self.installerChoicesXMLTableView setDelegate:self];
    [self.installerChoicesXMLTableView setDataSource:self];
    
    [self.blockingApplicationsTableView setDelegate:self];
    [self.blockingApplicationsTableView setDataSource:self];
}

- (void)controlTextDidChange:(NSNotification *)aNotification
{
    [[MAMunkiRepositoryManager sharedManager] updateIconForPackage:self.pkginfoToEdit];
}

- (void)comboBoxSelectionDidChange:(NSNotification *)notification
{
    if ([self.iconNameComboBox objectValueOfSelectedItem]) {
        self.iconNameComboBox.stringValue = [self.iconNameComboBox objectValueOfSelectedItem];
        self.pkginfoToEdit.munki_icon_name = [self.iconNameComboBox objectValueOfSelectedItem];
        [[MAMunkiRepositoryManager sharedManager] updateIconForPackage:self.pkginfoToEdit];
    }
    
}

/*
 Icon names (paths relative to the repository's icons directory) of every
 icon found in the repository, sorted. Also used by the package inspector.
 */
+ (NSArray *)availableIconNames
{
    MAMunkiAdmin_AppDelegate *appDelegate = (MAMunkiAdmin_AppDelegate *)[NSApp delegate];
    NSManagedObjectContext *moc = [appDelegate managedObjectContext];
    NSEntityDescription *entityDescription = [NSEntityDescription entityForName:@"IconImage" inManagedObjectContext:moc];
    NSFetchRequest *fetchRequest = [[NSFetchRequest alloc] init];
    [fetchRequest setEntity:entityDescription];
    [fetchRequest setPredicate:[NSPredicate predicateWithFormat:@"originalURL != %@", [NSNull null]]];
    NSURL *mainIconsURL = [appDelegate iconsURL];
    NSArray *fetchResults = [moc executeFetchRequest:fetchRequest error:nil];
    NSMutableArray *iconNames = [NSMutableArray new];
    for (IconImageMO *image in fetchResults) {
        NSString *relativePath = [[MAMunkiRepositoryManager sharedManager] relativePathToChildURL:image.originalURL parentURL:mainIconsURL];
        if (relativePath != nil && ![iconNames containsObject:relativePath]) {
            [iconNames addObject:relativePath];
        }
    }
    [iconNames sortUsingSelector:@selector(localizedStandardCompare:)];
    return iconNames;
}

- (void)updateIconNameComboBoxAutoCompleteList
{
    /*
     Get all available icon names for the combo box autocomplete list
     */
    NSMutableArray *newIconNameSuggestions = [[[self class] availableIconNames] mutableCopy];
    if (self.pkginfoToEdit.munki_icon_name && ![newIconNameSuggestions containsObject:self.pkginfoToEdit.munki_icon_name]) {
        [newIconNameSuggestions addObject:self.pkginfoToEdit.munki_icon_name];
        [newIconNameSuggestions sortUsingSelector:@selector(localizedStandardCompare:)];
    }
    self.iconNameSuggestions = newIconNameSuggestions;
}

- (void)updateDatePickerTimeZone
{
    // Set the force_install_after_date date picker to use UTC (don't try to display it in some other time zone)
    NSTimeZone *timeZoneUTC = [NSTimeZone timeZoneWithName:@"UTC"];
    [NSTimeZone setDefaultTimeZone:timeZoneUTC];
    NSCalendar *gregorian = [[NSCalendar alloc] initWithCalendarIdentifier:NSCalendarIdentifierGregorian];
    [gregorian setTimeZone:timeZoneUTC];
    [self.forceInstallDatePicker setCalendar:gregorian];
    [self.forceInstallDatePicker setTimeZone:timeZoneUTC];
}


- (void)windowDidLoad
{
    [super windowDidLoad];
    
    self.installsItemEditor = [[MAInstallsItemEditor alloc] initWithWindowNibName:@"MAInstallsItemEditor"];
    self.packageNameEditor = [[MAPackageNameEditor alloc] initWithWindowNibName:@"MAPackageNameEditor"];
    self.createNewCategoryController = [[MARequestStringValueController alloc] initWithWindowNibName:@"MARequestStringValueController"];
    self.createNewDeveloperController = [[MARequestStringValueController alloc] initWithWindowNibName:@"MARequestStringValueController"];
    self.iconEditor = [[MAIconEditor alloc] initWithWindowNibName:@"MAIconEditor"];
    
    [self configureTableViews];
    [self configureChecklists];
    [self configureTableBoxes];
    
    /*
     Set a code-friendly font for the script views.
     If the size is 0 or negative, this uses the fixed-pitch font at the default size.
     */
    NSFont *scriptFont = [NSFont userFixedPitchFontOfSize:0.0];
    
    // Configure the script text views
    [self.preinstallScriptTextView setFont:scriptFont];
    [self.preinstallScriptTextView setTextColor:[NSColor controlTextColor]];
    self.preinstallScriptTextView.automaticQuoteSubstitutionEnabled = NO;
    self.preinstallScriptTextView.automaticDashSubstitutionEnabled = NO;
    
    [self.postinstallScriptTextView setFont:scriptFont];
    [self.postinstallScriptTextView setTextColor:[NSColor controlTextColor]];
    self.postinstallScriptTextView.automaticQuoteSubstitutionEnabled = NO;
    self.postinstallScriptTextView.automaticDashSubstitutionEnabled = NO;
    
    [self.uninstallScriptTextView setFont:scriptFont];
    [self.uninstallScriptTextView setTextColor:[NSColor controlTextColor]];
    self.uninstallScriptTextView.automaticQuoteSubstitutionEnabled = NO;
    self.uninstallScriptTextView.automaticDashSubstitutionEnabled = NO;
    
    [self.uninstallScriptTextViewInMainTabView setFont:scriptFont];
    [self.uninstallScriptTextViewInMainTabView setTextColor:[NSColor controlTextColor]];
    self.uninstallScriptTextViewInMainTabView.automaticQuoteSubstitutionEnabled = NO;
    self.uninstallScriptTextViewInMainTabView.automaticDashSubstitutionEnabled = NO;
    
    [self.preuninstallScriptTextView setFont:scriptFont];
    [self.preuninstallScriptTextView setTextColor:[NSColor controlTextColor]];
    self.preuninstallScriptTextView.automaticQuoteSubstitutionEnabled = NO;
    self.preuninstallScriptTextView.automaticDashSubstitutionEnabled = NO;
    
    [self.postuninstallScriptTextView setFont:scriptFont];
    [self.postuninstallScriptTextView setTextColor:[NSColor controlTextColor]];
    self.postuninstallScriptTextView.automaticQuoteSubstitutionEnabled = NO;
    self.postuninstallScriptTextView.automaticDashSubstitutionEnabled = NO;
    
    [self.installCheckScriptTextView setFont:scriptFont];
    [self.installCheckScriptTextView setTextColor:[NSColor controlTextColor]];
    self.installCheckScriptTextView.automaticQuoteSubstitutionEnabled = NO;
    self.installCheckScriptTextView.automaticDashSubstitutionEnabled = NO;
    
    [self.uninstallCheckScriptTextView setFont:scriptFont];
    [self.uninstallCheckScriptTextView setTextColor:[NSColor controlTextColor]];
    self.uninstallCheckScriptTextView.automaticQuoteSubstitutionEnabled = NO;
    self.uninstallCheckScriptTextView.automaticDashSubstitutionEnabled = NO;
    
    [self.versionScriptTextView setFont:scriptFont];
    [self.versionScriptTextView setTextColor:[NSColor controlTextColor]];
    self.versionScriptTextView.automaticQuoteSubstitutionEnabled = NO;
    self.versionScriptTextView.automaticDashSubstitutionEnabled = NO;

    [self.blockingApplicationsQuitScriptTextView setFont:scriptFont];
    [self.blockingApplicationsQuitScriptTextView setTextColor:[NSColor controlTextColor]];
    self.blockingApplicationsQuitScriptTextView.automaticQuoteSubstitutionEnabled = NO;
    self.blockingApplicationsQuitScriptTextView.automaticDashSubstitutionEnabled = NO;
    
    [self buildScriptSlotsAndChrome];

    pkginfoSelector = [[MASelectPkginfoItemsWindow alloc] initWithWindowNibName:@"MASelectPkginfoItemsWindow"];
    
    NSSortDescriptor *installerTypeSorter = [NSSortDescriptor sortDescriptorWithKey:nil
                                                                      ascending:YES
                                                                       selector:@selector(localizedStandardCompare:)];
    
    self.osVersions = [[self class] knownOSVersions];
    
    NSArray *newInstallerTypes = @[@"copy_from_dmg",
                                   @"apple_update_metadata",
                                   @"nopkg",
                                   @"profile",
                                   @"startosinstall",
                                   @"stage_os_installer",
                                   @"AdobeSetup",
                                   @"AdobeUberInstaller",
                                   @"AdobeAcrobatUpdater",
                                   @"AdobeCS5AAMEEPackage",
                                   @"AdobeCS5PatchInstaller"];
    self.installerTypes = [newInstallerTypes sortedArrayUsingDescriptors:@[installerTypeSorter]];
    
    [[MAMunkiRepositoryManager sharedManager] scanIconsDirectoryForImages];
    [self updateIconNameComboBoxAutoCompleteList];
    [self.iconNameComboBox setDelegate:self];
    
    [self updateDatePickerTimeZone];
    
    [self setDefaultValuesFromPackage:self.pkginfoToEdit];
    
    [self.mainTabView selectTabViewItemAtIndex:0];
    
    NSSortDescriptor *sortInstallsItems = [NSSortDescriptor sortDescriptorWithKey:@"munki_path" ascending:YES selector:@selector(localizedStandardCompare:)];
    [self.installsItemsController setSortDescriptors:[NSArray arrayWithObject:sortInstallsItems]];
    [self.installsTableView setDoubleAction:@selector(editInstallsItem)];
    
    NSSortDescriptor *sortItemsToCopyByDestPath = [NSSortDescriptor sortDescriptorWithKey:@"munki_destination_path" ascending:YES selector:@selector(localizedStandardCompare:)];
    NSSortDescriptor *sortItemsToCopyBySource = [NSSortDescriptor sortDescriptorWithKey:@"munki_source_item" ascending:YES selector:@selector(localizedStandardCompare:)];
    [self.itemsToCopyArrayController setSortDescriptors:[NSArray arrayWithObjects:sortItemsToCopyByDestPath, sortItemsToCopyBySource, nil]];
    
    NSSortDescriptor *sortReceiptsByPackageID = [NSSortDescriptor sortDescriptorWithKey:@"munki_packageid" ascending:YES selector:@selector(localizedStandardCompare:)];
    NSSortDescriptor *sortReceiptsByName = [NSSortDescriptor sortDescriptorWithKey:@"munki_name" ascending:YES selector:@selector(localizedStandardCompare:)];
    [self.receiptsArrayController setSortDescriptors:[NSArray arrayWithObjects:sortReceiptsByPackageID, sortReceiptsByName, nil]];
    
    NSSortDescriptor *sortStringObjectsByTitle = [NSSortDescriptor sortDescriptorWithKey:@"title" ascending:YES selector:@selector(localizedStandardCompare:)];
    [self.updateForArrayController setSortDescriptors:[NSArray arrayWithObject:sortStringObjectsByTitle]];
    [self.requiresArrayController setSortDescriptors:[NSArray arrayWithObject:sortStringObjectsByTitle]];
    [self.blockingApplicationsArrayController setSortDescriptors:[NSArray arrayWithObject:sortStringObjectsByTitle]];
    
    [self.categoriesArrayController setSortDescriptors:@[sortStringObjectsByTitle]];
    [self.developersArrayController setSortDescriptors:@[sortStringObjectsByTitle]];
    
    NSSortDescriptor *sortByChoiceIdentifier = [NSSortDescriptor sortDescriptorWithKey:@"munki_choiceIdentifier" ascending:YES selector:@selector(localizedStandardCompare:)];
    NSSortDescriptor *sortByChoiceAttribute = [NSSortDescriptor sortDescriptorWithKey:@"munki_choiceAttribute" ascending:YES selector:@selector(localizedStandardCompare:)];
    [self.installerChoicesArrayController setSortDescriptors:[NSArray arrayWithObjects:sortByChoiceIdentifier, sortByChoiceAttribute, nil]];
    
    
    NSSortDescriptor *sortByVariableName = [NSSortDescriptor sortDescriptorWithKey:@"munki_installer_environment_key" ascending:YES selector:@selector(localizedStandardCompare:)];
    [self.installerEnvironmentVariablesArrayController setSortDescriptors:[NSArray arrayWithObjects:sortByVariableName, nil]];
    
    // Launch arguments keep their order, the order is significant
    NSSortDescriptor *sortByArgumentIndex = [NSSortDescriptor sortDescriptorWithKey:@"originalIndex" ascending:YES];
    [self.launchArgumentsArrayController setSortDescriptors:@[sortByArgumentIndex]];
}

/*
 Give the tables and their button bars the same bordered look as the
 catalogs and architectures checklists.
 */
- (void)configureTableBoxes
{
    [MATableBox boxTablesInView:self.window.contentView];
    for (MATableBox *box in [MATableBox boxTablesInView:self.launchArgumentsSheet.contentView]) {
        // The move buttons had text titles, show arrows like the other buttons
        for (NSButton *button in box.buttons) {
            NSString *symbolName = nil;
            if (button.action == @selector(moveLaunchArgumentUpAction:)) {
                symbolName = @"chevron.up";
            } else if (button.action == @selector(moveLaunchArgumentDownAction:)) {
                symbolName = @"chevron.down";
            }
            if (symbolName != nil) {
                button.image = [NSImage imageWithSystemSymbolName:symbolName accessibilityDescription:button.toolTip];
                button.imagePosition = NSImageOnly;
                [button.widthAnchor constraintEqualToConstant:20.0].active = YES;
            }
        }
    }
}

/*
 Puts the shared catalogs and architectures checklists in the containers
 the xib reserves for them. The lists fill their containers. Catalogs
 has its title in the xib; architectures gets one here.
 */
- (void)configureChecklists
{
    __weak typeof(self) weakSelf = self;
    NSArray *(^packagesProvider)(void) = ^NSArray *{
        PackageMO *package = weakSelf.pkginfoToEdit;
        return (package != nil) ? @[package] : @[];
    };

    self.catalogsChecklist = [[MACatalogsChecklist alloc] initWithMaximumListHeight:0];
    self.catalogsChecklist.packagesProvider = packagesProvider;
    NSView *catalogsContainer = self.catalogsContainer;
    MAChecklistBox *catalogsBox = self.catalogsChecklist.view;
    [catalogsContainer addSubview:catalogsBox];
    [NSLayoutConstraint activateConstraints:@[
        [catalogsBox.topAnchor constraintEqualToAnchor:catalogsContainer.topAnchor],
        [catalogsBox.leadingAnchor constraintEqualToAnchor:catalogsContainer.leadingAnchor],
        [catalogsBox.trailingAnchor constraintEqualToAnchor:catalogsContainer.trailingAnchor],
        [catalogsBox.bottomAnchor constraintEqualToAnchor:catalogsContainer.bottomAnchor],
    ]];

    self.architecturesChecklist = [[MAArchitecturesChecklist alloc] initWithMaximumListHeight:0];
    self.architecturesChecklist.packagesProvider = packagesProvider;

    NSTextField *titleLabel = [NSTextField labelWithString:NSLocalizedString(@"Supported architectures", @"Package editor architectures title")];
    titleLabel.translatesAutoresizingMaskIntoConstraints = NO;
    titleLabel.font = [NSFont systemFontOfSize:[NSFont smallSystemFontSize]];

    NSView *container = self.supportedArchitecturesContainer;
    MAChecklistBox *box = self.architecturesChecklist.view;
    [container addSubview:titleLabel];
    [container addSubview:box];
    [NSLayoutConstraint activateConstraints:@[
        [titleLabel.topAnchor constraintEqualToAnchor:container.topAnchor],
        [titleLabel.leadingAnchor constraintEqualToAnchor:container.leadingAnchor],
        [box.topAnchor constraintEqualToAnchor:titleLabel.bottomAnchor constant:4.0],
        [box.leadingAnchor constraintEqualToAnchor:container.leadingAnchor],
        [box.trailingAnchor constraintEqualToAnchor:container.trailingAnchor],
        [box.bottomAnchor constraintEqualToAnchor:container.bottomAnchor],
    ]];
}

- (void)setDefaultValuesFromPackage:(PackageMO *)aPackage
{
    [self stopAllExternalScriptSessions];
    
    // Mark the package as edited
    aPackage.hasUnstagedChangesValue = YES;
    
    // Also called when the editor moves to the next or previous package
    [self.catalogsChecklist refresh];
    [self.architecturesChecklist refresh];
    
    if (aPackage.munki_postinstall_script == nil) {
        self.temp_postinstall_script_enabled = NO;
        self.temp_postinstall_script = @"";
        [self.postinstallScriptTabViewItem setLabel:NSLocalizedString(@"Post-install", @"")];
    } else {
        self.temp_postinstall_script_enabled = YES;
        self.temp_postinstall_script = aPackage.munki_postinstall_script;
        [self.postinstallScriptTabViewItem setLabel:NSLocalizedString(@"Post-install*", @"")];
    }
    
    if (aPackage.munki_postuninstall_script == nil) {
        self.temp_postuninstall_script_enabled = NO;
        self.temp_postuninstall_script = @"";
        [self.postuninstallScriptTabViewItem setLabel:NSLocalizedString(@"Post-uninstall", @"")];
    } else {
        self.temp_postuninstall_script_enabled = YES;
        self.temp_postuninstall_script = aPackage.munki_postuninstall_script;
        [self.postuninstallScriptTabViewItem setLabel:NSLocalizedString(@"Post-uninstall*", @"")];
    }
    
    if (aPackage.munki_preinstall_script == nil) {
        self.temp_preinstall_script_enabled = NO;
        self.temp_preinstall_script = @"";
        [self.preinstallScriptTabViewItem setLabel:NSLocalizedString(@"Pre-install", @"")];
    } else {
        self.temp_preinstall_script_enabled = YES;
        self.temp_preinstall_script = aPackage.munki_preinstall_script;
        [self.preinstallScriptTabViewItem setLabel:NSLocalizedString(@"Pre-install*", @"")];
    }
    
    if (aPackage.munki_preuninstall_script == nil) {
        self.temp_preuninstall_script_enabled = NO;
        self.temp_preuninstall_script = @"";
        [self.preuninstallScriptTabViewItem setLabel:NSLocalizedString(@"Pre-uninstall", @"")];
    } else {
        self.temp_preuninstall_script_enabled = YES;
        self.temp_preuninstall_script = aPackage.munki_preuninstall_script;
        [self.preuninstallScriptTabViewItem setLabel:NSLocalizedString(@"Pre-uninstall*", @"")];
    }
    
    if (aPackage.munki_uninstall_script == nil) {
        self.temp_uninstall_script_enabled = NO;
        self.temp_uninstall_script = @"";
        [self.uninstallScriptTabViewItem setLabel:NSLocalizedString(@"Uninstall", @"")];
    } else {
        self.temp_uninstall_script_enabled = YES;
        self.temp_uninstall_script = aPackage.munki_uninstall_script;
        [self.uninstallScriptTabViewItem setLabel:NSLocalizedString(@"Uninstall*", @"")];
    }
    
    if (aPackage.munki_installcheck_script == nil) {
        self.temp_installcheck_script_enabled = NO;
        self.temp_installcheck_script = @"";
        [self.installCheckScriptTabViewItem setLabel:NSLocalizedString(@"Install Check", @"")];
    } else {
        self.temp_installcheck_script_enabled = YES;
        self.temp_installcheck_script = aPackage.munki_installcheck_script;
        [self.installCheckScriptTabViewItem setLabel:NSLocalizedString(@"Install Check*", @"")];
    }
    
    if (aPackage.munki_uninstallcheck_script == nil) {
        self.temp_uninstallcheck_script_enabled = NO;
        self.temp_uninstallcheck_script = @"";
        [self.uninstallCheckScriptTabViewItem setLabel:NSLocalizedString(@"Uninstall Check", @"")];
    } else {
        self.temp_uninstallcheck_script_enabled = YES;
        self.temp_uninstallcheck_script = aPackage.munki_uninstallcheck_script;
        [self.uninstallCheckScriptTabViewItem setLabel:NSLocalizedString(@"Uninstall Check*", @"")];
    }
    
    if (aPackage.munki_version_script == nil) {
        self.temp_version_script_enabled = NO;
        self.temp_version_script = @"";
        [self.versionScriptTabViewItem setLabel:NSLocalizedString(@"Version", @"")];
    } else {
        self.temp_version_script_enabled = YES;
        self.temp_version_script = aPackage.munki_version_script;
        [self.versionScriptTabViewItem setLabel:NSLocalizedString(@"Version*", @"")];
    }

    if (aPackage.munki_blocking_applications_quit_script == nil) {
        self.temp_blocking_applications_quit_script_enabled = NO;
        self.temp_blocking_applications_quit_script = @"";
        [self.blockingApplicationsQuitScriptTabViewItem setLabel:NSLocalizedString(@"Quit", @"")];
    } else {
        self.temp_blocking_applications_quit_script_enabled = YES;
        self.temp_blocking_applications_quit_script = aPackage.munki_blocking_applications_quit_script;
        [self.blockingApplicationsQuitScriptTabViewItem setLabel:NSLocalizedString(@"Quit*", @"")];
    }

    if (aPackage.munki_download_on_low_data == nil) {
        self.temp_download_on_low_data_enabled = NO;
        self.temp_download_on_low_data = @"auto";
    } else {
        self.temp_download_on_low_data_enabled = YES;
        self.temp_download_on_low_data = aPackage.munki_download_on_low_data;
    }

    if (aPackage.munki_force_install_after_date == nil) {
        
        /*
         Package doesn't have a forced date.
         Set the default date to something meaningful (now + 7 days)
         in case the user decides to enable it
         */
        
        NSDate *now = [NSDate date];
        NSCalendar *gregorian = [[NSCalendar alloc] initWithCalendarIdentifier:NSCalendarIdentifierGregorian];
        NSDateComponents *dateComponents = [gregorian components:( NSCalendarUnitHour | NSCalendarUnitDay | NSCalendarUnitMonth | NSCalendarUnitYear) fromDate:now];
        [dateComponents setMinute:0];
        [dateComponents setSecond:0];
        NSDate *normalizedDate = [gregorian dateFromComponents:dateComponents];
        
        NSDateComponents *offsetComponents = [[NSDateComponents alloc] init];
        [offsetComponents setDay:7];
        NSDate *newDate = [gregorian dateByAddingComponents:offsetComponents toDate:normalizedDate options:0];
        
        self.temp_force_install_after_date = newDate;
        self.temp_force_install_after_date_enabled = NO;
        
    } else {
        self.temp_force_install_after_date_enabled = YES;
        self.temp_force_install_after_date = aPackage.munki_force_install_after_date;
    }
    
    // Either key can hold the empty list, see commitChangesToCurrentPackage.
    // The list only counts as empty if neither key has items: Munki combines
    // the two keys.
    self.temp_blocking_applications_include_empty = ((aPackage.hasEmptyBlockingApplicationsValue ||
                                                      aPackage.hasEmptyBlockingApplicationsWithLaunchArgsValue) &&
                                                     [aPackage.blockingApplications count] == 0);
    
    [self updateIconNameComboBoxAutoCompleteList];
}

#pragma mark -
#pragma mark NSSplitView delegates

- (BOOL)splitView:(NSSplitView *)splitView canCollapseSubview:(NSView *)subview
{
	return NO;
}

- (BOOL)splitView:(NSSplitView *)splitView shouldCollapseSubview:(NSView *)subview forDoubleClickOnDividerAtIndex:(NSInteger)dividerIndex
{
	return NO;
}

- (CGFloat)splitView:(NSSplitView *)splitView constrainMinCoordinate:(CGFloat)proposedMin ofSubviewAt:(NSInteger)dividerIndex
{
    if ([splitView isVertical] == NO) {
        return proposedMin;
    }
    if (dividerIndex == 0) {
        return kMinSplitViewWidth;
    }
    return proposedMin;
}

- (CGFloat)splitView:(NSSplitView *)splitView constrainMaxCoordinate:(CGFloat)proposedMax ofSubviewAt:(NSInteger)dividerIndex
{
    if ([splitView isVertical] == NO) {
        return proposedMax;
    }
    if (dividerIndex == 0) {
        return [splitView frame].size.width - kMinSplitViewWidth;
    }
    return proposedMax;
}

/*
- (void)splitView:(NSSplitView *)sender resizeSubviewsWithOldSize:(NSSize)oldSize
{
    
}
*/

- (void)dealloc
{
    [self stopAllExternalScriptSessions];
    if (self.observingScriptEnabledKeys) {
        for (MAPackageScriptSlot *slot in self.scriptSlotsByKey.allValues) {
            [self removeObserver:self forKeyPath:slot.enabledProperty context:MAScriptEnabledObservationContext];
        }
        self.observingScriptEnabledKeys = NO;
    }
}

@end
