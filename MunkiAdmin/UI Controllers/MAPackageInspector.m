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

static NSString * const MAInspectorPlaceholder = @"–"; // en dash

// Shared geometry. The label column matches the pkginfo and installer boxes
// from the xib, so all sections line up.
static const CGFloat kLeadingInset = 16.0;
static const CGFloat kTrailingInset = 12.0;
static const CGFloat kLabelColumnWidth = 75.0;
static const CGFloat kSectionSpacing = 14.0;
static const CGFloat kLegacyBoxHeight = 110.0;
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
@property (strong) NSView *pkginfoView;
@property (strong) NSView *installerView;
@property (strong) NSObjectController *packageController;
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
@end

@implementation MAPackageInspector

- (instancetype)initWithPackagesArrayController:(NSArrayController *)packagesArrayController
                                    pkginfoView:(NSView *)pkginfoView
                                  installerView:(NSView *)installerView
{
    self = [super initWithNibName:nil bundle:nil];
    if (self) {
        _packagesArrayController = packagesArrayController;
        _pkginfoView = pkginfoView;
        _installerView = installerView;
        _packageController = [[NSObjectController alloc] initWithContent:nil];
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
    self.packageController.content = self.singleSelectedPackage;
    [self refreshQuickEdit];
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
    [self addSection:[self sectionTitleRow:NSLocalizedString(@"Quick Edit", @"Package inspector section")]];
    [self addSection:[self quickEditSection]];
    [self addSection:[self sectionTitleRow:NSLocalizedString(@"Contents", @"Package inspector section")]];
    [self addSection:[self contentsSection]];
    [self addSection:[self sectionTitleRow:NSLocalizedString(@"Pkginfo", @"Package inspector section")]];
    [self addLegacyBox:self.pkginfoView];
    [self addSection:[self sectionTitleRow:NSLocalizedString(@"Installer", @"Package inspector section")]];
    [self addLegacyBox:self.installerView];

    self.view = rootView;

    [self.packagesArrayController addObserver:self forKeyPath:@"selectionIndexes" options:0 context:MAPackageInspectorSelectionContext];
    for (NSString *key in [[self class] quickEditKeys]) {
        [self.packagesArrayController addObserver:self forKeyPath:[@"selection." stringByAppendingString:key] options:0 context:MAPackageInspectorQuickEditContext];
    }
    [self updateSelection];
}

/*
 Adds a section that spans the stack width minus the standard insets
 */
- (void)addSection:(NSView *)view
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
}

/*
 Adds one of the pkginfo/installer boxes from the xib. Their subviews use
 autoresizing masks and expect the box to overhang the panel by 3 points
 on both sides, as it did in the xib.
 */
- (void)addLegacyBox:(NSView *)box
{
    if (!box) return;
    [box removeFromSuperview];
    box.translatesAutoresizingMaskIntoConstraints = NO;
    NSView *container = [[NSView alloc] init];
    container.translatesAutoresizingMaskIntoConstraints = NO;
    [container addSubview:box];
    [self.stackView addArrangedSubview:container];
    // The section title row above already provides the gap
    [self.stackView setCustomSpacing:2.0 afterView:self.stackView.arrangedSubviews[self.stackView.arrangedSubviews.count - 2]];
    [NSLayoutConstraint activateConstraints:@[
        [container.widthAnchor constraintEqualToAnchor:self.stackView.widthAnchor],
        [container.heightAnchor constraintEqualToConstant:kLegacyBoxHeight],
        [box.topAnchor constraintEqualToAnchor:container.topAnchor],
        [box.bottomAnchor constraintEqualToAnchor:container.bottomAnchor],
        [box.leadingAnchor constraintEqualToAnchor:container.leadingAnchor constant:-3.0],
        [box.trailingAnchor constraintEqualToAnchor:container.trailingAnchor constant:3.0],
    ]];
}

