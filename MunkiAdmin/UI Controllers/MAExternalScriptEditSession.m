//
//  MAExternalScriptEditSession.m
//  MunkiAdmin
//

#import "MAExternalScriptEditSession.h"
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>
#import <sys/fcntl.h>
#import "CocoaLumberjack.h"

NSErrorDomain const MAExternalScriptEditErrorDomain = @"com.hjuutilainen.MunkiAdmin.ExternalScriptEdit";

static const NSUInteger kMAExternalScriptMaxImportBytes = 10 * 1024 * 1024;
static const NSTimeInterval kMAExternalScriptDebounceSeconds = 0.20;

@interface MAExternalScriptEditSession ()
@property (nonatomic, copy, readwrite) NSString *scriptKey;
@property (nonatomic, copy, readwrite) NSURL *fileURL;
@property (nonatomic, copy, readwrite, nullable) NSString *editorDisplayName;
@property (nonatomic, copy, nullable) NSString *lastAppliedContents;
@property (nonatomic, strong) dispatch_queue_t sessionQueue;
@property (nonatomic, assign) int watchFD;
@property (nonatomic, strong, nullable) dispatch_source_t vnodeSource;
@property (nonatomic, assign) uint64_t readGeneration;
@property (nonatomic, assign) BOOL invalidated;
@end

@implementation MAExternalScriptEditSession

+ (NSString *)sanitizePathComponent:(NSString *)component maxLength:(NSUInteger)maxLength
{
    if (component.length == 0) {
        return @"";
    }
    NSMutableString *out = [NSMutableString stringWithCapacity:component.length];
    for (NSUInteger i = 0; i < component.length; i++) {
        unichar c = [component characterAtIndex:i];
        BOOL ok = ((c >= 'A' && c <= 'Z') ||
                   (c >= 'a' && c <= 'z') ||
                   (c >= '0' && c <= '9') ||
                   c == '.' || c == '_' || c == '-');
        unichar outChar = ok ? c : (unichar)'_';
        [out appendString:[NSString stringWithCharacters:&outChar length:1]];
    }
    while ([out containsString:@"__"]) {
        [out replaceOccurrencesOfString:@"__" withString:@"_" options:0 range:NSMakeRange(0, out.length)];
    }
    while ([out hasPrefix:@"_"]) {
        [out deleteCharactersInRange:NSMakeRange(0, 1)];
    }
    while ([out hasSuffix:@"_"]) {
        [out deleteCharactersInRange:NSMakeRange(out.length - 1, 1)];
    }
    if (out.length > maxLength) {
        [out deleteCharactersInRange:NSMakeRange(maxLength, out.length - maxLength)];
    }
    return out.length ? [out copy] : @"";
}

+ (NSString *)rawExtensionForScriptContents:(NSString *)contents
{
    NSString *trimmed = [contents stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if (trimmed.length == 0) {
        return @"sh";
    }
    NSString *firstLine = [[trimmed componentsSeparatedByCharactersInSet:[NSCharacterSet newlineCharacterSet]] firstObject];
    if (![firstLine hasPrefix:@"#!"]) {
        return @"sh";
    }
    NSString *line = [firstLine lowercaseString];
    NSRegularExpression *(^rx)(NSString *) = ^NSRegularExpression *(NSString *pattern) {
        return [NSRegularExpression regularExpressionWithPattern:pattern options:0 error:nil];
    };
    if ([rx(@"\\bpythonw?\\d*(\\.\\d+)*\\b") numberOfMatchesInString:line options:0 range:NSMakeRange(0, line.length)] > 0) {
        return @"py";
    }
    if ([rx(@"\\bosascript\\b") numberOfMatchesInString:line options:0 range:NSMakeRange(0, line.length)] > 0) {
        return @"applescript";
    }
    if ([rx(@"\\bperl\\b") numberOfMatchesInString:line options:0 range:NSMakeRange(0, line.length)] > 0) {
        return @"pl";
    }
    if ([rx(@"\\bruby\\b") numberOfMatchesInString:line options:0 range:NSMakeRange(0, line.length)] > 0) {
        return @"rb";
    }
    if ([rx(@"\\bphp\\b") numberOfMatchesInString:line options:0 range:NSMakeRange(0, line.length)] > 0) {
        return @"php";
    }
    if ([rx(@"\\bzsh\\b") numberOfMatchesInString:line options:0 range:NSMakeRange(0, line.length)] > 0) {
        return @"zsh";
    }
    return @"sh";
}

+ (BOOL)bundleIDIsExecutor:(NSString *)bundleID
{
    static NSSet *executors;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        executors = [NSSet setWithObjects:
                     @"com.apple.Terminal",
                     @"com.googlecode.iterm2",
                     @"com.apple.PythonLauncher",
                     @"org.python.PythonLauncher",
                     nil];
    });
    return bundleID.length > 0 && [executors containsObject:bundleID];
}

