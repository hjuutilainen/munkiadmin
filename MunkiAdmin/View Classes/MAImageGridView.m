//
//  MAImageGridView.m
//  MunkiAdmin
//

#import "MAImageGridView.h"

static NSUserInterfaceItemIdentifier const MAImageGridItemIdentifier = @"MAImageGridItem";
static void *MAImageGridArrayControllerContext = &MAImageGridArrayControllerContext;
static void *MAImageGridItemImageContext = &MAImageGridItemImageContext;

// Item sizes for zoomValue 0.0 and 1.0
static const CGFloat MAImageGridMinimumImageSide = 48.0;
static const CGFloat MAImageGridMaximumImageSide = 256.0;
static const CGFloat MAImageGridItemPadding = 6.0;
static const CGFloat MAImageGridTitleHeight = 18.0;
// Keeps titles readable when the images are small
static const CGFloat MAImageGridMinimumItemWidth = 100.0;

#pragma mark - Item view

/*
 Draws the selection like Finder's icon view: a rounded box behind the
 image and a capsule behind the title.
 */
@interface MAImageGridItemView : NSView
@property (nonatomic) BOOL selected;
@property (weak) NSImageView *imageView;
@property (weak) NSTextField *titleField;
@end

@implementation MAImageGridItemView

- (void)setSelected:(BOOL)selected
{
    _selected = selected;
    self.titleField.textColor = selected ? [NSColor alternateSelectedControlTextColor] : [NSColor labelColor];
    self.needsDisplay = YES;
}

/*
 Clicks on the image or the title go to the item view rather than to
 those subviews, and from there up to the grid, which handles selection
 and double-clicks.
 */
- (NSView *)hitTest:(NSPoint)point
{
    NSView *hitView = [super hitTest:point];
    return (hitView != nil) ? self : nil;
}

// Like Finder's icon view, a click selects even when the window isn't active
- (BOOL)acceptsFirstMouse:(NSEvent *)event
{
    return YES;
}

- (void)drawRect:(NSRect)dirtyRect
{
    if (!self.selected) {
        return;
    }
    NSRect imageBox = NSInsetRect(self.imageView.frame, -4.0, -4.0);
    [[NSColor quaternaryLabelColor] setFill];
    [[NSBezierPath bezierPathWithRoundedRect:imageBox xRadius:6.0 yRadius:6.0] fill];

    NSRect titleFrame = self.titleField.frame;
    CGFloat textWidth = ceil(self.titleField.attributedStringValue.size.width) + 12.0;
    CGFloat capsuleWidth = MIN(textWidth, NSWidth(self.bounds) - 2.0);
    NSRect capsule = NSMakeRect(NSMidX(titleFrame) - capsuleWidth / 2.0, NSMinY(titleFrame), capsuleWidth, NSHeight(titleFrame));
    [[NSColor selectedContentBackgroundColor] setFill];
    [[NSBezierPath bezierPathWithRoundedRect:capsule xRadius:NSHeight(capsule) / 2.0 yRadius:NSHeight(capsule) / 2.0] fill];
}

@end

#pragma mark - Item

/*
 Shows the image and title of its represented object. The image is
 observed so that a changed image shows without reloading the grid.
 */
@interface MAImageGridItem : NSCollectionViewItem
@property (copy) NSString *imageKeyPath;
@property (copy) NSString *titleKeyPath;
@end

@implementation MAImageGridItem

