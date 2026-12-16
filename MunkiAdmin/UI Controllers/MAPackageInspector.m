//
//  MAPackageInspector.m
//  MunkiAdmin
//

#import "MAPackageInspector.h"
#import "MAAdvancedPackageEditor.h"
#import "DataModelHeaders.h"
#import "MAMunkiAdmin_AppDelegate.h"
#import "MAPackagesView.h"
#import "MAMunkiRepositoryManager.h"
#import "MARequestStringValueController.h"
#import "MACoreDataManager.h"

static void *MAPackageInspectorSelectionContext = &MAPackageInspectorSelectionContext;
static void *MAPackageInspectorQuickEditContext = &MAPackageInspectorQuickEditContext;

// Menu item tag for the "New Category..." and "New Developer..." items
static const NSInteger kNewItemTag = 1;

// User defaults key: keys of the quick edit fields to show
static NSString * const MAPackageInspectorFieldsDefaultsKey = @"packageInspectorFields";

// User defaults key: keys of the sections to hide
static NSString * const MAPackageInspectorHiddenSectionsDefaultsKey = @"packageInspectorHiddenSections";

static NSString * const MAInspectorPlaceholder = @"–"; // en dash

// Shared geometry. The label column matches the pkginfo and installer boxes
// from the xib, so all sections line up.
static const CGFloat kLeadingInset = 16.0;
static const CGFloat kTrailingInset = 12.0;
static const CGFloat kLabelColumnWidth = 75.0;
static const CGFloat kSectionSpacing = 14.0;
static const CGFloat kSectionTitleSpacing = 8.0; // between a section title and its content
static const CGFloat kBottomBarHeight = 44.0;

// Checkbox lists scroll past about ten rows
static const CGFloat kChecklistMaxHeight = 170.0;


/*
 Document view for the scroll view. Flipped so content starts at the top.
 */
@interface MAPackageInspectorDocumentView : NSView
@end

@implementation MAPackageInspectorDocumentView
- (BOOL)isFlipped
{
    return YES;
}
@end


@interface MAPackageInspector () <NSMenuDelegate, NSComboBoxDelegate>
@property (weak) NSArrayController *packagesArrayController;
@property (strong) NSStackView *stackView;
@property (readwrite, strong) PackageMO *singleSelectedPackage;

// Quick edit controls
@property (strong) NSMutableDictionary *boolCheckboxes;     // attribute -> checkbox
@property (strong) NSPopUpButton *categoryPopUp;
@property (strong) NSPopUpButton *developerPopUp;
@property (strong) NSMutableDictionary *textControls;       // attribute -> text field or combo box
@property (strong) NSMutableDictionary *textDisplayedValues; // attribute -> shown string
@property (strong) NSComboBox *iconNameComboBox;
@property (strong) NSPopUpButton *restartActionPopUp;
@property (strong) NSStackView *catalogsStack;
@property (copy) NSArray *catalogObjects;
@property (strong) NSStackView *architecturesStack;
@property (strong) MARequestStringValueController *requestArchitectureController;
@property (strong) NSButton *addArchitectureButton;
@property (strong) NSButton *addCatalogButton;
@property (strong) MARequestStringValueController *requestCatalogController;

// Field configuration
@property (strong) NSMutableDictionary *fieldRows;
@property (strong) NSPopUpButton *actionPopUp;
@property (strong) NSMutableDictionary *sectionContainers; // section key -> title and content containers
@property (strong) NSMutableDictionary *sectionSeparators; // section key -> line above its title

// Contents and file sections
@property (strong) NSArray *contentsButtons;
@property (strong) NSArray *contentsCountFields;
@property (strong) NSArray *contentsArrowButtons;
@property (strong) NSPathControl *pkginfoPathControl;
@property (strong) NSTextField *pkginfoCreatedField;
@property (strong) NSTextField *pkginfoModifiedField;
@property (strong) NSPathControl *installerPathControl;
@property (strong) NSTextField *installerCreatedField;
@property (strong) NSTextField *installerModifiedField;
@end

@implementation MAPackageInspector

- (instancetype)initWithPackagesArrayController:(NSArrayController *)packagesArrayController
{
    self = [super initWithNibName:nil bundle:nil];
    if (self) {
        _packagesArrayController = packagesArrayController;
    }
    return self;
}

- (void)dealloc
{
    [[NSNotificationCenter defaultCenter] removeObserver:self];
    [NSObject cancelPreviousPerformRequestsWithTarget:self];
    if (self.isViewLoaded) {
        [self.packagesArrayController removeObserver:self forKeyPath:@"selectionIndexes" context:MAPackageInspectorSelectionContext];
        for (NSString *key in [[self class] quickEditKeys]) {
            [self.packagesArrayController removeObserver:self forKeyPath:[@"selection." stringByAppendingString:key] context:MAPackageInspectorQuickEditContext];
        }
    }
}

# pragma mark - Selection

- (void)updateSelection
{
    NSArray *selectedObjects = self.packagesArrayController.selectedObjects;
    self.singleSelectedPackage = (selectedObjects.count == 1) ? selectedObjects[0] : nil;
    [self refreshQuickEdit];
    [self refreshDetails];
}

/*
 Edits made elsewhere (the package editor, the list's menus, undo) change
 counts and dates the inspector cannot observe directly. Refresh once per
 batch of changes in the main context.
 */
- (void)managedObjectContextObjectsDidChange:(NSNotification *)notification
{
    if (![NSThread isMainThread]) return;
    if (notification.object != self.packagesArrayController.managedObjectContext) return;
    [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(refreshAll) object:nil];
    [self performSelector:@selector(refreshAll) withObject:nil afterDelay:0];
}

- (void)refreshAll
{
    [self refreshQuickEdit];
    [self refreshDetails];
}

- (void)observeValueForKeyPath:(NSString *)keyPath ofObject:(id)object change:(NSDictionary *)change context:(void *)context
{
    if (context == MAPackageInspectorSelectionContext) {
        [self updateSelection];
    } else if (context == MAPackageInspectorQuickEditContext) {
        [self refreshQuickEdit];
    } else {
        [super observeValueForKeyPath:keyPath ofObject:object change:change context:context];
    }
}

# pragma mark - Building the view

- (void)loadView
{
    NSView *rootView = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 231, 600)];

    // Scrolling content
    NSScrollView *scrollView = [[NSScrollView alloc] init];
    scrollView.translatesAutoresizingMaskIntoConstraints = NO;
    scrollView.drawsBackground = NO;
    scrollView.contentView.drawsBackground = NO;
    scrollView.borderType = NSNoBorder;
    scrollView.hasVerticalScroller = YES;
    scrollView.hasHorizontalScroller = NO;
    scrollView.autohidesScrollers = YES;
    [rootView addSubview:scrollView];

    MAPackageInspectorDocumentView *documentView = [[MAPackageInspectorDocumentView alloc] init];
    documentView.translatesAutoresizingMaskIntoConstraints = NO;
    scrollView.documentView = documentView;

    self.stackView = [[NSStackView alloc] init];
    self.stackView.translatesAutoresizingMaskIntoConstraints = NO;
    self.stackView.orientation = NSUserInterfaceLayoutOrientationVertical;
    self.stackView.alignment = NSLayoutAttributeLeading;
    self.stackView.spacing = kSectionSpacing;
    [documentView addSubview:self.stackView];

    // Bottom bar with the Properties button, outside the scroll view as before
    NSButton *propertiesButton = [NSButton buttonWithTitle:NSLocalizedString(@"Properties...", @"Package inspector button") target:nil action:@selector(getInfoAction:)];
    propertiesButton.translatesAutoresizingMaskIntoConstraints = NO;
    propertiesButton.controlSize = NSControlSizeSmall;
    propertiesButton.font = [NSFont systemFontOfSize:[NSFont smallSystemFontSize]];
    [rootView addSubview:propertiesButton];

    NSClipView *clipView = scrollView.contentView;
    [NSLayoutConstraint activateConstraints:@[
        [scrollView.topAnchor constraintEqualToAnchor:rootView.topAnchor],
        [scrollView.leadingAnchor constraintEqualToAnchor:rootView.leadingAnchor],
        [scrollView.trailingAnchor constraintEqualToAnchor:rootView.trailingAnchor],
        [scrollView.bottomAnchor constraintEqualToAnchor:rootView.bottomAnchor constant:-kBottomBarHeight],

        [documentView.topAnchor constraintEqualToAnchor:clipView.topAnchor],
        [documentView.leadingAnchor constraintEqualToAnchor:clipView.leadingAnchor],
        [documentView.widthAnchor constraintEqualToAnchor:clipView.widthAnchor],

        [self.stackView.topAnchor constraintEqualToAnchor:documentView.topAnchor constant:12.0],
        [self.stackView.leadingAnchor constraintEqualToAnchor:documentView.leadingAnchor],
        [self.stackView.trailingAnchor constraintEqualToAnchor:documentView.trailingAnchor],
        [self.stackView.bottomAnchor constraintEqualToAnchor:documentView.bottomAnchor constant:-12.0],

        [propertiesButton.trailingAnchor constraintEqualToAnchor:rootView.trailingAnchor constant:-kTrailingInset],
        [propertiesButton.centerYAnchor constraintEqualToAnchor:rootView.bottomAnchor constant:-(kBottomBarHeight / 2.0)],
    ]];

    // Sections
    [self addSection:[self headerSection]];
    self.sectionContainers = [NSMutableDictionary dictionary];
    self.sectionSeparators = [NSMutableDictionary dictionary];
    [self addSectionWithKey:@"quickEdit" title:NSLocalizedString(@"Quick Edit", @"Package inspector section") content:[self quickEditSection]];
    [self addSectionWithKey:@"contents" title:NSLocalizedString(@"Contents", @"Package inspector section") content:[self contentsSection]];
    [self addSectionWithKey:@"pkginfo" title:NSLocalizedString(@"Pkginfo", @"Package inspector section") content:[self pkginfoSection]];
    [self addSectionWithKey:@"installer" title:NSLocalizedString(@"Installer", @"Package inspector section") content:[self installerSection]];
    [self applyFieldVisibility];

    self.view = rootView;

    [self.packagesArrayController addObserver:self forKeyPath:@"selectionIndexes" options:0 context:MAPackageInspectorSelectionContext];
    for (NSString *key in [[self class] quickEditKeys]) {
        [self.packagesArrayController addObserver:self forKeyPath:[@"selection." stringByAppendingString:key] options:0 context:MAPackageInspectorQuickEditContext];
    }
    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(managedObjectContextObjectsDidChange:)
                                                 name:NSManagedObjectContextObjectsDidChangeNotification
                                               object:nil];
    [self updateSelection];
}