+ (NSString *)filenameExtensionForScriptContents:(NSString *)contents
{
    NSString *ext = [self rawExtensionForScriptContents:contents];
    UTType *type = [UTType typeWithFilenameExtension:ext];
    if (!type) {
        return ext;
    }
    NSURL *appURL = [[NSWorkspace sharedWorkspace] URLForApplicationToOpenContentType:type];
    NSString *bundleID = appURL ? [[NSBundle bundleWithURL:appURL] bundleIdentifier] : nil;
    if ([self bundleIDIsExecutor:bundleID]) {
        return @"txt";
    }
    return ext;
}

+ (NSURL *)scriptEditRootDirectoryURL
{
    return [[NSURL fileURLWithPath:NSTemporaryDirectory() isDirectory:YES]
            URLByAppendingPathComponent:@"com.hjuutilainen.MunkiAdmin.script-edit" isDirectory:YES];
}

+ (NSURL *)scriptEditPIDDirectoryURL
{
    NSString *pid = [NSString stringWithFormat:@"%d", [[NSProcessInfo processInfo] processIdentifier]];
    return [[self scriptEditRootDirectoryURL] URLByAppendingPathComponent:pid isDirectory:YES];
}

+ (void)janitorStalePIDDirectories
{
    NSURL *root = [self scriptEditRootDirectoryURL];
    NSFileManager *fm = [NSFileManager defaultManager];
    NSArray<NSURL *> *children = [fm contentsOfDirectoryAtURL:root
                                   includingPropertiesForKeys:nil
                                                      options:NSDirectoryEnumerationSkipsHiddenFiles
                                                        error:nil];
    NSString *selfPID = [NSString stringWithFormat:@"%d", [[NSProcessInfo processInfo] processIdentifier]];
    for (NSURL *child in children) {
        if (![[child lastPathComponent] isEqualToString:selfPID]) {
            [fm removeItemAtURL:child error:nil];
        }
    }
}