- (void)loadView
{
    MAImageGridItemView *view = [[MAImageGridItemView alloc] initWithFrame:NSMakeRect(0, 0, 100, 100)];

    NSImageView *imageView = [[NSImageView alloc] init];
    imageView.translatesAutoresizingMaskIntoConstraints = NO;
    imageView.imageScaling = NSImageScaleProportionallyUpOrDown;
    imageView.editable = NO;

    NSTextField *titleField = [NSTextField labelWithString:@""];
    titleField.translatesAutoresizingMaskIntoConstraints = NO;
    titleField.font = [NSFont systemFontOfSize:[NSFont smallSystemFontSize]];
    titleField.alignment = NSTextAlignmentCenter;
    titleField.lineBreakMode = NSLineBreakByTruncatingMiddle;
    titleField.textColor = [NSColor labelColor];
    [titleField setContentCompressionResistancePriority:NSLayoutPriorityDefaultLow forOrientation:NSLayoutConstraintOrientationHorizontal];

    [view addSubview:imageView];
    [view addSubview:titleField];
    [NSLayoutConstraint activateConstraints:@[
        [imageView.topAnchor constraintEqualToAnchor:view.topAnchor constant:MAImageGridItemPadding],
        // A square image area, centered when the item is wider than the image
        [imageView.centerXAnchor constraintEqualToAnchor:view.centerXAnchor],
        [imageView.widthAnchor constraintEqualToAnchor:imageView.heightAnchor],
        [imageView.leadingAnchor constraintGreaterThanOrEqualToAnchor:view.leadingAnchor constant:MAImageGridItemPadding],
        [titleField.topAnchor constraintEqualToAnchor:imageView.bottomAnchor constant:MAImageGridItemPadding],
        [titleField.leadingAnchor constraintEqualToAnchor:view.leadingAnchor constant:2.0],
        [titleField.trailingAnchor constraintEqualToAnchor:view.trailingAnchor constant:-2.0],
        [titleField.heightAnchor constraintEqualToConstant:MAImageGridTitleHeight - 2.0],
        [titleField.bottomAnchor constraintEqualToAnchor:view.bottomAnchor constant:-2.0],
    ]];

    view.imageView = imageView;
    view.titleField = titleField;
    self.imageView = imageView;
    self.textField = titleField;
    self.view = view;
}

- (void)dealloc
{
    [self stopObservingRepresentedObject];
}

- (void)stopObservingRepresentedObject
{
    if (self.representedObject != nil && self.imageKeyPath != nil) {
        [self.representedObject removeObserver:self forKeyPath:self.imageKeyPath context:MAImageGridItemImageContext];
    }
}

- (void)setRepresentedObject:(id)representedObject
{
    [self stopObservingRepresentedObject];
    [super setRepresentedObject:representedObject];
    if (representedObject != nil && self.imageKeyPath != nil) {
        [representedObject addObserver:self forKeyPath:self.imageKeyPath options:0 context:MAImageGridItemImageContext];
    }
    [self updateContents];
}

- (void)observeValueForKeyPath:(NSString *)keyPath ofObject:(id)object change:(NSDictionary *)change context:(void *)context
{
    if (context == MAImageGridItemImageContext) {
        [self updateContents];
    } else {
        [super observeValueForKeyPath:keyPath ofObject:object change:change context:context];
    }
}

- (void)updateContents
{
    id object = self.representedObject;
    id image = (object != nil && self.imageKeyPath != nil) ? [object valueForKeyPath:self.imageKeyPath] : nil;
    id title = (object != nil && self.titleKeyPath != nil) ? [object valueForKeyPath:self.titleKeyPath] : nil;
    self.imageView.image = [image isKindOfClass:[NSImage class]] ? image : nil;
    self.textField.stringValue = [title isKindOfClass:[NSString class]] ? title : @"";
    self.textField.toolTip = self.textField.stringValue;
    self.view.needsDisplay = YES;
}

- (void)setSelected:(BOOL)selected
{
    [super setSelected:selected];
    [(MAImageGridItemView *)self.view setSelected:selected];
}

@end

#pragma mark - Data source

@interface MAImageGridView ()
- (NSArray *)arrangedObjects;
- (void)configureItem:(MAImageGridItem *)item;
- (void)selectionDidChangeInView;
@end

/*
 The grid's data source and delegate. A separate object, because
 NSCollectionView implements some of these methods itself for its older
 content-based mode, and a grid that is its own data source ends up
 calling those and creating items without end.
 */
@interface MAImageGridDataSource : NSObject <NSCollectionViewDataSource, NSCollectionViewDelegate>
@end

