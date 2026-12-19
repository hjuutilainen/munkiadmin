//
//  MATableBox.m
//  MunkiAdmin
//

#import "MATableBox.h"
#import "MAChecklistBox.h"

// How far a button bar may be from the table and still count as its bar
static const CGFloat kBarTolerance = 3.0;
// Height of the bar along the bottom, as in MAChecklistBox
static const CGFloat kButtonWidth = 20.0;
static const CGFloat kButtonHeight = 18.0;
static const CGFloat kButtonInset = 2.0;
static const CGFloat kButtonSpacing = 2.0;
// Extra space where the nib left a gap between groups of buttons
static const CGFloat kButtonGroupSpacing = 8.0;

@interface MATableBox ()
@property (readwrite, weak) NSScrollView *scrollView;
@property (readwrite, copy) NSArray<NSButton *> *buttons;
@end

@implementation MATableBox

# pragma mark Finding tables

/*
 The view of buttons right below scrollView, if there is one: a sibling
 holding nothing but buttons, starting at the scroll view's left edge
 and touching its bottom edge.
 */
+ (NSView *)buttonBarForScrollView:(NSScrollView *)scrollView
{
    NSView *superview = scrollView.superview;
    NSRect scrollFrame = scrollView.frame;
    for (NSView *sibling in superview.subviews) {
        if (sibling == scrollView || sibling.isHidden || [sibling.subviews count] == 0) {
            continue;
        }
        BOOL onlyButtons = YES;
        for (NSView *subview in sibling.subviews) {
            if (![subview isKindOfClass:[NSButton class]]) {
                onlyButtons = NO;
                break;
            }
        }
        if (!onlyButtons) {
            continue;
        }
        NSRect barFrame = sibling.frame;
        if (fabs(NSMinX(barFrame) - NSMinX(scrollFrame)) > kBarTolerance) {
            continue;
        }
        // "Below" depends on whether the superview is flipped
        CGFloat gap = superview.isFlipped
            ? NSMinY(barFrame) - NSMaxY(scrollFrame)
            : NSMinY(scrollFrame) - NSMaxY(barFrame);
        if (fabs(gap) <= kBarTolerance) {
            return sibling;
        }
    }
    return nil;
}

+ (void)collectTablesInView:(NSView *)view into:(NSMutableArray *)scrollViews
{
    if ([view isKindOfClass:[NSScrollView class]] &&
        [[(NSScrollView *)view documentView] isKindOfClass:[NSTableView class]]) {
        [scrollViews addObject:view];
        return;
    }
    if ([view isKindOfClass:[NSTabView class]]) {
        // Only the selected item's view is in the view hierarchy
        for (NSTabViewItem *item in [(NSTabView *)view tabViewItems]) {
            if (item.view != nil) {
                [self collectTablesInView:item.view into:scrollViews];
            }
        }
        return;
    }
    for (NSView *subview in view.subviews) {
        [self collectTablesInView:subview into:scrollViews];
    }
}

+ (NSArray<MATableBox *> *)boxTablesInView:(NSView *)view
{
    NSMutableArray *scrollViews = [NSMutableArray array];
    [self collectTablesInView:view into:scrollViews];

    NSMutableArray *boxes = [NSMutableArray array];
    for (NSScrollView *scrollView in scrollViews) {
        NSView *buttonBar = [self buttonBarForScrollView:scrollView];
        if (buttonBar != nil) {
            [boxes addObject:[self boxScrollView:scrollView buttonBar:buttonBar]];
        }
    }
    return boxes;
}

# pragma mark Boxing a table

+ (MATableBox *)boxScrollView:(NSScrollView *)scrollView buttonBar:(NSView *)buttonBar
{
    NSView *superview = scrollView.superview;

    // The box covers the table and its bar, at the table's width
    NSRect frame = scrollView.frame;
    if (buttonBar != nil) {
        NSRect covered = NSUnionRect(frame, buttonBar.frame);
        frame.origin.y = NSMinY(covered);
        frame.size.height = NSHeight(covered);
    }

    MATableBox *box = [[MATableBox alloc] initWithFrame:frame];
    [MAChecklistBox applyListStyleToBox:box];
    box.autoresizingMask = scrollView.autoresizingMask;
    box.scrollView = scrollView;
    [superview addSubview:box positioned:NSWindowBelow relativeTo:scrollView];

    // Buttons in the order they were laid out, left to right
    NSArray *buttons = [buttonBar.subviews sortedArrayUsingComparator:^NSComparisonResult(NSView *a, NSView *b) {
        return [@(NSMinX(a.frame)) compare:@(NSMinX(b.frame))];
    }];
    box.buttons = buttons;
    [box layOutScrollView:scrollView buttons:buttons];
    [buttonBar removeFromSuperview];
    return box;
}

