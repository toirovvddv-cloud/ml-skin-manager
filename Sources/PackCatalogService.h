#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

@interface SkinPackItem : NSObject
@property (nonatomic, copy) NSString *packID;
@property (nonatomic, copy) NSString *displayName;
@property (nonatomic, copy) NSString *category;
@property (nonatomic, copy) NSString *zipURL;
@property (nonatomic, copy, nullable) NSString *previewURL;
@end

@interface PackCatalogService : NSObject

+ (NSArray<NSString *> *)categories;
+ (NSString *)currentRepoSlug;
+ (void)setCurrentRepoSlug:(NSString *)slug;
+ (NSDictionary<NSString *, NSArray<SkinPackItem *> *> *)loadLocalCatalogFromDirectories:(NSArray<NSString *> *)dirPaths;
+ (void)fetchCatalogWithCompletion:(void (^)(NSDictionary<NSString *, NSArray<SkinPackItem *> *> * _Nullable grouped,
                                             NSString * _Nullable releaseTag,
                                             NSError * _Nullable error))completion;

@end

NS_ASSUME_NONNULL_END
