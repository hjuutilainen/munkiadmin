//
//  MATableBox.h
//  MunkiAdmin
//

#import <Cocoa/Cocoa.h>

NS_ASSUME_NONNULL_BEGIN

/*
 Restyles a table from a nib, with its row of gradient buttons below it,
 into the same bordered list as MAChecklistBox: the table and the
 buttons go in a rounded box, with the buttons borderless on a bar along
 the bottom. The buttons keep their actions and bindings.
 */
@interface MATableBox : NSBox

/*
 Boxes every table in view, including those on tab view items that are
 not selected, that has a view of buttons right below it, the way the
 nibs lay out a table and its buttons. Returns the boxes.
 */
+ (NSArray<MATableBox *> *)boxTablesInView:(NSView *)view;

/*
 Boxes one table. The box takes the frame and autoresizing of the scroll
 view and button bar together. The buttons move into the box and the
 empty bar view is removed.
 */
+ (MATableBox *)boxScrollView:(NSScrollView *)scrollView buttonBar:(nullable NSView *)buttonBar;

@property (readonly, weak) NSScrollView *scrollView;
@property (readonly, copy) NSArray<NSButton *> *buttons;

@end

NS_ASSUME_NONNULL_END
