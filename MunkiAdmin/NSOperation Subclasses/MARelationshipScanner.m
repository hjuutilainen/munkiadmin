//
//  RelationshipScanner.m
//  MunkiAdmin
//
//  Created by Juutilainen Hannes on 1.11.2011.
//

#import "MARelationshipScanner.h"
#import "DataModelHeaders.h"
#import "MACoreDataManager.h"
#import "MAMunkiAdmin_AppDelegate.h"
#import "MAMunkiRepositoryManager.h"
#import "CocoaLumberjack.h"
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>

DDLogLevel ddLogLevel;

static const int BatchSize = 50;

@interface MARelationshipScanner ()
@property (nonatomic, strong) NSManagedObjectContext *context;
- (void)detectIncludedManifestCyclesStartingAt:(ManifestMO *)manifest path:(NSMutableOrderedSet<ManifestMO *> *)path visited:(NSMutableSet<NSManagedObjectID *> *)visited;
@end

@implementation MARelationshipScanner

- (NSUserDefaults *)defaults
{
	return [NSUserDefaults standardUserDefaults];
}

+ (id)pkginfoScanner
{
    DDLogVerbose(@"Initializing pkginfo relationship operation");
	return [[self alloc] initWithMode:0];
}

+ (id)manifestScanner
{
    DDLogVerbose(@"Initializing manifest relationship operation");
	return [[self alloc] initWithMode:1];
}

- (id)initWithMode:(NSInteger)mode {
	if ((self = [super init])) {
		_operationMode = mode;
		_currentJobDescription = @"Initializing relationship operation";
		
	}
	return self;
}

- (id)matchingAppOrPkgForString:(NSString *)aString
{
    NSPredicate *appPred = [NSPredicate predicateWithFormat:@"munki_name == %@", aString];
    NSUInteger foundIndex = [self.allApplications indexOfObjectPassingTest:^BOOL(id obj, NSUInteger idx, BOOL *stop) {
        return [appPred evaluateWithObject:obj];
    }];
    if (foundIndex != NSNotFound) {
        return [self.allApplications objectAtIndex:foundIndex];
    } else {
        NSPredicate *pkgPred = [NSPredicate predicateWithFormat:@"titleWithVersion == %@", aString];
        NSUInteger foundPkgIndex = [self.allPackages indexOfObjectPassingTest:^BOOL(id obj, NSUInteger idx, BOOL *stop) {
            return [pkgPred evaluateWithObject:obj];
        }];
        if (foundPkgIndex != NSNotFound) {
            return [self.allPackages objectAtIndex:foundPkgIndex];
        } else {
            return nil;
        }
    }
}

- (id)matchingCatalogForString:(NSString *)aString
{
    NSPredicate *catalogTitlePredicate = [NSPredicate predicateWithFormat:@"title == %@", aString];
    NSUInteger foundIndex = [self.allCatalogs indexOfObjectPassingTest:^BOOL(id obj, NSUInteger idx, BOOL *stop) {
        return [catalogTitlePredicate evaluateWithObject:obj];
    }];
    if (foundIndex != NSNotFound) {
        return [self.allCatalogs objectAtIndex:foundIndex];
    } else {
        return nil;
    }
}

- (ManifestMO *)matchingManifestForString:(NSString *)title
{
    ManifestMO *manifest = nil;
    /*
     Try to get a managed object ID for this title, this is a broken reference if it doesn't exist!
     */
    ManifestMOID *manifestID = [self.allManifestsByTitle objectForKey:title];
    if (manifestID) {
        
        /*
         Resolve the managed object ID to an actual manifest object
         */
        manifest = (ManifestMO *)[self.context existingObjectWithID:manifestID error:nil];
        if (manifest) {
            DDLogVerbose(@"Found existing manifest with title '%@'", title);
        } else {
            DDLogError(@"Could not resolve manifest with title '%@' to a live object", title);
        }
    } else {
        DDLogError(@"Could not find any manifest with title '%@' - referenced but does not exist", title);
    }
    return manifest;
}

/*
 Depth-first walk of the included_manifests graph (including manifests
 referenced only from inside conditional_items), looking for a manifest
 that is already part of the current inclusion path. `visited` records
 manifests whose entire subtree has already been explored so shared
 (non-circular) includes aren't re-walked from every entry point.
 */
- (void)detectIncludedManifestCyclesStartingAt:(ManifestMO *)manifest path:(NSMutableOrderedSet<ManifestMO *> *)path visited:(NSMutableSet<NSManagedObjectID *> *)visited
{
    NSUInteger cycleStartIndex = [path indexOfObject:manifest];
    if (cycleStartIndex != NSNotFound) {
        NSArray<ManifestMO *> *cycleManifests = [[path array] subarrayWithRange:NSMakeRange(cycleStartIndex, [path count] - cycleStartIndex)];
        NSArray<NSString *> *cycleTitles = [[cycleManifests valueForKeyPath:@"title"] arrayByAddingObject:manifest.title];
        DDLogError(@"%@: Error: Circular included_manifests reference detected: %@", manifest.title, [cycleTitles componentsJoinedByString:@" -> "]);
        return;
    }
    if ([visited containsObject:manifest.objectID]) {
        return;
    }

    [path addObject:manifest];

    for (StringObjectMO *stringObject in manifest.includedManifestsFaster) {
        if (stringObject.originalManifest) {
            [self detectIncludedManifestCyclesStartingAt:stringObject.originalManifest path:path visited:visited];
        }
    }
    for (ConditionalItemMO *conditionalItem in manifest.conditionalItems) {
        for (StringObjectMO *stringObject in conditionalItem.includedManifests) {
            if (stringObject.originalManifest) {
                [self detectIncludedManifestCyclesStartingAt:stringObject.originalManifest path:path visited:visited];
            }
        }
    }

    [path removeObject:manifest];
    [visited addObject:manifest.objectID];
}

