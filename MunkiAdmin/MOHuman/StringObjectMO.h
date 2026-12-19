#import "_StringObjectMO.h"

@interface StringObjectMO : _StringObjectMO {}

@property (weak, readonly) NSString *nestedManifestContentsDescription;
@property (weak, readonly) NSImage *nestedManifestImage;
@property (weak, readonly) NSDictionary *dictValue;
@property (weak, readonly) NSImage *image;
@property (weak, readonly) NSString *subtitle;
/// Like the model fetched property, but also matches munki name--version itemspecs.
@property (nonatomic, readonly) NSArray *packagesWithSameTitle;

- (void)invalidateManifestCountCaches;

/*
 Launch arguments of a blocking application (Munki 7.4
 blocking_applications_with_launch_args), in their original order.
 Each element is one application argument (one argv element).
 */
- (NSArray *)launchArgumentsForSave;

// Index for a new launch argument so that it goes after the existing ones
- (NSInteger)nextLaunchArgumentIndex;

// The launch arguments separated by " \u00B7 " for display in lists
@property (readonly) NSString *launchArgumentsSummary;

// Call after editing launch arguments to refresh launchArgumentsSummary
- (void)launchArgumentsDidChange;

/*
 Whether this blocking application is written to
 blocking_applications_with_launch_args instead of blocking_applications.
 */
- (BOOL)belongsInLaunchArgsDictionary;

// Copy the launch arguments to another blocking application
- (void)copyLaunchArgumentsTo:(StringObjectMO *)target;

@end
