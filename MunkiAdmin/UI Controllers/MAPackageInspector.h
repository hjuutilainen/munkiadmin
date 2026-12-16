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

- (instancetype)initWithPackagesArrayController:(NSArrayController *)packagesArrayController;

// Owner of the shared batch edit actions (category and developer)
@property (weak) MAPackagesView *packagesView;

// The selected package when exactly one is selected, otherwise nil
@property (readonly, strong) PackageMO *singleSelectedPackage;

@end
