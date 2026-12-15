//
//  MAPackageInspector.m
//  MunkiAdmin
//

#import "MAPackageInspector.h"
#import "MAAdvancedPackageEditor.h"
#import "DataModelHeaders.h"
#import "MAMunkiAdmin_AppDelegate.h"
#import "MAPackagesView.h"

static void *MAPackageInspectorSelectionContext = &MAPackageInspectorSelectionContext;
static void *MAPackageInspectorQuickEditContext = &MAPackageInspectorQuickEditContext;

// Menu item tag for the "New Category..." and "New Developer..." items
static const NSInteger kNewItemTag = 1;

// User defaults key: keys of the quick edit fields to show
static NSString * const MAPackageInspectorFieldsDefaultsKey = @"packageInspectorFields";

static NSString * const MAInspectorPlaceholder = @"–"; // en dash

// Shared geometry. The label column matches the pkginfo and installer boxes
// from the xib, so all sections line up.
static const CGFloat kLeadingInset = 16.0;
static const CGFloat kTrailingInset = 12.0;
static const CGFloat kLabelColumnWidth = 75.0;
static const CGFloat kSectionSpacing = 14.0;
static const CGFloat kBottomBarHeight = 44.0;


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
@property (strong) NSMutableArray *boundViews;
@property (readwrite) NSUInteger selectionCount;
@property (readwrite, strong) PackageMO *singleSelectedPackage;

// Quick edit controls
@property (strong) NSButton *unattendedInstallCheckbox;
@property (strong) NSPopUpButton *categoryPopUp;
@property (strong) NSPopUpButton *developerPopUp;
@property (strong) NSComboBox *minimumOSComboBox;
@property (copy) NSString *minimumOSDisplayedValue;
@property (strong) NSStackView *catalogsStack;
@property (copy) NSArray *catalogObjects;
@property (strong) NSArray *architectureCheckboxes;

// Field configuration
@property (strong) NSMutableDictionary *fieldRows;
@property (strong) NSView *quickEditTitleContainer;
@property (strong) NSView *quickEditContainer;
@property (strong) NSPopUpButton *actionPopUp;

// Contents and file sections
@property (strong) NSArray *contentsButtons;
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
        _boundViews = [NSMutableArray array];
    }
    return self;
}

