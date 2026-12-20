//
//  MAExternalScriptEditSession.m
//  MunkiAdmin
//

#import "MAExternalScriptEditSession.h"
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>
#import <CommonCrypto/CommonDigest.h>
#import <sys/fcntl.h>
#import <errno.h>
#import "CocoaLumberjack.h"

NSErrorDomain const MAExternalScriptEditErrorDomain = @"com.hjuutilainen.MunkiAdmin.ExternalScriptEdit";
NSString * const MAExternalScriptEditorPathDefaultsKey = @"externalScriptEditorPath";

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

/*
 Whether an application is a script editor, judging by its document types:
 it has to be an editor for some kind of source code or script (by type or
 file extension). Apps that only claim broad types such as plain text or
 data (word processors, browsers, diff tools) are left out, and so are
 terminals, which declare a "Shell" role.
 */
+ (BOOL)applicationIsScriptEditor:(NSBundle *)bundle
{
    if ([self bundleIDIsExecutor:bundle.bundleIdentifier]) {
        return NO;
    }
    NSSet *scriptExtensions = [NSSet setWithArray:@[@"sh", @"zsh", @"bash", @"py", @"pl", @"rb"]];
    BOOL editsScripts = NO;
    for (NSDictionary *documentType in [bundle objectForInfoDictionaryKey:@"CFBundleDocumentTypes"]) {
        if (![documentType isKindOfClass:[NSDictionary class]]) {
            continue;
        }
        NSString *role = documentType[@"CFBundleTypeRole"];
        if ([role isEqualToString:@"Shell"]) {
            return NO;
        }
        if (![role isEqualToString:@"Editor"] || editsScripts) {
            continue;
        }
        for (NSString *identifier in documentType[@"LSItemContentTypes"]) {
            UTType *type = [identifier isKindOfClass:[NSString class]] ? [UTType typeWithIdentifier:identifier] : nil;
            if ([type conformsToType:UTTypeSourceCode] || [type conformsToType:UTTypeScript]) {
                editsScripts = YES;
                break;
            }
        }
        for (NSString *extension in documentType[@"CFBundleTypeExtensions"]) {
            if ([extension isKindOfClass:[NSString class]] && [scriptExtensions containsObject:extension.lowercaseString]) {
                editsScripts = YES;
                break;
            }
        }
    }
    return editsScripts;
}

/*
 Only list apps installed in an Applications folder: Launch Services also
 knows about copies on mounted disk images, in download caches and inside
 other app bundles.
 */
+ (BOOL)applicationIsInstalled:(NSURL *)appURL
{
    NSString *path = appURL.URLByStandardizingPath.path;
    NSString *parent = [path stringByDeletingLastPathComponent];
    if ([parent containsString:@".app/"] || [parent hasSuffix:@".app"]) {
        return NO;
    }
    NSMutableArray *folders = [NSMutableArray array];
    for (NSURL *url in [[NSFileManager defaultManager] URLsForDirectory:NSApplicationDirectory inDomains:NSAllDomainsMask]) {
        [folders addObject:[url.path stringByAppendingString:@"/"]];
    }
    // Safari and other apps in the system cryptex
    [folders addObject:@"/System/Volumes/Preboot/Cryptexes/App/System/Applications/"];
    for (NSString *folder in folders) {
        if ([path hasPrefix:folder]) {
            return YES;
        }
    }
    return NO;
}

+ (NSString *)displayNameForApplicationURL:(NSURL *)appURL
{
    // displayNameAtPath: keeps ".app" if Finder is set to show all extensions
    NSString *name = [[NSFileManager defaultManager] displayNameAtPath:appURL.path];
    if ([name.pathExtension.lowercaseString isEqualToString:@"app"]) {
        name = name.stringByDeletingPathExtension;
    }
    return name;
}

