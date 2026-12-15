//
//  MAPackageInspector.m
//  MunkiAdmin
//

#import "MAPackageInspector.h"
#import "MAAdvancedPackageEditor.h"
#import "DataModelHeaders.h"
#import "MAMunkiAdmin_AppDelegate.h"

static void *MAPackageInspectorSelectionContext = &MAPackageInspectorSelectionContext;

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


@interface MAPackageInspector ()
@property (weak) NSArrayController *packagesArrayController;
@property (strong) NSView *pkginfoView;
@property (strong) NSView *installerView;
@property (strong) NSObjectController *packageController;
@property (strong) NSStackView *stackView;
@property (strong) NSMutableArray *boundViews;
@property (readwrite) NSUInteger selectionCount;
@property (readwrite, strong) PackageMO *singleSelectedPackage;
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
}

- (void)observeValueForKeyPath:(NSString *)keyPath ofObject:(id)object change:(NSDictionary *)change context:(void *)context
{
    if (context == MAPackageInspectorSelectionContext) {
        [self updateSelection];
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
    [self addSection:[self sectionTitleRow:NSLocalizedString(@"Contents", @"Package inspector section")]];
    [self addSection:[self contentsSection]];
    [self addSection:[self sectionTitleRow:NSLocalizedString(@"Pkginfo", @"Package inspector section")]];
    [self addLegacyBox:self.pkginfoView];
    [self addSection:[self sectionTitleRow:NSLocalizedString(@"Installer", @"Package inspector section")]];
    [self addLegacyBox:self.installerView];

    self.view = rootView;

    [self.packagesArrayController addObserver:self forKeyPath:@"selectionIndexes" options:0 context:MAPackageInspectorSelectionContext];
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

@end