- (void)dealloc
{
    for (NSView *view in self.boundViews) {
        for (NSString *binding in [view exposedBindings]) {
            [view unbind:binding];
        }
    }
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

+ (NSSet *)keyPathsForValuesAffectingHeaderTitle
{
    return [NSSet setWithObjects:@"selectionCount", @"singleSelectedPackage.munki_name", @"singleSelectedPackage.munki_version", nil];
}

- (NSString *)headerTitle
{
    if (self.singleSelectedPackage) {
        return [NSString stringWithFormat:@"%@ %@", self.singleSelectedPackage.munki_name, self.singleSelectedPackage.munki_version];
    } else if (self.selectionCount > 1) {
        return [NSString stringWithFormat:NSLocalizedString(@"%lu packages selected", @"Package inspector header"), (unsigned long)self.selectionCount];
    } else {
        return NSLocalizedString(@"No selection", @"Package inspector header");
    }
}

- (void)updateSelection
{
    NSArray *selectedObjects = self.packagesArrayController.selectedObjects;
    self.selectionCount = selectedObjects.count;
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
    self.quickEditTitleContainer = [self addSection:[self sectionTitleRow:NSLocalizedString(@"Quick Edit", @"Package inspector section")]];
    self.quickEditContainer = [self addSection:[self quickEditSection]];
    [self applyFieldVisibility];
    [self addSection:[self sectionTitleRow:NSLocalizedString(@"Contents", @"Package inspector section")]];
    [self addSection:[self contentsSection]];
    [self addSection:[self sectionTitleRow:NSLocalizedString(@"Pkginfo", @"Package inspector section")]];
    [self addSection:[self pkginfoSection]];
    [self addSection:[self sectionTitleRow:NSLocalizedString(@"Installer", @"Package inspector section")]];
    [self addSection:[self installerSection]];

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

- (NSView *)headerSection
{
    NSTextField *titleField = [NSTextField labelWithString:@""];
    titleField.font = [NSFont boldSystemFontOfSize:[NSFont systemFontSize]];
    titleField.lineBreakMode = NSLineBreakByTruncatingMiddle;
    [titleField setContentCompressionResistancePriority:NSLayoutPriorityDefaultLow forOrientation:NSLayoutConstraintOrientationHorizontal];
    [titleField bind:NSValueBinding toObject:self withKeyPath:@"headerTitle" options:nil];
    [self.boundViews addObject:titleField];

    // Action menu for choosing the quick edit fields
    self.actionPopUp = [[NSPopUpButton alloc] initWithFrame:NSZeroRect pullsDown:YES];
    self.actionPopUp.bordered = NO;
    self.actionPopUp.autoenablesItems = NO;
    self.actionPopUp.toolTip = NSLocalizedString(@"Choose the fields shown in Quick Edit", @"Package inspector tooltip");
    [(NSPopUpButtonCell *)self.actionPopUp.cell setArrowPosition:NSPopUpNoArrow];
    self.actionPopUp.menu.delegate = self;
    [self buildActionMenu];
    [self.actionPopUp setContentHuggingPriority:NSLayoutPriorityRequired forOrientation:NSLayoutConstraintOrientationHorizontal];

    NSStackView *row = [NSStackView stackViewWithViews:@[titleField, self.actionPopUp]];
    row.orientation = NSUserInterfaceLayoutOrientationHorizontal;
    row.alignment = NSLayoutAttributeCenterY;
    row.spacing = 4.0;
    return row;
}

/*
 Section title followed by a separator line, same look as the old panel
 */
- (NSView *)sectionTitleRow:(NSString *)title
{
    NSTextField *label = [NSTextField labelWithString:title];
    label.font = [NSFont systemFontOfSize:[NSFont smallSystemFontSize]];
    [label setContentHuggingPriority:NSLayoutPriorityDefaultHigh forOrientation:NSLayoutConstraintOrientationHorizontal];

    NSBox *line = [[NSBox alloc] init];
    line.boxType = NSBoxSeparator;
    [line setContentHuggingPriority:NSLayoutPriorityDefaultLow forOrientation:NSLayoutConstraintOrientationHorizontal];

    NSStackView *row = [NSStackView stackViewWithViews:@[label, line]];
    row.orientation = NSUserInterfaceLayoutOrientationHorizontal;
    row.alignment = NSLayoutAttributeCenterY;
    row.spacing = 5.0;
    return row;
}

/*
 Counts of the package's list-type keys. Each one opens the package editor
 on the tab that edits it. Only usable with a single package selected.
 */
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

    NSMutableArray *buttons = [NSMutableArray array];
    for (NSArray *row in [[self class] contentsRows]) {
        NSButton *button = [NSButton buttonWithTitle:MAInspectorPlaceholder target:nil action:@selector(getInfoAction:)];
        button.bordered = NO;
        button.controlSize = NSControlSizeRegular;
        button.font = [NSFont monospacedDigitSystemFontOfSize:[NSFont smallSystemFontSize] weight:NSFontWeightRegular];
        button.image = [NSImage imageNamed:NSImageNameFollowLinkFreestandingTemplate];
        button.imagePosition = NSImageTrailing;
        button.imageScaling = NSImageScaleProportionallyDown;
        button.alignment = NSTextAlignmentLeft;
        button.identifier = row[2]; // getInfoAction: opens the editor on this tab
        button.toolTip = [NSString stringWithFormat:NSLocalizedString(@"Edit %@", @"Package inspector count button tooltip"), [row[0] lowercaseString]];
        [buttons addObject:button];

        [grid addRowWithViews:@[[self quickEditLabel:row[0]], button]];
    }
    self.contentsButtons = buttons;

    NSGridColumn *labelColumn = [grid columnAtIndex:0];
    labelColumn.xPlacement = NSGridCellPlacementTrailing;
    labelColumn.width = kLabelColumnWidth - 2.0;
    [grid columnAtIndex:1].xPlacement = NSGridCellPlacementLeading;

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
        id count = [package valueForKeyPath:row[1]];
        button.title = (count != nil) ? [count description] : MAInspectorPlaceholder;
        button.enabled = (package != nil);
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
    return @[@"catalogs", @"munki_unattended_install", @"category", @"developer", @"munki_minimum_os_version", @"supportedArchitectures"];
}

/*
 Architectures offered as checkboxes. Others a package lists are kept
 as they are.
 */
+ (NSArray *)knownArchitectures
{
    return @[@"arm64", @"x86_64"];
}

- (NSView *)quickEditSection
{
    NSFont *smallFont = [NSFont systemFontOfSize:[NSFont smallSystemFontSize]];

    self.unattendedInstallCheckbox = [NSButton checkboxWithTitle:NSLocalizedString(@"Unattended install", @"Package inspector checkbox")
                                                          target:self
                                                          action:@selector(unattendedInstallAction:)];
    self.unattendedInstallCheckbox.controlSize = NSControlSizeSmall;
    self.unattendedInstallCheckbox.font = smallFont;
    self.unattendedInstallCheckbox.allowsMixedState = YES;

    self.categoryPopUp = [self quickEditPopUp];
    self.developerPopUp = [self quickEditPopUp];

    self.minimumOSComboBox = [[NSComboBox alloc] init];
    self.minimumOSComboBox.controlSize = NSControlSizeSmall;
    self.minimumOSComboBox.font = smallFont;
    self.minimumOSComboBox.completes = YES;
    self.minimumOSComboBox.numberOfVisibleItems = 12;
    [self.minimumOSComboBox addItemsWithObjectValues:[MAAdvancedPackageEditor knownOSVersions]];
    self.minimumOSComboBox.target = self;
    self.minimumOSComboBox.action = @selector(minimumOSAction:);
    self.minimumOSComboBox.delegate = self;
    [self.minimumOSComboBox setContentCompressionResistancePriority:NSLayoutPriorityDefaultLow forOrientation:NSLayoutConstraintOrientationHorizontal];

    // One checkbox per catalog, rebuilt when the catalogs change
    self.catalogsStack = [[NSStackView alloc] init];
    self.catalogsStack.orientation = NSUserInterfaceLayoutOrientationVertical;
    self.catalogsStack.alignment = NSLayoutAttributeLeading;
    self.catalogsStack.spacing = 2.0;

    NSMutableArray *architectureCheckboxes = [NSMutableArray array];
    for (NSString *architecture in [[self class] knownArchitectures]) {
        NSButton *checkbox = [self quickEditCheckbox:architecture action:@selector(architectureAction:)];
        [architectureCheckboxes addObject:checkbox];
    }
    self.architectureCheckboxes = architectureCheckboxes;
    NSStackView *architecturesStack = [NSStackView stackViewWithViews:architectureCheckboxes];
    architecturesStack.orientation = NSUserInterfaceLayoutOrientationHorizontal;
    architecturesStack.spacing = 8.0;
    architecturesStack.toolTip = NSLocalizedString(@"With no architecture checked the package installs on any architecture", @"Package inspector tooltip");

    NSGridView *grid = [NSGridView gridViewWithNumberOfColumns:2 rows:0];
    grid.rowSpacing = 6.0;
    grid.columnSpacing = 4.0;
    grid.rowAlignment = NSGridRowAlignmentFirstBaseline;

    // Rows in the order of +fieldDefinitions
    NSDictionary *rowViews = @{
        @"catalogs":          @[[self quickEditLabel:NSLocalizedString(@"Catalogs", @"Package inspector row")], self.catalogsStack],
        @"unattendedInstall": @[[NSGridCell emptyContentView], self.unattendedInstallCheckbox],
        @"category":          @[[self quickEditLabel:NSLocalizedString(@"Category", @"Package inspector row")], self.categoryPopUp],
        @"developer":         @[[self quickEditLabel:NSLocalizedString(@"Developer", @"Package inspector row")], self.developerPopUp],
        @"minimumOS":         @[[self quickEditLabel:NSLocalizedString(@"Minimum OS", @"Package inspector row")], self.minimumOSComboBox],
        @"architectures":     @[[self quickEditLabel:NSLocalizedString(@"Architectures", @"Package inspector row")], architecturesStack],
    };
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
    [grid cellForView:self.unattendedInstallCheckbox].xPlacement = NSGridCellPlacementLeading;
    [grid cellForView:self.catalogsStack].xPlacement = NSGridCellPlacementLeading;
    [grid cellForView:architecturesStack].xPlacement = NSGridCellPlacementLeading;

    return grid;
}

- (NSButton *)quickEditCheckbox:(NSString *)title action:(SEL)action
{
    NSButton *checkbox = [NSButton checkboxWithTitle:title target:self action:action];
    checkbox.controlSize = NSControlSizeSmall;
    checkbox.font = [NSFont systemFontOfSize:[NSFont smallSystemFontSize]];
    checkbox.allowsMixedState = YES;
    return checkbox;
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

    // Unattended install. A missing key counts as off.
    NSUInteger onCount = 0;
    for (PackageMO *package in selectedPackages) {
        if (package.munki_unattended_installValue) onCount++;
    }
    if (onCount == 0) {
        self.unattendedInstallCheckbox.state = NSControlStateValueOff;
    } else if (onCount == selectedPackages.count) {
        self.unattendedInstallCheckbox.state = NSControlStateValueOn;
    } else {
        self.unattendedInstallCheckbox.state = NSControlStateValueMixed;
    }
    self.unattendedInstallCheckbox.enabled = hasSelection;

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
    for (NSButton *checkbox in self.architectureCheckboxes) {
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

    // Minimum OS
    BOOL mixed = NO;
    NSString *minimumOS = [self commonValueForKey:@"munki_minimum_os_version" mixed:&mixed];
    self.minimumOSDisplayedValue = (minimumOS != nil) ? minimumOS : @"";
    self.minimumOSComboBox.stringValue = self.minimumOSDisplayedValue;
    self.minimumOSComboBox.placeholderString = mixed ? NSLocalizedString(@"Multiple values", @"Package inspector placeholder") : nil;
    self.minimumOSComboBox.enabled = hasSelection;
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

# pragma mark Unattended install

- (void)unattendedInstallAction:(id)sender
{
    // Off or mixed turns it on for all selected packages, on turns it off
    BOOL allOn = YES;
    for (PackageMO *package in self.packagesArrayController.selectedObjects) {
        if (!package.munki_unattended_installValue) {
            allOn = NO;
            break;
        }
    }
    BOOL newValue = !allOn;
    [self applyToSelectedPackages:^BOOL(PackageMO *package) {
        if (package.munki_unattended_install != nil && package.munki_unattended_installValue == newValue) return NO;
        package.munki_unattended_installValue = newValue;
        return YES;
    } actionName:NSLocalizedString(@"Set Unattended Install", @"Undo action name")];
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

# pragma mark Architectures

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

# pragma mark Minimum OS

+ (BOOL)isValidOSVersion:(NSString *)version
{
    NSPredicate *predicate = [NSPredicate predicateWithFormat:@"SELF MATCHES %@", @"[0-9]+(\\.[0-9]+)*"];
    return [predicate evaluateWithObject:version];
}

- (void)minimumOSAction:(NSComboBox *)sender
{
    NSString *value = [sender.stringValue stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];

    // Nothing typed or picked: leave the packages alone. This also keeps an
    // untouched "Multiple values" field from clearing every package.
    if ([value isEqualToString:self.minimumOSDisplayedValue]) return;

    NSString *newValue = (value.length > 0) ? value : nil;
    if (newValue != nil && ![[self class] isValidOSVersion:newValue]) {
        NSBeep();
        [self refreshQuickEdit];
        return;
    }

    [self applyToSelectedPackages:^BOOL(PackageMO *package) {
        NSString *oldValue = package.munki_minimum_os_version;
        if (oldValue == newValue || [oldValue isEqualToString:newValue]) return NO;
        package.munki_minimum_os_version = newValue;
        return YES;
    } actionName:NSLocalizedString(@"Set Minimum OS", @"Undo action name")];
    [self refreshQuickEdit];
}

- (void)comboBoxSelectionDidChange:(NSNotification *)notification
{
    // The combo box updates its string value after this notification
    if (notification.object == self.minimumOSComboBox) {
        dispatch_async(dispatch_get_main_queue(), ^{
            [self minimumOSAction:self.minimumOSComboBox];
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
    return @[
        @[@"catalogs",          NSLocalizedString(@"Catalogs", @"Package inspector field")],
        @[@"unattendedInstall", NSLocalizedString(@"Unattended Install", @"Package inspector field")],
        @[@"category",          NSLocalizedString(@"Category", @"Package inspector field")],
        @[@"developer",         NSLocalizedString(@"Developer", @"Package inspector field")],
        @[@"minimumOS",         NSLocalizedString(@"Minimum OS", @"Package inspector field")],
        @[@"architectures",     NSLocalizedString(@"Architectures", @"Package inspector field")],
    ];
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
 Fields to show. Every field when the default was never set. Unknown keys
 (from a newer or older version) are ignored.
 */
- (NSArray *)visibleFieldKeys
{
    id stored = [[NSUserDefaults standardUserDefaults] objectForKey:MAPackageInspectorFieldsDefaultsKey];
    if (![stored isKindOfClass:[NSArray class]]) {
        return [[self class] allFieldKeys];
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
    // No fields: drop the whole section, title included
    BOOL hideSection = (visibleKeys.count == 0);
    self.quickEditTitleContainer.hidden = hideSection;
    self.quickEditContainer.hidden = hideSection;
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

@end
