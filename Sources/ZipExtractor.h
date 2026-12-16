#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

@interface ZipExtractionResult : NSObject
@property (nonatomic, copy) NSArray<NSString *> *backedUpRelativePaths;
@property (nonatomic, copy) NSArray<NSString *> *addedRelativePaths;
@property (nonatomic, assign) NSUInteger extractedFileCount;
@end

@interface ZipExtractor : NSObject

+ (nullable ZipExtractionResult *)extractZipAtPath:(NSString *)zipPath
                                       toDirectory:(NSString *)targetDir
                                   backupDirectory:(NSString *)backupDir
                                             error:(NSError * _Nullable * _Nullable)error;

@end

NS_ASSUME_NONNULL_END
