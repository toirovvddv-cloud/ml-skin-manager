#import "FolderBridge.h"
#import "ZipExtractor.h"

static NSString * const kBookmarkKey = @"MLSkinManager.TargetFolderBookmark";
static NSString * const kLocalSkinsBookmarkKey = @"MLSkinManager.LocalSkinsBookmark";
static NSString * const kAppliedPacksKey = @"MLSkinManager.AppliedPackIDs";
static NSString * const kAppliedHistoryKey = @"MLSkinManager.AppliedHistory";

@interface FolderBridge ()
@property (nonatomic, strong, nullable) NSURL *activeScopedURL;
@property (nonatomic, assign) BOOL isAccessingResource;
@property (nonatomic, strong, nullable) NSURL *localSkinsScopedURL;
@property (nonatomic, assign) BOOL isAccessingLocalSkins;
@property (nonatomic, copy, nullable, readwrite) NSString *lastAccessNote;
@end

@implementation FolderBridge

+ (instancetype)shared {
    static FolderBridge *instance = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        instance = [[FolderBridge alloc] init];
        [instance restoreBookmarkKey:kBookmarkKey isLocalSkins:NO];
        [instance restoreBookmarkKey:kLocalSkinsBookmarkKey isLocalSkins:YES];
    });
    return instance;
}

- (void)dealloc {
    [self stopAccessForLocalSkins:NO];
    [self stopAccessForLocalSkins:YES];
}

- (void)stopAccessForLocalSkins:(BOOL)isLocalSkins {
    if (isLocalSkins) {
        if (self.localSkinsScopedURL && self.isAccessingLocalSkins) {
            [self.localSkinsScopedURL stopAccessingSecurityScopedResource];
        }
        self.localSkinsScopedURL = nil;
        self.isAccessingLocalSkins = NO;
    } else {
        if (self.activeScopedURL && self.isAccessingResource) {
            [self.activeScopedURL stopAccessingSecurityScopedResource];
        }
        self.activeScopedURL = nil;
        self.isAccessingResource = NO;
    }
}

- (nullable NSData *)createBookmarkForURL:(NSURL *)url error:(NSError * _Nullable * _Nullable)error {
    NSData *bm = [url bookmarkDataWithOptions:NSURLBookmarkCreationMinimalBookmark
                 includingResourceValuesForKeys:nil
                                  relativeToURL:nil
                                          error:error];
    if (!bm) {
        bm = [url bookmarkDataWithOptions:0
           includingResourceValuesForKeys:nil
                            relativeToURL:nil
                                    error:error];
    }
    return bm;
}

- (BOOL)restoreBookmarkKey:(NSString *)key isLocalSkins:(BOOL)isLocalSkins {
    NSData *bookmark = [[NSUserDefaults standardUserDefaults] dataForKey:key];
    if (!bookmark) return NO;

    BOOL stale = NO;
    NSError *err = nil;
    NSURL *url = [NSURL URLByResolvingBookmarkData:bookmark
                                           options:0
                                     relativeToURL:nil
                               bookmarkDataIsStale:&stale
                                             error:&err];
    if (!url || err) return NO;

    [self stopAccessForLocalSkins:isLocalSkins];
    BOOL started = [url startAccessingSecurityScopedResource];
    if (isLocalSkins) {
        self.localSkinsScopedURL = url;
        self.isAccessingLocalSkins = started;
    } else {
        self.activeScopedURL = url;
        self.isAccessingResource = started;
    }

    if (stale) {
        NSData *refreshed = [self createBookmarkForURL:url error:nil];
        if (refreshed) {
            [[NSUserDefaults standardUserDefaults] setObject:refreshed forKey:key];
        }
    }
    BOOL isDir = NO;
    return ([[NSFileManager defaultManager] fileExistsAtPath:url.path isDirectory:&isDir] && isDir) || started;
}