+ (NSArray<NSURL *> *)installedEditorApplicationURLs
{
    NSWorkspace *workspace = [NSWorkspace sharedWorkspace];
    NSMutableDictionary<NSString *, NSURL *> *editorsByBundleID = [NSMutableDictionary dictionary];
    for (UTType *type in @[UTTypeShellScript, UTTypeScript, UTTypeSourceCode]) {
        for (NSURL *appURL in [workspace URLsForApplicationsToOpenContentType:type]) {
            NSBundle *bundle = [NSBundle bundleWithURL:appURL];
            NSString *bundleID = bundle.bundleIdentifier;
            if (bundleID.length == 0 || editorsByBundleID[bundleID]) {
                continue;
            }
            if ([self applicationIsInstalled:appURL] && [self applicationIsScriptEditor:bundle]) {
                editorsByBundleID[bundleID] = appURL;
            }
        }
    }
    // TextEdit only claims plain text but is always there
    NSURL *textEditURL = [workspace URLForApplicationWithBundleIdentifier:@"com.apple.TextEdit"];
    if (textEditURL && !editorsByBundleID[@"com.apple.TextEdit"]) {
        editorsByBundleID[@"com.apple.TextEdit"] = textEditURL;
    }
    return [editorsByBundleID.allValues sortedArrayUsingComparator:^NSComparisonResult(NSURL *a, NSURL *b) {
        return [[self displayNameForApplicationURL:a] localizedStandardCompare:[self displayNameForApplicationURL:b]];
    }];
}

