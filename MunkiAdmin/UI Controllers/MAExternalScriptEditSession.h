//
//  MAExternalScriptEditSession.h
//  MunkiAdmin
//
//  Temp-file + vnode watch session for editing a pkginfo script externally.
//

#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

@class MAExternalScriptEditSession;

@protocol MAExternalScriptEditSessionDelegate <NSObject>
- (void)externalScriptEditSession:(MAExternalScriptEditSession *)session didReadFileContents:(NSString *)contents;
- (void)externalScriptEditSessionFileWasDeleted:(MAExternalScriptEditSession *)session;
- (void)externalScriptEditSession:(MAExternalScriptEditSession *)session didFailToOpenWithError:(NSError *)error;
- (void)externalScriptEditSession:(MAExternalScriptEditSession *)session didFailToReadWithError:(NSError *)error;
@end

FOUNDATION_EXPORT NSErrorDomain const MAExternalScriptEditErrorDomain;

/// User defaults key for the application path used to edit scripts. An empty
/// value means the system default application for the script file type.
FOUNDATION_EXPORT NSString * const MAExternalScriptEditorPathDefaultsKey;

typedef NS_ERROR_ENUM(MAExternalScriptEditErrorDomain, MAExternalScriptEditErrorCode) {
    MAExternalScriptEditErrorWriteFailed = 1,
    MAExternalScriptEditErrorOpenFailed = 2,
    MAExternalScriptEditErrorNotUTF8 = 3,
    MAExternalScriptEditErrorTooLarge = 4,
    MAExternalScriptEditErrorIO = 5,
    MAExternalScriptEditErrorNoEditor = 6,
};

@interface MAExternalScriptEditSession : NSObject

@property (nonatomic, copy, readonly) NSString *scriptKey;
@property (nonatomic, copy, readonly) NSURL *fileURL;
@property (nonatomic, copy, readonly, nullable) NSString *editorDisplayName;
@property (nonatomic, weak, nullable) id<MAExternalScriptEditSessionDelegate> delegate;

/// Removes script copies left behind by a crash or force quit once they are
/// more than a week old. Call this at launch.
+ (void)removeLeftoverScriptFiles;
/// Application name for menus, without the .app extension.
+ (NSString *)displayNameForApplicationURL:(NSURL *)appURL;
/// Installed applications that can edit scripts, sorted by name.
+ (NSArray<NSURL *> *)installedEditorApplicationURLs;

+ (NSString *)sanitizePathComponent:(NSString *)component maxLength:(NSUInteger)maxLength;
+ (NSString *)filenameExtensionForScriptContents:(NSString *)contents
                        preferredApplicationURL:(NSURL * _Nullable)preferredApplicationURL;

- (nullable instancetype)initWithScriptKey:(NSString *)scriptKey
                                  contents:(NSString *)contents
                               packageName:(nullable NSString *)packageName
                            packageVersion:(nullable NSString *)packageVersion
                               uniqueToken:(nullable NSString *)uniqueToken
                   preferredApplicationURL:(NSURL * _Nullable)preferredApplicationURL
                                     error:(NSError * _Nullable * _Nullable)error;

// preferredApplicationURL nil → Launch Services default for the file type.
- (BOOL)startWatchingAndOpenEditorWithApplicationURL:(NSURL * _Nullable)preferredApplicationURL
                                               error:(NSError * _Nullable * _Nullable)error;
- (void)reopenInEditorWithApplicationURL:(NSURL * _Nullable)preferredApplicationURL;
/// Reads the temp file on the session queue and returns contents for the caller
/// (main thread) to apply synchronously. Updates lastAppliedContents.
- (nullable NSString *)readContentsNow;
- (void)invalidate;

@end

NS_ASSUME_NONNULL_END