- (nullable instancetype)initWithScriptKey:(NSString *)scriptKey
                                  contents:(NSString *)contents
                               packageName:(NSString *)packageName
                            packageVersion:(NSString *)packageVersion
                                     error:(NSError * _Nullable __autoreleasing *)error
{
    self = [super init];
    if (!self) {
        return nil;
    }
    
    _scriptKey = [scriptKey copy];
    _watchFD = -1;
    _sessionQueue = dispatch_queue_create([[NSString stringWithFormat:@"com.hjuutilainen.MunkiAdmin.script-edit.%@", scriptKey] UTF8String],
                                         DISPATCH_QUEUE_SERIAL);
    
    [[self class] janitorStalePIDDirectories];
    
    NSURL *dir = [[self class] scriptEditPIDDirectoryURL];
    NSError *dirError = nil;
    if (![[NSFileManager defaultManager] createDirectoryAtURL:dir
                                  withIntermediateDirectories:YES
                                                   attributes:@{NSFilePosixPermissions: @(S_IRUSR | S_IWUSR | S_IXUSR)}
                                                        error:&dirError]) {
        if (error) {
            *error = dirError ?: [NSError errorWithDomain:MAExternalScriptEditErrorDomain
                                                     code:MAExternalScriptEditErrorWriteFailed
                                                 userInfo:@{NSLocalizedDescriptionKey: @"Could not create a temporary file for the script."}];
        }
        return nil;
    }
    
    NSString *namePart = [[self class] sanitizePathComponent:packageName ?: @"" maxLength:40];
    if (namePart.length == 0) {
        namePart = @"package";
    }
    NSString *versionPart = [[self class] sanitizePathComponent:packageVersion ?: @"" maxLength:16];
    if (versionPart.length == 0) {
        versionPart = @"0";
    }
    NSString *uuidHex = [[[NSUUID UUID] UUIDString] stringByReplacingOccurrencesOfString:@"-" withString:@""];
    NSString *suffix = [[uuidHex substringToIndex:MIN((NSUInteger)8, uuidHex.length)] uppercaseString];
    NSString *ext = [[self class] filenameExtensionForScriptContents:contents];
    
    // Executor fallback may have chosen .txt — verify .txt itself isn't an executor.
    if ([ext isEqualToString:@"txt"]) {
        UTType *txtType = [UTType typeWithFilenameExtension:@"txt"];
        NSURL *txtApp = txtType ? [[NSWorkspace sharedWorkspace] URLForApplicationToOpenContentType:txtType] : nil;
        NSString *txtBundle = txtApp ? [[NSBundle bundleWithURL:txtApp] bundleIdentifier] : nil;
        if ([[self class] bundleIDIsExecutor:txtBundle]) {
            if (error) {
                *error = [NSError errorWithDomain:MAExternalScriptEditErrorDomain
                                             code:MAExternalScriptEditErrorNoEditor
                                         userInfo:@{NSLocalizedDescriptionKey: @"Could not open the script in an external editor. Check that a default application is assigned for this file type."}];
            }
            return nil;
        }
    }
    
    NSString *filename = [NSString stringWithFormat:@"%@-%@__%@__%@.%@", namePart, versionPart, scriptKey, suffix, ext];
    _fileURL = [dir URLByAppendingPathComponent:filename];
    
    NSError *writeError = nil;
    if (![contents writeToURL:_fileURL atomically:YES encoding:NSUTF8StringEncoding error:&writeError]) {
        if (error) {
            *error = writeError ?: [NSError errorWithDomain:MAExternalScriptEditErrorDomain
                                                       code:MAExternalScriptEditErrorWriteFailed
                                                   userInfo:@{NSLocalizedDescriptionKey: @"Could not create a temporary file for the script."}];
        }
        return nil;
    }
    [[NSFileManager defaultManager] setAttributes:@{NSFilePosixPermissions: @(S_IRUSR | S_IWUSR)}
                                     ofItemAtPath:_fileURL.path
                                            error:nil];
    _lastAppliedContents = [contents copy];
    
    UTType *openedType = [UTType typeWithFilenameExtension:ext];
    NSURL *appURL = openedType ? [[NSWorkspace sharedWorkspace] URLForApplicationToOpenContentType:openedType] : nil;
    if (appURL) {
        NSBundle *bundle = [NSBundle bundleWithURL:appURL];
        _editorDisplayName = [bundle objectForInfoDictionaryKey:@"CFBundleDisplayName"]
                          ?: [bundle objectForInfoDictionaryKey:@"CFBundleName"]
                          ?: [appURL lastPathComponent];
    }
    
    return self;
}

- (void)dealloc
{
    [self invalidate];
}

- (BOOL)armWatchOnSessionQueue:(NSError * _Nullable __autoreleasing *)error
{
    if (self.watchFD >= 0) {
        close(self.watchFD);
        self.watchFD = -1;
    }
    if (self.vnodeSource) {
        dispatch_source_cancel(self.vnodeSource);
        self.vnodeSource = nil;
    }
    
    int fd = open(self.fileURL.fileSystemRepresentation, O_EVTONLY | O_CLOEXEC | O_NOFOLLOW);
    if (fd < 0) {
        if (error) {
            *error = [NSError errorWithDomain:NSPOSIXErrorDomain code:errno userInfo:nil];
        }
        return NO;
    }
    self.watchFD = fd;
    
    unsigned long mask = DISPATCH_VNODE_DELETE | DISPATCH_VNODE_RENAME | DISPATCH_VNODE_REVOKE
                       | DISPATCH_VNODE_WRITE | DISPATCH_VNODE_EXTEND;
    dispatch_source_t source = dispatch_source_create(DISPATCH_SOURCE_TYPE_VNODE, (uintptr_t)fd, mask, self.sessionQueue);
    __weak typeof(self) weakSelf = self;
    dispatch_source_set_event_handler(source, ^{
        [weakSelf handleVnodeEvent:dispatch_source_get_data(source)];
    });
    dispatch_source_set_cancel_handler(source, ^{
        __strong typeof(weakSelf) strongSelf = weakSelf;
        if (strongSelf && strongSelf.watchFD >= 0) {
            close(strongSelf.watchFD);
            strongSelf.watchFD = -1;
        }
    });
    self.vnodeSource = source;
    dispatch_resume(source);
    return YES;
}