/*
 Adds a section that spans the stack width minus the standard insets
 */
- (NSView *)addSection:(NSView *)view
{
    view.translatesAutoresizingMaskIntoConstraints = NO;
    NSView *container = [[NSView alloc] init];
    container.translatesAutoresizingMaskIntoConstraints = NO;
    [container addSubview:view];
    [self.stackView addArrangedSubview:container];
    [NSLayoutConstraint activateConstraints:@[
        [container.widthAnchor constraintEqualToAnchor:self.stackView.widthAnchor],
        [view.topAnchor constraintEqualToAnchor:container.topAnchor],
        [view.bottomAnchor constraintEqualToAnchor:container.bottomAnchor],
        [view.leadingAnchor constraintEqualToAnchor:container.leadingAnchor constant:kLeadingInset],
        [view.trailingAnchor constraintEqualToAnchor:container.trailingAnchor constant:-kTrailingInset],
    ]];
    return container;
}

/*
 Top row holding only the gear menu, on the right edge
 */
- (NSView *)headerSection
{
    // Action menu for choosing the fields and sections shown
    self.actionPopUp = [[NSPopUpButton alloc] initWithFrame:NSZeroRect pullsDown:YES];
    self.actionPopUp.bordered = NO;
    self.actionPopUp.autoenablesItems = NO;
    self.actionPopUp.toolTip = NSLocalizedString(@"Choose the fields and sections shown", @"Package inspector tooltip");
    [(NSPopUpButtonCell *)self.actionPopUp.cell setArrowPosition:NSPopUpNoArrow];
    self.actionPopUp.menu.delegate = self;
    [self buildActionMenu];
    [self.actionPopUp setContentHuggingPriority:NSLayoutPriorityRequired forOrientation:NSLayoutConstraintOrientationHorizontal];

    NSStackView *row = [[NSStackView alloc] init];
    row.orientation = NSUserInterfaceLayoutOrientationHorizontal;
    row.alignment = NSLayoutAttributeCenterY;
    [row addView:self.actionPopUp inGravity:NSStackViewGravityTrailing];
    return row;
}

/*
 Adds a titled section: the title (with the line separating it from the
 section above) and the content, which hide together.
 */
- (void)addSectionWithKey:(NSString *)key title:(NSString *)title content:(NSView *)content
{
    NSBox *separator = [[NSBox alloc] init];
    separator.boxType = NSBoxSeparator;

    // Bold and secondary, like the section titles in Xcode's inspector
    NSTextField *label = [NSTextField labelWithString:title];
    label.font = [NSFont boldSystemFontOfSize:[NSFont systemFontSize]];
    label.textColor = [NSColor secondaryLabelColor];

    NSStackView *titleView = [NSStackView stackViewWithViews:@[separator, label]];
    titleView.orientation = NSUserInterfaceLayoutOrientationVertical;
    titleView.alignment = NSLayoutAttributeLeading;
    titleView.spacing = kSectionSpacing;
    [separator.widthAnchor constraintEqualToAnchor:titleView.widthAnchor].active = YES;

    NSView *titleContainer = [self addSection:titleView];
    NSView *contentContainer = [self addSection:content];
    [self.stackView setCustomSpacing:kSectionTitleSpacing afterView:titleContainer];
    self.sectionContainers[key] = @[titleContainer, contentContainer];
    self.sectionSeparators[key] = separator;
}

/*
 Rows of the contents section: label, key path counted on the package and
 the editor tab that edits it. Same order as the editor's tabs and tables.
 */
+ (NSArray *)contentsRows
{
    return @[
        @[NSLocalizedString(@"Installs", @"Package inspector row"),      @"installsItems.@count",         MAPackageEditorTabContents],
        @[NSLocalizedString(@"Receipts", @"Package inspector row"),      @"receipts.@count",              MAPackageEditorTabContents],
        @[NSLocalizedString(@"Requires", @"Package inspector row"),      @"requirements.@count",          MAPackageEditorTabRequirements],
        @[NSLocalizedString(@"Update for", @"Package inspector row"),    @"updateFor.@count",             MAPackageEditorTabRequirements],
        @[NSLocalizedString(@"Items to copy", @"Package inspector row"), @"itemsToCopy.@count",           MAPackageEditorTabInstallation],
        @[NSLocalizedString(@"Choices XML", @"Package inspector row"),   @"installerChoicesItems.@count", MAPackageEditorTabInstallation],
        @[NSLocalizedString(@"Blocking apps", @"Package inspector row"), @"blockingApplications.@count",  MAPackageEditorTabBlockingApps],
    ];
}

/*
 Counts of the package's list-type keys. Each one opens the package editor
 on the tab that edits it. Only usable with a single package selected.
 Catalogs and architectures are left out: quick edit covers them.
 */
- (NSView *)contentsSection
{
    // Same row spacing as quick edit so the sections read alike
    NSGridView *grid = [NSGridView gridViewWithNumberOfColumns:2 rows:0];
    grid.rowSpacing = 6.0;
    grid.columnSpacing = 4.0;
    grid.rowAlignment = NSGridRowAlignmentFirstBaseline;

    // The arrow and count go in the label column and the name in the value
    // column, so the names line up with the controls in the sections above.
    // The arrow and the name both open the editor on the row's tab.
    NSMutableArray *buttons = [NSMutableArray array];
    NSMutableArray *arrowButtons = [NSMutableArray array];
    NSMutableArray *countFields = [NSMutableArray array];
    for (NSArray *row in [[self class] contentsRows]) {
        NSString *toolTip = [NSString stringWithFormat:NSLocalizedString(@"Edit %@", @"Package inspector count button tooltip"), [row[0] lowercaseString]];

        NSButton *arrowButton = [NSButton buttonWithImage:[NSImage imageNamed:NSImageNameFollowLinkFreestandingTemplate] target:nil action:@selector(getInfoAction:)];
        arrowButton.bordered = NO;
        arrowButton.imageScaling = NSImageScaleProportionallyDown;
        arrowButton.identifier = row[2]; // getInfoAction: opens the editor on this tab
        arrowButton.toolTip = toolTip;
        [arrowButtons addObject:arrowButton];

        // At least two digits wide so the arrows line up for counts below
        // 100; a longer count widens only its own row
        NSTextField *countField = [NSTextField labelWithString:MAInspectorPlaceholder];
        countField.font = [NSFont monospacedDigitSystemFontOfSize:[NSFont smallSystemFontSize] weight:NSFontWeightRegular];
        countField.alignment = NSTextAlignmentRight;
        CGFloat twoDigitWidth = ceil([@"88" sizeWithAttributes:@{NSFontAttributeName: countField.font}].width) + 4.0; // + label padding
        [countField.widthAnchor constraintGreaterThanOrEqualToConstant:twoDigitWidth].active = YES;
        [countField setContentHuggingPriority:NSLayoutPriorityRequired forOrientation:NSLayoutConstraintOrientationHorizontal];
        [countFields addObject:countField];

        NSStackView *countStack = [NSStackView stackViewWithViews:@[arrowButton, countField]];
        countStack.orientation = NSUserInterfaceLayoutOrientationHorizontal;
        countStack.alignment = NSLayoutAttributeCenterY;
        countStack.spacing = 0.0;

        NSButton *button = [NSButton buttonWithTitle:row[0] target:nil action:@selector(getInfoAction:)];
        button.bordered = NO;
        button.controlSize = NSControlSizeRegular;
        button.font = [NSFont systemFontOfSize:[NSFont smallSystemFontSize]];
        button.alignment = NSTextAlignmentLeft;
        button.identifier = row[2];
        button.toolTip = toolTip;
        [buttons addObject:button];

        [grid addRowWithViews:@[countStack, button]];
    }
    self.contentsButtons = buttons;
    self.contentsArrowButtons = arrowButtons;
    self.contentsCountFields = countFields;

    NSGridColumn *labelColumn = [grid columnAtIndex:0];
    labelColumn.xPlacement = NSGridCellPlacementTrailing;
    labelColumn.width = kLabelColumnWidth - 2.0;
    [grid columnAtIndex:1].xPlacement = NSGridCellPlacementLeading;
    // Centered rather than on the baseline: the arrow has no text
    grid.rowAlignment = NSGridRowAlignmentNone;
    grid.yPlacement = NSGridCellPlacementCenter;

    return grid;
}

# pragma mark - Pkginfo and installer

