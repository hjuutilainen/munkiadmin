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

+ (NSString *)sanitizePathComponent:(NSString *)component maxLength:(NSUInteger)maxLength;
+ (NSString *)filenameExtensionForScriptContents:(NSString *)contents;

- (nullable instancetype)initWithScriptKey:(NSString *)scriptKey
                                  contents:(NSString *)contents
                               packageName:(nullable NSString *)packageName
                            packageVersion:(nullable NSString *)packageVersion
                                     error:(NSError * _Nullable * _Nullable)error;

// preferredApplicationURL nil → Launch Services default for the file type.
- (BOOL)startWatchingAndOpenEditorWithApplicationURL:(NSURL * _Nullable)preferredApplicationURL
                                               error:(NSError * _Nullable * _Nullable)error;
- (void)reopenInEditorWithApplicationURL:(NSURL * _Nullable)preferredApplicationURL;
- (void)readNowAndNotify;
- (void)invalidate;

@end

NS_ASSUME_NONNULL_END