- (BOOL)saveFolderURL:(NSURL *)folderURL
          bookmarkKey:(NSString *)key
         isLocalSkins:(BOOL)isLocalSkins
                error:(NSError * _Nullable * _Nullable)error {
    if (!folderURL) {
        if (error) {
            *error = [NSError errorWithDomain:@"MLSkinManager.FolderBridge"
                                         code:99
                                     userInfo:@{ NSLocalizedDescriptionKey: @"No folder URL returned by picker." }];
        }
        return NO;
    }
    [self stopAccessForLocalSkins:isLocalSkins];
    if (!isLocalSkins) self.lastAccessNote = nil;

    BOOL started = [folderURL startAccessingSecurityScopedResource];
    BOOL isDir = NO;
    BOOL exists = folderURL.path.length > 0 && [[NSFileManager defaultManager] fileExistsAtPath:folderURL.path isDirectory:&isDir] && isDir;
    if (!started && !exists) {
        if (error) {
            *error = [NSError errorWithDomain:@"MLSkinManager.FolderBridge"
                                         code:98
                                     userInfo:@{ NSLocalizedDescriptionKey: @"Folder access was denied by iOS File Provider." }];
        }
        return NO;
    }

    NSError *bmErr = nil;
    NSData *bookmark = [self createBookmarkForURL:folderURL error:&bmErr];
    if (bookmark) {
        [[NSUserDefaults standardUserDefaults] setObject:bookmark forKey:key];
        [[NSUserDefaults standardUserDefaults] synchronize];
    } else if (!isLocalSkins) {
        // File Provider / cross-app containers may reject persistent bookmarks while still allowing session access
        self.lastAccessNote = bmErr.localizedDescription ?: @"Session access only";
    }

    if (isLocalSkins) {
        self.localSkinsScopedURL = folderURL;
        self.isAccessingLocalSkins = started;
    } else {
        self.activeScopedURL = folderURL;
        self.isAccessingResource = started;
    }
    return YES;
}

- (BOOL)savePickedFolderURL:(NSURL *)folderURL error:(NSError * _Nullable * _Nullable)error {
    return [self saveFolderURL:folderURL bookmarkKey:kBookmarkKey isLocalSkins:NO error:error];
}

- (void)clearSavedFolder {
    [self stopAccessForLocalSkins:NO];
    self.lastAccessNote = nil;
    [[NSUserDefaults standardUserDefaults] removeObjectForKey:kBookmarkKey];
}

- (nullable NSString *)localSkinsFolderPath {
    if (!self.localSkinsScopedURL) {
        [self restoreBookmarkKey:kLocalSkinsBookmarkKey isLocalSkins:YES];
    }
    return self.localSkinsScopedURL.path;
}

- (BOOL)saveLocalSkinsFolderURL:(NSURL *)folderURL error:(NSError * _Nullable * _Nullable)error {
    return [self saveFolderURL:folderURL bookmarkKey:kLocalSkinsBookmarkKey isLocalSkins:YES error:error];
}

- (void)clearLocalSkinsFolder {
    [self stopAccessForLocalSkins:YES];
    [[NSUserDefaults standardUserDefaults] removeObjectForKey:kLocalSkinsBookmarkKey];
}

- (BOOL)hasTargetFolderAccess {
    if (!self.activeScopedURL) {
        [self restoreBookmarkKey:kBookmarkKey isLocalSkins:NO];
    }
    NSString *target = [self resolvedTargetAssetsPath];
    if (target.length == 0) return NO;
    BOOL isDir = NO;
    if ([[NSFileManager defaultManager] fileExistsAtPath:target isDirectory:&isDir] && isDir) {
        return YES;
    }
    if (self.activeScopedURL.path.length > 0 &&
        [[NSFileManager defaultManager] fileExistsAtPath:self.activeScopedURL.path isDirectory:&isDir] && isDir) {
        return YES;
    }
    return self.isAccessingResource;
}

- (nullable NSString *)pickedDisplayPath {
    return self.activeScopedURL.lastPathComponent;
}

- (nullable NSString *)resolvedTargetAssetsPath {
    if (!self.activeScopedURL) {
        [self restoreBookmarkKey:kBookmarkKey isLocalSkins:NO];
    }
    NSString *basePath = self.activeScopedURL.path;
    if (basePath.length == 0) return nil;

    NSFileManager *fm = [NSFileManager defaultManager];
    NSArray<NSString *> *candidates = @[
        [basePath stringByAppendingPathComponent:@"Documents/dragon2017/assets"],
        [basePath stringByAppendingPathComponent:@"dragon2017/assets"],
        [basePath stringByAppendingPathComponent:@"assets"],
        basePath
    ];

    // Prefer an existing assets folder if user picked a parent like Mobile Legends or Documents
    for (NSUInteger i = 0; i < candidates.count - 1; i++) {
        BOOL isDir = NO;
        if ([fm fileExistsAtPath:candidates[i] isDirectory:&isDir] && isDir) {
            return candidates[i];
        }
    }
    return basePath;
}