- (void)handleVnodeEvent:(unsigned long)flags
{
    if (self.invalidated) {
        return;
    }
    BOOL gone = (flags & (DISPATCH_VNODE_DELETE | DISPATCH_VNODE_RENAME | DISPATCH_VNODE_REVOKE)) != 0;
    BOOL wrote = (flags & (DISPATCH_VNODE_WRITE | DISPATCH_VNODE_EXTEND)) != 0;
    
    if (gone) {
        if (self.vnodeSource) {
            dispatch_source_cancel(self.vnodeSource);
            self.vnodeSource = nil;
        }
        [self rearmAfterAtomicSaveWithAttempt:0];
        return;
    }
    if (wrote) {
        [self scheduleCoalescedRead];
    }
}

- (void)rearmAfterAtomicSaveWithAttempt:(NSUInteger)attempt
{
    if (self.invalidated) {
        return;
    }
    static const NSTimeInterval delays[] = {0.05, 0.15, 0.35};
    if (attempt >= 3) {
        dispatch_async(dispatch_get_main_queue(), ^{
            if (!self.invalidated) {
                [self.delegate externalScriptEditSessionFileWasDeleted:self];
            }
        });
        return;
    }
    NSTimeInterval delay = delays[attempt];
    __weak typeof(self) weakSelf = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(delay * NSEC_PER_SEC)), self.sessionQueue, ^{
        __strong typeof(weakSelf) strongSelf = weakSelf;
        if (!strongSelf || strongSelf.invalidated) {
            return;
        }
        if ([[NSFileManager defaultManager] fileExistsAtPath:strongSelf.fileURL.path]) {
            NSError *armError = nil;
            if ([strongSelf armWatchOnSessionQueue:&armError]) {
                [strongSelf scheduleCoalescedRead];
            } else {
                [strongSelf rearmAfterAtomicSaveWithAttempt:attempt + 1];
            }
        } else {
            [strongSelf rearmAfterAtomicSaveWithAttempt:attempt + 1];
        }
    });
}

- (void)scheduleCoalescedRead
{
    uint64_t gen = ++self.readGeneration;
    __weak typeof(self) weakSelf = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(kMAExternalScriptDebounceSeconds * NSEC_PER_SEC)), self.sessionQueue, ^{
        __strong typeof(weakSelf) strongSelf = weakSelf;
        if (!strongSelf || strongSelf.invalidated || gen != strongSelf.readGeneration) {
            return;
        }
        [strongSelf performReadAndNotify];
    });
}

- (void)performReadAndNotify
{
    NSData *data = [NSData dataWithContentsOfURL:self.fileURL options:NSDataReadingUncached error:nil];
    if (!data) {
        NSError *ioError = [NSError errorWithDomain:MAExternalScriptEditErrorDomain
                                               code:MAExternalScriptEditErrorIO
                                           userInfo:@{NSLocalizedDescriptionKey: @"Could not read the external script file."}];
        dispatch_async(dispatch_get_main_queue(), ^{
            if (!self.invalidated) {
                [self.delegate externalScriptEditSession:self didFailToReadWithError:ioError];
            }
        });
        return;
    }
    if (data.length > kMAExternalScriptMaxImportBytes) {
        NSError *large = [NSError errorWithDomain:MAExternalScriptEditErrorDomain
                                             code:MAExternalScriptEditErrorTooLarge
                                         userInfo:@{NSLocalizedDescriptionKey: @"File is too large to import (over 10 MB)."}];
        dispatch_async(dispatch_get_main_queue(), ^{
            if (!self.invalidated) {
                [self.delegate externalScriptEditSession:self didFailToReadWithError:large];
            }
        });
        return;
    }
    NSUInteger probeLen = MIN((NSUInteger)8192, data.length);
    const uint8_t *bytes = data.bytes;
    for (NSUInteger i = 0; i < probeLen; i++) {
        if (bytes[i] == 0) {
            NSError *bin = [NSError errorWithDomain:MAExternalScriptEditErrorDomain
                                               code:MAExternalScriptEditErrorNotUTF8
                                           userInfo:@{NSLocalizedDescriptionKey: @"Could not read file (not UTF-8). Last in-app text kept."}];
            dispatch_async(dispatch_get_main_queue(), ^{
                if (!self.invalidated) {
                    [self.delegate externalScriptEditSession:self didFailToReadWithError:bin];
                }
            });
            return;
        }
    }
    NSString *text = [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding];
    if (!text) {
        NSError *utf = [NSError errorWithDomain:MAExternalScriptEditErrorDomain
                                           code:MAExternalScriptEditErrorNotUTF8
                                       userInfo:@{NSLocalizedDescriptionKey: @"Could not read file (not UTF-8). Last in-app text kept."}];
        dispatch_async(dispatch_get_main_queue(), ^{
            if (!self.invalidated) {
                [self.delegate externalScriptEditSession:self didFailToReadWithError:utf];
            }
        });
        return;
    }
    if ([text isEqualToString:self.lastAppliedContents]) {
        return;
    }
    self.lastAppliedContents = text;
    dispatch_async(dispatch_get_main_queue(), ^{
        if (!self.invalidated) {
            [self.delegate externalScriptEditSession:self didReadFileContents:text];
        }
    });
}