@implementation MAImageGridDataSource

- (NSInteger)collectionView:(NSCollectionView *)collectionView numberOfItemsInSection:(NSInteger)section
{
    return (NSInteger)[[(MAImageGridView *)collectionView arrangedObjects] count];
}

- (NSCollectionViewItem *)collectionView:(NSCollectionView *)collectionView itemForRepresentedObjectAtIndexPath:(NSIndexPath *)indexPath
{
    MAImageGridView *grid = (MAImageGridView *)collectionView;
    MAImageGridItem *item = [collectionView makeItemWithIdentifier:MAImageGridItemIdentifier forIndexPath:indexPath];
    item.representedObject = nil;
    [grid configureItem:item];
    item.representedObject = [grid arrangedObjects][(NSUInteger)indexPath.item];
    return item;
}

- (void)collectionView:(NSCollectionView *)collectionView didSelectItemsAtIndexPaths:(NSSet<NSIndexPath *> *)indexPaths
{
    [(MAImageGridView *)collectionView selectionDidChangeInView];
}

- (void)collectionView:(NSCollectionView *)collectionView didDeselectItemsAtIndexPaths:(NSSet<NSIndexPath *> *)indexPaths
{
    [(MAImageGridView *)collectionView selectionDidChangeInView];
}

@end

#pragma mark - Grid view

@interface MAImageGridView ()
@property (strong) MAImageGridDataSource *gridDataSource;
@property (strong) NSArrayController *arrayController;
@property (copy) NSString *imageKeyPath;
@property (copy) NSString *titleKeyPath;
@property BOOL updatingSelection;
@end

@implementation MAImageGridView

- (instancetype)initWithFrame:(NSRect)frameRect
{
    self = [super initWithFrame:frameRect];
    if (self) {
        [self commonInit];
    }
    return self;
}

- (instancetype)initWithCoder:(NSCoder *)coder
{
    self = [super initWithCoder:coder];
    if (self) {
        [self commonInit];
    }
    return self;
}

- (void)commonInit
{
    NSCollectionViewFlowLayout *layout = [[NSCollectionViewFlowLayout alloc] init];
    layout.minimumInteritemSpacing = 12.0;
    layout.minimumLineSpacing = 12.0;
    layout.sectionInset = NSEdgeInsetsMake(12.0, 12.0, 12.0, 12.0);
    self.collectionViewLayout = layout;
    self.zoomValue = 0.25;

    self.backgroundColors = @[[NSColor controlBackgroundColor]];
    self.selectable = YES;
    self.allowsMultipleSelection = NO;
    self.gridDataSource = [[MAImageGridDataSource alloc] init];
    self.dataSource = self.gridDataSource;
    self.delegate = self.gridDataSource;
    [self registerClass:[MAImageGridItem class] forItemWithIdentifier:MAImageGridItemIdentifier];
}

- (void)dealloc
{
    [self unbindArrayController];
}

- (void)setZoomValue:(double)zoomValue
{
    _zoomValue = MAX(0.0, MIN(1.0, zoomValue));
    CGFloat side = round(MAImageGridMinimumImageSide + (MAImageGridMaximumImageSide - MAImageGridMinimumImageSide) * _zoomValue);
    NSCollectionViewFlowLayout *layout = (NSCollectionViewFlowLayout *)self.collectionViewLayout;
    CGFloat width = MAX(side + 2.0 * MAImageGridItemPadding, MAImageGridMinimumItemWidth);
    layout.itemSize = NSMakeSize(width, side + 2.0 * MAImageGridItemPadding + MAImageGridTitleHeight);
}

#pragma mark Array controller

