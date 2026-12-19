//
//  MASortDescriptorsTransformer.m
//  MunkiAdmin
//

#import "MASortDescriptorsTransformer.h"
#import "CocoaLumberjack.h"

DDLogLevel ddLogLevel;

@implementation MASortDescriptorsTransformer

+ (NSValueTransformerName)transformerName
{
    return @"MASortDescriptorsTransformer";
}

+ (void)registerTransformer
{
    [NSValueTransformer setValueTransformer:[[self alloc] init] forName:[self transformerName]];
}

+ (NSArray<Class> *)allowedTopLevelClasses
{
    return @[[NSArray class], [NSSortDescriptor class]];
}

- (id)transformedValue:(id)value
{
    id result = [super transformedValue:value];
    if (![result isKindOfClass:[NSArray class]]) {
        return nil;
    }
    for (id descriptor in result) {
        if (![descriptor isKindOfClass:[NSSortDescriptor class]]) {
            return nil;
        }
    }
    for (NSSortDescriptor *descriptor in result) {
        [descriptor allowEvaluation];
    }
    return result;
}

+ (void)migrateLegacyArchiveForDefaultsKey:(NSString *)key
{
    NSUserDefaults *defaults = [NSUserDefaults standardUserDefaults];
    id value = [defaults objectForKey:key];
    if (![value isKindOfClass:[NSData class]]) {
        return;
    }

    // NSArchiver data starts with a "streamtyped" header, keyed archives don't
    NSData *data = value;
    NSData *legacyHeader = [@"\x04\x0bstreamtyped" dataUsingEncoding:NSASCIIStringEncoding];
    if (data.length < legacyHeader.length ||
        ![[data subdataWithRange:NSMakeRange(0, legacyHeader.length)] isEqualToData:legacyHeader]) {
        return;
    }

    NSArray *sortDescriptors = nil;
    @try {
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
        sortDescriptors = [NSUnarchiver unarchiveObjectWithData:data];
#pragma clang diagnostic pop
    } @catch (NSException *exception) {
        DDLogError(@"Could not read the saved sort order %@: %@", key, exception.reason);
    }

    BOOL valid = [sortDescriptors isKindOfClass:[NSArray class]];
    for (id descriptor in (valid ? sortDescriptors : @[])) {
        if (![descriptor isKindOfClass:[NSSortDescriptor class]]) {
            valid = NO;
        }
    }
    NSData *converted = nil;
    if (valid) {
        NSError *error = nil;
        converted = [NSKeyedArchiver archivedDataWithRootObject:sortDescriptors requiringSecureCoding:YES error:&error];
        if (converted == nil) {
            DDLogError(@"Could not convert the saved sort order %@: %@", key, error);
        }
    }

    if (converted != nil) {
        [defaults setObject:converted forKey:key];
        DDLogInfo(@"Converted the saved sort order %@ to secure coding", key);
    } else {
        [defaults removeObjectForKey:key];
        DDLogError(@"Removed the saved sort order %@, it could not be converted", key);
    }
}

@end
