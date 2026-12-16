#import "FolderBridge.h"
#import "ZipExtractor.h"

static NSString * const kBookmarkKey = @"MLSkinManager.TargetFolderBookmark";
static NSString * const kAppliedPacksKey = @"MLSkinManager.AppliedPackIDs";
static NSString * const kAppliedHistoryKey = @"MLSkinManager.AppliedHistory";

@interface FolderBridge ()
@property (nonatomic, strong, nullable) NSURL *activeScopedURL;
@property (nonatomic, assign) BOOL isAccessingResource;
@end

@implementation FolderBridge

+ (instancetype)shared {
    static FolderBridge *instance = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        instance = [[FolderBridge alloc] init];
        [instance restoreSavedBookmarkIfAvailable];
    });
    return instance;
}

- (void)dealloc {
    [self stopCurrentAccess];
}

- (void)stopCurrentAccess {
    if (self.activeScopedURL && self.isAccessingResource) {
        [self.activeScopedURL stopAccessingSecurityScopedResource];
    }
    self.activeScopedURL = nil;
    self.isAccessingResource = NO;
}

- (BOOL)restoreSavedBookmarkIfAvailable {
    NSData *bookmark = [[NSUserDefaults standardUserDefaults] dataForKey:kBookmarkKey];
    if (!bookmark) return NO;

    BOOL stale = NO;
    NSError *err = nil;
    NSURL *url = [NSURL URLByResolvingBookmarkData:bookmark
                                           options:0
                                     relativeToURL:nil
                               bookmarkDataIsStale:&stale
                                             error:&err];
    if (!url || err) return NO;

    [self stopCurrentAccess];
    BOOL started = [url startAccessingSecurityScopedResource];
    self.activeScopedURL = url;
    self.isAccessingResource = started;

    if (stale) {
        NSData *refreshed = [url bookmarkDataWithOptions:0
                              includingResourceValuesForKeys:nil
                                               relativeToURL:nil
                                                       error:nil];
        if (refreshed) {
            [[NSUserDefaults standardUserDefaults] setObject:refreshed forKey:kBookmarkKey];
        }
    }
    return [[NSFileManager defaultManager] isWritableFileAtPath:url.path];
}

- (BOOL)savePickedFolderURL:(NSURL *)folderURL error:(NSError * _Nullable * _Nullable)error {
    if (!folderURL) return NO;
    [self stopCurrentAccess];

    BOOL started = [folderURL startAccessingSecurityScopedResource];
    NSData *bookmark = [folderURL bookmarkDataWithOptions:0
                           includingResourceValuesForKeys:nil
                                            relativeToURL:nil
                                                    error:error];
    if (!bookmark) {
        if (started) [folderURL stopAccessingSecurityScopedResource];
        return NO;
    }

    [[NSUserDefaults standardUserDefaults] setObject:bookmark forKey:kBookmarkKey];
    [[NSUserDefaults standardUserDefaults] synchronize];

    self.activeScopedURL = folderURL;
    self.isAccessingResource = started;
    return YES;
}

- (void)clearSavedFolder {
    [self stopCurrentAccess];
    [[NSUserDefaults standardUserDefaults] removeObjectForKey:kBookmarkKey];
}

- (BOOL)hasTargetFolderAccess {
    if (!self.activeScopedURL) {
        [self restoreSavedBookmarkIfAvailable];
    }
    NSString *target = [self resolvedTargetAssetsPath];
    if (!target) return NO;
    return [[NSFileManager defaultManager] isWritableFileAtPath:target] ||
           [[NSFileManager defaultManager] isWritableFileAtPath:self.activeScopedURL.path];
}

- (nullable NSString *)pickedDisplayPath {
    return self.activeScopedURL.lastPathComponent;
}

- (nullable NSString *)resolvedTargetAssetsPath {
    if (!self.activeScopedURL) {
        [self restoreSavedBookmarkIfAvailable];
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
