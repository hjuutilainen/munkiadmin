// DO NOT EDIT. This file is machine-generated and constantly overwritten.
// Make changes to LaunchArgumentMO.m instead.

#import "_LaunchArgumentMO.h"

@implementation LaunchArgumentMOID
@end

@implementation _LaunchArgumentMO

+ (instancetype)insertInManagedObjectContext:(NSManagedObjectContext *)moc_ {
	NSParameterAssert(moc_);
	return [NSEntityDescription insertNewObjectForEntityForName:@"LaunchArgument" inManagedObjectContext:moc_];
}

+ (NSString*)entityName {
	return @"LaunchArgument";
}

+ (NSEntityDescription*)entityInManagedObjectContext:(NSManagedObjectContext*)moc_ {
	NSParameterAssert(moc_);
	return [NSEntityDescription entityForName:@"LaunchArgument" inManagedObjectContext:moc_];
}

- (LaunchArgumentMOID*)objectID {
	return (LaunchArgumentMOID*)[super objectID];
}

+ (NSSet*)keyPathsForValuesAffectingValueForKey:(NSString*)key {
	NSSet *keyPaths = [super keyPathsForValuesAffectingValueForKey:key];

	if ([key isEqualToString:@"originalIndexValue"]) {
		NSSet *affectingKey = [NSSet setWithObject:@"originalIndex"];
		keyPaths = [keyPaths setByAddingObjectsFromSet:affectingKey];
		return keyPaths;
	}

	return keyPaths;
}

@dynamic munki_argument;

@dynamic originalIndex;

- (int32_t)originalIndexValue {
	NSNumber *result = [self originalIndex];
	return [result intValue];
}

- (void)setOriginalIndexValue:(int32_t)value_ {
	[self setOriginalIndex:@(value_)];
}

- (int32_t)primitiveOriginalIndexValue {
	NSNumber *result = [self primitiveOriginalIndex];
	return [result intValue];
}

- (void)setPrimitiveOriginalIndexValue:(int32_t)value_ {
	[self setPrimitiveOriginalIndex:@(value_)];
}

@dynamic blockingApplication;

@end

@implementation LaunchArgumentMOAttributes 
+ (NSString *)munki_argument {
	return @"munki_argument";
}
+ (NSString *)originalIndex {
	return @"originalIndex";
}
@end

@implementation LaunchArgumentMORelationships 
+ (NSString *)blockingApplication {
	return @"blockingApplication";
}
@end

