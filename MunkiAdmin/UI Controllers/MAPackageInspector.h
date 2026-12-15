//
//  MAPackageInspector.h
//  MunkiAdmin
//
//  Right-hand inspector panel of the packages view. Built in code so its
//  sections can be shown, hidden and reordered without touching the xib.
//

#import <Cocoa/Cocoa.h>

@class PackageMO;
@class MAPackagesView;

@interface MAPackageInspector : NSViewController

/*
 The pkginfo and installer views are the existing location/date boxes from
 MAPackagesView.xib. They are moved into the inspector as they are.
 */
- (instancetype)initWithPackagesArrayController:(NSArrayController *)packagesArrayController
                                    pkginfoView:(NSView *)pkginfoView
                                  installerView:(NSView *)installerView;

// Owner of the shared batch edit actions (category and developer)
@property (weak) MAPackagesView *packagesView;

// Number of selected packages
@property (readonly) NSUInteger selectionCount;

// The selected package when exactly one is selected, otherwise nil
@property (readonly, strong) PackageMO *singleSelectedPackage;

// "name version" for one package, "N packages selected" for several
@property (readonly) NSString *headerTitle;

@end
