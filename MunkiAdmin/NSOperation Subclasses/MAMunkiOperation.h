//
//  MunkiOperation.h
//  MunkiAdmin
//
//  Created by Hannes Juutilainen on 7.10.2010.
//

#import <Cocoa/Cocoa.h>


@interface MAMunkiOperation : NSOperation {
    
}

+ (id)makecatalogsOperationWithTarget:(NSURL *)target;
+ (id)makecatalogsOperationWithTarget:(NSURL *)target munkitoolsVersion:(NSString *)version;
+ (id)makepkginfoOperationWithSource:(NSURL *)sourceFile;
+ (id)installsItemFromURL:(NSURL *)sourceFile;
+ (id)installsItemFromPath:(NSString *)pathToFile;
- (id)initWithCommand:(NSString *)cmd targetURL:(NSURL *)target arguments:(NSArray *)args munkitoolsVersion:(NSString *)version;
- (NSUserDefaults *)defaults;

// YES once the delegate has been given the result. Set on the main thread.
@property (readonly) BOOL didDeliverResult;
// What makepkginfo reported, if it failed
@property (readonly, copy) NSString *errorOutput;
@property (strong) NSString *command;
@property (strong) NSURL *targetURL;
@property (strong) NSArray *arguments;
@property (strong) NSDictionary *pkginfoAdditions;
@property (strong) NSString *munkitoolsVersion;
@property (weak) id delegate;

@end


@interface NSObject (MunkiOperationDelegate)

// Returns NO if the pkginfo was not added to the repository
- (BOOL)makepkginfoDidFinish:(NSDictionary *)pkginfoPlist;
- (void)makepkginfoDidFail:(MAMunkiOperation *)operation;
- (void)installsItemDidFinish:(NSDictionary *)pkginfoPlist;

@end
