//
//  MAArchitecturesChecklist.m
//  MunkiAdmin
//

#import "MAArchitecturesChecklist.h"
#import "MAChecklistBox.h"
#import "MARequestStringValueController.h"
#import "MAMunkiAdmin_AppDelegate.h"
#import "DataModelHeaders.h"

@interface MAArchitecturesChecklist ()
@property (readwrite, strong) MAChecklistBox *view;
@property (strong, nullable) MARequestStringValueController *requestArchitectureController;
@end

@implementation MAArchitecturesChecklist

- (instancetype)initWithMaximumListHeight:(CGFloat)maximumListHeight
{
    self = [super init];
    if (self) {
        _view = [[MAChecklistBox alloc] initWithMaximumListHeight:maximumListHeight];
        _view.stackView.toolTip = NSLocalizedString(@"With no architecture checked the package installs on any architecture", @"Architectures list tooltip");
        _view.addButton.target = self;
        _view.addButton.action = @selector(addArchitectureAction:);
        _view.addButton.toolTip = NSLocalizedString(@"Add an architecture", @"Architectures list tooltip");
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

# pragma mark - Architectures

/*
 Architectures always offered, whether or not a package lists them
 */
+ (NSArray *)standardArchitectures
{
    return @[@"arm64", @"x86_64"];
}

/*
 The standard architectures plus any other a package in the repository
 lists, sorted. Items removed from a package without being deleted have
 no package and are left out.
 */
- (NSArray *)repositoryArchitectures
{
    NSMutableSet *titles = [NSMutableSet setWithArray:[[self class] standardArchitectures]];
    NSManagedObjectContext *moc = [self managedObjectContext];
    if (moc) {
        NSFetchRequest *fetchRequest = [NSFetchRequest fetchRequestWithEntityName:@"StringObject"];
        fetchRequest.predicate = [NSPredicate predicateWithFormat:@"supportedArchitectureReference != nil"];
        NSArray *results = [moc executeFetchRequest:fetchRequest error:nil];
        for (StringObjectMO *item in results) {
            if (item.title.length > 0) [titles addObject:item.title];
        }
    }
    return [titles.allObjects sortedArrayUsingSelector:@selector(localizedStandardCompare:)];
}

/*
 Recreates the checkboxes when the set of architectures the repository
 uses changed since the last refresh. Unchecking the last package that
 lists a non-standard architecture removes its checkbox.
 */
- (void)rebuildCheckboxesIfNeeded
{
    NSStackView *stack = self.view.stackView;
    NSArray *architectures = [self repositoryArchitectures];
    NSArray *currentTitles = [stack.arrangedSubviews valueForKey:@"title"];
    if ([architectures isEqualToArray:currentTitles]) return;

    for (NSView *view in [stack.arrangedSubviews copy]) {
        [stack removeView:view];
    }
    for (NSString *architecture in architectures) {
        [stack addArrangedSubview:[MAChecklistBox checkboxWithTitle:architecture target:self action:@selector(architectureAction:)]];
    }
}

- (void)refresh
{
    [self rebuildCheckboxesIfNeeded];

    NSArray *packages = [self packages];
    BOOL hasPackages = (packages.count > 0);
    self.view.addButton.enabled = hasPackages;
    for (NSButton *checkbox in self.view.stackView.arrangedSubviews) {
        NSUInteger supportedCount = 0;
        for (PackageMO *package in packages) {
            if ([[package supportedArchitecturesStrings] containsObject:checkbox.title]) supportedCount++;
        }
        if (supportedCount == 0) {
            checkbox.state = NSControlStateValueOff;
        } else if (supportedCount == packages.count) {
            checkbox.state = NSControlStateValueOn;
        } else {
            checkbox.state = NSControlStateValueMixed;
        }
        checkbox.enabled = hasPackages;
    }
}

# pragma mark - Changing packages

/*
 Adds or removes an architecture from supported_architectures. Returns
 YES if the package changed.
 */
+ (BOOL)setPackage:(PackageMO *)package architecture:(NSString *)architecture supported:(BOOL)supported
{
    NSMutableArray *matches = [NSMutableArray array];
    for (StringObjectMO *item in package.supportedArchitectures) {
        if ([item.title isEqualToString:architecture]) [matches addObject:item];
    }

    if (supported) {
        if (matches.count > 0) return NO;
        StringObjectMO *newItem = [NSEntityDescription insertNewObjectForEntityForName:@"StringObject" inManagedObjectContext:package.managedObjectContext];
        newItem.title = architecture;
        newItem.typeString = @"architecture";
        newItem.originalIndexValue = (int32_t)package.supportedArchitectures.count;
        [package addSupportedArchitecturesObject:newItem];
    } else {
        if (matches.count == 0) return NO;
        for (StringObjectMO *item in matches) {
            [package removeSupportedArchitecturesObject:item];
            [package.managedObjectContext deleteObject:item];
        }
    }
    return YES;
}

/*
 Applies the change to every package, marks the changed ones and names
 the undo step. Core Data groups the changes of one event into a single
 undo step.
 */
- (void)setArchitecture:(NSString *)architecture supported:(BOOL)supported actionName:(NSString *)actionName
{
    for (PackageMO *package in [self packages]) {
        if ([[self class] setPackage:package architecture:architecture supported:supported]) {
            package.hasUnstagedChangesValue = YES;
        }
    }
    [[self managedObjectContext].undoManager setActionName:actionName];
    [self refresh];
    if (self.didChangePackages != nil) self.didChangePackages();
}

- (void)architectureAction:(NSButton *)sender
{
    NSString *architecture = sender.title;

    // Off or mixed adds it to all packages, on removes it
    BOOL allSupported = YES;
    for (PackageMO *package in [self packages]) {
        if (![[package supportedArchitecturesStrings] containsObject:architecture]) {
            allSupported = NO;
            break;
        }
    }
    [self setArchitecture:architecture supported:!allSupported actionName:NSLocalizedString(@"Set Architectures", @"Undo action name")];
}

/*
 Asks for an architecture name and adds it to every package
 */
- (void)addArchitectureAction:(id)sender
{
    if ([self packages].count == 0) return;
    if (self.requestArchitectureController == nil) {
        self.requestArchitectureController = [[MARequestStringValueController alloc] initWithWindowNibName:@"MARequestStringValueController"];
    }
    MARequestStringValueController *controller = self.requestArchitectureController;
    [controller setDefaultValues];
    controller.windowTitleText = NSLocalizedString(@"Add Architecture", @"Add architecture window title");
    controller.titleText = NSLocalizedString(@"Add Architecture", @"Add architecture title");
    controller.okButtonTitle = NSLocalizedString(@"Add", @"Add architecture button");
    controller.labelText = NSLocalizedString(@"Name:", @"Add architecture label");
    controller.descriptionText = NSLocalizedString(@"Enter an architecture to add to the supported architectures, for example arm64 or x86_64.", @"Add architecture description");
    NSInteger result = [NSApp runModalForWindow:controller.window];
    NSString *architecture = [controller.stringValue stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    [controller setDefaultValues];
    if (result != NSModalResponseOK) return;

    // Munki compares the name to the machine's architecture, so spaces
    // inside it can never match
    if (architecture.length == 0 || [architecture rangeOfCharacterFromSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]].location != NSNotFound) {
        NSBeep();
        return;
    }
    [self setArchitecture:architecture supported:YES actionName:NSLocalizedString(@"Add Architecture", @"Undo action name")];
}

@end
