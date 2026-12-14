// DO NOT EDIT. This file is machine-generated and constantly overwritten.
// Make changes to LaunchArgumentMO.h instead.

#if __has_feature(modules)
    @import Foundation;
    @import CoreData;
#else
    #import <Foundation/Foundation.h>
    #import <CoreData/CoreData.h>
#endif

NS_ASSUME_NONNULL_BEGIN

@class StringObjectMO;

@interface LaunchArgumentMOID : NSManagedObjectID {}
@end

@interface _LaunchArgumentMO : NSManagedObject
+ (instancetype)insertInManagedObjectContext:(NSManagedObjectContext *)moc_;
+ (NSString*)entityName;
+ (nullable NSEntityDescription*)entityInManagedObjectContext:(NSManagedObjectContext*)moc_;
@property (nonatomic, readonly, strong) LaunchArgumentMOID *objectID;

@property (nonatomic, strong) NSString* munki_argument;

@property (nonatomic, strong, nullable) NSNumber* originalIndex;

@property (atomic) int32_t originalIndexValue;
- (int32_t)originalIndexValue;
- (void)setOriginalIndexValue:(int32_t)value_;

@property (nonatomic, strong, nullable) StringObjectMO *blockingApplication;

@end

@interface _LaunchArgumentMO (CoreDataGeneratedPrimitiveAccessors)

- (NSString*)primitiveMunki_argument;
- (void)setPrimitiveMunki_argument:(NSString*)value;

- (nullable NSNumber*)primitiveOriginalIndex;
- (void)setPrimitiveOriginalIndex:(nullable NSNumber*)value;

- (int32_t)primitiveOriginalIndexValue;
- (void)setPrimitiveOriginalIndexValue:(int32_t)value_;

- (nullable StringObjectMO*)primitiveBlockingApplication;
- (void)setPrimitiveBlockingApplication:(nullable StringObjectMO*)value;

@end

@interface LaunchArgumentMOAttributes: NSObject 
+ (NSString *)munki_argument;
+ (NSString *)originalIndex;
@end

@interface LaunchArgumentMORelationships: NSObject
+ (NSString *)blockingApplication;
@end

NS_ASSUME_NONNULL_END
