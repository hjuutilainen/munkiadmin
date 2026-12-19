//
//  MAChecklistBox.m
//  MunkiAdmin
//

#import "MAChecklistBox.h"

/*
 Document view for the list's scroll view. Flipped so the checkboxes
 start at the top.
 */
@interface MAChecklistDocumentView : NSView
@end

@implementation MAChecklistDocumentView
- (BOOL)isFlipped
{
    return YES;
}
@end


@interface MAChecklistBox ()
@property (readwrite, strong) NSStackView *stackView;
@property (readwrite, strong) NSButton *addButton;
@end

@implementation MAChecklistBox

+ (NSButton *)checkboxWithTitle:(NSString *)title target:(id)target action:(SEL)action
{
    NSButton *checkbox = [NSButton checkboxWithTitle:title target:target action:action];
    checkbox.controlSize = NSControlSizeSmall;
    checkbox.font = [NSFont systemFontOfSize:[NSFont smallSystemFontSize]];
    checkbox.allowsMixedState = YES;
    // Long titles truncate instead of widening the list
    checkbox.lineBreakMode = NSLineBreakByTruncatingTail;
    [checkbox setContentCompressionResistancePriority:NSLayoutPriorityDefaultLow forOrientation:NSLayoutConstraintOrientationHorizontal];
    return checkbox;
}

+ (NSControlStateValue)stateForCount:(NSUInteger)onCount total:(NSUInteger)total
{
    if (onCount == 0) return NSControlStateValueOff;
    if (onCount == total) return NSControlStateValueOn;
    return NSControlStateValueMixed;
}

+ (void)applyListStyleToBox:(NSBox *)box
{
    box.boxType = NSBoxCustom;
    box.titlePosition = NSNoTitle;
    box.borderColor = [NSColor separatorColor];
    box.fillColor = [NSColor controlBackgroundColor];
    box.borderWidth = 1.0;
    box.cornerRadius = 5.0;
    box.contentViewMargins = NSZeroSize;
}

- (instancetype)initWithMaximumListHeight:(CGFloat)maximumListHeight
{
    self = [super initWithFrame:NSZeroRect];
    if (self) {
        self.translatesAutoresizingMaskIntoConstraints = NO;
        [MAChecklistBox applyListStyleToBox:self];
        [self buildContentWithMaximumListHeight:maximumListHeight];
    }
    return self;
}

- (void)buildContentWithMaximumListHeight:(CGFloat)maximumListHeight
{
    NSStackView *stack = [[NSStackView alloc] init];
    stack.translatesAutoresizingMaskIntoConstraints = NO;
    stack.orientation = NSUserInterfaceLayoutOrientationVertical;
    stack.alignment = NSLayoutAttributeLeading;
    stack.spacing = 3.0;
    stack.edgeInsets = NSEdgeInsetsMake(6.0, 8.0, 6.0, 8.0);
    self.stackView = stack;

    NSButton *addButton = [NSButton buttonWithImage:[NSImage imageNamed:NSImageNameAddTemplate] target:nil action:nil];
    addButton.translatesAutoresizingMaskIntoConstraints = NO;
    addButton.bordered = NO;
    addButton.imageScaling = NSImageScaleProportionallyDown;
    self.addButton = addButton;

    NSBox *barLine = [[NSBox alloc] init];
    barLine.translatesAutoresizingMaskIntoConstraints = NO;
    barLine.boxType = NSBoxSeparator;

    NSScrollView *scrollView = [[NSScrollView alloc] init];
    scrollView.translatesAutoresizingMaskIntoConstraints = NO;
    scrollView.drawsBackground = NO;
    scrollView.contentView.drawsBackground = NO;
    scrollView.borderType = NSNoBorder;
    scrollView.hasVerticalScroller = YES;
    scrollView.hasHorizontalScroller = NO;
    scrollView.autohidesScrollers = YES;
    MAChecklistDocumentView *documentView = [[MAChecklistDocumentView alloc] init];
    documentView.translatesAutoresizingMaskIntoConstraints = NO;
    scrollView.documentView = documentView;
    [documentView addSubview:stack];
    NSClipView *clipView = scrollView.contentView;

    NSView *content = self.contentView;
    [content addSubview:scrollView];
    [content addSubview:barLine];
    [content addSubview:addButton];

    [NSLayoutConstraint activateConstraints:@[
        [scrollView.topAnchor constraintEqualToAnchor:content.topAnchor],
        [scrollView.leadingAnchor constraintEqualToAnchor:content.leadingAnchor],
        [scrollView.trailingAnchor constraintEqualToAnchor:content.trailingAnchor],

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

    if (maximumListHeight > 0) {
        // As tall as the checkboxes, up to the maximum
        NSLayoutConstraint *fitHeight = [scrollView.heightAnchor constraintEqualToAnchor:documentView.heightAnchor];
        fitHeight.priority = NSLayoutPriorityDefaultHigh;
        [NSLayoutConstraint activateConstraints:@[
            [scrollView.heightAnchor constraintLessThanOrEqualToConstant:maximumListHeight],
            fitHeight,
        ]];
    }
}

@end
