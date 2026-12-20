//
//  AdvancedPackageEditor.h
//  MunkiAdmin
//
//  Created by Juutilainen Hannes on 19.12.2011.
//

#import <Cocoa/Cocoa.h>

@class MASelectPkginfoItemsWindow;
@class MAPackageNameEditor;
@class MAInstallsItemEditor;
@class PackageMO;
@class MARequestStringValueController;
@class MAIconEditor;

// Identifiers of the main tab view items, set in MAAdvancedPackageEditor.xib
extern NSString * const MAPackageEditorTabBasicInfo;
extern NSString * const MAPackageEditorTabContents;
extern NSString * const MAPackageEditorTabRequirements;
extern NSString * const MAPackageEditorTabInstallation;
extern NSString * const MAPackageEditorTabBlockingApps;
extern NSString * const MAPackageEditorTabUninstall;
extern NSString * const MAPackageEditorTabScripts;
extern NSString * const MAPackageEditorTabAlerts;
extern NSString * const MAPackageEditorTabAdvanced;

@interface MAAdvancedPackageEditor : NSWindowController <NSTableViewDataSource, NSTableViewDelegate, NSMenuDelegate, NSComboBoxDelegate> {
     
    NSUndoManager *undoManager;
    
    MASelectPkginfoItemsWindow *pkginfoSelector;
}

- (void)installsItemEditorDidFinish:(id)sender returnCode:(NSModalResponse)returnCode object:(id)object;
- (IBAction)addInstallsItemFromDiskAction:(id)sender;
- (IBAction)createNewInstallsItem:(id)sender;
- (IBAction)renameCurrentPackageAction:(id)sender;
- (IBAction)createNewCategoryAction:(id)sender;
- (IBAction)createNewDeveloperAction:(id)sender;
- (IBAction)saveAction:(id)sender;
- (IBAction)editLaunchArgumentsAction:(id)sender;
- (IBAction)okLaunchArgumentsSheetAction:(id)sender;
- (IBAction)cancelLaunchArgumentsSheetAction:(id)sender;
- (IBAction)showBlockingApplicationsHelpAction:(id)sender;
- (IBAction)addLaunchArgumentAction:(id)sender;
- (IBAction)moveLaunchArgumentUpAction:(id)sender;
- (IBAction)moveLaunchArgumentDownAction:(id)sender;
- (IBAction)cancelAction:(id)sender;
- (IBAction)editScriptInExternalEditorAction:(id)sender;
- (void)endEditingInWindow;
- (void)commitChangesToCurrentPackage;
- (void)setDefaultValuesFromPackage:(PackageMO *)aPackage;
- (void)stopAllExternalScriptSessions;
/// Flushes disk→temp_* and warns if sessions are live. Returns NO if the user chooses Go Back.
- (BOOL)confirmProceedWithActiveExternalScriptSessions;
- (void)beginEditSessionWithObject:(PackageMO *)aPackage delegate:(id)modalDelegate;
// Opens the editor on the tab with the given identifier (MAPackageEditorTab...)
- (void)beginEditSessionWithObject:(PackageMO *)aPackage delegate:(id)modalDelegate tabIdentifier:(NSString *)tabIdentifier;