- (NSString *)appSupportDirectoryPath {
    NSString *dir = NSSearchPathForDirectoriesInDomains(NSApplicationSupportDirectory, NSUserDomainMask, YES).firstObject;
    NSString *sub = [dir stringByAppendingPathComponent:@"MLSkinManager"];
    [[NSFileManager defaultManager] createDirectoryAtPath:sub withIntermediateDirectories:YES attributes:nil error:nil];
    return sub;
}

- (NSString *)stagingDirectoryPath {
    NSString *dir = [NSTemporaryDirectory() stringByAppendingPathComponent:@"MLSkinStaging"];
    [[NSFileManager defaultManager] createDirectoryAtPath:dir withIntermediateDirectories:YES attributes:nil error:nil];
    return dir;
}

- (NSString *)backupDirectoryForPackID:(NSString *)packID {
    NSCharacterSet *allowed = [NSCharacterSet alphanumericCharacterSet];
    NSMutableString *safe = [NSMutableString string];
    for (NSUInteger i = 0; i < packID.length; i++) {
        unichar c = [packID characterAtIndex:i];
        if ([allowed characterIsMember:c] || c == '-' || c == '_' || c == '.') {
            [safe appendFormat:@"%C", c];
        } else {
            [safe appendString:@"_"];
        }
    }
    if (safe.length == 0) [safe appendString:@"default"];
    return [[[self appSupportDirectoryPath] stringByAppendingPathComponent:@"Backups"] stringByAppendingPathComponent:safe];
}

- (BOOL)applyZipFileAtPath:(NSString *)zipPath
                 forPackID:(NSString *)packID
              filesApplied:(NSUInteger * _Nullable)filesAppliedOut
                     error:(NSError * _Nullable * _Nullable)error {
    NSString *targetDir = [self resolvedTargetAssetsPath];
    if (targetDir.length == 0) {
        if (error) {
            *error = [NSError errorWithDomain:@"MLSkinManager.FolderBridge"
                                         code:100
                                     userInfo:@{ NSLocalizedDescriptionKey: @"Target folder is not selected yet. Tap Pick Folder first." }];
        }
        return NO;
    }

    NSString *packBackupRoot = [self backupDirectoryForPackID:packID];
    NSString *filesBackupDir = [packBackupRoot stringByAppendingPathComponent:@"files"];
    NSString *manifestPath = [packBackupRoot stringByAppendingPathComponent:@"manifest.json"];

    ZipExtractionResult *res = [ZipExtractor extractZipAtPath:zipPath
                                                  toDirectory:targetDir
                                              backupDirectory:filesBackupDir
                                                        error:error];
    if (!res) return NO;

    // Merge with existing manifest if pack was applied before
    NSMutableSet<NSString *> *backedSet = [NSMutableSet setWithArray:res.backedUpRelativePaths];
    NSMutableSet<NSString *> *addedSet = [NSMutableSet setWithArray:res.addedRelativePaths];

    NSData *oldData = [NSData dataWithContentsOfFile:manifestPath];
    if (oldData) {
        NSDictionary *oldManifest = [NSJSONSerialization JSONObjectWithData:oldData options:0 error:nil];
        if ([oldManifest isKindOfClass:[NSDictionary class]]) {
            NSArray *oldBacked = oldManifest[@"backedUp"];
            NSArray *oldAdded = oldManifest[@"added"];
            if ([oldBacked isKindOfClass:[NSArray class]]) [backedSet addObjectsFromArray:oldBacked];
            if ([oldAdded isKindOfClass:[NSArray class]]) {
                for (NSString *a in oldAdded) {
                    if (![backedSet containsObject:a]) [addedSet addObject:a];
                }
            }
        }
    }

    NSDictionary *manifest = @{
        @"targetDir": targetDir,
        @"backedUp": backedSet.allObjects,
        @"added": addedSet.allObjects
    };
    NSData *jsonData = [NSJSONSerialization dataWithJSONObject:manifest options:NSJSONWritingPrettyPrinted error:nil];
    if (jsonData) {
        [jsonData writeToFile:manifestPath atomically:YES];
    }

    NSMutableArray *applied = [[self appliedPackIDs] mutableCopy];
    if (![applied containsObject:packID]) {
        [applied addObject:packID];
        [[NSUserDefaults standardUserDefaults] setObject:applied forKey:kAppliedPacksKey];
    }

    if (filesAppliedOut) *filesAppliedOut = res.extractedFileCount;
    return YES;
}

