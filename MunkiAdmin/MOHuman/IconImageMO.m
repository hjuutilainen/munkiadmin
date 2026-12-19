#import "IconImageMO.h"
#import <Quartz/Quartz.h>
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>
#import <objc/runtime.h>

@interface IconImageMO ()

// Private interface goes here.

@end

static const void *kMAIconImageMemoryCacheKey = &kMAIconImageMemoryCacheKey;


@implementation IconImageMO

+ (NSSet *)keyPathsForValuesAffectingValueForKey:(NSString *)key
{
    NSSet *keyPaths = [super keyPathsForValuesAffectingValueForKey:key];
    if ([key isEqualToString:@"imageTitle"])
    {
        NSSet *affectingKeys = [NSSet setWithObjects:@"originalURL", nil];
        keyPaths = [keyPaths setByAddingObjectsFromSet:affectingKeys];
    }
	
    return keyPaths;
}

+ (NSImage *)defaultPackageIconImage
{
    static NSImage *pkgIcon;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        pkgIcon = [[NSWorkspace sharedWorkspace] iconForContentType:[UTType typeWithFilenameExtension:@"pkg"]];
    });
    return pkgIcon;
}

- (NSImage *)ma_memoryCachedImage
{
    return objc_getAssociatedObject(self, kMAIconImageMemoryCacheKey);
}

- (void)ma_setMemoryCachedImage:(NSImage *)image
{
    objc_setAssociatedObject(self, kMAIconImageMemoryCacheKey, image, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}

- (NSImage *)imageRepresentation
{
    [self willAccessValueForKey:@"imageRepresentation"];
    NSImage *image = [self primitiveImageRepresentation];
    [self didAccessValueForKey:@"imageRepresentation"];
    
    if (image != nil) {
        return image;
    }
    
    image = [self ma_memoryCachedImage];
    if (image != nil) {
        return image;
    }
    
    NSURL *url = self.originalURL;
    if (url != nil) {
        NSData *data = [NSData dataWithContentsOfURL:url];
        if (data != nil) {
            image = [[NSImage alloc] initWithData:data];
        }
        // Missing/unreadable icon file: fall back once so redraws do not re-hit disk.
        if (image == nil) {
            image = [[self class] defaultPackageIconImage];
        }
    } else {
        image = [[self class] defaultPackageIconImage];
    }
    
    if (image != nil) {
        // Associated-object cache only — never write into the modeled attribute
        // here, or scrolling the package list dirties the context.
        [self ma_setMemoryCachedImage:image];
    }
    return image;
}

- (void)setImageRepresentation:(NSImage *)imageRep
{
    [self willChangeValueForKey:@"imageRepresentation"];
    [self setPrimitiveImageRepresentation:imageRep];
    [self didChangeValueForKey:@"imageRepresentation"];
    [self ma_setMemoryCachedImage:imageRep];
}

- (void)willSave
{
    [super willSave];
    // Persist path only. Bitmaps stay in the associated-object cache for this
    // process and reload from originalURL after a cold attach.
    NSImage *pending = [self primitiveImageRepresentation];
    if (pending != nil) {
        if ([self ma_memoryCachedImage] == nil) {
            [self ma_setMemoryCachedImage:pending];
        }
        [self setPrimitiveImageRepresentation:nil];
    }
}

- (NSString *)imageRepresentationType
{
    return IKImageBrowserNSImageRepresentationType;
}

- (NSString *)imageUID
{
    // Use the NSManagedObjectID for the entity to generate a unique string.
    return [[[self objectID] URIRepresentation] description];
}

- (NSString *)imageTitle
{
    if (self.originalURL) {
        return [[self.originalURL path] lastPathComponent];
    } else {
        return @"Default";
    }
	
}

@end