- (void)scanManifests
{
    NSManagedObjectContext *privateContext = self.context;
    
    NSEntityDescription *catalogEntityDescr = [NSEntityDescription entityForName:@"Catalog" inManagedObjectContext:privateContext];
    NSEntityDescription *manifestEntityDescr = [NSEntityDescription entityForName:@"Manifest" inManagedObjectContext:privateContext];
    NSEntityDescription *applicationEntityDescr = [NSEntityDescription entityForName:@"Application" inManagedObjectContext:privateContext];
    NSEntityDescription *packageEntityDescr = [NSEntityDescription entityForName:@"Package" inManagedObjectContext:privateContext];
    
    
    // Get some objects for later use
    
    NSFetchRequest *getManifests = [[NSFetchRequest alloc] init];
    [getManifests setEntity:manifestEntityDescr];
    self.allManifests = [privateContext executeFetchRequest:getManifests error:nil];
    
    NSMutableDictionary *manifestsAndTitles = [[NSMutableDictionary alloc] initWithCapacity:[self.allManifests count]];
    for (ManifestMO *manifest in self.allManifests) {
        manifestsAndTitles[manifest.title] = manifest.objectID;
    }
    self.allManifestsByTitle = manifestsAndTitles;
    
    NSFetchRequest *getApplications = [[NSFetchRequest alloc] init];
    [getApplications setEntity:applicationEntityDescr];
    self.allApplications = [privateContext executeFetchRequest:getApplications error:nil];
    
    NSFetchRequest *getAllCatalogs = [[NSFetchRequest alloc] init];
    [getAllCatalogs setEntity:catalogEntityDescr];
    self.allCatalogs = [privateContext executeFetchRequest:getAllCatalogs error:nil];
    
    NSFetchRequest *getPackages = [[NSFetchRequest alloc] init];
    [getPackages setEntity:packageEntityDescr];
    self.allPackages = [privateContext executeFetchRequest:getPackages error:nil];
    
    
    // Loop through all known manifest objects
    // and configure contents for each
    DDLogDebug(@"Processing %lu manifests...", [self.allManifests count]);
    
    
    NSUInteger count = [self.allManifests count];
    NSUInteger progressGranularity;
    if (count < 100) {
        progressGranularity = 1; // Update progress for every package
    } else {
        progressGranularity = count / 100; // Update progress after every ~1% of work
    }
    
    [self.allManifests enumerateObjectsWithOptions:0 usingBlock:^(id obj, NSUInteger idx, BOOL *stop) {
        ManifestMO *currentManifest = (ManifestMO *)obj;
        NSDictionary *originalManifestDict = (NSDictionary *)currentManifest.originalManifest;
        
        
        NSSet *existingCatalogTitles = [currentManifest.catalogInfos valueForKeyPath:@"catalog.title"];
        NSArray *newCatalogTitles = [self.allCatalogs valueForKeyPath:@"title"];

        // Loop through all known catalog objects and configure
        // them for this manifest

        if (![existingCatalogTitles isEqualToSet:[NSSet setWithArray:newCatalogTitles]]) {
            
            // Delete the old catalogs
            for (CatalogInfoMO *aCatInfo in currentManifest.catalogInfos) {
                [privateContext deleteObject:aCatInfo];
            }
            
            NSArray *catalogs = [originalManifestDict objectForKey:@"catalogs"];
            for (CatalogMO *aCatalog in self.allCatalogs) {
                NSString *catalogTitle = [aCatalog title];
                CatalogInfoMO *newCatalogInfo;
                newCatalogInfo = [NSEntityDescription insertNewObjectForEntityForName:@"CatalogInfo" inManagedObjectContext:privateContext];
                newCatalogInfo.catalog.title = catalogTitle;
                [aCatalog addManifestsObject:currentManifest];
                newCatalogInfo.manifest = currentManifest;
                [aCatalog addCatalogInfosObject:newCatalogInfo];
                
                if (catalogs == nil) {
                    DDLogVerbose(@"%@: catalog %@ --> disabled", currentManifest.title, aCatalog.title);
                    newCatalogInfo.isEnabledForManifestValue = NO;
                    newCatalogInfo.originalIndexValue = 0;
                    newCatalogInfo.indexInManifestValue = 0;
                } else if ([catalogs containsObject:catalogTitle]) {
                    DDLogVerbose(@"%@: catalog %@ --> enabled", currentManifest.title, aCatalog.title);
                    newCatalogInfo.isEnabledForManifestValue = YES;
                    newCatalogInfo.originalIndex = [NSNumber numberWithUnsignedInteger:[catalogs indexOfObject:catalogTitle]];
                    newCatalogInfo.indexInManifest = [NSNumber numberWithUnsignedInteger:[catalogs indexOfObject:catalogTitle]];
                } else {
                    DDLogVerbose(@"%@: catalog %@ --> disabled", currentManifest.title, aCatalog.title);
                    newCatalogInfo.isEnabledForManifestValue = NO;
                    newCatalogInfo.originalIndex = [NSNumber numberWithUnsignedInteger:([catalogs count] + 1)];
                    newCatalogInfo.indexInManifest = [NSNumber numberWithUnsignedInteger:([catalogs count] + 1)];
                }
            }
        }
        
        
        /*
         StringObjects are created during the initial manifest scan.
         Now loop through them and link them to an existing
         PackageMO or ApplicationMO object
         */
        
        for (StringObjectMO *aManagedInstall in currentManifest.managedInstallsFaster) {
            DDLogVerbose(@"%@: linking managed_install object %@", currentManifest.title, aManagedInstall.title);
            id matchingObject = [self matchingAppOrPkgForString:aManagedInstall.title];
            if (!matchingObject) {
                DDLogError(@"%@: Error: Could not link managed_install object: %@", currentManifest.title, aManagedInstall.title);
            } else if ([matchingObject isKindOfClass:[ApplicationMO class]]) {
                aManagedInstall.originalApplication = matchingObject;
            } else if ([matchingObject isKindOfClass:[PackageMO class]]) {
                aManagedInstall.originalPackage = matchingObject;
            }
        }
        for (StringObjectMO *aManagedUninstall in currentManifest.managedUninstallsFaster) {
            DDLogVerbose(@"%@: linking managed_uninstall object %@", currentManifest.title, aManagedUninstall.title);
            id matchingObject = [self matchingAppOrPkgForString:aManagedUninstall.title];
            if (!matchingObject) {
                DDLogError(@"%@: Error: Could not link managed_uninstall object: %@", currentManifest.title, aManagedUninstall.title);
            } else if ([matchingObject isKindOfClass:[ApplicationMO class]]) {
                aManagedUninstall.originalApplication = matchingObject;
            } else if ([matchingObject isKindOfClass:[PackageMO class]]) {
                aManagedUninstall.originalPackage = matchingObject;
            }
        }
        for (StringObjectMO *aManagedUpdate in currentManifest.managedUpdatesFaster) {
            DDLogVerbose(@"%@: linking managed_update object %@", currentManifest.title, aManagedUpdate.title);
            id matchingObject = [self matchingAppOrPkgForString:aManagedUpdate.title];
            if (!matchingObject) {
                DDLogError(@"%@: Error: Could not link managed_update object: %@", currentManifest.title, aManagedUpdate.title);
            } else if ([matchingObject isKindOfClass:[ApplicationMO class]]) {
                aManagedUpdate.originalApplication = matchingObject;
            } else if ([matchingObject isKindOfClass:[PackageMO class]]) {
                aManagedUpdate.originalPackage = matchingObject;
            }
        }
        for (StringObjectMO *anOptionalInstall in currentManifest.optionalInstallsFaster) {
            DDLogVerbose(@"%@: linking optional_install object %@", currentManifest.title, anOptionalInstall.title);
            id matchingObject = [self matchingAppOrPkgForString:anOptionalInstall.title];
            if (!matchingObject) {
                DDLogError(@"%@: Error: Could not link optional_install object: %@", currentManifest.title, anOptionalInstall.title);
            } else if ([matchingObject isKindOfClass:[ApplicationMO class]]) {
                anOptionalInstall.originalApplication = matchingObject;
            } else if ([matchingObject isKindOfClass:[PackageMO class]]) {
                anOptionalInstall.originalPackage = matchingObject;
            }
        }
        
        for (StringObjectMO *aDefaultInstall in currentManifest.defaultInstalls) {
            DDLogVerbose(@"%@: linking default_install object %@", currentManifest.title, aDefaultInstall.title);
            id matchingObject = [self matchingAppOrPkgForString:aDefaultInstall.title];
            if (!matchingObject) {
                DDLogError(@"%@: Error: Could not link default_install object: %@", currentManifest.title, aDefaultInstall.title);
            } else if ([matchingObject isKindOfClass:[ApplicationMO class]]) {
                aDefaultInstall.originalApplication = matchingObject;
            } else if ([matchingObject isKindOfClass:[PackageMO class]]) {
                aDefaultInstall.originalPackage = matchingObject;
            }
        }
        for (StringObjectMO *anOptionalUninstall in currentManifest.optionalUninstalls) {
            DDLogVerbose(@"%@: linking optional_uninstall object %@", currentManifest.title, anOptionalUninstall.title);
            id matchingObject = [self matchingAppOrPkgForString:anOptionalUninstall.title];
            if (!matchingObject) {
                DDLogError(@"%@: Error: Could not link optional_uninstall object: %@", currentManifest.title, anOptionalUninstall.title);
            } else if ([matchingObject isKindOfClass:[ApplicationMO class]]) {
                anOptionalUninstall.originalApplication = matchingObject;
            } else if ([matchingObject isKindOfClass:[PackageMO class]]) {
                anOptionalUninstall.originalPackage = matchingObject;
            }
        }
        for (StringObjectMO *featuredItem in currentManifest.featuredItems) {
            DDLogVerbose(@"%@: linking featured_item object %@", currentManifest.title, featuredItem.title);
            id matchingObject = [self matchingAppOrPkgForString:featuredItem.title];
            if (!matchingObject) {
                DDLogError(@"%@: Error: Could not link featured_item object: %@", currentManifest.title, featuredItem.title);
            } else if ([matchingObject isKindOfClass:[ApplicationMO class]]) {
                featuredItem.originalApplication = matchingObject;
            } else if ([matchingObject isKindOfClass:[PackageMO class]]) {
                featuredItem.originalPackage = matchingObject;
            }
        }
        
        /*
         Link included manifest items
         */
        for (StringObjectMO *stringObject in currentManifest.includedManifestsFaster) {
            DDLogVerbose(@"%@: linking included_manifest object %@", currentManifest.title, stringObject.title);
            
            ManifestMO *originalManifest = [self matchingManifestForString:stringObject.title];
            if (originalManifest) {
                DDLogVerbose(@"%@: linking included_manifest object %@ to original manifest %@", currentManifest.title, stringObject.title, originalManifest.title);
                stringObject.originalManifest = originalManifest;
            } else {
                DDLogError(@"%@: Error: Could not link included_manifest object: %@", currentManifest.title, stringObject.title);
            }
        }
        
        /*
         Link items under conditional items
         */
        for (ConditionalItemMO *conditionalItem in currentManifest.conditionalItems) {
            for (StringObjectMO *managedInstall in conditionalItem.managedInstalls) {
                DDLogVerbose(@"%@: linking conditional managed_install object %@", currentManifest.title, managedInstall.title);
                id matchingObject = [self matchingAppOrPkgForString:managedInstall.title];
                if (!matchingObject) {
                    DDLogError(@"%@: Error: Could not link conditional managed_install object: %@", currentManifest.title, managedInstall.title);
                } else if ([matchingObject isKindOfClass:[ApplicationMO class]]) {
                    managedInstall.originalApplication = matchingObject;
                } else if ([matchingObject isKindOfClass:[PackageMO class]]) {
                    managedInstall.originalPackage = matchingObject;
                }
            }
            for (StringObjectMO *managedUninstall in conditionalItem.managedUninstalls) {
                DDLogVerbose(@"%@: linking conditional managed_uninstall object %@", currentManifest.title, managedUninstall.title);
                id matchingObject = [self matchingAppOrPkgForString:managedUninstall.title];
                if (!matchingObject) {
                    DDLogError(@"%@: Error: Could not link conditional managed_uninstall object: %@", currentManifest.title, managedUninstall.title);
                } else if ([matchingObject isKindOfClass:[ApplicationMO class]]) {
                    managedUninstall.originalApplication = matchingObject;
                } else if ([matchingObject isKindOfClass:[PackageMO class]]) {
                    managedUninstall.originalPackage = matchingObject;
                }
            }
            for (StringObjectMO *managedUpdate in conditionalItem.managedUpdates) {
                DDLogVerbose(@"%@: linking conditional managed_update object %@", currentManifest.title, managedUpdate.title);
                id matchingObject = [self matchingAppOrPkgForString:managedUpdate.title];
                if (!matchingObject) {
                    DDLogError(@"%@: Error: Could not link conditional managed_update object: %@", currentManifest.title, managedUpdate.title);
                } else if ([matchingObject isKindOfClass:[ApplicationMO class]]) {
                    managedUpdate.originalApplication = matchingObject;
                } else if ([matchingObject isKindOfClass:[PackageMO class]]) {
                    managedUpdate.originalPackage = matchingObject;
                }
            }
            for (StringObjectMO *optionalInstall in conditionalItem.optionalInstalls) {
                DDLogVerbose(@"%@: linking conditional optional_install object %@", currentManifest.title, optionalInstall.title);
                id matchingObject = [self matchingAppOrPkgForString:optionalInstall.title];
                if (!matchingObject) {
                    DDLogError(@"%@: Error: Could not link conditional optional_install object: %@", currentManifest.title, optionalInstall.title);
                } else if ([matchingObject isKindOfClass:[ApplicationMO class]]) {
                    optionalInstall.originalApplication = matchingObject;
                } else if ([matchingObject isKindOfClass:[PackageMO class]]) {
                    optionalInstall.originalPackage = matchingObject;
                }
            }
            for (StringObjectMO *defaultInstall in conditionalItem.defaultInstalls) {
                DDLogVerbose(@"%@: linking conditional default_install object %@", currentManifest.title, defaultInstall.title);
                id matchingObject = [self matchingAppOrPkgForString:defaultInstall.title];
                if (!matchingObject) {
                    DDLogError(@"%@: Error: Could not link conditional default_install object: %@", currentManifest.title, defaultInstall.title);
                } else if ([matchingObject isKindOfClass:[ApplicationMO class]]) {
                    defaultInstall.originalApplication = matchingObject;
                } else if ([matchingObject isKindOfClass:[PackageMO class]]) {
                    defaultInstall.originalPackage = matchingObject;
                }
            }
            for (StringObjectMO *optionalUninstall in conditionalItem.optionalUninstalls) {
                DDLogVerbose(@"%@: linking conditional optional_uninstall object %@", currentManifest.title, optionalUninstall.title);
                id matchingObject = [self matchingAppOrPkgForString:optionalUninstall.title];
                if (!matchingObject) {
                    DDLogError(@"%@: Error: Could not link conditional optional_uninstall object: %@", currentManifest.title, optionalUninstall.title);
                } else if ([matchingObject isKindOfClass:[ApplicationMO class]]) {
                    optionalUninstall.originalApplication = matchingObject;
                } else if ([matchingObject isKindOfClass:[PackageMO class]]) {
                    optionalUninstall.originalPackage = matchingObject;
                }
            }
            for (StringObjectMO *featuredItem in conditionalItem.featuredItems) {
                DDLogVerbose(@"%@: linking conditional featured_item object %@", currentManifest.title, featuredItem.title);
                id matchingObject = [self matchingAppOrPkgForString:featuredItem.title];
                if (!matchingObject) {
                    DDLogError(@"%@: Error: Could not link conditional featured_item object: %@", currentManifest.title, featuredItem.title);
                } else if ([matchingObject isKindOfClass:[ApplicationMO class]]) {
                    featuredItem.originalApplication = matchingObject;
                } else if ([matchingObject isKindOfClass:[PackageMO class]]) {
                    featuredItem.originalPackage = matchingObject;
                }
            }
            
            for (StringObjectMO *includedManifest in conditionalItem.includedManifests) {
                DDLogVerbose(@"%@: linking conditional included_manifest object %@", currentManifest.title, includedManifest.title);
                
                ManifestMO *originalManifest = [self matchingManifestForString:includedManifest.title];
                if (originalManifest) {
                    DDLogVerbose(@"%@: linking conditional included_manifest object %@ to original manifest %@", currentManifest.title, includedManifest.title, originalManifest.title);
                    includedManifest.originalManifest = originalManifest;
                } else {
                    DDLogError(@"%@: Error: Could not link conditional included_manifest object: %@", currentManifest.title, includedManifest.title);
                }
            }
        }
         
        
        if (idx % progressGranularity == 0) {
            double percentage = ((double)idx / (double)[self.allManifests count]) * 100.0;
            self.currentJobDescription = [NSString stringWithFormat:@"Processing: (%1.0f%% done)", percentage];
        }
        if (idx % BatchSize == 0) {
            [privateContext save:nil];
        }
    }];

    /*
     Now that every manifest has been linked to its included manifests
     above, walk the inclusion graph looking for circular
     included_manifests references (e.g. A includes B includes A),
     which munki would otherwise recurse into infinitely at run time.
     */
    NSMutableSet<NSManagedObjectID *> *visitedManifests = [NSMutableSet setWithCapacity:[self.allManifests count]];
    for (ManifestMO *manifest in self.allManifests) {
        if ([visitedManifests containsObject:manifest.objectID]) {
            continue;
        }
        NSMutableOrderedSet<ManifestMO *> *inclusionPath = [NSMutableOrderedSet orderedSet];
        [self detectIncludedManifestCyclesStartingAt:manifest path:inclusionPath visited:visitedManifests];
    }

    /*
     Update the number of characters we need to display unique catalog titles
     */
    NSUInteger length = 1;
    while (length < 10) {
        NSMutableArray *currentTitles = [NSMutableArray new];
        for (CatalogMO *catalog in self.allCatalogs) {
            NSString *shortenedTitle = [catalog.title substringToIndex:([catalog.title length] > length) ? length : [catalog.title length]];
            [currentTitles addObject:shortenedTitle];
        }
        
        if ([[currentTitles valueForKeyPath:@"@distinctUnionOfObjects.self"] count] == [currentTitles count]) {
            DDLogDebug(@"Short catalog titles are unique when the length is %lu character...", (unsigned long)length);
            [[MAMunkiRepositoryManager sharedManager] setLengthForUniqueCatalogTitles:length];
            break;
        } else {
            DDLogVerbose(@"Not all short titles are unique");
            DDLogVerbose(@"%@", [currentTitles description]);
        }
        
        length++;
    }
    
    
    self.currentJobDescription = [NSString stringWithFormat:@"Merging changes..."];
    
    /*
     Save both private and parent contexts. We need to use
     performBlock since we're in NSPrivateQueueConcurrencyType
     */
    NSError *error = nil;
    if ([privateContext save:&error]) {
        /*
        [privateContext.parentContext performBlock:^{
            NSError *parentError = nil;
            [privateContext.parentContext save:&parentError];
        }];
         */
    } else {
        DDLogError(@"Private context failed to save: %@", error);
    }
    
    if ([self.delegate respondsToSelector:@selector(relationshipScannerDidFinish:)]) {
        [self.delegate performSelectorOnMainThread:@selector(relationshipScannerDidFinish:)
                                        withObject:@"manifests"
                                     waitUntilDone:YES];
    }
}


