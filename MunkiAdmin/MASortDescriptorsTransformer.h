//
//  MASortDescriptorsTransformer.h
//  MunkiAdmin
//

#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/*
 Value transformer for sort descriptors saved in the user defaults, used by
 bindings in place of the deprecated NSUnarchiveFromData. It archives with
 secure coding and only accepts an array of sort descriptors.

 Sort descriptors decoded from a secure archive throw when used until
 evaluation is allowed, so the transformer allows it. The data comes from
 the app's own preferences.
 */
@interface MASortDescriptorsTransformer : NSSecureUnarchiveFromDataTransformer

// The name bindings refer to in the nibs
+ (NSValueTransformerName)transformerName;

// Registers the transformer under transformerName
+ (void)registerTransformer;

/*
 Converts sort descriptors that NSUnarchiveFromData saved under key to the
 secure format this transformer reads, so users keep their saved sort
 order. Leaves the value alone if it is already converted, and removes it
 if it can't be read. Call before any nib that binds to key is loaded.

 Only needed while preferences from MunkiAdmin 1.11.0b2 or earlier may be
 around; remove after 1.11.0.
 */
+ (void)migrateLegacyArchiveForDefaultsKey:(NSString *)key;

@end

NS_ASSUME_NONNULL_END
