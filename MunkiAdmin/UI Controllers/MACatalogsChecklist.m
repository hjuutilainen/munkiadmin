//
//  MACatalogsChecklist.m
//  MunkiAdmin
//

#import "MACatalogsChecklist.h"
#import "MAChecklistBox.h"
#import "MARequestStringValueController.h"
#import "MACoreDataManager.h"
#import "MAMunkiAdmin_AppDelegate.h"
#import "DataModelHeaders.h"

@interface MACatalogsChecklist ()
@property (readwrite, strong) MAChecklistBox *view;
@property (copy) NSArray *catalogObjects; // one per checkbox, same order
@property (strong, nullable) MARequestStringValueController *requestCatalogController;
@end

@implementation MACatalogsChecklist

- (instancetype)initWithMaximumListHeight:(CGFloat)maximumListHeight
{
    self = [super init];
    if (self) {
        _catalogObjects = @[];
        _view = [[MAChecklistBox alloc] initWithMaximumListHeight:maximumListHeight];
        _view.addButton.target = self;
        _view.addButton.action = @selector(newCatalogAction:);
        _view.addButton.toolTip = NSLocalizedString(@"New catalog with these packages", @"Catalogs list tooltip");
    }
    return self;
}

- (NSArray *)packages
{
    NSArray *packages = (self.packagesProvider != nil) ? self.packagesProvider() : nil;
    return (packages != nil) ? packages : @[];
}

- (NSManagedObjectContext *)managedObjectContext
{
    return [(MAMunkiAdmin_AppDelegate *)[NSApp delegate] managedObjectContext];
}

# pragma mark - Catalogs

/*
 Same rule the pkginfo writer uses: a package info overrides the catalog info
 */
+ (BOOL)package:(PackageMO *)package isInCatalog:(CatalogMO *)catalog
{
    return [[package catalogStrings] containsObject:catalog.title];
}

/*
 Recreates the checkboxes when catalogs were added, removed or renamed
 since the last refresh
 */
- (void)rebuildCheckboxesIfNeeded
{
    NSManagedObjectContext *moc = [self managedObjectContext];
    NSArray *catalogs = @[];
    if (moc) {
        NSFetchRequest *fetchRequest = [NSFetchRequest fetchRequestWithEntityName:@"Catalog"];
        fetchRequest.sortDescriptors = @[[NSSortDescriptor sortDescriptorWithKey:@"title" ascending:YES selector:@selector(localizedStandardCompare:)]];
        NSArray *results = [moc executeFetchRequest:fetchRequest error:nil];
        if (results) catalogs = results;
    }

    NSStackView *stack = self.view.stackView;
    NSArray *titles = [catalogs valueForKey:@"title"];
    NSArray *currentTitles = [stack.arrangedSubviews valueForKey:@"title"];
    if ([catalogs isEqualToArray:self.catalogObjects] && [titles isEqualToArray:currentTitles]) return;

    for (NSView *view in [stack.arrangedSubviews copy]) {
        [stack removeView:view];
    }
    for (CatalogMO *catalog in catalogs) {
        NSString *title = (catalog.title != nil) ? catalog.title : @"";
        [stack addArrangedSubview:[MAChecklistBox checkboxWithTitle:title target:self action:@selector(catalogAction:)]];
    }
    self.catalogObjects = catalogs;
}

- (void)refresh
{
    [self rebuildCheckboxesIfNeeded];

    NSArray *packages = [self packages];
    NSArray *checkboxes = self.view.stackView.arrangedSubviews;
    [self.catalogObjects enumerateObjectsUsingBlock:^(CatalogMO *catalog, NSUInteger idx, BOOL *stop) {
        NSUInteger inCatalogCount = 0;
        for (PackageMO *package in packages) {
            if ([[self class] package:package isInCatalog:catalog]) inCatalogCount++;
        }
        NSButton *checkbox = checkboxes[idx];
        checkbox.state = [MAChecklistBox stateForCount:inCatalogCount total:packages.count];
        checkbox.enabled = (packages.count > 0);
    }];
    // A catalog can be created with no packages to put in it
    self.view.addButton.enabled = ([self managedObjectContext] != nil);
}

# pragma mark - Changing packages

/*
 Adds or removes the package from the catalog through its package info,
 like the catalog actions in the packages list menu. Returns YES if the
 package changed.
 */
