//
//  PkginfoScanner.m
//  MunkiAdmin
//
//  Created by Hannes Juutilainen on 5.10.2010.
//

#import "MAPkginfoScanner.h"
#import "MAMunkiAdmin_AppDelegate.h"
#import "DataModelHeaders.h"
#import "MAMunkiRepositoryManager.h"
#import "MACoreDataManager.h"
#import "CocoaLumberjack.h"
#import "NSDictionary+MAPlistValidation.h"

DDLogLevel ddLogLevel;

@interface MAPkginfoScanner ()
@property (nonatomic, strong) NSManagedObjectContext *context;
@end

@implementation MAPkginfoScanner

- (NSUserDefaults *)defaults
{
	return [NSUserDefaults standardUserDefaults];
}

+ (id)scannerWithURL:(NSURL *)url
{
	return [[self alloc] initWithURL:url];
}

+ (id)scannerWithDictionary:(NSDictionary *)dict
{
	return [[self alloc] initWithDictionary:dict];
}


- (id)initWithDictionary:(NSDictionary *)dict
{
	if ((self = [super init])) {
        _context = [[NSManagedObjectContext alloc] initWithConcurrencyType:NSPrivateQueueConcurrencyType];
        _context.parentContext = [(MAMunkiAdmin_AppDelegate *)[NSApp delegate] managedObjectContext];
        _context.undoManager = nil;
		_sourceDict = dict;
		_fileName = [_sourceDict valueForKey:@"name"];
		_currentJobDescription = @"Initializing pkginfo scan operation";
        DDLogVerbose(@"Initializing read operation with pkginfo dictionary: %@", [dict description]);
	}
	return self;
}

- (id)initWithURL:(NSURL *)src
{
	if ((self = [super init])) {
        _context = [[NSManagedObjectContext alloc] initWithConcurrencyType:NSPrivateQueueConcurrencyType];
        _context.parentContext = [(MAMunkiAdmin_AppDelegate *)[NSApp delegate] managedObjectContext];
        _context.undoManager = nil;
		_sourceURL = src;
		_fileName = [_sourceURL lastPathComponent];
		_currentJobDescription = @"Initializing pkginfo scan operation";
        DDLogVerbose(@"Initializing read operation for pkginfo %@", [src path]);
	}
	return self;
}