- (NSPathControl *)filePathControl
{
    NSPathControl *pathControl = [[NSPathControl alloc] init];
    pathControl.pathStyle = NSPathStylePopUp;
    pathControl.controlSize = NSControlSizeSmall;
    pathControl.font = [NSFont systemFontOfSize:[NSFont smallSystemFontSize]];
    pathControl.focusRingType = NSFocusRingTypeNone;
    pathControl.placeholderString = MAInspectorPlaceholder;
    pathControl.target = self;
    pathControl.editable = NO;
    pathControl.action = @selector(pathControlAction:);
    [pathControl setContentCompressionResistancePriority:NSLayoutPriorityDefaultLow forOrientation:NSLayoutConstraintOrientationHorizontal];
    return pathControl;
}

- (NSTextField *)fileValueField
{
    NSTextField *field = [NSTextField labelWithString:MAInspectorPlaceholder];
    field.font = [NSFont systemFontOfSize:[NSFont smallSystemFontSize]];
    field.lineBreakMode = NSLineBreakByTruncatingTail;
    field.selectable = YES;
    [field setContentCompressionResistancePriority:NSLayoutPriorityDefaultLow forOrientation:NSLayoutConstraintOrientationHorizontal];
    return field;
}

- (NSGridView *)fileGridWithPathControl:(NSPathControl *)pathControl created:(NSTextField *)created modified:(NSTextField *)modified
{
    NSGridView *grid = [NSGridView gridViewWithNumberOfColumns:2 rows:0];
    grid.rowSpacing = 4.0;
    grid.columnSpacing = 4.0;
    grid.rowAlignment = NSGridRowAlignmentFirstBaseline;
    [grid addRowWithViews:@[[self quickEditLabel:NSLocalizedString(@"Location", @"Package inspector row")], pathControl]];
    [grid addRowWithViews:@[[self quickEditLabel:NSLocalizedString(@"Created", @"Package inspector row")], created]];
    [grid addRowWithViews:@[[self quickEditLabel:NSLocalizedString(@"Modified", @"Package inspector row")], modified]];

    NSGridColumn *labelColumn = [grid columnAtIndex:0];
    labelColumn.xPlacement = NSGridCellPlacementTrailing;
    labelColumn.width = kLabelColumnWidth - 2.0;
    [grid columnAtIndex:1].xPlacement = NSGridCellPlacementFill;
    return grid;
}

- (NSView *)pkginfoSection
{
    self.pkginfoPathControl = [self filePathControl];
    self.pkginfoCreatedField = [self fileValueField];
    self.pkginfoModifiedField = [self fileValueField];
    return [self fileGridWithPathControl:self.pkginfoPathControl created:self.pkginfoCreatedField modified:self.pkginfoModifiedField];
}

- (NSView *)installerSection
{
    self.installerPathControl = [self filePathControl];
    self.installerCreatedField = [self fileValueField];
    self.installerModifiedField = [self fileValueField];
    return [self fileGridWithPathControl:self.installerPathControl created:self.installerCreatedField modified:self.installerModifiedField];
}

/*
 Reveals the clicked path component in Finder
 */
- (void)pathControlAction:(NSPathControl *)sender
{
    NSURL *clickedURL = sender.clickedPathItem.URL;
    if (clickedURL != nil) {
        [[NSWorkspace sharedWorkspace] activateFileViewerSelectingURLs:@[clickedURL]];
    }
}

+ (NSString *)stringFromDate:(NSDate *)date
{
    static NSDateFormatter *formatter = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        formatter = [[NSDateFormatter alloc] init];
        formatter.dateStyle = NSDateFormatterShortStyle;
        formatter.timeStyle = NSDateFormatterShortStyle;
    });
    return (date != nil) ? [formatter stringFromDate:date] : MAInspectorPlaceholder;
}

/*
 Contents counts and file details. They describe one package, so with
 none or several selected they show a dash.
 */
- (void)refreshDetails
{
    if (!self.isViewLoaded) return;
    PackageMO *package = self.singleSelectedPackage;

    [[[self class] contentsRows] enumerateObjectsUsingBlock:^(NSArray *row, NSUInteger idx, BOOL *stop) {
        NSButton *button = self.contentsButtons[idx];
        NSTextField *countField = self.contentsCountFields[idx];
        NSNumber *count = [package valueForKeyPath:row[1]];
        countField.stringValue = (count != nil) ? [count description] : MAInspectorPlaceholder;
        // Empty lists recede so the ones with items stand out
        BOOL hasItems = (count.integerValue > 0);
        countField.textColor = hasItems ? [NSColor labelColor] : [NSColor tertiaryLabelColor];
        // A custom title color doesn't dim when the button is disabled
        NSColor *titleColor = (package == nil) ? [NSColor disabledControlTextColor] : (hasItems ? [NSColor labelColor] : [NSColor secondaryLabelColor]);
        button.attributedTitle = [[NSAttributedString alloc] initWithString:row[0] attributes:@{
            NSFontAttributeName: button.font,
            NSForegroundColorAttributeName: titleColor,
        }];
        button.enabled = (package != nil);
        [self.contentsArrowButtons[idx] setEnabled:(package != nil)];
    }];

    NSURL *pkginfoURL = package.packageInfoURL;
    self.pkginfoPathControl.URL = [pkginfoURL isKindOfClass:[NSURL class]] ? pkginfoURL : nil;
    self.pkginfoCreatedField.stringValue = [[self class] stringFromDate:package.packageInfoDateCreated];
    self.pkginfoModifiedField.stringValue = [[self class] stringFromDate:package.packageInfoDateModified];

    NSURL *installerURL = package.packageURL;
    self.installerPathControl.URL = [installerURL isKindOfClass:[NSURL class]] ? installerURL : nil;
    self.installerCreatedField.stringValue = [[self class] stringFromDate:package.packageDateCreated];
    self.installerModifiedField.stringValue = [[self class] stringFromDate:package.packageDateModified];
}

# pragma mark - Quick edit

/*
 Package keys shown in the quick edit section. The inspector observes
 them through the array controller's selection to stay up to date.
 */
+ (NSArray *)quickEditKeys
{
    NSMutableArray *keys = [NSMutableArray arrayWithObjects:@"catalogs", @"category", @"developer", @"munki_RestartAction", @"supportedArchitectures", nil];
    for (NSArray *definition in [self booleanFields]) {
        [keys addObject:definition[1]];
    }
    for (NSArray *definition in [self textFields]) {
        [keys addObject:definition[1]];
    }
    return keys;
}

/*
 Yes/no pkginfo keys shown as checkboxes: field key, package attribute,
 checkbox title and undo action name. A missing key counts as no.
 */
+ (NSArray *)booleanFields
{
    return @[
        @[@"autoremove",          @"munki_autoremove",           NSLocalizedString(@"Autoremove", @"Package inspector checkbox"),           NSLocalizedString(@"Set Autoremove", @"Undo action name")],
        @[@"uninstallable",       @"munki_uninstallable",        NSLocalizedString(@"Uninstallable", @"Package inspector checkbox"),        NSLocalizedString(@"Set Uninstallable", @"Undo action name")],
        @[@"unattendedInstall",   @"munki_unattended_install",   NSLocalizedString(@"Unattended install", @"Package inspector checkbox"),   NSLocalizedString(@"Set Unattended Install", @"Undo action name")],
        @[@"unattendedUninstall", @"munki_unattended_uninstall", NSLocalizedString(@"Unattended uninstall", @"Package inspector checkbox"), NSLocalizedString(@"Set Unattended Uninstall", @"Undo action name")],
        @[@"onDemand",            @"munki_OnDemand",             NSLocalizedString(@"OnDemand", @"Package inspector checkbox"),             NSLocalizedString(@"Set OnDemand", @"Undo action name")],
    ];
}

/*
 String keys edited as text: field key, package attribute, row label,
 undo action name and kind. Kinds: "text" (plain text field), "osVersion"
 (combo box of macOS versions, validated) and "iconName" (combo box of
 the repository's icons).
 */
+ (NSArray *)textFields
{
    return @[
        @[@"displayName", @"munki_display_name",       NSLocalizedString(@"Display name", @"Package inspector row"), NSLocalizedString(@"Set Display Name", @"Undo action name"), @"text"],
        @[@"iconName",    @"munki_icon_name",          NSLocalizedString(@"Icon name", @"Package inspector row"),    NSLocalizedString(@"Set Icon Name", @"Undo action name"),    @"iconName"],
        @[@"minimumOS",   @"munki_minimum_os_version", NSLocalizedString(@"Minimum OS", @"Package inspector row"),   NSLocalizedString(@"Set Minimum OS", @"Undo action name"),   @"osVersion"],
        @[@"maximumOS",   @"munki_maximum_os_version", NSLocalizedString(@"Maximum OS", @"Package inspector row"),   NSLocalizedString(@"Set Maximum OS", @"Undo action name"),   @"osVersion"],
    ];
}

+ (NSArray *)textFieldDefinitionForAttribute:(NSString *)attribute
{
    for (NSArray *definition in [self textFields]) {
        if ([definition[1] isEqualToString:attribute]) return definition;
    }
    return nil;
}

/*
 RestartAction values offered in the pop-up, besides removing the key
 */
+ (NSArray *)restartActions
{
    return @[@"RequireLogout", @"RecommendRestart", @"RequireRestart", @"RequireShutdown"];
}