- (void)layOutScrollView:(NSScrollView *)scrollView buttons:(NSArray<NSButton *> *)buttons
{
    NSView *content = self.contentView;
    // Clip the table header's square corners to the rounded border
    content.wantsLayer = YES;
    content.layer.cornerRadius = self.cornerRadius - self.borderWidth;
    content.layer.masksToBounds = YES;

    [scrollView removeFromSuperview];
    scrollView.translatesAutoresizingMaskIntoConstraints = NO;
    scrollView.borderType = NSNoBorder;
    [content addSubview:scrollView];

    /*
     The nib tables use the automatic style, which resolves to the inset
     style and pads every row and the header. The box already provides
     the border, so use the edge-to-edge full width style.
     */
    if ([scrollView.documentView isKindOfClass:[NSTableView class]]) {
        [(NSTableView *)scrollView.documentView setStyle:NSTableViewStyleFullWidth];
    }

    NSMutableArray *constraints = [NSMutableArray arrayWithArray:@[
        [scrollView.topAnchor constraintEqualToAnchor:content.topAnchor],
        [scrollView.leadingAnchor constraintEqualToAnchor:content.leadingAnchor],
        [scrollView.trailingAnchor constraintEqualToAnchor:content.trailingAnchor],
    ]];

    if ([buttons count] == 0) {
        [constraints addObject:[scrollView.bottomAnchor constraintEqualToAnchor:content.bottomAnchor]];
        [NSLayoutConstraint activateConstraints:constraints];
        return;
    }

    NSBox *barLine = [[NSBox alloc] init];
    barLine.translatesAutoresizingMaskIntoConstraints = NO;
    barLine.boxType = NSBoxSeparator;
    [content addSubview:barLine];
    [constraints addObjectsFromArray:@[
        [barLine.topAnchor constraintEqualToAnchor:scrollView.bottomAnchor],
        [barLine.leadingAnchor constraintEqualToAnchor:content.leadingAnchor],
        [barLine.trailingAnchor constraintEqualToAnchor:content.trailingAnchor],
    ]];

    NSButton *previous = nil;
    CGFloat previousMaxX = 0.0;
    for (NSButton *button in buttons) {
        // Remember the nib's gap before moving the button
        NSRect originalFrame = button.frame;
        CGFloat spacing = kButtonSpacing;
        if (previous != nil && NSMinX(originalFrame) - previousMaxX > kBarTolerance) {
            spacing = kButtonGroupSpacing;
        }
        previousMaxX = NSMaxX(originalFrame);

        [button removeFromSuperview];
        button.translatesAutoresizingMaskIntoConstraints = NO;
        button.bordered = NO;
        button.imageScaling = NSImageScaleProportionallyDown;
        [content addSubview:button];

        NSLayoutXAxisAnchor *leadingAnchor = (previous != nil) ? previous.trailingAnchor : content.leadingAnchor;
        CGFloat leadingSpace = (previous != nil) ? spacing : 6.0;
        [constraints addObjectsFromArray:@[
            [button.leadingAnchor constraintEqualToAnchor:leadingAnchor constant:leadingSpace],
            [button.topAnchor constraintEqualToAnchor:barLine.bottomAnchor constant:kButtonInset],
            [button.bottomAnchor constraintEqualToAnchor:content.bottomAnchor constant:-kButtonInset],
            [button.heightAnchor constraintEqualToConstant:kButtonHeight],
        ]];
        if (button.imagePosition == NSImageOnly) {
            [constraints addObject:[button.widthAnchor constraintEqualToConstant:kButtonWidth]];
        }
        previous = button;
    }
    [NSLayoutConstraint activateConstraints:constraints];
}

@end