- (BOOL)restorePackID:(NSString *)packID error:(NSError * _Nullable * _Nullable)error {
    NSString *packBackupRoot = [self backupDirectoryForPackID:packID];
    NSString *filesBackupDir = [packBackupRoot stringByAppendingPathComponent:@"files"];
    NSString *manifestPath = [packBackupRoot stringByAppendingPathComponent:@"manifest.json"];

    NSData *data = [NSData dataWithContentsOfFile:manifestPath];
    if (!data) {
        if (error) {
            *error = [NSError errorWithDomain:@"MLSkinManager.FolderBridge"
                                         code:101
                                     userInfo:@{ NSLocalizedDescriptionKey: @"No backup manifest found for this pack." }];
        }
        return NO;
    }

    NSDictionary *manifest = [NSJSONSerialization JSONObjectWithData:data options:0 error:error];
    if (![manifest isKindOfClass:[NSDictionary class]]) return NO;

    NSString *targetDir = [self resolvedTargetAssetsPath] ?: manifest[@"targetDir"];
    if (targetDir.length == 0) {
        if (error) {
            *error = [NSError errorWithDomain:@"MLSkinManager.FolderBridge"
                                         code:102
                                     userInfo:@{ NSLocalizedDescriptionKey: @"Target folder access unavailable. Pick Folder again." }];
        }
        return NO;
    }

    NSFileManager *fm = [NSFileManager defaultManager];

    for (NSString *rel in (manifest[@"added"] ?: @[])) {
        NSString *p = [targetDir stringByAppendingPathComponent:rel];
        if ([fm fileExistsAtPath:p]) {
            [fm removeItemAtPath:p error:nil];
        }
    }

    for (NSString *rel in (manifest[@"backedUp"] ?: @[])) {
        NSString *src = [filesBackupDir stringByAppendingPathComponent:rel];
        NSString *dst = [targetDir stringByAppendingPathComponent:rel];
        if ([fm fileExistsAtPath:src]) {
            [fm createDirectoryAtPath:[dst stringByDeletingLastPathComponent] withIntermediateDirectories:YES attributes:nil error:nil];
            if ([fm fileExistsAtPath:dst]) {
                [fm removeItemAtPath:dst error:nil];
            }
            if (![fm copyItemAtPath:src toPath:dst error:error]) {
                return NO;
            }
        }
    }

    [fm removeItemAtPath:packBackupRoot error:nil];
    NSMutableArray *applied = [[self appliedPackIDs] mutableCopy];
    [applied removeObject:packID];
    [[NSUserDefaults standardUserDefaults] setObject:applied forKey:kAppliedPacksKey];
    return YES;
}