- (NSView *)quickEditSection
{
    NSFont *smallFont = [NSFont systemFontOfSize:[NSFont smallSystemFontSize]];

    NSMutableDictionary *rowViews = [NSMutableDictionary dictionary];

    self.boolCheckboxes = [NSMutableDictionary dictionary];
    for (NSArray *definition in [[self class] booleanFields]) {
        NSButton *checkbox = [self quickEditCheckbox:definition[2] action:@selector(booleanFieldAction:)];
        checkbox.identifier = definition[1];
        self.boolCheckboxes[definition[1]] = checkbox;
        rowViews[definition[0]] = @[[NSGridCell emptyContentView], checkbox];
    }

    self.textControls = [NSMutableDictionary dictionary];
    self.textDisplayedValues = [NSMutableDictionary dictionary];
    for (NSArray *definition in [[self class] textFields]) {
        NSString *kind = definition[4];
        NSTextField *control = nil;
        if ([kind isEqualToString:@"text"]) {
            control = [NSTextField textFieldWithString:@""];
        } else {
            NSComboBox *comboBox = [[NSComboBox alloc] init];
            comboBox.completes = YES;
            comboBox.numberOfVisibleItems = 12;
            if ([kind isEqualToString:@"osVersion"]) {
                [comboBox addItemsWithObjectValues:[MAAdvancedPackageEditor knownOSVersions]];
            } else {
                // Filled from the repository's icons when used
                self.iconNameComboBox = comboBox;
            }
            control = comboBox;
        }
        control.controlSize = NSControlSizeSmall;
        control.font = smallFont;
        control.usesSingleLineMode = YES;
        control.cell.scrollable = YES;
        control.cell.sendsActionOnEndEditing = YES;
        control.identifier = definition[1];
        control.target = self;
        control.action = @selector(textControlAction:);
        control.delegate = self;
        [control setContentCompressionResistancePriority:NSLayoutPriorityDefaultLow forOrientation:NSLayoutConstraintOrientationHorizontal];
        self.textControls[definition[1]] = control;
        rowViews[definition[0]] = @[[self quickEditLabel:definition[2]], control];
    }

    self.categoryPopUp = [self quickEditPopUp];
    self.developerPopUp = [self quickEditPopUp];
    self.restartActionPopUp = [self quickEditPopUp];
    self.restartActionPopUp.action = @selector(restartActionPopUpAction:);
    self.restartActionPopUp.menu.delegate = nil; // fixed list, rebuilt on refresh

    // Catalogs and architectures are checkbox lists in a bordered box with
    // a "+" bar, like the Target Membership list in Xcode's inspector. Their
    // checkboxes are rebuilt when the catalogs or architectures change.
    self.catalogsStack = [self checklistStack];
    self.addCatalogButton = [self checklistAddButtonWithAction:@selector(newCatalogAction:)];
    self.addCatalogButton.toolTip = NSLocalizedString(@"New catalog with the selected packages", @"Package inspector tooltip");
    NSView *catalogsList = [self checklistWithStack:self.catalogsStack addButton:self.addCatalogButton];

    self.architecturesStack = [self checklistStack];
    self.architecturesStack.toolTip = NSLocalizedString(@"With no architecture checked the package installs on any architecture", @"Package inspector tooltip");
    self.addArchitectureButton = [self checklistAddButtonWithAction:@selector(addArchitectureAction:)];
    self.addArchitectureButton.toolTip = NSLocalizedString(@"Add an architecture to the selected packages", @"Package inspector tooltip");
    NSView *architecturesList = [self checklistWithStack:self.architecturesStack addButton:self.addArchitectureButton];

    NSGridView *grid = [NSGridView gridViewWithNumberOfColumns:2 rows:0];
    grid.rowSpacing = 6.0;
    grid.columnSpacing = 4.0;
    grid.rowAlignment = NSGridRowAlignmentFirstBaseline;

    // Rows in the order of +fieldDefinitions
    rowViews[@"catalogs"] = @[[self checklistLabel:NSLocalizedString(@"Catalogs", @"Package inspector row")], catalogsList];
    rowViews[@"category"] = @[[self quickEditLabel:NSLocalizedString(@"Category", @"Package inspector row")], self.categoryPopUp];
    rowViews[@"developer"] = @[[self quickEditLabel:NSLocalizedString(@"Developer", @"Package inspector row")], self.developerPopUp];
    rowViews[@"restartAction"] = @[[self quickEditLabel:NSLocalizedString(@"Restart action", @"Package inspector row")], self.restartActionPopUp];
    rowViews[@"architectures"] = @[[self checklistLabel:NSLocalizedString(@"Architectures", @"Package inspector row")], architecturesList];
    self.fieldRows = [NSMutableDictionary dictionary];
    for (NSArray *definition in [[self class] fieldDefinitions]) {
        NSString *fieldKey = definition[0];
        self.fieldRows[fieldKey] = [grid addRowWithViews:rowViews[fieldKey]];
    }

    NSGridColumn *labelColumn = [grid columnAtIndex:0];
    labelColumn.xPlacement = NSGridCellPlacementTrailing;
    labelColumn.width = kLabelColumnWidth - 2.0;
    [grid columnAtIndex:1].xPlacement = NSGridCellPlacementFill;
    // Checkboxes keep their natural width
    for (NSButton *checkbox in self.boolCheckboxes.allValues) {
        [grid cellForView:checkbox].xPlacement = NSGridCellPlacementLeading;
    }
    // The lists line up with the other controls; their labels sit at the
    // top, next to the first checkbox
    for (NSView *list in @[catalogsList, architecturesList]) {
        NSGridRow *row = [grid cellForView:list].row;
        row.rowAlignment = NSGridRowAlignmentNone;
        row.yPlacement = NSGridCellPlacementTop;
    }

    return grid;
}

- (NSButton *)quickEditCheckbox:(NSString *)title action:(SEL)action
{
    NSButton *checkbox = [NSButton checkboxWithTitle:title target:self action:action];
    checkbox.controlSize = NSControlSizeSmall;
    checkbox.font = [NSFont systemFontOfSize:[NSFont smallSystemFontSize]];
    checkbox.allowsMixedState = YES;
    // Long catalog names truncate instead of widening the inspector
    checkbox.lineBreakMode = NSLineBreakByTruncatingTail;
    [checkbox setContentCompressionResistancePriority:NSLayoutPriorityDefaultLow forOrientation:NSLayoutConstraintOrientationHorizontal];
    return checkbox;
}

# pragma mark Checklists

- (NSStackView *)checklistStack
{
    NSStackView *stack = [[NSStackView alloc] init];
    stack.translatesAutoresizingMaskIntoConstraints = NO;
    stack.orientation = NSUserInterfaceLayoutOrientationVertical;
    stack.alignment = NSLayoutAttributeLeading;
    stack.spacing = 3.0;
    stack.edgeInsets = NSEdgeInsetsMake(6.0, 8.0, 6.0, 8.0);
    return stack;
}

- (NSButton *)checklistAddButtonWithAction:(SEL)action
{
    NSButton *button = [NSButton buttonWithImage:[NSImage imageNamed:NSImageNameAddTemplate] target:self action:action];
    button.translatesAutoresizingMaskIntoConstraints = NO;
    button.bordered = NO;
    button.imageScaling = NSImageScaleProportionallyDown;
    return button;
}

/*
 Row label for a checkbox list, lowered to line up with the first
 checkbox inside the list's border and inset
 */
- (NSView *)checklistLabel:(NSString *)title
{
    NSTextField *label = [self quickEditLabel:title];
    label.translatesAutoresizingMaskIntoConstraints = NO;
    NSView *container = [[NSView alloc] init];
    container.translatesAutoresizingMaskIntoConstraints = NO;
    [container addSubview:label];
    [NSLayoutConstraint activateConstraints:@[
        [label.topAnchor constraintEqualToAnchor:container.topAnchor constant:7.0],
        [label.leadingAnchor constraintGreaterThanOrEqualToAnchor:container.leadingAnchor],
        [label.trailingAnchor constraintEqualToAnchor:container.trailingAnchor],
        [label.bottomAnchor constraintEqualToAnchor:container.bottomAnchor],
    ]];
    return container;
}

/*
 A bordered box holding the checkboxes, with a bar for the "+" button
 along the bottom of the box
 */
