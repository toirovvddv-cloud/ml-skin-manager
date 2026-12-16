#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

@interface FolderBridge : NSObject

+ (instancetype)shared;

- (BOOL)hasTargetFolderAccess;
- (nullable NSString *)pickedDisplayPath;
- (nullable NSString *)resolvedTargetAssetsPath;

- (BOOL)savePickedFolderURL:(NSURL *)folderURL error:(NSError * _Nullable * _Nullable)error;
- (void)clearSavedFolder;

- (BOOL)applyZipFileAtPath:(NSString *)zipPath
                 forPackID:(NSString *)packID
              filesApplied:(NSUInteger * _Nullable)filesAppliedOut
                     error:(NSError * _Nullable * _Nullable)error;

- (BOOL)restorePackID:(NSString *)packID error:(NSError * _Nullable * _Nullable)error;

- (NSArray<NSString *> *)appliedPackIDs;
- (NSArray<NSDictionary<NSString *, id> *> *)appliedHistory;
- (void)recordHistoryEntry:(NSDictionary<NSString *, id> *)entry;
- (void)removeHistoryEntryAtIndex:(NSUInteger)index;

- (NSString *)stagingDirectoryPath;
- (NSString *)cacheSizeFormatted;
- (void)clearStagingCache;

@end

NS_ASSUME_NONNULL_END