+ (BOOL)setPackage:(PackageMO *)package inCatalog:(CatalogMO *)catalog enabled:(BOOL)enabled
{
    if ([self package:package isInCatalog:catalog] == enabled) return NO;

    BOOL foundPackageInfo = NO;
    for (PackageInfoMO *packageInfo in package.packageInfos) {
        if (packageInfo.catalog == catalog) {
            packageInfo.isEnabledForCatalogValue = enabled;
            foundPackageInfo = YES;
        }
    }
    if (!foundPackageInfo) {
        PackageInfoMO *packageInfo = [NSEntityDescription insertNewObjectForEntityForName:@"PackageInfo" inManagedObjectContext:package.managedObjectContext];
        packageInfo.catalog = catalog;
        packageInfo.title = [package.munki_display_name stringByAppendingFormat:@" %@", package.munki_version];
        packageInfo.package = package;
        packageInfo.isEnabledForCatalogValue = enabled;
    }
    return YES;
}

/*
 Applies the change to every package, marks the changed ones and names
 the undo step. Core Data groups the changes of one event into a single
 undo step.
 */
- (void)setPackagesInCatalog:(CatalogMO *)catalog enabled:(BOOL)enabled actionName:(NSString *)actionName
{
    for (PackageMO *package in [self packages]) {
        if ([[self class] setPackage:package inCatalog:catalog enabled:enabled]) {
            package.hasUnstagedChangesValue = YES;
        }
    }
    [[self managedObjectContext].undoManager setActionName:actionName];
    [self refresh];
    if (self.didChangePackages != nil) self.didChangePackages();
}

- (void)catalogAction:(NSButton *)sender
{
    NSUInteger index = [self.view.stackView.arrangedSubviews indexOfObject:sender];
    if (index == NSNotFound || index >= self.catalogObjects.count) return;
    CatalogMO *catalog = self.catalogObjects[index];

    // Off or mixed adds all packages, on removes them
    BOOL allInCatalog = YES;
    for (PackageMO *package in [self packages]) {
        if (![[self class] package:package isInCatalog:catalog]) {
            allInCatalog = NO;
            break;
        }
    }
    BOOL enabled = !allInCatalog;
    NSString *actionName = enabled ? NSLocalizedString(@"Add to Catalog", @"Undo action name") : NSLocalizedString(@"Remove from Catalog", @"Undo action name");
    [self setPackagesInCatalog:catalog enabled:enabled actionName:actionName];
}

/*
 Asks for a name and creates a catalog holding the packages. Nothing is
 written to the repository until the next save, and undo removes the
 catalog again.
 */
- (void)newCatalogAction:(id)sender
{
    NSManagedObjectContext *moc = [self managedObjectContext];
    if (moc == nil) return;
    if (self.requestCatalogController == nil) {
        self.requestCatalogController = [[MARequestStringValueController alloc] initWithWindowNibName:@"MARequestStringValueController"];
    }
    MARequestStringValueController *controller = self.requestCatalogController;
    [controller setDefaultValues];
    controller.windowTitleText = NSLocalizedString(@"New Catalog", @"New catalog window title");
    controller.titleText = NSLocalizedString(@"New Catalog", @"New catalog title");
    controller.okButtonTitle = NSLocalizedString(@"Create", @"New catalog button");
    controller.labelText = NSLocalizedString(@"Name:", @"New catalog label");
    controller.descriptionText = NSLocalizedString(@"Enter a name for the new catalog. The packages you are editing are added to it. The catalog is created in the repository when you save.", @"New catalog description");
    NSInteger result = [controller runModalSheetForWindow:self.view.window];
    NSString *title = [controller.stringValue stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    [controller setDefaultValues];
    if (result != NSModalResponseOK) return;

    MACoreDataManager *coreDataManager = [MACoreDataManager sharedManager];
    NSString *problem = [coreDataManager problemWithNewCatalogTitle:title inManagedObjectContext:moc];
    if (problem != nil) {
        NSAlert *alert = [[NSAlert alloc] init];
        alert.messageText = NSLocalizedString(@"Can't create the catalog", @"New catalog error");
        alert.informativeText = problem;
        [alert runModal];
        return;
    }

    CatalogMO *catalog = [coreDataManager createCatalogWithTitle:title inManagedObjectContext:moc];
    [self setPackagesInCatalog:catalog enabled:YES actionName:NSLocalizedString(@"New Catalog", @"Undo action name")];
}

@end