- (void)scanPkginfos
{
    MAMunkiAdmin_AppDelegate *appDelegate = (MAMunkiAdmin_AppDelegate *)self.delegate;
    NSManagedObjectContext *privateContext = self.context;
    
    NSEntityDescription *catalogEntityDescr = [NSEntityDescription entityForName:@"Catalog" inManagedObjectContext:privateContext];
    NSEntityDescription *packageEntityDescr = [NSEntityDescription entityForName:@"Package" inManagedObjectContext:privateContext];
    NSEntityDescription *applicationEntityDescr = [NSEntityDescription entityForName:@"Application" inManagedObjectContext:privateContext];
    NSEntityDescription *categoryEntityDescr = [NSEntityDescription entityForName:@"Category" inManagedObjectContext:privateContext];
    NSEntityDescription *developerEntityDescr = [NSEntityDescription entityForName:@"Developer" inManagedObjectContext:privateContext];
    
    
    /*
     Get all packages and all catalogs for later use
     */
    NSFetchRequest *getPackages = [[NSFetchRequest alloc] init];
    [getPackages setEntity:packageEntityDescr];
    //[getPackages setRelationshipKeyPathsForPrefetching:[NSArray arrayWithObjects:@"packageInfos", nil]];
    self.allPackages = [privateContext executeFetchRequest:getPackages error:nil];
    
    NSFetchRequest *getAllCatalogs = [[NSFetchRequest alloc] init];
    [getAllCatalogs setEntity:catalogEntityDescr];
    //[getPackages setRelationshipKeyPathsForPrefetching:[NSArray arrayWithObjects:@"packageInfos", @"catalogInfos", @"packages", nil]];
    self.allCatalogs = [privateContext executeFetchRequest:getAllCatalogs error:nil];
    
    // Pre-populate catalog lookup dictionary for fast lookups
    NSMutableDictionary *catalogsByTitle = [NSMutableDictionary dictionaryWithCapacity:20];
    for (CatalogMO *catalog in self.allCatalogs) {
        if (catalog.title != nil) {
            [catalogsByTitle setObject:catalog forKey:catalog.title];
        }
    }
    
    // Pre-cache IconImageMO objects to eliminate Core Data queries and image processing.
    // Icons may live in subdirectories under the icons folder, so this needs to recurse
    // and key the cache by the path relative to the icons directory (matching munki_icon_name).
    NSURL *iconsDirectoryURL = [appDelegate iconsURL];
    NSDirectoryEnumerator *iconsEnumerator = [[NSFileManager defaultManager] enumeratorAtURL:iconsDirectoryURL
                                                                    includingPropertiesForKeys:@[NSURLIsRegularFileKey]
                                                                                       options:(NSDirectoryEnumerationSkipsHiddenFiles | NSDirectoryEnumerationSkipsPackageDescendants)
                                                                                  errorHandler:^BOOL(NSURL *url, NSError *error) {
        // The icons directory is optional, so a missing directory is expected and not worth a warning.
        if (![error.domain isEqualToString:NSCocoaErrorDomain] || error.code != NSFileReadNoSuchFileError) {
            DDLogWarn(@"Failed to enumerate %@: %@", [url path], [error localizedDescription]);
        }
        return YES;
    }];
    NSMutableDictionary *iconImageCache = [NSMutableDictionary dictionary];
    NSUInteger iconsDirectoryPathLength = [[iconsDirectoryURL path] length];

    for (NSURL *iconURL in iconsEnumerator) {
        NSNumber *isRegularFile = nil;
        [iconURL getResourceValue:&isRegularFile forKey:NSURLIsRegularFileKey error:nil];
        if (![isRegularFile boolValue]) {
            continue;
        }
        UTType *iconFileType = [UTType typeWithFilenameExtension:[iconURL pathExtension]];
        if (![iconFileType conformsToType:UTTypeImage]) {
            continue;
        }
        NSString *iconRelativePath = [[iconURL path] substringFromIndex:(iconsDirectoryPathLength + 1)];
        IconImageMO *cachedIcon = [[MAMunkiRepositoryManager sharedManager] createIconImageFromURL:iconURL managedObjectContext:privateContext];
        if (cachedIcon != nil) {
            [iconImageCache setObject:cachedIcon forKey:iconRelativePath];
        }
    }
    
    // Pre-populate developer lookup dictionary for fast lookups
    NSFetchRequest *getAllDevelopers = [[NSFetchRequest alloc] init];
    [getAllDevelopers setEntity:developerEntityDescr];
    NSArray *allDevelopers = [privateContext executeFetchRequest:getAllDevelopers error:nil];
    NSMutableDictionary *developersByTitle = [NSMutableDictionary dictionaryWithCapacity:50];
    for (DeveloperMO *developer in allDevelopers) {
        if (developer.title != nil) {
            [developersByTitle setObject:developer forKey:developer.title];
        }
    }
    
    // Pre-populate category lookup dictionary for fast lookups
    NSFetchRequest *getAllCategories = [[NSFetchRequest alloc] init];
    [getAllCategories setEntity:categoryEntityDescr];
    NSArray *allCategories = [privateContext executeFetchRequest:getAllCategories error:nil];
    NSMutableDictionary *categoriesByTitle = [NSMutableDictionary dictionaryWithCapacity:30];
    for (CategoryMO *category in allCategories) {
        if (category.title != nil) {
            [categoriesByTitle setObject:category forKey:category.title];
        }
    }
    
    NSFetchRequest *getApplications = [[NSFetchRequest alloc] init];
    [getApplications setEntity:applicationEntityDescr];
    self.allApplications = [privateContext executeFetchRequest:getApplications error:nil];
    
    /*
     Create a default icon for packages without a custom icon
     */
    IconImageMO *defaultIcon = [[MAMunkiRepositoryManager sharedManager] createIconImageFromURL:nil managedObjectContext:privateContext];
    
    DDLogDebug(@"Processing %lu packages...", [self.allPackages count]);
    
    NSUInteger count = [self.allPackages count];
    NSUInteger progressGranularity;
    if (count < 100) {
        progressGranularity = 1; // Update progress for every package
    } else {
        progressGranularity = count / 100; // Update progress after every ~1% of work
    }
    
    [self.allPackages enumerateObjectsWithOptions:0 usingBlock:^(id obj, NSUInteger idx, BOOL *stop) {
        PackageMO *currentPackage = (PackageMO *)obj;
        NSArray *existingCatalogTitles = [currentPackage.catalogInfos valueForKeyPath:@"catalog.title"];
        NSDictionary *originalPkginfo = (NSDictionary *)currentPackage.originalPkginfo;
        NSArray *catalogsFromPkginfo = [originalPkginfo objectForKey:@"catalogs"];
        
        NSURL *parentDirectoryURL = [currentPackage.packageInfoURL URLByDeletingLastPathComponent];
        currentPackage.packageInfoParentDirectoryURL = parentDirectoryURL;
        
        // Loop through the catalog objects we already know about
        DDLogVerbose(@"%@: Looping through catalog objects we already know about...", currentPackage.titleWithVersion);
        for (CatalogMO *aCatalog in self.allCatalogs) {
            if (![existingCatalogTitles containsObject:aCatalog.title]) {
                CatalogInfoMO *newCatalogInfo = [NSEntityDescription insertNewObjectForEntityForName:@"CatalogInfo" inManagedObjectContext:privateContext];
                newCatalogInfo.package = currentPackage;
                newCatalogInfo.catalog.title = aCatalog.title;
                
                [aCatalog addPackagesObject:currentPackage];
                [aCatalog addCatalogInfosObject:newCatalogInfo];
                
                PackageInfoMO *newPackageInfo = [NSEntityDescription insertNewObjectForEntityForName:@"PackageInfo" inManagedObjectContext:privateContext];
                newPackageInfo.catalog = aCatalog;
                newPackageInfo.title = [currentPackage.munki_display_name stringByAppendingFormat:@" %@", currentPackage.munki_version];
                newPackageInfo.package = currentPackage;
                
                if ([[originalPkginfo objectForKey:@"catalogs"] containsObject:aCatalog.title]) {
                    DDLogVerbose(@"%@: Should be enabled for catalog %@", currentPackage.titleWithVersion, aCatalog.title);
                    newCatalogInfo.isEnabledForPackageValue = YES;
                    newCatalogInfo.originalIndex = [NSNumber numberWithUnsignedInteger:[[originalPkginfo objectForKey:@"catalogs"] indexOfObject:aCatalog.title]];
                    newPackageInfo.isEnabledForCatalogValue = YES;
                } else {
                    DDLogVerbose(@"%@: Should be disabled for catalog %@", currentPackage.titleWithVersion, aCatalog.title);
                    newCatalogInfo.isEnabledForPackageValue = NO;
                    newCatalogInfo.originalIndexValue = 10000;
                    newPackageInfo.isEnabledForCatalogValue = NO;
                }
            }
        }
        
        
        // Loop through the "catalogs" key in the original pkginfo
        // and create new catalog objects if necessary
        DDLogVerbose(@"%@: Looping through catalogs key in the original pkginfo...", currentPackage.titleWithVersion);
        [catalogsFromPkginfo enumerateObjectsUsingBlock:^(id catalogObject, NSUInteger catalogIndex, BOOL *stopCatalogEnum) {
            
            // Use dictionary lookup instead of expensive Core Data queries
            CatalogMO *existingCatalog = [catalogsByTitle objectForKey:catalogObject];
            
            // There is an item in catalogs array which does not
            // yet have it's own CatalogMO object.
            // Create it and add dependencies for it
            
            if (existingCatalog == nil) {
                DDLogVerbose(@"%@: Should be enabled for new catalog %@", currentPackage.titleWithVersion, catalogObject);
                CatalogMO *aNewCatalog = [NSEntityDescription insertNewObjectForEntityForName:@"Catalog" inManagedObjectContext:privateContext];
                aNewCatalog.title = catalogObject;
                [aNewCatalog addPackagesObject:currentPackage];
                [catalogsByTitle setObject:aNewCatalog forKey:catalogObject];
                CatalogInfoMO *newCatalogInfo = [NSEntityDescription insertNewObjectForEntityForName:@"CatalogInfo" inManagedObjectContext:privateContext];
                newCatalogInfo.package = currentPackage;
                newCatalogInfo.catalog.title = aNewCatalog.title;
                newCatalogInfo.isEnabledForPackageValue = YES;
                newCatalogInfo.originalIndex = [NSNumber numberWithUnsignedInteger:[catalogsFromPkginfo indexOfObject:catalogObject]];
                [aNewCatalog addCatalogInfosObject:newCatalogInfo];
                
                PackageInfoMO *newPackageInfo = [NSEntityDescription insertNewObjectForEntityForName:@"PackageInfo" inManagedObjectContext:privateContext];
                newPackageInfo.catalog = aNewCatalog;
                newPackageInfo.title = [currentPackage.munki_display_name stringByAppendingFormat:@" %@", currentPackage.munki_version];
                newPackageInfo.package = currentPackage;
                newPackageInfo.isEnabledForCatalogValue = YES;
            }
            
            
            // Found one (or more) existing CatalogMO objects with this name.
            // Use the first one and create dependencies if needed
            
            else {
                CatalogMO *foundCatalog = existingCatalog;
                
                if (![[currentPackage.catalogInfos valueForKeyPath:@"catalog.title"] containsObject:catalogObject]) {
                    DDLogVerbose(@"%@: Should be enabled for existing catalog %@", currentPackage.titleWithVersion, foundCatalog.title);
                    [foundCatalog addPackagesObject:currentPackage];
                    CatalogInfoMO *newCatalogInfo = [NSEntityDescription insertNewObjectForEntityForName:@"CatalogInfo" inManagedObjectContext:privateContext];
                    newCatalogInfo.package = currentPackage;
                    newCatalogInfo.catalog.title = foundCatalog.title;
                    newCatalogInfo.isEnabledForPackageValue = YES;
                    newCatalogInfo.originalIndex = [NSNumber numberWithUnsignedInteger:[catalogsFromPkginfo indexOfObject:catalogObject]];
                    [foundCatalog addCatalogInfosObject:newCatalogInfo];
                    PackageInfoMO *newPackageInfo = [NSEntityDescription insertNewObjectForEntityForName:@"PackageInfo" inManagedObjectContext:privateContext];
                    newPackageInfo.catalog = foundCatalog;
                    newPackageInfo.title = [currentPackage.munki_display_name stringByAppendingFormat:@" %@", currentPackage.munki_version];
                    newPackageInfo.package = currentPackage;
                    newPackageInfo.isEnabledForCatalogValue = YES;
                }
            }
        }];
        
        /*
         Deal with the package icon
         
         First check if the pkginfo has a custom icon defined in "icon_name" key.
         If not, check if there's an icon mathing the "name" key. If both of these fail,
         use a default icon (which is the icon for .pkg file type).
         */
        if ((currentPackage.munki_icon_name != nil) && (![currentPackage.munki_icon_name isEqualToString:@""])) {
            NSString *iconFileName = currentPackage.munki_icon_name;
            if ([[iconFileName pathExtension] isEqualToString:@""]) {
                iconFileName = [iconFileName stringByAppendingPathExtension:@"png"];
            }
            IconImageMO *icon = [iconImageCache objectForKey:iconFileName];
            currentPackage.iconImage = icon ? icon : defaultIcon;
        } else {
            NSString *iconFileName = [currentPackage.munki_name stringByAppendingPathExtension:@"png"];
            IconImageMO *icon = [iconImageCache objectForKey:iconFileName];
            currentPackage.iconImage = icon ? icon : defaultIcon;
        }
        
        /*
         Deal with the package category
         */
        if ([originalPkginfo objectForKey:@"category"] != nil) {
            NSString *categoryTitle = [originalPkginfo objectForKey:@"category"];
            CategoryMO *category = [categoriesByTitle objectForKey:categoryTitle];
            if (category) {
                [category addPackagesObject:currentPackage];
            } else {
                category = [NSEntityDescription insertNewObjectForEntityForName:@"Category" inManagedObjectContext:privateContext];
                category.title = categoryTitle;
                [category addPackagesObject:currentPackage];
                [categoriesByTitle setObject:category forKey:categoryTitle];
            }
        }
        
        /*
         Deal with the package developer
         */
        if ([originalPkginfo objectForKey:@"developer"] != nil) {
            NSString *developerTitle = [originalPkginfo objectForKey:@"developer"];
            DeveloperMO *developer = [developersByTitle objectForKey:developerTitle];
            if (developer) {
                [developer addPackagesObject:currentPackage];
            } else {
                developer = [NSEntityDescription insertNewObjectForEntityForName:@"Developer" inManagedObjectContext:privateContext];
                developer.title = developerTitle;
                [developer addPackagesObject:currentPackage];
                [developersByTitle setObject:developer forKey:developerTitle];
            }
        }
        
        if (idx % progressGranularity == 0) {
            double percentage = ((double)idx / (double)[self.allPackages count]) * 100.0;
            self.currentJobDescription = [NSString stringWithFormat:@"Processing: (%1.0f%% done)", percentage];
        }
        if (idx % BatchSize == 0) {
            [privateContext save:nil];
        }
    }];
    
    /*
     Run through all the "name-grouped" packages and update the
     reference to the latest package.
     */
    [self.allApplications enumerateObjectsWithOptions:0 usingBlock:^(id obj, NSUInteger idx, BOOL *stop) {
        ApplicationMO *currentApplication = (ApplicationMO *)obj;
        [currentApplication updateLatestPackage];
    }];
    
    /*
     Create the source list items for category objects
     */
    [[MACoreDataManager sharedManager] configureSourceListCategoriesSection:privateContext];
    
    /*
     Create the source list items for developer objects
     */
    [[MACoreDataManager sharedManager] configureSourceListDevelopersSection:privateContext];
    
    
    self.currentJobDescription = [NSString stringWithFormat:@"Merging changes..."];
    
    /*
     Save both private and parent contexts. We need to use
     performBlock since we're in NSPrivateQueueConcurrencyType
     */
    NSError *error = nil;
    if ([privateContext save:&error]) {
        /*
        [privateContext.parentContext performBlock:^{
            NSError *parentError = nil;
            [privateContext.parentContext save:&parentError];
        }];
         */
    } else {
        DDLogError(@"Private context failed to save: %@", error);
    }
    
    if ([self.delegate respondsToSelector:@selector(relationshipScannerDidFinish:)]) {
        [self.delegate performSelectorOnMainThread:@selector(relationshipScannerDidFinish:)
                                        withObject:@"pkgs"
                                     waitUntilDone:YES];
    }
}