- (void)bindToArrayController:(NSArrayController *)arrayController imageKeyPath:(NSString *)imageKeyPath titleKeyPath:(NSString *)titleKeyPath
{
    [self unbindArrayController];
    self.imageKeyPath = imageKeyPath;
    self.titleKeyPath = titleKeyPath;
    self.arrayController = arrayController;
    [arrayController addObserver:self forKeyPath:@"arrangedObjects" options:0 context:MAImageGridArrayControllerContext];
    [arrayController addObserver:self forKeyPath:@"selectionIndexes" options:0 context:MAImageGridArrayControllerContext];
    [self reloadFromArrayController];
}

- (void)unbindArrayController
{
    NSArrayController *arrayController = self.arrayController;
    if (arrayController != nil) {
        [arrayController removeObserver:self forKeyPath:@"arrangedObjects" context:MAImageGridArrayControllerContext];
        [arrayController removeObserver:self forKeyPath:@"selectionIndexes" context:MAImageGridArrayControllerContext];
    }
    self.arrayController = nil;
}

- (void)observeValueForKeyPath:(NSString *)keyPath ofObject:(id)object change:(NSDictionary *)change context:(void *)context
{
    if (context != MAImageGridArrayControllerContext) {
        [super observeValueForKeyPath:keyPath ofObject:object change:change context:context];
        return;
    }
    if ([keyPath isEqualToString:@"arrangedObjects"]) {
        [self reloadFromArrayController];
    } else {
        [self selectFromArrayController];
    }
}

- (void)reloadFromArrayController
{
    [self reloadData];
    [self selectFromArrayController];
}

- (void)selectFromArrayController
{
    if (self.updatingSelection) {
        return;
    }
    NSUInteger count = [[self.arrayController arrangedObjects] count];
    NSMutableSet<NSIndexPath *> *indexPaths = [NSMutableSet set];
    [self.arrayController.selectionIndexes enumerateIndexesUsingBlock:^(NSUInteger idx, BOOL *stop) {
        if (idx < count) {
            [indexPaths addObject:[NSIndexPath indexPathForItem:(NSInteger)idx inSection:0]];
        }
    }];
    if ([indexPaths isEqualToSet:self.selectionIndexPaths]) {
        return;
    }
    self.updatingSelection = YES;
    self.selectionIndexPaths = indexPaths;
    self.updatingSelection = NO;
    NSIndexPath *first = indexPaths.anyObject;
    if (first != nil) {
        [self scrollToItemsAtIndexPaths:[NSSet setWithObject:first] scrollPosition:NSCollectionViewScrollPositionNearestHorizontalEdge];
    }
}

- (void)selectionDidChangeInView
{
    if (self.updatingSelection) {
        return;
    }
    NSMutableIndexSet *indexes = [NSMutableIndexSet indexSet];
    for (NSIndexPath *indexPath in self.selectionIndexPaths) {
        [indexes addIndex:(NSUInteger)indexPath.item];
    }
    self.updatingSelection = YES;
    [self.arrayController setSelectionIndexes:indexes];
    self.updatingSelection = NO;
}

#pragma mark Data source helpers

- (NSArray *)arrangedObjects
{
    return [self.arrayController arrangedObjects] ?: @[];
}

- (void)configureItem:(MAImageGridItem *)item
{
    item.imageKeyPath = self.imageKeyPath;
    item.titleKeyPath = self.titleKeyPath;
}

#pragma mark Mouse

- (void)mouseDown:(NSEvent *)event
{
    [super mouseDown:event];
    if (event.clickCount != 2 || self.doubleAction == NULL) {
        return;
    }
    NSPoint point = [self convertPoint:event.locationInWindow fromView:nil];
    NSIndexPath *indexPath = [self indexPathForItemAtPoint:point];
    if (indexPath == nil) {
        return;
    }
    /*
     The collection view selects on mouse up, so make sure the item that
     was double-clicked is the selected one before acting on the selection.
     */
    NSSet<NSIndexPath *> *clicked = [NSSet setWithObject:indexPath];
    if (![self.selectionIndexPaths isEqualToSet:clicked]) {
        self.selectionIndexPaths = clicked;
        [self selectionDidChangeInView];
    }
    [NSApp sendAction:self.doubleAction to:self.target from:self];
}

@end