- (void)updateEditorDisplayNameFromApplicationURL:(NSURL *)appURL runningApp:(NSRunningApplication *)app
{
    if (app.localizedName.length) {
        self.editorDisplayName = app.localizedName;
        return;
    }
    if (appURL) {
        NSBundle *bundle = [NSBundle bundleWithURL:appURL];
        self.editorDisplayName = [bundle objectForInfoDictionaryKey:@"CFBundleDisplayName"]
                              ?: [bundle objectForInfoDictionaryKey:@"CFBundleName"]
                              ?: [appURL lastPathComponent];
    }
}

- (BOOL)startWatchingAndOpenEditorWithApplicationURL:(NSURL *)preferredApplicationURL
                                               error:(NSError * _Nullable __autoreleasing *)error
{
    __block BOOL armed = NO;
    __block NSError *armError = nil;
    dispatch_sync(self.sessionQueue, ^{
        armed = [self armWatchOnSessionQueue:&armError];
    });
    if (!armed) {
        if (error) {
            *error = armError;
        }
        return NO;
    }
    
    if (preferredApplicationURL) {
        [self updateEditorDisplayNameFromApplicationURL:preferredApplicationURL runningApp:nil];
    }
    
    NSWorkspaceOpenConfiguration *config = [NSWorkspaceOpenConfiguration configuration];
    config.activates = YES;
    __weak typeof(self) weakSelf = self;
    [[NSWorkspace sharedWorkspace] openURLs:@[self.fileURL]
                       withApplicationAtURL:preferredApplicationURL
                              configuration:config
                          completionHandler:^(NSRunningApplication * _Nullable app, NSError * _Nullable openError) {
        dispatch_async(dispatch_get_main_queue(), ^{
            __strong typeof(weakSelf) strongSelf = weakSelf;
            if (!strongSelf || strongSelf.invalidated) {
                return;
            }
            if (openError) {
                [strongSelf.delegate externalScriptEditSession:strongSelf didFailToOpenWithError:openError];
                [strongSelf invalidate];
                return;
            }
            [strongSelf updateEditorDisplayNameFromApplicationURL:preferredApplicationURL runningApp:app];
        });
    }];
    return YES;
}

- (void)reopenInEditorWithApplicationURL:(NSURL *)preferredApplicationURL
{
    if (self.invalidated) {
        return;
    }
    if (![[NSFileManager defaultManager] fileExistsAtPath:self.fileURL.path]) {
        return;
    }
    NSWorkspaceOpenConfiguration *config = [NSWorkspaceOpenConfiguration configuration];
    config.activates = YES;
    [[NSWorkspace sharedWorkspace] openURLs:@[self.fileURL]
                       withApplicationAtURL:preferredApplicationURL
                              configuration:config
                          completionHandler:^(NSRunningApplication * _Nullable app, NSError * _Nullable openError) {
        (void)app;
        (void)openError;
    }];
}

- (void)readNowAndNotify
{
    if (self.invalidated) {
        return;
    }
    dispatch_sync(self.sessionQueue, ^{
        self.readGeneration++;
        [self performReadAndNotify];
    });
}

- (void)invalidate
{
    if (self.invalidated) {
        return;
    }
    self.invalidated = YES;
    dispatch_block_t tearDown = ^{
        if (self.vnodeSource) {
            dispatch_source_cancel(self.vnodeSource);
            self.vnodeSource = nil;
        } else if (self.watchFD >= 0) {
            close(self.watchFD);
            self.watchFD = -1;
        }
    };
    if (self.sessionQueue) {
        dispatch_sync(self.sessionQueue, tearDown);
    } else {
        tearDown();
    }
    if (self.fileURL) {
        [[NSFileManager defaultManager] removeItemAtURL:self.fileURL error:nil];
    }
}

@end