- (void)main {
    NSDate *relationshipScanStartTime = [NSDate date];
    
    self.context = [[NSManagedObjectContext alloc] initWithConcurrencyType:NSPrivateQueueConcurrencyType];
    self.context.parentContext = [(MAMunkiAdmin_AppDelegate *)self.delegate managedObjectContext];
    self.context.undoManager = nil;
    [self.context performBlockAndWait:^{
        @try {
            @autoreleasepool {
                switch (self.operationMode) {
                    case 0:
                        [self scanPkginfos];
                        break;
                    case 1:
                        [self scanManifests];
                        break;
                    default:
                        break;
                }
            }
        }
        @catch(NSException *exception) {
            // Do not rethrow exceptions.
            NSString *scanType = (self.operationMode == 0) ? @"package" : @"manifest";
            DDLogError(@"Caught exception while running %@ relationship scan: %@ - %@", scanType, exception.name, exception.reason);
            DDLogDebug(@"%@", [exception.callStackSymbols componentsJoinedByString:@"\n"]);
        }
    }];
    
    NSTimeInterval relationshipScanTime = [[NSDate date] timeIntervalSinceDate:relationshipScanStartTime];
    NSString *scanType = (self.operationMode == 0) ? @"package" : @"manifest";
    DDLogDebug(@"Relationship scanning (%@) completed in %.2f ms", scanType, relationshipScanTime * 1000.0);
}

@end