- (NSView *)headerSection
{
    NSTextField *titleField = [NSTextField labelWithString:@""];
    titleField.font = [NSFont boldSystemFontOfSize:[NSFont systemFontSize]];
    titleField.lineBreakMode = NSLineBreakByTruncatingMiddle;
    [titleField setContentCompressionResistancePriority:NSLayoutPriorityDefaultLow forOrientation:NSLayoutConstraintOrientationHorizontal];
    [titleField bind:NSValueBinding toObject:self withKeyPath:@"headerTitle" options:nil];
    [self.boundViews addObject:titleField];
    return titleField;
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
- (NSView *)contentsSection
{
    NSArray *rows = @[
        @[NSLocalizedString(@"Catalogs", @"Package inspector row"),      @"catalogs.@count",               MAPackageEditorTabBasicInfo],
        @[NSLocalizedString(@"Receipts", @"Package inspector row"),      @"receipts.@count",               MAPackageEditorTabContents],
        @[NSLocalizedString(@"Installs", @"Package inspector row"),      @"installsItems.@count",          MAPackageEditorTabContents],
        @[NSLocalizedString(@"Items to copy", @"Package inspector row"), @"itemsToCopy.@count",            MAPackageEditorTabInstallation],
        @[NSLocalizedString(@"Choices XML", @"Package inspector row"),   @"installerChoicesItems.@count",  MAPackageEditorTabInstallation],
        @[NSLocalizedString(@"Architectures", @"Package inspector row"), @"supportedArchitectures.@count", MAPackageEditorTabInstallation],
        @[NSLocalizedString(@"Requires", @"Package inspector row"),      @"requirements.@count",           MAPackageEditorTabRequirements],
        @[NSLocalizedString(@"Update for", @"Package inspector row"),    @"updateFor.@count",              MAPackageEditorTabRequirements],
        @[NSLocalizedString(@"Blocking apps", @"Package inspector row"), @"blockingApplications.@count",   MAPackageEditorTabBlockingApps],
        @[NSLocalizedString(@"Pkginfo keys", @"Package inspector row"),  @"numberOfKeys",                  MAPackageEditorTabBasicInfo],
    ];

    NSDictionary *titleOptions = @{
        NSNoSelectionPlaceholderBindingOption: MAInspectorPlaceholder,
        NSNullPlaceholderBindingOption: MAInspectorPlaceholder,
        NSNotApplicablePlaceholderBindingOption: MAInspectorPlaceholder,
        NSMultipleValuesPlaceholderBindingOption: MAInspectorPlaceholder,
    };
    NSDictionary *enabledOptions = @{NSValueTransformerNameBindingOption: NSIsNotNilTransformerName};

    NSGridView *grid = [NSGridView gridViewWithNumberOfColumns:2 rows:0];
    grid.rowSpacing = 2.0;
    grid.columnSpacing = 2.0;
    grid.rowAlignment = NSGridRowAlignmentFirstBaseline;

    for (NSArray *row in rows) {
        NSTextField *label = [NSTextField labelWithString:row[0]];
        label.font = [NSFont systemFontOfSize:[NSFont smallSystemFontSize]];
        label.alignment = NSTextAlignmentRight;

        NSButton *button = [NSButton buttonWithTitle:@"" target:nil action:@selector(getInfoAction:)];
        button.bezelStyle = NSBezelStyleRecessed;
        button.showsBorderOnlyWhileMouseInside = YES;
        button.controlSize = NSControlSizeSmall;
        button.font = [NSFont systemFontOfSize:[NSFont smallSystemFontSize]];
        button.image = [NSImage imageNamed:NSImageNameFollowLinkFreestandingTemplate];
        button.imagePosition = NSImageRight;
        button.imageScaling = NSImageScaleProportionallyDown;
        button.alignment = NSTextAlignmentLeft;
        button.identifier = row[2]; // getInfoAction: opens the editor on this tab
        button.toolTip = [NSString stringWithFormat:NSLocalizedString(@"Edit %@", @"Package inspector count button tooltip"), [row[0] lowercaseString]];

        NSString *countKeyPath = [@"selection." stringByAppendingString:row[1]];
        [button bind:NSTitleBinding toObject:self.packageController withKeyPath:countKeyPath options:titleOptions];
        [button bind:NSEnabledBinding toObject:self withKeyPath:@"singleSelectedPackage" options:enabledOptions];
        [self.boundViews addObject:button];

        [grid addRowWithViews:@[label, button]];
    }

    NSGridColumn *labelColumn = [grid columnAtIndex:0];
    labelColumn.xPlacement = NSGridCellPlacementTrailing;
    labelColumn.width = kLabelColumnWidth;
    [grid columnAtIndex:1].xPlacement = NSGridCellPlacementLeading;

    return grid;
}

# pragma mark - Quick edit

/*
 Package keys shown in the quick edit section. The inspector observes
 them through the array controller's selection to stay up to date.
 */
+ (NSArray *)quickEditKeys
{
    return @[@"munki_unattended_install", @"category", @"developer", @"munki_minimum_os_version"];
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

    NSGridView *grid = [NSGridView gridViewWithNumberOfColumns:2 rows:0];
    grid.rowSpacing = 6.0;
    grid.columnSpacing = 4.0;
    grid.rowAlignment = NSGridRowAlignmentFirstBaseline;
    [grid addRowWithViews:@[[NSGridCell emptyContentView], self.unattendedInstallCheckbox]];
    [grid addRowWithViews:@[[self quickEditLabel:NSLocalizedString(@"Category", @"Package inspector row")], self.categoryPopUp]];
    [grid addRowWithViews:@[[self quickEditLabel:NSLocalizedString(@"Developer", @"Package inspector row")], self.developerPopUp]];
    [grid addRowWithViews:@[[self quickEditLabel:NSLocalizedString(@"Minimum OS", @"Package inspector row")], self.minimumOSComboBox]];

    NSGridColumn *labelColumn = [grid columnAtIndex:0];
    labelColumn.xPlacement = NSGridCellPlacementTrailing;
    labelColumn.width = kLabelColumnWidth - 2.0;
    [grid columnAtIndex:1].xPlacement = NSGridCellPlacementFill;
    // The checkbox keeps its natural width
    [grid cellForView:self.unattendedInstallCheckbox].xPlacement = NSGridCellPlacementLeading;

    return grid;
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

@end