- (NSView *)checklistWithStack:(NSStackView *)stack addButton:(NSButton *)addButton
{
    NSBox *box = [[NSBox alloc] init];
    box.translatesAutoresizingMaskIntoConstraints = NO;
    box.boxType = NSBoxCustom;
    box.titlePosition = NSNoTitle;
    box.borderColor = [NSColor separatorColor];
    box.fillColor = [NSColor controlBackgroundColor];
    box.borderWidth = 1.0;
    box.cornerRadius = 5.0;
    box.contentViewMargins = NSZeroSize;

    NSBox *barLine = [[NSBox alloc] init];
    barLine.translatesAutoresizingMaskIntoConstraints = NO;
    barLine.boxType = NSBoxSeparator;

    // The checkboxes scroll once the list reaches its maximum height
    NSScrollView *scrollView = [[NSScrollView alloc] init];
    scrollView.translatesAutoresizingMaskIntoConstraints = NO;
    scrollView.drawsBackground = NO;
    scrollView.contentView.drawsBackground = NO;
    scrollView.borderType = NSNoBorder;
    scrollView.hasVerticalScroller = YES;
    scrollView.hasHorizontalScroller = NO;
    scrollView.autohidesScrollers = YES;
    MAPackageInspectorDocumentView *documentView = [[MAPackageInspectorDocumentView alloc] init];
    documentView.translatesAutoresizingMaskIntoConstraints = NO;
    scrollView.documentView = documentView;
    [documentView addSubview:stack];
    NSClipView *clipView = scrollView.contentView;

    // As tall as the checkboxes, up to the maximum
    NSLayoutConstraint *fitHeight = [scrollView.heightAnchor constraintEqualToAnchor:documentView.heightAnchor];
    fitHeight.priority = NSLayoutPriorityDefaultHigh;

    NSView *content = box.contentView;
    [content addSubview:scrollView];
    [content addSubview:barLine];
    [content addSubview:addButton];

    [NSLayoutConstraint activateConstraints:@[

        [scrollView.topAnchor constraintEqualToAnchor:content.topAnchor],
        [scrollView.leadingAnchor constraintEqualToAnchor:content.leadingAnchor],
        [scrollView.trailingAnchor constraintEqualToAnchor:content.trailingAnchor],
        [scrollView.heightAnchor constraintLessThanOrEqualToConstant:kChecklistMaxHeight],
        fitHeight,

        [documentView.topAnchor constraintEqualToAnchor:clipView.topAnchor],
        [documentView.leadingAnchor constraintEqualToAnchor:clipView.leadingAnchor],
        [documentView.widthAnchor constraintEqualToAnchor:clipView.widthAnchor],

        [stack.topAnchor constraintEqualToAnchor:documentView.topAnchor],
        [stack.leadingAnchor constraintEqualToAnchor:documentView.leadingAnchor],
        [stack.trailingAnchor constraintEqualToAnchor:documentView.trailingAnchor],
        [stack.bottomAnchor constraintEqualToAnchor:documentView.bottomAnchor],

        [barLine.topAnchor constraintEqualToAnchor:scrollView.bottomAnchor],
        [barLine.leadingAnchor constraintEqualToAnchor:content.leadingAnchor],
        [barLine.trailingAnchor constraintEqualToAnchor:content.trailingAnchor],

        [addButton.topAnchor constraintEqualToAnchor:barLine.bottomAnchor constant:2.0],
        [addButton.leadingAnchor constraintEqualToAnchor:content.leadingAnchor constant:6.0],
        [addButton.widthAnchor constraintEqualToConstant:20.0],
        [addButton.heightAnchor constraintEqualToConstant:18.0],
        [addButton.bottomAnchor constraintEqualToAnchor:content.bottomAnchor constant:-2.0],
    ]];
    return box;
}

/*
 Checkbox state for a flag that onCount of total selected packages have
 */
+ (NSControlStateValue)stateForCount:(NSUInteger)onCount total:(NSUInteger)total
{
    if (onCount == 0) return NSControlStateValueOff;
    if (onCount == total) return NSControlStateValueOn;
    return NSControlStateValueMixed;
}

- (NSTextField *)quickEditLabel:(NSString *)title
{
    NSTextField *label = [NSTextField labelWithString:title];
    label.font = [NSFont systemFontOfSize:[NSFont smallSystemFontSize]];
    label.alignment = NSTextAlignmentRight;
    return label;
}

- (NSPopUpButton *)quickEditPopUp
{
    NSPopUpButton *popUp = [[NSPopUpButton alloc] initWithFrame:NSZeroRect pullsDown:NO];
    popUp.controlSize = NSControlSizeSmall;
    popUp.font = [NSFont systemFontOfSize:[NSFont smallSystemFontSize]];
    popUp.autoenablesItems = NO;
    popUp.menu.delegate = self;
    popUp.target = self;
    popUp.action = @selector(popUpAction:);
    [popUp setContentCompressionResistancePriority:NSLayoutPriorityDefaultLow forOrientation:NSLayoutConstraintOrientationHorizontal];
    return popUp;
}

/*
 Returns the value all selected packages share for key. Sets *mixed and
 returns nil when they differ.
 */
- (id)commonValueForKey:(NSString *)key mixed:(BOOL *)mixed
{
    *mixed = NO;
    id common = nil;
    BOOL isFirst = YES;
    for (PackageMO *package in self.packagesArrayController.selectedObjects) {
        id value = [package valueForKey:key];
        if (isFirst) {
            common = value;
            isFirst = NO;
        } else if (common != value && ![common isEqual:value]) {
            *mixed = YES;
            return nil;
        }
    }
    return common;
}

- (void)refreshQuickEdit
{
    if (!self.isViewLoaded) return;

    NSArray *selectedPackages = self.packagesArrayController.selectedObjects;
    BOOL hasSelection = (selectedPackages.count > 0);

    // Yes/no fields. A missing key counts as off.
    for (NSArray *definition in [[self class] booleanFields]) {
        NSString *attribute = definition[1];
        NSUInteger onCount = 0;
        for (PackageMO *package in selectedPackages) {
            if ([[package valueForKey:attribute] boolValue]) onCount++;
        }
        NSButton *checkbox = self.boolCheckboxes[attribute];
        checkbox.state = [[self class] stateForCount:onCount total:selectedPackages.count];
        checkbox.enabled = hasSelection;
    }

    // Catalogs
    [self rebuildCatalogCheckboxesIfNeeded];
    NSArray *catalogCheckboxes = self.catalogsStack.arrangedSubviews;
    [self.catalogObjects enumerateObjectsUsingBlock:^(CatalogMO *catalog, NSUInteger idx, BOOL *stop) {
        NSUInteger inCatalogCount = 0;
        for (PackageMO *package in selectedPackages) {
            if ([[self class] package:package isInCatalog:catalog]) inCatalogCount++;
        }
        NSButton *checkbox = catalogCheckboxes[idx];
        checkbox.state = [[self class] stateForCount:inCatalogCount total:selectedPackages.count];
        checkbox.enabled = hasSelection;
    }];

    // Architectures
    [self rebuildArchitectureCheckboxesIfNeeded];
    self.addArchitectureButton.enabled = hasSelection;
    self.addCatalogButton.enabled = (self.packagesArrayController.managedObjectContext != nil);
    for (NSButton *checkbox in self.architecturesStack.arrangedSubviews) {
        NSUInteger supportedCount = 0;
        for (PackageMO *package in selectedPackages) {
            if ([[package supportedArchitecturesStrings] containsObject:checkbox.title]) supportedCount++;
        }
        checkbox.state = [[self class] stateForCount:supportedCount total:selectedPackages.count];
        checkbox.enabled = hasSelection;
    }

    // Category and developer
    [self rebuildPopUp:self.categoryPopUp];
    [self rebuildPopUp:self.developerPopUp];
    self.categoryPopUp.enabled = hasSelection;
    self.developerPopUp.enabled = hasSelection;

    // Restart action
    [self rebuildRestartActionPopUp];
    self.restartActionPopUp.enabled = hasSelection;

    // Text fields and combo boxes
    for (NSString *attribute in self.textControls) {
        BOOL mixed = NO;
        NSString *value = [self commonValueForKey:attribute mixed:&mixed];
        NSTextField *control = self.textControls[attribute];
        self.textDisplayedValues[attribute] = (value != nil) ? value : @"";
        control.stringValue = self.textDisplayedValues[attribute];
        control.placeholderString = mixed ? NSLocalizedString(@"Multiple values", @"Package inspector placeholder") : nil;
        control.enabled = hasSelection;
    }
}

/*
 Runs change on every selected package and marks the ones it changed.
 Core Data groups the changes of one event into a single undo step.
 */
- (void)applyToSelectedPackages:(BOOL (^)(PackageMO *package))change actionName:(NSString *)actionName
{
    for (PackageMO *package in self.packagesArrayController.selectedObjects) {
        if (change(package)) {
            package.hasUnstagedChangesValue = YES;
        }
    }
    [self.packagesArrayController.managedObjectContext.undoManager setActionName:actionName];
}

# pragma mark Yes/no fields

- (void)booleanFieldAction:(NSButton *)sender
{
    NSString *attribute = sender.identifier;
    NSString *actionName = nil;
    for (NSArray *definition in [[self class] booleanFields]) {
        if ([definition[1] isEqualToString:attribute]) actionName = definition[3];
    }

    // Off or mixed turns it on for all selected packages, on turns it off
    BOOL allOn = YES;
    for (PackageMO *package in self.packagesArrayController.selectedObjects) {
        if (![[package valueForKey:attribute] boolValue]) {
            allOn = NO;
            break;
        }
    }
    NSNumber *newValue = @(!allOn);
    [self applyToSelectedPackages:^BOOL(PackageMO *package) {
        NSNumber *oldValue = [package valueForKey:attribute];
        if (oldValue != nil && oldValue.boolValue == newValue.boolValue) return NO;
        [package setValue:newValue forKey:attribute];
        return YES;
    } actionName:actionName];
    [self refreshQuickEdit];
}

# pragma mark Restart action

/*
 "Multiple values" when the selected packages differ, "None" (no key),
 the standard actions, and any other value a package already uses.
 */
- (void)rebuildRestartActionPopUp
{
    NSMenu *menu = self.restartActionPopUp.menu;
    [menu removeAllItems];

    BOOL mixed = NO;
    NSString *current = [self commonValueForKey:@"munki_RestartAction" mixed:&mixed];

    NSMenuItem *selectedItem = nil;
    if (mixed) {
        selectedItem = [menu addItemWithTitle:NSLocalizedString(@"Multiple values", @"Package inspector placeholder") action:NULL keyEquivalent:@""];
        selectedItem.enabled = NO;
        [menu addItem:[NSMenuItem separatorItem]];
    }
    NSMenuItem *noneItem = [menu addItemWithTitle:NSLocalizedString(@"None", @"Package inspector restart action") action:NULL keyEquivalent:@""];
    if (!mixed && current.length == 0) selectedItem = noneItem;

    NSMutableArray *values = [[[self class] restartActions] mutableCopy];
    for (PackageMO *package in self.packagesArrayController.selectedObjects) {
        NSString *value = package.munki_RestartAction;
        if (value.length > 0 && ![values containsObject:value]) [values addObject:value];
    }
    for (NSString *value in values) {
        NSMenuItem *item = [menu addItemWithTitle:value action:NULL keyEquivalent:@""];
        item.representedObject = value;
        if (!mixed && [current isEqualToString:value]) selectedItem = item;
    }
    [self.restartActionPopUp selectItem:selectedItem];
}