- (void)scan
{
	@try {
		@autoreleasepool {
            
			MAMunkiRepositoryManager *repoManager = [MAMunkiRepositoryManager sharedManager];
            MACoreDataManager *coreDataManager = [MACoreDataManager sharedManager];
            
            MAMunkiAdmin_AppDelegate *appDelegate = (MAMunkiAdmin_AppDelegate *)self.delegate;
            NSManagedObjectContext *privateContext = self.context;
            
			NSEntityDescription *catalogEntityDescr = [NSEntityDescription entityForName:@"Catalog" inManagedObjectContext:privateContext];
			NSEntityDescription *packageEntityDescr = [NSEntityDescription entityForName:@"Package" inManagedObjectContext:privateContext];
			NSEntityDescription *applicationEntityDescr = [NSEntityDescription entityForName:@"Application" inManagedObjectContext:privateContext];
			
			
			if (self.sourceURL != nil) {
                self.currentJobDescription = [NSString stringWithFormat:@"Reading file %@", self.fileName];
                DDLogVerbose(@"%@: Reading file from disk", self.fileName);
                NSError *readError = nil;
                self.sourceDict = [NSDictionary dictionaryWithContentsOfURL:self.sourceURL error:&readError];
                if ((self.sourceDict == nil) && (readError != nil)) {
                    DDLogError(@"%@: Failed to read pkginfo: %@", self.fileName, [readError localizedDescription]);
                }
			}
			
			if (self.sourceDict != nil) {
				
				PackageMO *aNewPackage = [[PackageMO alloc] initWithEntity:packageEntityDescr insertIntoManagedObjectContext:privateContext];
                
				aNewPackage.originalPkginfo = self.sourceDict;
				
                /*
                 Get the basic package properties
                 
                 This loops over the "pkginfoBasicKeys" array from NSUserDefaults and will
                 take care of most of the standard pkginfo keys and values
                 */
				self.currentJobDescription = [NSString stringWithFormat:@"Reading basic info for %@", self.fileName];
				DDLogVerbose(@"%@: Found %lu keys", self.fileName, [self.sourceDict count]);
				[repoManager.pkginfoBasicKeyMappings enumerateKeysAndObjectsUsingBlock:^(id key, id obj, BOOL *stop) {
					id value = [self.sourceDict objectForKey:obj];
					if (value != nil) {
                        DDLogVerbose(@"%@: %@: %@", self.fileName, obj, value);
						[aNewPackage setValue:value forKey:key];
					} else {
						//if ([self.defaults boolForKey:@"debugLogAllProperties"]) DDLogVerbose(@"%@ --> %@: nil (skipped)", self.fileName, key);
                        //DDLogVerbose(@"%@ --> %@: nil (skipped)", self.fileName, key);
                    }
				}];

                /*
                 A pkginfo without a name or version is broken and munki
                 will not be able to use it. Flag it so it gets noticed.
                 */
                if (aNewPackage.munki_name == nil) {
                    DDLogError(@"%@: Missing required 'name' key", self.fileName);
                }
                if (aNewPackage.munki_version == nil) {
                    DDLogError(@"%@: Missing required 'version' key", self.fileName);
                }

                /*
                 Additional steps for deprecated forced_install
                 */
                if ((aNewPackage.munki_forced_install != nil) && (aNewPackage.munki_unattended_install != nil)) {
                    // pkginfo has both forced_install and unattended_install defined
                    if (aNewPackage.munki_forced_installValue != aNewPackage.munki_unattended_installValue) {
                        DDLogVerbose(@"%@ has both forced_install and unattended_install defined with differing values. Favoring unattended_install", self.fileName);
                        aNewPackage.munki_forced_install = aNewPackage.munki_unattended_install;
                    }
                }
                else if ((aNewPackage.munki_forced_install != nil) && (aNewPackage.munki_unattended_install == nil)) {
                    // pkginfo has only forced_install defined
                    DDLogVerbose(@"%@ has only forced_install defined. Migrating to unattended_install", self.fileName);
                    aNewPackage.munki_unattended_install = aNewPackage.munki_forced_install;
                }
                
                /*
                 Additional steps for deprecated forced_uninstall
                 */
                if ((aNewPackage.munki_forced_uninstall != nil) && (aNewPackage.munki_unattended_uninstall != nil)) {
                    // pkginfo has both values defined
                    if (aNewPackage.munki_forced_uninstallValue != aNewPackage.munki_unattended_uninstallValue) {
                        DDLogVerbose(@"%@ has both forced_uninstall and unattended_uninstall defined with differing values. Favoring unattended_uninstall", self.fileName);
                        aNewPackage.munki_forced_uninstall = aNewPackage.munki_unattended_uninstall;
                    }
                }
                else if ((aNewPackage.munki_forced_uninstall != nil) && (aNewPackage.munki_unattended_uninstall == nil)) {
                    // pkginfo has only forced_uninstall defined
                    DDLogVerbose(@"%@ has only forced_uninstall defined. Migrating to unattended_uninstall", self.fileName);
                    aNewPackage.munki_unattended_uninstall = aNewPackage.munki_forced_uninstall;
                }
                
                
                // Check if we have installer_item_location and expand it to absolute URL
                if (aNewPackage.munki_installer_item_location != nil) {
                    aNewPackage.packageURL = [[appDelegate pkgsURL] URLByAppendingPathComponent:aNewPackage.munki_installer_item_location];
                }
                
                // Check if we have uninstaller_item_location and expand it to absolute URL
                if (aNewPackage.munki_uninstaller_item_location != nil) {
                    aNewPackage.uninstallerItemURL = [[appDelegate pkgsURL] URLByAppendingPathComponent:aNewPackage.munki_uninstaller_item_location];
                }
                
                /*
                 Get the "_metadata" key
                 */
                DDLogVerbose(@"%@: Reading _metadata...", self.fileName);
                NSDictionary *munki_metadata = [self.sourceDict ma_validatedDictionaryForKey:@"_metadata" context:self.fileName];
                __block NSDate *pkginfoDateCreatedFromMetadata = nil;
                [munki_metadata enumerateKeysAndObjectsWithOptions:0 usingBlock:^(id key, id obj, BOOL *stop) {
                    DDLogVerbose(@"%@: _metadata --> %@: %@", self.fileName, key, obj);
                    if (([key isEqualToString:@"creation_date"]) && ([obj isKindOfClass:[NSDate class]])) {
                        pkginfoDateCreatedFromMetadata = obj;
                    }
                }];
                
                /*
                 This pkginfo is a file on disk
                 */
				if (self.sourceURL != nil) {
                    DDLogVerbose(@"%@: Reading file modification and creation dates...", self.fileName);
                    
					aNewPackage.packageInfoURL = self.sourceURL;
                    
                    /*
                     If this package has a creation_date in its _metadata, use it
                     instead of the actual file creation date.
                     */
                    if (pkginfoDateCreatedFromMetadata != nil) {
                        aNewPackage.packageInfoDateCreated = pkginfoDateCreatedFromMetadata;
                    } else {
                        NSDate *pkginfoDateCreated;
                        [aNewPackage.packageInfoURL getResourceValue:&pkginfoDateCreated forKey:NSURLCreationDateKey error:nil];
                        aNewPackage.packageInfoDateCreated = pkginfoDateCreated;
                    }
                    
                    NSDate *pkginfoDateLastOpened;
                    [aNewPackage.packageInfoURL getResourceValue:&pkginfoDateLastOpened forKey:NSURLContentAccessDateKey error:nil];
                    aNewPackage.packageInfoDateLastOpened = pkginfoDateLastOpened;
                    
                    NSDate *pkginfoDateModified;
                    [aNewPackage.packageInfoURL getResourceValue:&pkginfoDateModified forKey:NSURLContentModificationDateKey error:nil];
                    aNewPackage.packageInfoDateModified = pkginfoDateModified;
                    
				}
                /*
                 This pkginfo does not exist on disk (yet).
                 */
                else {
                    NSString *newBaseName = [aNewPackage.munki_name stringByReplacingOccurrencesOfString:@" " withString:@"-"];
                    NSString *newNameAndVersion = [NSString stringWithFormat:@"%@-%@", newBaseName, aNewPackage.munki_version];
                    NSURL *newPkginfoURL = [[appDelegate pkgsInfoURL] URLByAppendingPathComponent:newNameAndVersion];
					newPkginfoURL = [newPkginfoURL URLByAppendingPathExtension:@"plist"];
					aNewPackage.packageInfoURL = newPkginfoURL;
                    
                    /*
                     If this package has a creation_date in its _metadata, use it
                     instead of the actual file creation date.
                     */
                    if (pkginfoDateCreatedFromMetadata != nil) {
                        aNewPackage.packageInfoDateCreated = pkginfoDateCreatedFromMetadata;
                    } else {
                        aNewPackage.packageInfoDateCreated = [NSDate date];
                    }
                    aNewPackage.packageInfoDateModified = [NSDate date];
                    aNewPackage.packageInfoDateLastOpened = [NSDate date];
				}
                
                /*
                 Get the installer item properties if this pkginfo has one.
                 */
                if (aNewPackage.packageURL != nil) {
                    NSFileManager *fm = [NSFileManager defaultManager];
                    if ([fm fileExistsAtPath:[aNewPackage.packageURL relativePath]]) {
                        NSDate *packageDateCreated;
                        [aNewPackage.packageURL getResourceValue:&packageDateCreated forKey:NSURLCreationDateKey error:nil];
                        aNewPackage.packageDateCreated = packageDateCreated;
                        
                        NSDate *packageDateLastOpened;
                        [aNewPackage.packageURL getResourceValue:&packageDateLastOpened forKey:NSURLContentAccessDateKey error:nil];
                        aNewPackage.packageDateLastOpened = packageDateLastOpened;
                        
                        NSDate *packageDateModified;
                        [aNewPackage.packageURL getResourceValue:&packageDateModified forKey:NSURLContentModificationDateKey error:nil];
                        aNewPackage.packageDateModified = packageDateModified;
                    }
                }
				
                /*
                 Get the "receipts" items
                 */
				NSArray *itemReceipts = [self.sourceDict ma_validatedArrayForKey:@"receipts" context:self.fileName];
                if ([itemReceipts count] > 0) {
                    DDLogVerbose(@"%@: Found %lu receipt items", self.fileName, (unsigned long)[itemReceipts count]);
                }
				[itemReceipts enumerateObjectsWithOptions:0 usingBlock:^(id aReceipt, NSUInteger idx, BOOL *stop) {
					ReceiptMO *aNewReceipt = [NSEntityDescription insertNewObjectForEntityForName:@"Receipt" inManagedObjectContext:privateContext];
					aNewReceipt.package = aNewPackage;
                    aNewReceipt.originalIndex = [NSNumber numberWithUnsignedInteger:idx];
					[repoManager.receiptKeyMappings enumerateKeysAndObjectsUsingBlock:^(id receiptKey, id receiptObject, BOOL *stopMappingsEnum) {
						id value = [aReceipt objectForKey:receiptObject];
						if (value != nil) {
							DDLogVerbose(@"%@: receipt %lu --> %@: %@", self.fileName, (unsigned long)idx, receiptObject, value);
							[aNewReceipt setValue:value forKey:receiptKey];
						} else {
							//DDLogVerbose(@"%@: receipt %lu --> %@: nil (skipped)", self.fileName, (unsigned long)idx, receiptKey);
						}
					}];
                    //DDLogVerbose(@"%@: receipt %lu --> %@", self.fileName, (unsigned long)idx, aReceipt);
				}];
				
				/*
                 Get the "installs" items
                 */
				NSArray *installItems = [self.sourceDict ma_validatedArrayForKey:@"installs" context:self.fileName];
                if ([installItems count] > 0) {
                    DDLogVerbose(@"%@: Found %lu installs items", self.fileName, (unsigned long)[installItems count]);
                }
				[installItems enumerateObjectsWithOptions:0 usingBlock:^(id anInstall, NSUInteger idx, BOOL *stop) {
                    InstallsItemMO *aNewInstallsItem = [coreDataManager createInstallsItemFromDictionary:anInstall inManagedObjectContext:privateContext];
                    [aNewInstallsItem addPackagesObject:aNewPackage];
                    aNewInstallsItem.originalIndex = [NSNumber numberWithUnsignedInteger:idx];
                    [repoManager.installsKeyMappings enumerateKeysAndObjectsUsingBlock:^(id key, id obj, BOOL *stopMappingsEnum) {
                        id value = [anInstall objectForKey:obj];
                        if (value != nil) {
                            DDLogVerbose(@"%@: installs item %lu --> %@: %@", self.fileName, (unsigned long)idx, key, obj);
                        } else {
                            //DDLogVerbose(@"%@: items_to_copy item %lu --> %@: nil (skipped)", self.fileName, (unsigned long)idx, itemsToCopyKey);
                        }
                    }];
                    //DDLogVerbose(@"%@: installs %lu --> %@", self.fileName, (unsigned long)idx, anInstall);
				}];
				
				/*
                 Get the "items_to_copy" items
                 */
				NSArray *itemsToCopy = [self.sourceDict ma_validatedArrayForKey:@"items_to_copy" context:self.fileName];
                if ([itemsToCopy count] > 0) {
                    DDLogVerbose(@"%@: Found %lu items_to_copy items", self.fileName, (unsigned long)[itemsToCopy count]);
                }
				[itemsToCopy enumerateObjectsWithOptions:0 usingBlock:^(id anItemToCopy, NSUInteger idx, BOOL *stop) {
					ItemToCopyMO *aNewItemToCopy = [NSEntityDescription insertNewObjectForEntityForName:@"ItemToCopy" inManagedObjectContext:privateContext];
					aNewItemToCopy.package = aNewPackage;
                    aNewItemToCopy.originalIndex = [NSNumber numberWithUnsignedInteger:idx];
					[repoManager.itemsToCopyKeyMappings enumerateKeysAndObjectsUsingBlock:^(id itemsToCopyKey, id itemsToCopyObject, BOOL *stopItemsToCopyMappingsEnum) {
						id value = [anItemToCopy objectForKey:itemsToCopyObject];
						if (value != nil) {
							DDLogVerbose(@"%@: items_to_copy item %lu --> %@: %@", self.fileName, (unsigned long)idx, itemsToCopyObject, value);
							[aNewItemToCopy setValue:value forKey:itemsToCopyKey];
						} else {
							//DDLogVerbose(@"%@: items_to_copy item %lu --> %@: nil (skipped)", self.fileName, (unsigned long)idx, itemsToCopyKey);
						}
					}];
					if ([self.defaults boolForKey:@"items_to_copyUseDefaults"] && self.canModify) {
						aNewItemToCopy.munki_user = [self.defaults stringForKey:@"items_to_copyOwner"];
						aNewItemToCopy.munki_group = [self.defaults stringForKey:@"items_to_copyGroup"];
						aNewItemToCopy.munki_mode = [self.defaults stringForKey:@"items_to_copyMode"];
					}
				}];
                
                /*
                 Get the "installer_choices_xml" items
                 */
				NSArray *installerChoices = [self.sourceDict ma_validatedArrayForKey:@"installer_choices_xml" context:self.fileName];
                if ([installerChoices count] > 0) {
                    DDLogVerbose(@"%@: Found %lu installer_choices_xml items", self.fileName, (unsigned long)[installerChoices count]);
                }
				[installerChoices enumerateObjectsWithOptions:0 usingBlock:^(id aChoice, NSUInteger idx, BOOL *stop) {
					InstallerChoicesItemMO *aNewInstallerChoice = [NSEntityDescription insertNewObjectForEntityForName:@"InstallerChoicesItem" inManagedObjectContext:privateContext];
					aNewInstallerChoice.package = aNewPackage;
                    aNewInstallerChoice.originalIndex = [NSNumber numberWithUnsignedInteger:idx];
					[repoManager.installerChoicesKeyMappings enumerateKeysAndObjectsUsingBlock:^(id choiceKey, id choiceObject, BOOL *stopChoiceMappingEnum) {
						id value = [aChoice objectForKey:choiceObject];
						if (value != nil) {
							DDLogVerbose(@"%@: installer_choices_xml item %lu --> %@: %@", self.fileName, (unsigned long)idx, choiceObject, value);
							[aNewInstallerChoice setValue:value forKey:choiceKey];
						} else {
							//DDLogVerbose(@"%@: installer_choices_xml item %lu --> %@: nil (skipped)", self.fileName, (unsigned long)idx, choiceKey);
						}
					}];
				}];
				
				
				/*
                 Get the "catalogs" items
                 */
				NSArray *catalogs = [self.sourceDict ma_validatedArrayForKey:@"catalogs" context:self.fileName];
                if ([catalogs count] > 0) {
                    DDLogVerbose(@"%@: Found %lu catalog items", self.fileName, (unsigned long)[catalogs count]);
                }
				[catalogs enumerateObjectsUsingBlock:^(id obj, NSUInteger idx, BOOL *stop) {
                    DDLogVerbose(@"%@: catalogs item %lu --> %@", self.fileName, (unsigned long)idx, obj);
					NSFetchRequest *fetchForCatalogs = [[NSFetchRequest alloc] init];
					[fetchForCatalogs setEntity:catalogEntityDescr];
					NSPredicate *catalogTitlePredicate = [NSPredicate predicateWithFormat:@"title == %@", obj];
					[fetchForCatalogs setPredicate:catalogTitlePredicate];
					NSUInteger numFoundCatalogs = [privateContext countForFetchRequest:fetchForCatalogs error:nil];
					if (numFoundCatalogs == 0) {
						CatalogMO *aNewCatalog = [NSEntityDescription insertNewObjectForEntityForName:@"Catalog" inManagedObjectContext:privateContext];
						aNewCatalog.title = obj;
					}
				}];
				
				/*
                 Get the "requires" items
                 */
				NSArray *requires = [self.sourceDict ma_validatedArrayForKey:@"requires" context:self.fileName];
                if ([requires count] > 0) {
                    DDLogVerbose(@"%@: Found %lu requires items", self.fileName, (unsigned long)[requires count]);
                }
				[requires enumerateObjectsWithOptions:0 usingBlock:^(id obj, NSUInteger idx, BOOL *stop) {
					DDLogVerbose(@"%@: requires item %lu --> %@", self.fileName, (unsigned long)idx, obj);
					StringObjectMO *newRequiredPkgInfo = [NSEntityDescription insertNewObjectForEntityForName:@"StringObject" inManagedObjectContext:privateContext];
					newRequiredPkgInfo.title = obj;
					newRequiredPkgInfo.typeString = @"requires";
					newRequiredPkgInfo.originalIndex = [NSNumber numberWithUnsignedInteger:idx];
					[aNewPackage addRequirementsObject:newRequiredPkgInfo];
				}];
				
                /*
                 Get the "update_for" items
                 */
				NSArray *update_for = [self.sourceDict ma_validatedArrayForKey:@"update_for" context:self.fileName];
                if ([update_for count] > 0) {
                    DDLogVerbose(@"%@: Found %lu update_for items", self.fileName, (unsigned long)[update_for count]);
                }
				[update_for enumerateObjectsWithOptions:0 usingBlock:^(id obj, NSUInteger idx, BOOL *stop) {
					DDLogVerbose(@"%@: update_for item %lu --> %@", self.fileName, (unsigned long)idx, obj);
					StringObjectMO *newRequiredPkgInfo = [NSEntityDescription insertNewObjectForEntityForName:@"StringObject" inManagedObjectContext:privateContext];
					newRequiredPkgInfo.title = obj;
					newRequiredPkgInfo.typeString = @"updateFor";
					newRequiredPkgInfo.originalIndex = [NSNumber numberWithUnsignedInteger:idx];
					[aNewPackage addUpdateForObject:newRequiredPkgInfo];
				}];
                
                /*
                 Get the "blocking_applications" items
                 */
				NSArray *blocking_applications = [self.sourceDict ma_validatedArrayForKey:@"blocking_applications" context:self.fileName];
                if ([blocking_applications count] > 0) {
                    DDLogVerbose(@"%@: Found %lu blocking_applications", self.fileName, (unsigned long)[blocking_applications count]);
                }
                if (!blocking_applications) {
                    aNewPackage.hasEmptyBlockingApplicationsValue = NO;
                } else if ([blocking_applications count] == 0) {
                    aNewPackage.hasEmptyBlockingApplicationsValue = YES;
                } else {
                    aNewPackage.hasEmptyBlockingApplicationsValue = NO;
                }
				[blocking_applications enumerateObjectsWithOptions:0 usingBlock:^(id obj, NSUInteger idx, BOOL *stop) {
					DDLogVerbose(@"%@: blocking_applications item %lu --> %@", self.fileName, (unsigned long)idx, obj);
					StringObjectMO *newBlockingApplication = [NSEntityDescription insertNewObjectForEntityForName:@"StringObject" inManagedObjectContext:privateContext];
					newBlockingApplication.title = obj;
					newBlockingApplication.typeString = @"blockingApplication";
					newBlockingApplication.originalIndex = [NSNumber numberWithUnsignedInteger:idx];
					[aNewPackage addBlockingApplicationsObject:newBlockingApplication];
				}];
                
                /*
                 Get the "blocking_applications_with_launch_args" items (Munki 7.4).
                 Each key is a blocking application and each value its launch
                 arguments. Munki combines these with blocking_applications, so
                 they are stored as blocking applications with arguments. An
                 application in both keys becomes one item, as in Munki, where
                 the arguments from the dictionary win. An explicitly empty
                 dictionary is remembered so it can be written back: it stops
                 Munki from inferring blocking applications from installs.
                 */
                NSDictionary *launchArgsApps = [self.sourceDict ma_validatedDictionaryForKey:@"blocking_applications_with_launch_args" context:self.fileName];
                aNewPackage.hasEmptyBlockingApplicationsWithLaunchArgsValue = (launchArgsApps != nil && [launchArgsApps count] == 0);
                NSUInteger launchArgsAppIndex = [blocking_applications count];
                NSArray *sortedLaunchArgsAppNames = [[launchArgsApps allKeys] filteredArrayUsingPredicate:[NSPredicate predicateWithFormat:@"self isKindOfClass: %@", [NSString class]]];
                sortedLaunchArgsAppNames = [sortedLaunchArgsAppNames sortedArrayUsingSelector:@selector(localizedStandardCompare:)];
                for (NSString *appName in sortedLaunchArgsAppNames) {
                    id appArguments = launchArgsApps[appName];
                    if (![appArguments isKindOfClass:[NSArray class]]) {
                        DDLogError(@"%@: Skipping blocking_applications_with_launch_args entry %@, its value is not an array", self.fileName, appName);
                        continue;
                    }
                    DDLogVerbose(@"%@: blocking_applications_with_launch_args item %@ --> %@", self.fileName, appName, appArguments);
                    StringObjectMO *blockingApplication = nil;
                    for (StringObjectMO *existingApplication in aNewPackage.blockingApplications) {
                        if ([existingApplication.title isEqualToString:appName]) {
                            blockingApplication = existingApplication;
                            break;
                        }
                    }
                    if (!blockingApplication) {
                        blockingApplication = [NSEntityDescription insertNewObjectForEntityForName:@"StringObject" inManagedObjectContext:privateContext];
                        blockingApplication.title = appName;
                        blockingApplication.typeString = @"blockingApplication";
                        blockingApplication.originalIndex = @(launchArgsAppIndex++);
                        [aNewPackage addBlockingApplicationsObject:blockingApplication];
                    }
                    blockingApplication.inLaunchArgsDictionaryValue = YES;
                    [(NSArray *)appArguments enumerateObjectsUsingBlock:^(id argument, NSUInteger argumentIndex, BOOL *argumentsStop) {
                        if (![argument isKindOfClass:[NSString class]]) {
                            DDLogError(@"%@: Skipping non-string launch argument for %@", self.fileName, appName);
                            return;
                        }
                        LaunchArgumentMO *newArgument = [NSEntityDescription insertNewObjectForEntityForName:@"LaunchArgument" inManagedObjectContext:privateContext];
                        newArgument.munki_argument = argument;
                        newArgument.originalIndex = @(argumentIndex);
                        newArgument.blockingApplication = blockingApplication;
                    }];
                }
                
                /*
                 Get the "supported_architectures" items
                 */
				NSArray *supported_architectures = [self.sourceDict ma_validatedArrayForKey:@"supported_architectures" context:self.fileName];
                if ([supported_architectures count] > 0) {
                    DDLogVerbose(@"%@: Found %lu supported_architectures items", self.fileName, (unsigned long)[supported_architectures count]);
                }
				[supported_architectures enumerateObjectsWithOptions:0 usingBlock:^(id obj, NSUInteger idx, BOOL *stop) {
					DDLogVerbose(@"%@: supported_architectures item %lu --> %@", self.fileName, (unsigned long)idx, obj);
					StringObjectMO *newSupportedArchitecture = [NSEntityDescription insertNewObjectForEntityForName:@"StringObject" inManagedObjectContext:privateContext];
					newSupportedArchitecture.title = obj;
					newSupportedArchitecture.typeString = @"supportedArchitecture";
					newSupportedArchitecture.originalIndex = [NSNumber numberWithUnsignedInteger:idx];
					[aNewPackage addSupportedArchitecturesObject:newSupportedArchitecture];
				}];
				
                /*
                 Get the "installer_environment" items
                 */
				NSDictionary *installer_environment = [self.sourceDict ma_validatedDictionaryForKey:@"installer_environment" context:self.fileName];
                if ([installer_environment count] > 0) {
                    DDLogVerbose(@"%@: Found %lu installer_environment items", self.fileName, (unsigned long)[installer_environment count]);
                }
                [installer_environment enumerateKeysAndObjectsWithOptions:0 usingBlock:^(id key, id obj, BOOL *stop) {
                    DDLogVerbose(@"%@: installer_environment --> %@: %@", self.fileName, key, obj);
                    InstallerEnvironmentVariableMO *newInstallerEnvironmentVariable = [NSEntityDescription insertNewObjectForEntityForName:@"InstallerEnvironmentVariable" inManagedObjectContext:privateContext];
					newInstallerEnvironmentVariable.munki_installer_environment_key = key;
                    newInstallerEnvironmentVariable.munki_installer_environment_value = obj;
					[aNewPackage addInstallerEnvironmentVariablesObject:newInstallerEnvironmentVariable];
                }];
                
                /*
                 Get the "preinstall_alert" item
                 */
                NSDictionary *preinstallAlert = [self.sourceDict ma_validatedDictionaryForKey:@"preinstall_alert" context:self.fileName];
                if (preinstallAlert) {
                    DDLogVerbose(@"%@: Found preinstall_alert", self.fileName);
                    aNewPackage.munki_preinstall_alert_enabledValue = YES;
                    
                    NSString *alertTitle = [preinstallAlert objectForKey:@"alert_title"];
                    if (alertTitle) {
                        DDLogVerbose(@"%@: preinstall_alert alert_title: %@", self.fileName, alertTitle);
                        aNewPackage.munki_preinstall_alert_alert_title = alertTitle;
                    }
                    NSString *alertDetail = [preinstallAlert objectForKey:@"alert_detail"];
                    if (alertDetail) {
                        DDLogVerbose(@"%@: preinstall_alert alert_detail: %@", self.fileName, alertDetail);
                        aNewPackage.munki_preinstall_alert_alert_detail = alertDetail;
                    }
                    NSString *okLabel = [preinstallAlert objectForKey:@"ok_label"];
                    if (okLabel) {
                        DDLogVerbose(@"%@: preinstall_alert ok_label: %@", self.fileName, okLabel);
                        aNewPackage.munki_preinstall_alert_ok_label = okLabel;
                    }
                    NSString *cancelLabel = [preinstallAlert objectForKey:@"cancel_label"];
                    if (cancelLabel) {
                        DDLogVerbose(@"%@: preinstall_alert cancel_label: %@", self.fileName, cancelLabel);
                        aNewPackage.munki_preinstall_alert_cancel_label = cancelLabel;
                    }
                }
                
                /*
                 Get the "custom_action_labels" item (Munki 7.4)
                 */
                NSDictionary *customActionLabels = [self.sourceDict ma_validatedDictionaryForKey:@"custom_action_labels" context:self.fileName];
                if (customActionLabels) {
                    DDLogVerbose(@"%@: Found custom_action_labels", self.fileName);
                    id installLabel = customActionLabels[@"install"];
                    if ([installLabel isKindOfClass:[NSString class]]) {
                        aNewPackage.munki_custom_action_labels_install = installLabel;
                    }
                    id installingLabel = customActionLabels[@"installing"];
                    if ([installingLabel isKindOfClass:[NSString class]]) {
                        aNewPackage.munki_custom_action_labels_installing = installingLabel;
                    }
                    id installedLabel = customActionLabels[@"installed"];
                    if ([installedLabel isKindOfClass:[NSString class]]) {
                        aNewPackage.munki_custom_action_labels_installed = installedLabel;
                    }
                    id removeLabel = customActionLabels[@"remove"];
                    if ([removeLabel isKindOfClass:[NSString class]]) {
                        aNewPackage.munki_custom_action_labels_remove = removeLabel;
                    }
                    id removingLabel = customActionLabels[@"removing"];
                    if ([removingLabel isKindOfClass:[NSString class]]) {
                        aNewPackage.munki_custom_action_labels_removing = removingLabel;
                    }
                    id updateLabel = customActionLabels[@"update"];
                    if ([updateLabel isKindOfClass:[NSString class]]) {
                        aNewPackage.munki_custom_action_labels_update = updateLabel;
                    }
                }
                
                /*
                 Get the "preuninstall_alert" item
                 */
                NSDictionary *preuninstallAlert = [self.sourceDict ma_validatedDictionaryForKey:@"preuninstall_alert" context:self.fileName];
                if (preuninstallAlert) {
                    DDLogVerbose(@"%@: Found preuninstall_alert", self.fileName);
                    aNewPackage.munki_preuninstall_alert_enabledValue = YES;
                    
                    NSString *alertTitle = [preuninstallAlert objectForKey:@"alert_title"];
                    if (alertTitle) {
                        DDLogVerbose(@"%@: preuninstall_alert alert_title: %@", self.fileName, alertTitle);
                        aNewPackage.munki_preuninstall_alert_alert_title = alertTitle;
                    }
                    NSString *alertDetail = [preuninstallAlert objectForKey:@"alert_detail"];
                    if (alertDetail) {
                        DDLogVerbose(@"%@: preuninstall_alert alert_detail: %@", self.fileName, alertDetail);
                        aNewPackage.munki_preuninstall_alert_alert_detail = alertDetail;
                    }
                    NSString *okLabel = [preuninstallAlert objectForKey:@"ok_label"];
                    if (okLabel) {
                        DDLogVerbose(@"%@: preuninstall_alert ok_label: %@", self.fileName, okLabel);
                        aNewPackage.munki_preuninstall_alert_ok_label = okLabel;
                    }
                    NSString *cancelLabel = [preuninstallAlert objectForKey:@"cancel_label"];
                    if (cancelLabel) {
                        DDLogVerbose(@"%@: preuninstall_alert cancel_label: %@", self.fileName, cancelLabel);
                        aNewPackage.munki_preuninstall_alert_cancel_label = cancelLabel;
                    }
                }
                
				// =====================================
				// Assimilate with existing
				// This is done only when adding new items to repo
				// =====================================
				/*
                 Assimilator functions moved to class MunkiRepositoryManager
                 */
				
				// =====================================
				// Group packages by the "name" key
				// =====================================
				NSFetchRequest *fetchForApplications = [[NSFetchRequest alloc] init];
				[fetchForApplications setEntity:applicationEntityDescr];
				NSPredicate *applicationTitlePredicate;
				applicationTitlePredicate = [NSPredicate predicateWithFormat:@"munki_name == %@", aNewPackage.munki_name];
				
				[fetchForApplications setPredicate:applicationTitlePredicate];
				
				NSUInteger numFoundApplications = [privateContext countForFetchRequest:fetchForApplications error:nil];
				if (numFoundApplications == 0) {
					ApplicationMO *aNewApplication = [NSEntityDescription insertNewObjectForEntityForName:@"Application" inManagedObjectContext:privateContext];
					aNewApplication.munki_display_name = aNewPackage.munki_display_name;
					aNewApplication.munki_name = aNewPackage.munki_name;
					aNewApplication.munki_description = aNewPackage.munki_description;
					[aNewApplication addPackagesObject:aNewPackage];
				} else if (numFoundApplications == 1) {
					ApplicationMO *existingApplication = [[privateContext executeFetchRequest:fetchForApplications error:nil] objectAtIndex:0];
					[existingApplication addPackagesObject:aNewPackage];
					
				} else {
					DDLogError(@"Found multiple Applications for package. This really shouldn't happen...");
				}
				
				
				
			} else {
				DDLogError(@"%@: No usable pkginfo dictionary, skipping", self.fileName);
			}
            
            // Save the context
            NSError *error = nil;
            if ([privateContext save:&error]) {
                /*
                 We could save the parent context here but it would just slow us down
                 if done after every file read. Parent context is saved after both pkginfos
                 and manifests are fully read.
                 */
                /*
                [privateContext.parentContext performBlock:^{
                    NSError *parentError = nil;
                    [privateContext.parentContext save:&parentError];
                }];
                 */
            } else {
                DDLogError(@"Private context failed to save: %@", error);
            }
		}
	}
	@catch(NSException *exception) {
		DDLogError(@"%@: Caught exception while reading pkginfo: %@ - %@", self.fileName, exception.name, exception.reason);
		DDLogDebug(@"%@: %@", self.fileName, [exception.callStackSymbols componentsJoinedByString:@"\n"]);
	}
}

- (void)main
{
    [self.context performBlockAndWait:^{
        [self scan];
    }];
}

@end
