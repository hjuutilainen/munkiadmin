//
//  MACatalogsChecklist.h
//  MunkiAdmin
//

#import <Cocoa/Cocoa.h>

@class MAChecklistBox;
@class PackageMO;

NS_ASSUME_NONNULL_BEGIN

/*
 Edits the catalogs of one or more packages as a checkbox list, one
 checkbox per catalog in the repository, and a "+" button that creates a
 catalog holding the packages. A checkbox is mixed when only some of the
 packages are in the catalog. Used by the package inspector (selected
 packages) and the package editor (the package being edited).
 */
@interface MACatalogsChecklist : NSObject

// See -[MAChecklistBox initWithMaximumListHeight:]
- (instancetype)initWithMaximumListHeight:(CGFloat)maximumListHeight;

@property (readonly, strong) MAChecklistBox *view;

// The packages to edit. Asked on every refresh and change.
@property (copy, nullable) NSArray<PackageMO *> * (^packagesProvider)(void);

// Called after the checklist changed the packages
@property (copy, nullable) void (^didChangePackages)(void);

// Rebuilds the checkboxes if needed and updates their states
- (void)refresh;

@end

NS_ASSUME_NONNULL_END