- (nullable NSDictionary<NSString *, NSArray<NSURL *> *> *)prepareExportGroupsForZipAtPath:(NSString *)zipPath
                                                                                  packID:(NSString *)packID
                                                                               exportDir:(NSString * _Nullable * _Nullable)exportDirOut
                                                                                   error:(NSError * _Nullable * _Nullable)error {
    NSString *docs = NSSearchPathForDirectoriesInDomains(NSDocumentDirectory, NSUserDomainMask, YES).firstObject;
    NSString *safeName = [[self backupDirectoryForPackID:packID] lastPathComponent];
    NSString *packRoot = [[docs stringByAppendingPathComponent:@"ReadyToApply"] stringByAppendingPathComponent:safeName];
    NSString *exportAssetsDir = [packRoot stringByAppendingPathComponent:@"assets"];
    NSString *tmpBackup = [[self stagingDirectoryPath] stringByAppendingPathComponent:@"_export_tmp_bak"];

    NSFileManager *fm = [NSFileManager defaultManager];
    [fm removeItemAtPath:packRoot error:nil];
    [fm removeItemAtPath:tmpBackup error:nil];

    ZipExtractionResult *res = [ZipExtractor extractZipAtPath:zipPath
                                                  toDirectory:exportAssetsDir
                                              backupDirectory:tmpBackup
                                                        error:error];
    [fm removeItemAtPath:tmpBackup error:nil];
    if (!res) return nil;

    NSMutableDictionary<NSString *, NSMutableArray<NSURL *> *> *groups = [NSMutableDictionary dictionary];
    NSDirectoryEnumerator *en = [fm enumeratorAtPath:exportAssetsDir];
    NSString *rel = nil;
    while ((rel = [en nextObject])) {
        NSString *full = [exportAssetsDir stringByAppendingPathComponent:rel];
        BOOL isDir = NO;
        if (![fm fileExistsAtPath:full isDirectory:&isDir] || isDir) continue;
        NSString *parentRel = [rel stringByDeletingLastPathComponent];
        if (parentRel.length == 0) parentRel = @"(assets root)";
        if (!groups[parentRel]) groups[parentRel] = [NSMutableArray array];
        [groups[parentRel] addObject:[NSURL fileURLWithPath:full]];
    }

    if (exportDirOut) *exportDirOut = exportAssetsDir;
    return [groups copy];
}

- (NSArray<NSString *> *)appliedPackIDs {
    NSArray *arr = [[NSUserDefaults standardUserDefaults] arrayForKey:kAppliedPacksKey];
    return [arr isKindOfClass:[NSArray class]] ? arr : @[];
}

- (NSArray<NSDictionary<NSString *, id> *> *)appliedHistory {
    NSArray *arr = [[NSUserDefaults standardUserDefaults] arrayForKey:kAppliedHistoryKey];
    return [arr isKindOfClass:[NSArray class]] ? arr : @[];
}

- (void)recordHistoryEntry:(NSDictionary<NSString *, id> *)entry {
    NSMutableArray *hist = [[self appliedHistory] mutableCopy];
    NSString *packID = entry[@"id"];
    if (packID.length > 0) {
        NSMutableArray *filtered = [NSMutableArray array];
        for (NSDictionary *item in hist) {
            if (![item[@"id"] isEqualToString:packID]) {
                [filtered addObject:item];
            }
        }
        hist = filtered;
    }
    [hist insertObject:entry atIndex:0];
    if (hist.count > 100) {
        [hist removeObjectsInRange:NSMakeRange(100, hist.count - 100)];
    }
    [[NSUserDefaults standardUserDefaults] setObject:hist forKey:kAppliedHistoryKey];
}

- (void)removeHistoryEntryAtIndex:(NSUInteger)index {
    NSMutableArray *hist = [[self appliedHistory] mutableCopy];
    if (index < hist.count) {
        [hist removeObjectAtIndex:index];
        [[NSUserDefaults standardUserDefaults] setObject:hist forKey:kAppliedHistoryKey];
    }
}

- (NSString *)cacheSizeFormatted {
    NSFileManager *fm = [NSFileManager defaultManager];
    NSString *staging = [self stagingDirectoryPath];
    NSDirectoryEnumerator *en = [fm enumeratorAtPath:staging];
    unsigned long long total = 0;
    NSString *rel = nil;
    while ((rel = [en nextObject])) {
        NSDictionary *attrs = [fm attributesOfItemAtPath:[staging stringByAppendingPathComponent:rel] error:nil];
        total += [attrs[NSFileSize] unsignedLongLongValue];
    }
    double mb = (double)total / (1024.0 * 1024.0);
    return [NSString stringWithFormat:@"%.1f MB", mb];
}

- (void)clearStagingCache {
    NSFileManager *fm = [NSFileManager defaultManager];
    NSString *staging = [self stagingDirectoryPath];
    [fm removeItemAtPath:staging error:nil];
    [fm createDirectoryAtPath:staging withIntermediateDirectories:YES attributes:nil error:nil];
}

@end