- (void)restartActionPopUpAction:(NSPopUpButton *)popUp
{
    NSMenuItem *item = popUp.selectedItem;
    if (item.enabled) {
        NSString *newValue = item.representedObject;
        [self applyToSelectedPackages:^BOOL(PackageMO *package) {
            NSString *oldValue = package.munki_RestartAction;
            if (oldValue.length == 0 && newValue == nil) return NO;
            if ([oldValue isEqualToString:newValue]) return NO;
            package.munki_RestartAction = newValue;
            return YES;
        } actionName:NSLocalizedString(@"Set Restart Action", @"Undo action name")];
    }
    [self refreshQuickEdit];
}

# pragma mark Category and developer

/*
 Fills a category or developer pop-up: a "Multiple values" item when the
 selected packages differ, the "none" item, every existing object and
 a "New..." item.
 */
- (void)rebuildPopUp:(NSPopUpButton *)popUp
{
    BOOL isCategory = (popUp == self.categoryPopUp);
    NSString *key = isCategory ? @"category" : @"developer";

    NSMenu *menu = popUp.menu;
    [menu removeAllItems];

    BOOL mixed = NO;
    id current = [self commonValueForKey:key mixed:&mixed];

    NSMenuItem *mixedItem = nil;
    if (mixed) {
        mixedItem = [menu addItemWithTitle:NSLocalizedString(@"Multiple values", @"Package inspector placeholder") action:NULL keyEquivalent:@""];
        mixedItem.enabled = NO;
        [menu addItem:[NSMenuItem separatorItem]];
    }

    NSString *noneTitle = isCategory ? NSLocalizedString(@"Uncategorized", @"") : NSLocalizedString(@"Unknown", @"");
    NSMenuItem *noneItem = [menu addItemWithTitle:noneTitle action:NULL keyEquivalent:@""];
    NSMenuItem *selectedItem = mixed ? mixedItem : noneItem;

    NSManagedObjectContext *moc = self.packagesArrayController.managedObjectContext;
    if (moc) {
        NSFetchRequest *fetchRequest = [NSFetchRequest fetchRequestWithEntityName:(isCategory ? @"Category" : @"Developer")];
        fetchRequest.sortDescriptors = @[[NSSortDescriptor sortDescriptorWithKey:@"title" ascending:YES selector:@selector(localizedStandardCompare:)]];
        NSArray *objects = [moc executeFetchRequest:fetchRequest error:nil];
        for (id object in objects) {
            NSString *title = [object valueForKey:@"title"];
            NSMenuItem *item = [menu addItemWithTitle:(title != nil ? title : @"") action:NULL keyEquivalent:@""];
            item.representedObject = object;
            if (!mixed && object == current) {
                selectedItem = item;
            }
        }
    }

    [menu addItem:[NSMenuItem separatorItem]];
    NSString *newTitle = isCategory ? NSLocalizedString(@"New Category...", @"") : NSLocalizedString(@"New Developer...", @"");
    NSMenuItem *newItem = [menu addItemWithTitle:newTitle action:NULL keyEquivalent:@""];
    newItem.tag = kNewItemTag;

    [popUp selectItem:selectedItem];
}

- (void)menuNeedsUpdate:(NSMenu *)menu
{
    if (menu == self.actionPopUp.menu) {
        [self buildActionMenu];
        return;
    }
    // Pick up categories and developers created or renamed elsewhere
    if (menu == self.categoryPopUp.menu) {
        [self rebuildPopUp:self.categoryPopUp];
    } else if (menu == self.developerPopUp.menu) {
        [self rebuildPopUp:self.developerPopUp];
    }
}

- (void)popUpAction:(NSPopUpButton *)popUp
{
    BOOL isCategory = (popUp == self.categoryPopUp);
    NSMenuItem *item = popUp.selectedItem;

    if (item.tag == kNewItemTag) {
        // Asks for a name, creates the object and assigns the selected packages
        if (isCategory) {
            [self.packagesView createNewCategoryAndAddSelectedPackages];
        } else {
            [self.packagesView createNewDeveloperAndAssignSelectedPackages];
        }
    } else if (item.enabled) {
        id newValue = item.representedObject;
        NSString *key = isCategory ? @"category" : @"developer";
        BOOL mixed = NO;
        id current = [self commonValueForKey:key mixed:&mixed];
        if (mixed || current != newValue) {
            if (isCategory) {
                [self.packagesView addSelectedPackagesToCategory:newValue];
            } else {
                [self.packagesView assignSelectedPackagesToDeveloper:newValue];
            }
            NSString *actionName = isCategory ? NSLocalizedString(@"Set Category", @"Undo action name") : NSLocalizedString(@"Set Developer", @"Undo action name");
            [self.packagesArrayController.managedObjectContext.undoManager setActionName:actionName];
        }
    }
    [self refreshQuickEdit];
}

# pragma mark Catalogs

/*
 Recreates the catalog checkboxes when catalogs were added, removed or
 renamed since the last refresh.
 */
- (void)rebuildCatalogCheckboxesIfNeeded
{
    NSManagedObjectContext *moc = self.packagesArrayController.managedObjectContext;
    NSArray *catalogs = @[];
    if (moc) {
        NSFetchRequest *fetchRequest = [NSFetchRequest fetchRequestWithEntityName:@"Catalog"];
        fetchRequest.sortDescriptors = @[[NSSortDescriptor sortDescriptorWithKey:@"title" ascending:YES selector:@selector(localizedStandardCompare:)]];
        NSArray *results = [moc executeFetchRequest:fetchRequest error:nil];
        if (results) catalogs = results;
    }

    NSArray *titles = [catalogs valueForKey:@"title"];
    NSArray *currentTitles = [self.catalogsStack.arrangedSubviews valueForKey:@"title"];
    if ([catalogs isEqualToArray:self.catalogObjects] && [titles isEqualToArray:currentTitles]) return;

    for (NSView *view in [self.catalogsStack.arrangedSubviews copy]) {
        [self.catalogsStack removeView:view];
    }
    for (CatalogMO *catalog in catalogs) {
        NSButton *checkbox = [self quickEditCheckbox:(catalog.title != nil ? catalog.title : @"") action:@selector(catalogAction:)];
        [self.catalogsStack addArrangedSubview:checkbox];
    }
    self.catalogObjects = catalogs;
}

/*
 Same rule the pkginfo writer uses: a package info overrides the catalog info
 */
+ (BOOL)package:(PackageMO *)package isInCatalog:(CatalogMO *)catalog
{
    return [[package catalogStrings] containsObject:catalog.title];
}

/*
 Adds or removes the package from the catalog through its package info,
 like the catalog actions in the packages list menu. Returns YES if the
 package changed.
 */
- (BOOL)setPackage:(PackageMO *)package inCatalog:(CatalogMO *)catalog enabled:(BOOL)enabled
{
    if ([[self class] package:package isInCatalog:catalog] == enabled) return NO;

    BOOL foundPackageInfo = NO;
    for (PackageInfoMO *packageInfo in package.packageInfos) {
        if (packageInfo.catalog == catalog) {
            packageInfo.isEnabledForCatalogValue = enabled;
            foundPackageInfo = YES;
        }
    }
    if (!foundPackageInfo) {
        PackageInfoMO *packageInfo = [NSEntityDescription insertNewObjectForEntityForName:@"PackageInfo" inManagedObjectContext:package.managedObjectContext];
        packageInfo.catalog = catalog;
        packageInfo.title = [package.munki_display_name stringByAppendingFormat:@" %@", package.munki_version];
        packageInfo.package = package;
        packageInfo.isEnabledForCatalogValue = enabled;
    }
    return YES;
}

- (void)catalogAction:(NSButton *)sender
{
    NSUInteger index = [self.catalogsStack.arrangedSubviews indexOfObject:sender];
    if (index == NSNotFound || index >= self.catalogObjects.count) return;
    CatalogMO *catalog = self.catalogObjects[index];

    // Off or mixed adds all selected packages, on removes them
    BOOL allInCatalog = YES;
    for (PackageMO *package in self.packagesArrayController.selectedObjects) {
        if (![[self class] package:package isInCatalog:catalog]) {
            allInCatalog = NO;
            break;
        }
    }
    BOOL enabled = !allInCatalog;
    NSString *actionName = enabled ? NSLocalizedString(@"Add to Catalog", @"Undo action name") : NSLocalizedString(@"Remove from Catalog", @"Undo action name");
    [self applyToSelectedPackages:^BOOL(PackageMO *package) {
        return [self setPackage:package inCatalog:catalog enabled:enabled];
    } actionName:actionName];
    [self refreshQuickEdit];
}

/*
 Asks for a name and creates a catalog holding the selected packages.
 Nothing is written to the repository until the next save, and undo
 removes the catalog again.
 */