@property (weak) id delegate;
@property (weak) PackageMO *pkginfoToEdit;
@property (strong) MAInstallsItemEditor *installsItemEditor;
@property (strong) MAPackageNameEditor *packageNameEditor;
@property (strong) MARequestStringValueController *createNewCategoryController;
@property (strong) MARequestStringValueController *createNewDeveloperController;
@property (strong) MAIconEditor *iconEditor;
@property (weak) IBOutlet NSDatePicker *forceInstallDatePicker;
@property (weak) IBOutlet NSTabView *mainTabView;
@property (weak) IBOutlet NSTableView *installsTableView;
@property (weak) IBOutlet NSTableView *receiptsTableView;
@property (weak) IBOutlet NSTableView *itemsToCopyTableView;
@property (weak) IBOutlet NSTableView *installerChoicesXMLTableView;
@property (weak) IBOutlet NSTableView *blockingApplicationsTableView;
@property (weak) IBOutlet NSView *supportedArchitecturesContainer;
@property (weak) IBOutlet NSView *catalogsContainer;
@property (assign) IBOutlet NSTabViewItem *preinstallScriptTabViewItem;
@property (assign) IBOutlet NSTextView *preinstallScriptTextView;
@property (assign) IBOutlet NSTabViewItem *postinstallScriptTabViewItem;
@property (assign) IBOutlet NSTextView *postinstallScriptTextView;
@property (assign) IBOutlet NSTabViewItem *uninstallScriptTabViewItem;
@property (assign) IBOutlet NSTextView *uninstallScriptTextView;
@property (assign) IBOutlet NSTextView *uninstallScriptTextViewInMainTabView;
@property (assign) IBOutlet NSTabViewItem *preuninstallScriptTabViewItem;
@property (assign) IBOutlet NSTextView *preuninstallScriptTextView;
@property (assign) IBOutlet NSTabViewItem *postuninstallScriptTabViewItem;
@property (assign) IBOutlet NSTextView *postuninstallScriptTextView;
@property (assign) IBOutlet NSTabViewItem *installCheckScriptTabViewItem;
@property (assign) IBOutlet NSTextView *installCheckScriptTextView;
@property (assign) IBOutlet NSTabViewItem *uninstallCheckScriptTabViewItem;
@property (assign) IBOutlet NSTextView *uninstallCheckScriptTextView;
@property (assign) IBOutlet NSTabViewItem *versionScriptTabViewItem;
@property (assign) IBOutlet NSTextView *versionScriptTextView;
@property (assign) IBOutlet NSTabViewItem *blockingApplicationsQuitScriptTabViewItem;
@property (assign) IBOutlet NSTextView *blockingApplicationsQuitScriptTextView;
@property (weak) IBOutlet NSArrayController *installsItemsController;
@property (weak) IBOutlet NSObjectController *pkgController;
@property (weak) IBOutlet NSArrayController *receiptsArrayController;
@property (weak) IBOutlet NSArrayController *itemsToCopyArrayController;
@property (weak) IBOutlet NSArrayController *requiresArrayController;
@property (weak) IBOutlet NSArrayController *updateForArrayController;
@property (weak) IBOutlet NSArrayController *blockingApplicationsArrayController;
@property (weak) IBOutlet NSArrayController *installerChoicesArrayController;
@property (weak) IBOutlet NSArrayController *installerEnvironmentVariablesArrayController;
@property (strong) IBOutlet NSWindow *launchArgumentsSheet;
@property (strong) NSString *temp_launch_args_application_name;
@property (weak) IBOutlet NSArrayController *launchArgumentsArrayController;
@property (weak) IBOutlet NSTableView *launchArgumentsTableView;
@property (weak) IBOutlet NSArrayController *categoriesArrayController;
@property (weak) IBOutlet NSArrayController *developersArrayController;
@property (weak) IBOutlet NSComboBox *iconNameComboBox;

@property BOOL                  temp_force_install_after_date_enabled;
@property BOOL                  temp_postinstall_script_enabled;
@property BOOL                  temp_postuninstall_script_enabled;
@property BOOL                  temp_preinstall_script_enabled;
@property BOOL                  temp_preuninstall_script_enabled;
@property BOOL                  temp_uninstall_script_enabled;
@property BOOL                  temp_installcheck_script_enabled;
@property BOOL                  temp_uninstallcheck_script_enabled;
@property BOOL                  temp_version_script_enabled;
@property BOOL                  temp_blocking_applications_include_empty;
@property BOOL                  temp_blocking_applications_quit_script_enabled;
@property BOOL                  temp_download_on_low_data_enabled;
@property (strong) NSDate      *temp_force_install_after_date;
@property (strong) NSString    *temp_postinstall_script;
@property (strong) NSString    *temp_postuninstall_script;
@property (strong) NSString    *temp_preinstall_script;
@property (strong) NSString    *temp_preuninstall_script;
@property (strong) NSString    *temp_uninstall_script;
@property (strong) NSString    *temp_installcheck_script;
@property (strong) NSString    *temp_uninstallcheck_script;
@property (strong) NSString    *temp_version_script;
@property (strong) NSString    *temp_blocking_applications_quit_script;
@property (strong) NSString    *temp_download_on_low_data;
@property (strong) NSArray     *osVersions;
@property (strong) NSArray     *installerTypes;
@property (strong) NSArray     *iconNameSuggestions;


+ (NSArray *)knownOSVersions;
+ (NSArray *)availableIconNames;
@end