+ (NSString *)filenameExtensionForScriptContents:(NSString *)contents
                        preferredApplicationURL:(NSURL *)preferredApplicationURL
{
    NSString *ext = [self rawExtensionForScriptContents:contents];
    // Preferred editor is always an editor — skip Terminal/PythonLauncher fallback.
    if (preferredApplicationURL != nil) {
        return ext;
    }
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

+ (NSURL *)scriptEditWorkspaceDirectoryURL
{
    // Stable Application Support folder so VS Code (and similar) can trust once.
    // Temp + per-PID/UUID paths always look "new" and stay Restricted.
    NSArray<NSURL *> *urls = [[NSFileManager defaultManager] URLsForDirectory:NSApplicationSupportDirectory
                                                                    inDomains:NSUserDomainMask];
    NSURL *appSupport = urls.firstObject ?: [NSURL fileURLWithPath:NSTemporaryDirectory() isDirectory:YES];
    return [[appSupport URLByAppendingPathComponent:@"MunkiAdmin" isDirectory:YES]
            URLByAppendingPathComponent:@"ExternalScriptEdit" isDirectory:YES];
}

+ (void)removeLeftoverScriptFiles
{
    /*
     Keep recent files: after a crash, a script file can hold edits that
     never made it to the pkginfo. Old ones are removed since pkginfo
     scripts can contain secrets.
     */
    static const NSTimeInterval maximumAge = 7 * 24 * 60 * 60;
    NSDate *cutoff = [NSDate dateWithTimeIntervalSinceNow:-maximumAge];
    NSFileManager *fileManager = [NSFileManager defaultManager];
    NSURL *directory = [self scriptEditWorkspaceDirectoryURL];
    NSArray<NSURL *> *files = [fileManager contentsOfDirectoryAtURL:directory
                                         includingPropertiesForKeys:@[NSURLContentModificationDateKey]
                                                            options:0
                                                              error:nil];
    for (NSURL *file in files) {
        NSDate *modified = nil;
        [file getResourceValue:&modified forKey:NSURLContentModificationDateKey error:nil];
        if (modified && [modified compare:cutoff] == NSOrderedDescending) {
            DDLogInfo(@"Keeping recent external script file %@", file.lastPathComponent);
            continue;
        }
        NSError *error = nil;
        if ([fileManager removeItemAtURL:file error:&error]) {
            DDLogInfo(@"Removed leftover external script file %@", file.lastPathComponent);
        } else {
            DDLogError(@"Could not remove leftover external script file %@: %@", file.path, error.localizedDescription);
        }
    }
}

+ (NSString *)shortHashTokenForString:(NSString *)string
{
    const char *cStr = [(string ?: @"") UTF8String];
    if (cStr == NULL) {
        cStr = "";
    }
    unsigned char digest[CC_SHA256_DIGEST_LENGTH];
    CC_SHA256(cStr, (CC_LONG)strlen(cStr), digest);
    return [NSString stringWithFormat:@"%02x%02x%02x%02x", digest[0], digest[1], digest[2], digest[3]];
}

- (nullable instancetype)initWithScriptKey:(NSString *)scriptKey
                                  contents:(NSString *)contents
                               packageName:(NSString *)packageName
                            packageVersion:(NSString *)packageVersion
                               uniqueToken:(NSString *)uniqueToken
                   preferredApplicationURL:(NSURL *)preferredApplicationURL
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
    
    NSURL *dir = [[self class] scriptEditWorkspaceDirectoryURL];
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
    // Tighten permissions if the directory already existed with a looser mode.
    [[NSFileManager defaultManager] setAttributes:@{NSFilePosixPermissions: @(S_IRUSR | S_IWUSR | S_IXUSR)}
                                     ofItemAtPath:dir.path
                                            error:nil];
    
    NSString *namePart = [[self class] sanitizePathComponent:packageName ?: @"" maxLength:40];
    if (namePart.length == 0) {
        namePart = @"package";
    }
    NSString *versionPart = [[self class] sanitizePathComponent:packageVersion ?: @"" maxLength:16];
    if (versionPart.length == 0) {
        versionPart = @"0";
    }
    NSString *keyPart = [[self class] sanitizePathComponent:scriptKey ?: @"script" maxLength:64];
    if (keyPart.length == 0) {
        keyPart = @"script";
    }
    // Disambiguate same name/version (and sanitization collisions) while keeping
    // a single trusted ExternalScriptEdit parent folder for VS Code.
    NSString *tokenSource = uniqueToken.length ? uniqueToken : [NSString stringWithFormat:@"%@\n%@\n%@", packageName ?: @"", packageVersion ?: @"", scriptKey ?: @""];
    NSString *tokenPart = [[self class] shortHashTokenForString:tokenSource];
    NSString *ext = [[self class] filenameExtensionForScriptContents:contents
                                            preferredApplicationURL:preferredApplicationURL];
    
    // Executor fallback may have chosen .txt — verify .txt itself isn't an executor.
    if (preferredApplicationURL == nil && [ext isEqualToString:@"txt"]) {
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
    
    if (preferredApplicationURL) {
        NSBundle *preferredBundle = [NSBundle bundleWithURL:preferredApplicationURL];
        _editorDisplayName = [preferredBundle objectForInfoDictionaryKey:@"CFBundleDisplayName"]
                          ?: [preferredBundle objectForInfoDictionaryKey:@"CFBundleName"]
                          ?: [preferredApplicationURL lastPathComponent];
    }
    
    NSString *filename = [NSString stringWithFormat:@"%@-%@__%@__%@.%@", namePart, versionPart, keyPart, tokenPart, ext];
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
    
    if (_editorDisplayName.length == 0) {
        UTType *openedType = [UTType typeWithFilenameExtension:ext];
        NSURL *appURL = openedType ? [[NSWorkspace sharedWorkspace] URLForApplicationToOpenContentType:openedType] : nil;
        if (appURL) {
            NSBundle *bundle = [NSBundle bundleWithURL:appURL];
            _editorDisplayName = [bundle objectForInfoDictionaryKey:@"CFBundleDisplayName"]
                              ?: [bundle objectForInfoDictionaryKey:@"CFBundleName"]
                              ?: [appURL lastPathComponent];
        }
    }
    
    return self;
}

- (void)dealloc
{
    [self invalidate];
}

- (BOOL)armWatchOnSessionQueue:(NSError * _Nullable __autoreleasing *)error
{
    // Cancel handler closes the FD captured at source creation — never close
    // self.watchFD here or a late cancel can close a newly opened FD after re-arm.
    if (self.vnodeSource) {
        self.watchFD = -1;
        dispatch_source_cancel(self.vnodeSource);
        self.vnodeSource = nil;
    } else if (self.watchFD >= 0) {
        close(self.watchFD);
        self.watchFD = -1;
    }
    
    int fd = open(self.fileURL.fileSystemRepresentation, O_EVTONLY | O_CLOEXEC | O_NOFOLLOW);
    if (fd < 0) {
        if (error) {
            *error = [NSError errorWithDomain:NSPOSIXErrorDomain code:errno userInfo:nil];
        }
        return NO;
    }
    self.watchFD = fd;
    int fdToClose = fd;
    
    unsigned long mask = DISPATCH_VNODE_DELETE | DISPATCH_VNODE_RENAME | DISPATCH_VNODE_REVOKE
                       | DISPATCH_VNODE_WRITE | DISPATCH_VNODE_EXTEND;
    dispatch_source_t source = dispatch_source_create(DISPATCH_SOURCE_TYPE_VNODE, (uintptr_t)fd, mask, self.sessionQueue);
    __weak typeof(self) weakSelf = self;
    dispatch_source_set_event_handler(source, ^{
        [weakSelf handleVnodeEvent:dispatch_source_get_data(source)];
    });
    dispatch_source_set_cancel_handler(source, ^{
        close(fdToClose);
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
            self.watchFD = -1;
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

/// Must run on sessionQueue. On success returns text (possibly equal to lastApplied).
/// On failure returns nil and optionally sets *outError for async notify.
- (NSString *)readFileContentsOnSessionQueueOrError:(NSError * _Nullable __autoreleasing *)outError
{
    NSData *data = [NSData dataWithContentsOfURL:self.fileURL options:NSDataReadingUncached error:nil];
    if (!data) {
        if (outError) {
            *outError = [NSError errorWithDomain:MAExternalScriptEditErrorDomain
                                            code:MAExternalScriptEditErrorIO
                                        userInfo:@{NSLocalizedDescriptionKey: @"Could not read the external script file."}];
        }
        return nil;
    }
    if (data.length > kMAExternalScriptMaxImportBytes) {
        if (outError) {
            *outError = [NSError errorWithDomain:MAExternalScriptEditErrorDomain
                                            code:MAExternalScriptEditErrorTooLarge
                                        userInfo:@{NSLocalizedDescriptionKey: @"File is too large to import (over 10 MB)."}];
        }
        return nil;
    }
    NSUInteger probeLen = MIN((NSUInteger)8192, data.length);
    const uint8_t *bytes = data.bytes;
    for (NSUInteger i = 0; i < probeLen; i++) {
        if (bytes[i] == 0) {
            if (outError) {
                *outError = [NSError errorWithDomain:MAExternalScriptEditErrorDomain
                                                code:MAExternalScriptEditErrorNotUTF8
                                            userInfo:@{NSLocalizedDescriptionKey: @"Could not read file (not UTF-8). Last in-app text kept."}];
            }
            return nil;
        }
    }
    NSString *text = [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding];
    if (!text) {
        if (outError) {
            *outError = [NSError errorWithDomain:MAExternalScriptEditErrorDomain
                                            code:MAExternalScriptEditErrorNotUTF8
                                        userInfo:@{NSLocalizedDescriptionKey: @"Could not read file (not UTF-8). Last in-app text kept."}];
        }
        return nil;
    }
    return text;
}

- (void)performReadAndNotify
{
    NSError *readError = nil;
    NSString *text = [self readFileContentsOnSessionQueueOrError:&readError];
    if (!text) {
        if (readError) {
            dispatch_async(dispatch_get_main_queue(), ^{
                if (!self.invalidated) {
                    [self.delegate externalScriptEditSession:self didFailToReadWithError:readError];
                }
            });
        }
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
    void (^completion)(NSRunningApplication *, NSError *) = ^(NSRunningApplication *app, NSError *openError) {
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
    };
    // Never pass nil as applicationURL — that API expects a concrete app.
    if (preferredApplicationURL) {
        [[NSWorkspace sharedWorkspace] openURLs:@[self.fileURL]
                           withApplicationAtURL:preferredApplicationURL
                                  configuration:config
                              completionHandler:completion];
    } else {
        [[NSWorkspace sharedWorkspace] openURL:self.fileURL
                                 configuration:config
                             completionHandler:completion];
    }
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
    if (preferredApplicationURL) {
        [[NSWorkspace sharedWorkspace] openURLs:@[self.fileURL]
                           withApplicationAtURL:preferredApplicationURL
                                  configuration:config
                              completionHandler:^(NSRunningApplication *app, NSError *openError) {
            (void)app;
            (void)openError;
        }];
    } else {
        [[NSWorkspace sharedWorkspace] openURL:self.fileURL
                                 configuration:config
                             completionHandler:^(NSRunningApplication *app, NSError *openError) {
            (void)app;
            (void)openError;
        }];
    }
}

- (NSString *)readContentsNow
{
    if (self.invalidated) {
        return nil;
    }
    __block NSString *text = nil;
    dispatch_sync(self.sessionQueue, ^{
        self.readGeneration++;
        NSError *readError = nil;
        text = [self readFileContentsOnSessionQueueOrError:&readError];
        if (text) {
            self.lastAppliedContents = text;
        }
        (void)readError;
    });
    return text;
}

- (void)invalidate
{
    if (self.invalidated) {
        return;
    }
    self.invalidated = YES;
    dispatch_block_t tearDown = ^{
        if (self.vnodeSource) {
            self.watchFD = -1;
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