- (void)newCatalogAction:(id)sender
{
    NSManagedObjectContext *moc = self.packagesArrayController.managedObjectContext;
    if (moc == nil) return;
    if (self.requestCatalogController == nil) {
        self.requestCatalogController = [[MARequestStringValueController alloc] initWithWindowNibName:@"MARequestStringValueController"];
    }
    MARequestStringValueController *controller = self.requestCatalogController;
    [controller setDefaultValues];
    controller.windowTitleText = NSLocalizedString(@"New Catalog", @"Package inspector new catalog window title");
    controller.titleText = NSLocalizedString(@"New Catalog", @"Package inspector new catalog title");
    controller.okButtonTitle = NSLocalizedString(@"Create", @"Package inspector new catalog button");
    controller.labelText = NSLocalizedString(@"Name:", @"Package inspector new catalog label");
    controller.descriptionText = NSLocalizedString(@"Enter a name for the new catalog. The selected packages are added to it. The catalog is created in the repository when you save.", @"Package inspector new catalog description");
    NSInteger result = [NSApp runModalForWindow:controller.window];
    NSString *title = [controller.stringValue stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    [controller setDefaultValues];
    if (result != NSModalResponseOK) return;

    MACoreDataManager *coreDataManager = [MACoreDataManager sharedManager];
    NSString *problem = [coreDataManager problemWithNewCatalogTitle:title inManagedObjectContext:moc];
    if (problem != nil) {
        NSAlert *alert = [[NSAlert alloc] init];
        alert.messageText = NSLocalizedString(@"Can't create the catalog", @"Package inspector new catalog error");
        alert.informativeText = problem;
        [alert runModal];
        return;
    }

    CatalogMO *catalog = [coreDataManager createCatalogWithTitle:title inManagedObjectContext:moc];
    [self applyToSelectedPackages:^BOOL(PackageMO *package) {
        return [self setPackage:package inCatalog:catalog enabled:YES];
    } actionName:NSLocalizedString(@"New Catalog", @"Undo action name")];
    [self refreshQuickEdit];
}

# pragma mark Architectures

/*
 Architectures always offered, whether or not a package lists them
 */
+ (NSArray *)standardArchitectures
{
    return @[@"arm64", @"x86_64"];
}

/*
 The standard architectures plus any other a package in the repository
 lists, sorted. Matched by relationship, not typeString: the scanner,
 the assimilator and the editor each tag these items differently. Items
 the package editor removed but did not delete have no package and are
 left out.
 */
- (NSArray *)repositoryArchitectures
{
    NSMutableSet *titles = [NSMutableSet setWithArray:[[self class] standardArchitectures]];
    NSManagedObjectContext *moc = self.packagesArrayController.managedObjectContext;
    if (moc) {
        NSFetchRequest *fetchRequest = [NSFetchRequest fetchRequestWithEntityName:@"StringObject"];
        fetchRequest.predicate = [NSPredicate predicateWithFormat:@"supportedArchitectureReference != nil"];
        NSArray *results = [moc executeFetchRequest:fetchRequest error:nil];
        for (StringObjectMO *item in results) {
            if (item.title.length > 0) [titles addObject:item.title];
        }
    }
    return [titles.allObjects sortedArrayUsingSelector:@selector(localizedStandardCompare:)];
}

/*
 Recreates the architecture checkboxes when the set of architectures the
 repository uses changed since the last refresh. Unchecking the last
 package that lists a non-standard architecture removes its checkbox.
 */
- (void)rebuildArchitectureCheckboxesIfNeeded
{
    NSArray *architectures = [self repositoryArchitectures];
    NSArray *currentTitles = [self.architecturesStack.arrangedSubviews valueForKey:@"title"];
    if ([architectures isEqualToArray:currentTitles]) return;

    for (NSView *view in [self.architecturesStack.arrangedSubviews copy]) {
        [self.architecturesStack removeView:view];
    }
    for (NSString *architecture in architectures) {
        NSButton *checkbox = [self quickEditCheckbox:architecture action:@selector(architectureAction:)];
        [self.architecturesStack addArrangedSubview:checkbox];
    }
}

/*
 Adds or removes an architecture from supported_architectures. Returns
 YES if the package changed.
 */
- (BOOL)setPackage:(PackageMO *)package architecture:(NSString *)architecture supported:(BOOL)supported
{
    NSMutableArray *matches = [NSMutableArray array];
    for (StringObjectMO *item in package.supportedArchitectures) {
        if ([item.title isEqualToString:architecture]) [matches addObject:item];
    }

    if (supported) {
        if (matches.count > 0) return NO;
        StringObjectMO *newItem = [NSEntityDescription insertNewObjectForEntityForName:@"StringObject" inManagedObjectContext:package.managedObjectContext];
        newItem.title = architecture;
        newItem.typeString = @"architecture";
        newItem.originalIndexValue = (int32_t)package.supportedArchitectures.count;
        [package addSupportedArchitecturesObject:newItem];
    } else {
        if (matches.count == 0) return NO;
        for (StringObjectMO *item in matches) {
            [package removeSupportedArchitecturesObject:item];
            [package.managedObjectContext deleteObject:item];
        }
    }
    return YES;
}

- (void)architectureAction:(NSButton *)sender
{
    NSString *architecture = sender.title;

    // Off or mixed adds it to all selected packages, on removes it
    BOOL allSupported = YES;
    for (PackageMO *package in self.packagesArrayController.selectedObjects) {
        if (![[package supportedArchitecturesStrings] containsObject:architecture]) {
            allSupported = NO;
            break;
        }
    }
    BOOL supported = !allSupported;
    [self applyToSelectedPackages:^BOOL(PackageMO *package) {
        return [self setPackage:package architecture:architecture supported:supported];
    } actionName:NSLocalizedString(@"Set Architectures", @"Undo action name")];
    [self refreshQuickEdit];
}

/*
 Asks for an architecture name and adds it to every selected package
 */
- (void)addArchitectureAction:(id)sender
{
    if (self.packagesArrayController.selectedObjects.count == 0) return;
    if (self.requestArchitectureController == nil) {
        self.requestArchitectureController = [[MARequestStringValueController alloc] initWithWindowNibName:@"MARequestStringValueController"];
    }
    MARequestStringValueController *controller = self.requestArchitectureController;
    [controller setDefaultValues];
    controller.windowTitleText = NSLocalizedString(@"Add Architecture", @"Package inspector add architecture window title");
    controller.titleText = NSLocalizedString(@"Add Architecture", @"Package inspector add architecture title");
    controller.okButtonTitle = NSLocalizedString(@"Add", @"Package inspector add architecture button");
    controller.labelText = NSLocalizedString(@"Name:", @"Package inspector add architecture label");
    controller.descriptionText = NSLocalizedString(@"Enter an architecture to add to the supported architectures of the selected packages, for example arm64 or x86_64.", @"Package inspector add architecture description");
    NSInteger result = [NSApp runModalForWindow:controller.window];
    NSString *architecture = [controller.stringValue stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    [controller setDefaultValues];
    if (result != NSModalResponseOK) return;

    // Munki compares the name to the machine's architecture, so spaces
    // inside it can never match
    if (architecture.length == 0 || [architecture rangeOfCharacterFromSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]].location != NSNotFound) {
        NSBeep();
        return;
    }
    [self applyToSelectedPackages:^BOOL(PackageMO *package) {
        return [self setPackage:package architecture:architecture supported:YES];
    } actionName:NSLocalizedString(@"Add Architecture", @"Undo action name")];
    [self refreshQuickEdit];
}

# pragma mark Text fields

+ (BOOL)isValidOSVersion:(NSString *)version
{
    NSPredicate *predicate = [NSPredicate predicateWithFormat:@"SELF MATCHES %@", @"[0-9]+(\\.[0-9]+)*"];
    return [predicate evaluateWithObject:version];
}

- (void)textControlAction:(NSTextField *)sender
{
    NSString *attribute = sender.identifier;
    NSArray *definition = [[self class] textFieldDefinitionForAttribute:attribute];
    if (definition == nil) return;
    NSString *kind = definition[4];
    NSString *value = [sender.stringValue stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];

    // Nothing typed or picked: leave the packages alone. This also keeps an
    // untouched "Multiple values" field from clearing every package.
    if ([value isEqualToString:self.textDisplayedValues[attribute]]) return;

    // An empty field removes the key
    NSString *newValue = (value.length > 0) ? value : nil;
    if ([kind isEqualToString:@"osVersion"] && newValue != nil && ![[self class] isValidOSVersion:newValue]) {
        NSBeep();
        [self refreshQuickEdit];
        return;
    }

    BOOL isIconName = [kind isEqualToString:@"iconName"];
    [self applyToSelectedPackages:^BOOL(PackageMO *package) {
        NSString *oldValue = [package valueForKey:attribute];
        if (oldValue == newValue || [oldValue isEqualToString:newValue]) return NO;
        [package setValue:newValue forKey:attribute];
        if (isIconName) {
            // Show the new icon in the packages list, like the editor does
            [[MAMunkiRepositoryManager sharedManager] updateIconForPackage:package];
        }
        return YES;
    } actionName:definition[3]];
    [self refreshQuickEdit];
}

/*
 Icon names change as icons are added, so fill the list when it is used
 */
- (void)reloadIconNameSuggestions
{
    NSMutableArray *iconNames = [[MAAdvancedPackageEditor availableIconNames] mutableCopy];
    NSString *current = self.textDisplayedValues[@"munki_icon_name"];
    if (current.length > 0 && ![iconNames containsObject:current]) {
        [iconNames addObject:current];
        [iconNames sortUsingSelector:@selector(localizedStandardCompare:)];
    }
    [self.iconNameComboBox removeAllItems];
    [self.iconNameComboBox addItemsWithObjectValues:iconNames];
}

- (void)comboBoxWillPopUp:(NSNotification *)notification
{
    if (notification.object == self.iconNameComboBox) {
        [self reloadIconNameSuggestions];
    }
}

- (void)controlTextDidBeginEditing:(NSNotification *)notification
{
    // Completion uses the same list
    if (notification.object == self.iconNameComboBox) {
        [self reloadIconNameSuggestions];
    }
}

- (void)comboBoxSelectionDidChange:(NSNotification *)notification
{
    // The combo box updates its string value after this notification
    NSComboBox *comboBox = notification.object;
    if ([self.textControls.allValues containsObject:comboBox]) {
        dispatch_async(dispatch_get_main_queue(), ^{
            [self textControlAction:comboBox];
        });
    }
}

# pragma mark - Field configuration

/*
 Quick edit fields as (key, menu title) pairs, in display order. The keys
 are what the packageInspectorFields user default stores.
 */
+ (NSArray *)fieldDefinitions
{
    // Same order as the package editor's Basic Info tab, except catalogs
    // (used most, so first), then the Requirements and Installation tabs.
    return @[
        @[@"catalogs",            NSLocalizedString(@"Catalogs", @"Package inspector field")],
        @[@"displayName",         NSLocalizedString(@"Display Name", @"Package inspector field")],
        @[@"iconName",            NSLocalizedString(@"Icon Name", @"Package inspector field")],
        @[@"category",            NSLocalizedString(@"Category", @"Package inspector field")],
        @[@"developer",           NSLocalizedString(@"Developer", @"Package inspector field")],
        @[@"autoremove",          NSLocalizedString(@"Autoremove", @"Package inspector field")],
        @[@"uninstallable",       NSLocalizedString(@"Uninstallable", @"Package inspector field")],
        @[@"unattendedInstall",   NSLocalizedString(@"Unattended Install", @"Package inspector field")],
        @[@"unattendedUninstall", NSLocalizedString(@"Unattended Uninstall", @"Package inspector field")],
        @[@"restartAction",       NSLocalizedString(@"Restart Action", @"Package inspector field")],
        @[@"onDemand",            NSLocalizedString(@"OnDemand", @"Package inspector field")],
        @[@"minimumOS",           NSLocalizedString(@"Minimum OS", @"Package inspector field")],
        @[@"maximumOS",           NSLocalizedString(@"Maximum OS", @"Package inspector field")],
        @[@"architectures",       NSLocalizedString(@"Architectures", @"Package inspector field")],
    ];
}

/*
 Fields shown until the user picks their own
 */
+ (NSArray *)defaultFieldKeys
{
    return @[@"catalogs", @"category", @"developer", @"minimumOS", @"architectures"];
}

+ (NSArray *)allFieldKeys
{
    NSMutableArray *keys = [NSMutableArray array];
    for (NSArray *definition in [self fieldDefinitions]) {
        [keys addObject:definition[0]];
    }
    return keys;
}

/*
 Fields to show, in display order. The default set when the user never
 picked any. Unknown keys (from a newer or older version) are ignored.
 */
- (NSArray *)visibleFieldKeys
{
    id stored = [[NSUserDefaults standardUserDefaults] objectForKey:MAPackageInspectorFieldsDefaultsKey];
    if (![stored isKindOfClass:[NSArray class]]) {
        stored = [[self class] defaultFieldKeys];
    }
    NSMutableArray *keys = [NSMutableArray array];
    for (NSString *key in [[self class] allFieldKeys]) {
        if ([(NSArray *)stored containsObject:key]) [keys addObject:key];
    }
    return keys;
}

- (void)setVisibleFieldKeys:(NSArray *)keys
{
    [[NSUserDefaults standardUserDefaults] setObject:keys forKey:MAPackageInspectorFieldsDefaultsKey];
    [self applyFieldVisibility];
}

- (void)applyFieldVisibility
{
    NSArray *visibleKeys = [self visibleFieldKeys];
    [self.fieldRows enumerateKeysAndObjectsUsingBlock:^(NSString *key, NSGridRow *row, BOOL *stop) {
        row.hidden = ![visibleKeys containsObject:key];
    }];
    [self applySectionVisibility];
}

/*
 Sections that can be hidden, as (key, menu title) pairs in display order
 */
+ (NSArray *)sectionDefinitions
{
    return @[
        @[@"quickEdit", NSLocalizedString(@"Quick Edit", @"Package inspector section")],
        @[@"contents",  NSLocalizedString(@"Contents", @"Package inspector section")],
        @[@"pkginfo",   NSLocalizedString(@"Pkginfo", @"Package inspector section")],
        @[@"installer", NSLocalizedString(@"Installer", @"Package inspector section")],
    ];
}

- (NSArray *)hiddenSectionKeys
{
    id stored = [[NSUserDefaults standardUserDefaults] objectForKey:MAPackageInspectorHiddenSectionsDefaultsKey];
    return [stored isKindOfClass:[NSArray class]] ? stored : @[];
}

/*
 Hides the sections the user turned off. Quick edit is also hidden, title
 included, when no fields are chosen. Lines go between visible sections
 only, so the first visible one has none above it.
 */
- (void)applySectionVisibility
{
    NSArray *hiddenKeys = [self hiddenSectionKeys];
    BOOL noFields = ([self visibleFieldKeys].count == 0);
    BOOL isFirstVisible = YES;
    for (NSArray *definition in [[self class] sectionDefinitions]) {
        NSString *key = definition[0];
        BOOL hidden = [hiddenKeys containsObject:key];
        if ([key isEqualToString:@"quickEdit"] && noFields) hidden = YES;
        for (NSView *container in self.sectionContainers[key]) {
            container.hidden = hidden;
        }
        if (!hidden) {
            [self.sectionSeparators[key] setHidden:isFirstVisible];
            isFirstVisible = NO;
        }
    }
}

- (void)toggleSectionAction:(NSMenuItem *)sender
{
    NSString *key = sender.representedObject;
    NSMutableArray *hiddenKeys = [[self hiddenSectionKeys] mutableCopy];
    if ([hiddenKeys containsObject:key]) {
        [hiddenKeys removeObject:key];
    } else {
        [hiddenKeys addObject:key];
    }
    NSUserDefaults *defaults = [NSUserDefaults standardUserDefaults];
    if (hiddenKeys.count > 0) {
        [defaults setObject:hiddenKeys forKey:MAPackageInspectorHiddenSectionsDefaultsKey];
    } else {
        [defaults removeObjectForKey:MAPackageInspectorHiddenSectionsDefaultsKey];
    }
    [self applySectionVisibility];
}

- (void)buildActionMenu
{
    NSMenu *menu = self.actionPopUp.menu;
    [menu removeAllItems];

    // A pull-down shows its first item as the button
    NSMenuItem *buttonItem = [menu addItemWithTitle:@"" action:NULL keyEquivalent:@""];
    buttonItem.image = [NSImage imageNamed:NSImageNameActionTemplate];

    NSMenuItem *headerItem = [menu addItemWithTitle:NSLocalizedString(@"Show in Quick Edit", @"Package inspector menu") action:NULL keyEquivalent:@""];
    headerItem.enabled = NO;

    NSArray *visibleKeys = [self visibleFieldKeys];
    for (NSArray *definition in [[self class] fieldDefinitions]) {
        NSMenuItem *item = [menu addItemWithTitle:definition[1] action:@selector(toggleFieldAction:) keyEquivalent:@""];
        item.target = self;
        item.representedObject = definition[0];
        item.indentationLevel = 1;
        item.state = [visibleKeys containsObject:definition[0]] ? NSControlStateValueOn : NSControlStateValueOff;
    }

    [menu addItem:[NSMenuItem separatorItem]];
    NSMenuItem *showAllItem = [menu addItemWithTitle:NSLocalizedString(@"Show All Fields", @"Package inspector menu") action:@selector(showAllFieldsAction:) keyEquivalent:@""];
    showAllItem.target = self;
    showAllItem.enabled = (visibleKeys.count < [[self class] allFieldKeys].count);
    NSMenuItem *defaultsItem = [menu addItemWithTitle:NSLocalizedString(@"Show Default Fields", @"Package inspector menu") action:@selector(showDefaultFieldsAction:) keyEquivalent:@""];
    defaultsItem.target = self;
    defaultsItem.enabled = ![visibleKeys isEqualToArray:[[self class] defaultFieldKeys]];

    [menu addItem:[NSMenuItem separatorItem]];
    NSMenuItem *sectionsHeaderItem = [menu addItemWithTitle:NSLocalizedString(@"Show Sections", @"Package inspector menu") action:NULL keyEquivalent:@""];
    sectionsHeaderItem.enabled = NO;
    NSArray *hiddenSectionKeys = [self hiddenSectionKeys];
    for (NSArray *definition in [[self class] sectionDefinitions]) {
        NSMenuItem *item = [menu addItemWithTitle:definition[1] action:@selector(toggleSectionAction:) keyEquivalent:@""];
        item.target = self;
        item.representedObject = definition[0];
        item.indentationLevel = 1;
        item.state = [hiddenSectionKeys containsObject:definition[0]] ? NSControlStateValueOff : NSControlStateValueOn;
    }
}

- (void)toggleFieldAction:(NSMenuItem *)sender
{
    NSString *key = sender.representedObject;
    NSMutableArray *keys = [[self visibleFieldKeys] mutableCopy];
    if ([keys containsObject:key]) {
        [keys removeObject:key];
    } else {
        [keys addObject:key];
    }
    [self setVisibleFieldKeys:keys];
}

- (void)showAllFieldsAction:(id)sender
{
    [self setVisibleFieldKeys:[[self class] allFieldKeys]];
}

- (void)showDefaultFieldsAction:(id)sender
{
    // Forget the user's choice so future default changes apply
    [[NSUserDefaults standardUserDefaults] removeObjectForKey:MAPackageInspectorFieldsDefaultsKey];
    [self applyFieldVisibility];
}

@end
