//
//  MAChecklistBox.h
//  MunkiAdmin
//

#import <Cocoa/Cocoa.h>

NS_ASSUME_NONNULL_BEGIN

/*
 A bordered list of checkboxes with a bar holding a "+" button along the
 bottom, like the Target Membership list in Xcode's inspector. The owner
 fills stackView with checkboxes and gives addButton a target and action.
 */
@interface MAChecklistBox : NSBox

/*
 With a maximum height the list is as tall as its checkboxes up to that
 height, then scrolls. With 0 the list fills the box, which the owner
 sizes.
 */
- (instancetype)initWithMaximumListHeight:(CGFloat)maximumListHeight;

// The rounded, bordered look of the lists, also used by MATableBox
+ (void)applyListStyleToBox:(NSBox *)box;

@property (readonly, strong) NSStackView *stackView;
@property (readonly, strong) NSButton *addButton;

// Small checkbox with a mixed state, as used in the lists
+ (NSButton *)checkboxWithTitle:(NSString *)title target:(nullable id)target action:(nullable SEL)action;

// Checkbox state for something onCount of total packages have: off for
// none, on for all, mixed in between
+ (NSControlStateValue)stateForCount:(NSUInteger)onCount total:(NSUInteger)total;

@end

NS_ASSUME_NONNULL_END
