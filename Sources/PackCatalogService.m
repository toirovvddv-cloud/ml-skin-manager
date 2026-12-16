#import "PackCatalogService.h"

static NSString * const kDefaultRepoSlug = @"toirovvddv-cloud/ml-skin-manager";
static NSString * const kCatalogRepoKey = @"MLSkinManager.CatalogRepoSlug";

@implementation SkinPackItem
@end

@implementation PackCatalogService

+ (NSString *)currentRepoSlug {
    NSString *saved = [[NSUserDefaults standardUserDefaults] stringForKey:kCatalogRepoKey];
    NSString *trimmed = [saved stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    return (trimmed.length > 0 && [trimmed containsString:@"/"]) ? trimmed : kDefaultRepoSlug;
}

+ (void)setCurrentRepoSlug:(NSString *)slug {
    NSString *trimmed = [slug stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if (trimmed.length > 0 && [trimmed containsString:@"/"]) {
        [[NSUserDefaults standardUserDefaults] setObject:trimmed forKey:kCatalogRepoKey];
    } else {
        [[NSUserDefaults standardUserDefaults] removeObjectForKey:kCatalogRepoKey];
    }
}

+ (NSArray<NSString *> *)categories {
    return @[
        @"All",
        @"Hero Skin",
        @"Recall",
        @"Emote",
        @"Elimination",
        @"Custom Skin",
        @"Skin Replace",
        @"Collaboration",
        @"History"
    ];
}

+ (NSString *)categoryForZipName:(NSString *)name {
    NSString *lower = [name lowercaseString];
    if ([lower containsString:@"recall"]) return @"Recall";
    if ([lower containsString:@"emote"]) return @"Emote";
    if ([lower containsString:@"elim"] || [lower containsString:@"kill"]) return @"Elimination";
    if ([lower containsString:@"replace"] || [lower containsString:@"swap"]) return @"Skin Replace";
    if ([lower containsString:@"custom"]) return @"Custom Skin";

    NSArray<NSString *> *collabs = @[
        @"jjk", @"jujutsu", @"kof", @"naruto", @"transformer", @"sanrio",
        @"hellokitty", @"cinnamoroll", @"pompompurin", @"badtz", @"aot", @"titan",
        @"seiya", @"starwars", @"darth", @"yoda", @"obiwan", @"stormtrooper",
        @"ducati", @"aspirant", @"neobeast", @"mistbender", @"exorcist", @"collab"
    ];
    for (NSString *kw in collabs) {
        if ([lower containsString:kw]) return @"Collaboration";
    }
    return @"Hero Skin";
}

+ (NSDictionary<NSString *, NSArray<SkinPackItem *> *> *)groupAssets:(NSArray<NSDictionary<NSString *, NSString *> *> *)assets {
    NSMutableDictionary<NSString *, NSString *> *previewsByStem = [NSMutableDictionary dictionary];
    NSMutableArray<NSDictionary<NSString *, NSString *> *> *zips = [NSMutableArray array];

    for (NSDictionary<NSString *, NSString *> *asset in assets) {
        NSString *name = asset[@"name"];
        NSString *url = asset[@"url"];
        if (name.length == 0 || url.length == 0) continue;

        NSString *lower = [name lowercaseString];
        if ([lower hasSuffix:@".png"] || [lower hasSuffix:@".jpg"] || [lower hasSuffix:@".jpeg"]) {
            NSString *stem = [name stringByDeletingPathExtension];
            previewsByStem[stem] = url;
        } else if ([lower hasSuffix:@".zip"]) {
            // Keep purely cosmetic/skin asset packs
            if ([lower containsString:@"drone"] || [lower containsString:@"camera"]) {
                continue;
            }
            [zips addObject:asset];
        }
    }

    NSMutableDictionary<NSString *, NSMutableArray<SkinPackItem *> *> *grouped = [NSMutableDictionary dictionary];
    for (NSString *cat in [self categories]) {
        if (![cat isEqualToString:@"History"]) {
            grouped[cat] = [NSMutableArray array];
        }
    }

    for (NSDictionary<NSString *, NSString *> *zipAsset in zips) {
        NSString *zipName = zipAsset[@"name"];
        NSString *stem = [zipName stringByDeletingPathExtension];

        SkinPackItem *item = [[SkinPackItem alloc] init];
        item.packID = stem;
        item.displayName = [[stem stringByReplacingOccurrencesOfString:@"_" withString:@" "]
                            stringByReplacingOccurrencesOfString:@"." withString:@" · "];
        item.category = [self categoryForZipName:zipName];
        item.zipURL = zipAsset[@"url"];
        item.previewURL = previewsByStem[stem];
        if (!item.previewURL) {
            NSRange dotRange = [stem rangeOfString:@"."];
            if (dotRange.location != NSNotFound) {
                NSString *heroPrefix = [stem substringToIndex:dotRange.location];
                item.previewURL = previewsByStem[heroPrefix];
            }
        }

        [grouped[@"All"] addObject:item];
        [grouped[item.category] addObject:item];
    }

    NSSortDescriptor *byName = [NSSortDescriptor sortDescriptorWithKey:@"displayName" ascending:YES selector:@selector(localizedCaseInsensitiveCompare:)];
    NSMutableDictionary<NSString *, NSArray<SkinPackItem *> *> *finalDict = [NSMutableDictionary dictionary];
    for (NSString *key in grouped) {
        finalDict[key] = [grouped[key] sortedArrayUsingDescriptors:@[byName]];
    }
    return finalDict;
}

+ (NSDictionary<NSString *, NSArray<SkinPackItem *> *> *)loadLocalCatalogFromDirectories:(NSArray<NSString *> *)dirPaths {
    NSFileManager *fm = [NSFileManager defaultManager];
    NSMutableSet<NSString *> *seenNames = [NSMutableSet set];
    NSMutableArray<NSDictionary<NSString *, NSString *> *> *assets = [NSMutableArray array];

    for (NSString *root in dirPaths) {
        if (root.length == 0) continue;
        BOOL rootIsDir = NO;
        if (![fm fileExistsAtPath:root isDirectory:&rootIsDir] || !rootIsDir) continue;

        NSDirectoryEnumerator *en = [fm enumeratorAtPath:root];
        NSString *rel = nil;
        while ((rel = [en nextObject])) {
            if ([rel containsString:@"__MACOSX"] || [rel hasPrefix:@"Backups/"] || [rel hasPrefix:@"ReadyToApply/"]) continue;
            NSString *fullPath = [root stringByAppendingPathComponent:rel];
            BOOL isDir = NO;
            if (![fm fileExistsAtPath:fullPath isDirectory:&isDir] || isDir) continue;

            NSString *fname = [fullPath lastPathComponent];
            NSString *lower = [fname lowercaseString];
            BOOL wanted = [lower hasSuffix:@".zip"] || [lower hasSuffix:@".png"] || [lower hasSuffix:@".jpg"] || [lower hasSuffix:@".jpeg"];
            if (!wanted || [seenNames containsObject:fname]) continue;

            [seenNames addObject:fname];
            NSString *fileURL = [NSURL fileURLWithPath:fullPath].absoluteString;
            if (fileURL.length > 0) {
                [assets addObject:@{ @"name": fname, @"url": fileURL }];
            }
        }
    }
    return [self groupAssets:assets];
}

+ (void)fetchViaExpandedHTMLForSlug:(NSString *)repoSlug
                        completion:(void (^)(NSDictionary<NSString *, NSArray<SkinPackItem *> *> * _Nullable,
                                             NSString * _Nullable,
                                             NSError * _Nullable))completion {
    NSURL *latestURL = [NSURL URLWithString:[NSString stringWithFormat:@"https://github.com/%@/releases/latest", repoSlug]];
    NSMutableURLRequest *req = [NSMutableURLRequest requestWithURL:latestURL];
    [req setValue:@"Mozilla/5.0" forHTTPHeaderField:@"User-Agent"];

    NSURLSession *session = [NSURLSession sharedSession];
    [[session dataTaskWithRequest:req completionHandler:^(NSData * _Nullable data, NSURLResponse * _Nullable response, NSError * _Nullable error) {
        NSHTTPURLResponse *latestHTTP = (NSHTTPURLResponse *)response;
        if (error || (latestHTTP && latestHTTP.statusCode >= 400)) {
            NSError *outErr = error ?: [NSError errorWithDomain:@"MLSkinManager.Catalog"
                                                           code:latestHTTP.statusCode
                                                       userInfo:@{ NSLocalizedDescriptionKey: [NSString stringWithFormat:@"%@ HTTP %ld", repoSlug, (long)latestHTTP.statusCode] }];
            dispatch_async(dispatch_get_main_queue(), ^{ completion(nil, nil, outErr); });
            return;
        }
        NSString *tag = response.URL.lastPathComponent;
        if (tag.length == 0 || [tag isEqualToString:@"latest"] || [tag isEqualToString:@"releases"]) {
            NSError *outErr = [NSError errorWithDomain:@"MLSkinManager.Catalog"
                                                  code:404
                                              userInfo:@{ NSLocalizedDescriptionKey: [NSString stringWithFormat:@"No releases in %@", repoSlug] }];
            dispatch_async(dispatch_get_main_queue(), ^{ completion(nil, nil, outErr); });
            return;
        }

        NSString *expStr = [NSString stringWithFormat:@"https://github.com/%@/releases/expanded_assets/%@", repoSlug, tag];
        NSMutableURLRequest *expReq = [NSMutableURLRequest requestWithURL:[NSURL URLWithString:expStr]];
        [expReq setValue:@"Mozilla/5.0" forHTTPHeaderField:@"User-Agent"];

        [[session dataTaskWithRequest:expReq completionHandler:^(NSData * _Nullable htmlData, NSURLResponse * _Nullable expResp, NSError * _Nullable expErr) {
            NSHTTPURLResponse *expHTTP = (NSHTTPURLResponse *)expResp;
            if (expErr || !htmlData || (expHTTP && expHTTP.statusCode >= 400)) {
                NSError *outErr = expErr ?: [NSError errorWithDomain:@"MLSkinManager.Catalog"
                                                                code:expHTTP ? expHTTP.statusCode : 3
                                                            userInfo:@{ NSLocalizedDescriptionKey: [NSString stringWithFormat:@"%@ expanded_assets HTTP %ld", repoSlug, (long)(expHTTP ? expHTTP.statusCode : 0)] }];
                dispatch_async(dispatch_get_main_queue(), ^{ completion(nil, nil, outErr); });
                return;
            }
            NSString *html = [[NSString alloc] initWithData:htmlData encoding:NSUTF8StringEncoding];
            if (!html) {
                dispatch_async(dispatch_get_main_queue(), ^{
                    completion(nil, nil, [NSError errorWithDomain:@"MLSkinManager.Catalog" code:2 userInfo:@{ NSLocalizedDescriptionKey: @"Failed to decode release HTML." }]);
                });
                return;
            }

            NSString *pattern = [NSString stringWithFormat:@"/%@/releases/download/[^\"\\s<>]+", [NSRegularExpression escapedPatternForString:repoSlug]];
            NSRegularExpression *rx = [NSRegularExpression regularExpressionWithPattern:pattern options:0 error:nil];
            NSArray<NSTextCheckingResult *> *matches = [rx matchesInString:html options:0 range:NSMakeRange(0, html.length)];

            NSMutableOrderedSet<NSString *> *seen = [NSMutableOrderedSet orderedSet];
            NSMutableArray<NSDictionary<NSString *, NSString *> *> *assets = [NSMutableArray array];
            for (NSTextCheckingResult *m in matches) {
                NSString *rel = [html substringWithRange:m.range];
                if ([seen containsObject:rel]) continue;
                [seen addObject:rel];
                NSString *fname = [[rel lastPathComponent] stringByRemovingPercentEncoding] ?: [rel lastPathComponent];
                NSString *fullURL = [@"https://github.com" stringByAppendingString:rel];
                [assets addObject:@{ @"name": fname, @"url": fullURL }];
            }

            NSDictionary *grouped = [self groupAssets:assets];
            dispatch_async(dispatch_get_main_queue(), ^{
                completion(grouped, tag, nil);
            });
        }] resume];
    }] resume];
}

+ (void)fetchCatalogWithCompletion:(void (^)(NSDictionary<NSString *, NSArray<SkinPackItem *> *> * _Nullable grouped,
                                             NSString * _Nullable releaseTag,
                                             NSError * _Nullable error))completion {
    NSString *repoSlug = [self currentRepoSlug];
    NSURL *apiURL = [NSURL URLWithString:[NSString stringWithFormat:@"https://api.github.com/repos/%@/releases/latest", repoSlug]];
    NSMutableURLRequest *req = [NSMutableURLRequest requestWithURL:apiURL];
    [req setValue:@"application/vnd.github+json" forHTTPHeaderField:@"Accept"];
    [req setValue:@"MLSkinManager-iOS" forHTTPHeaderField:@"User-Agent"];
    req.timeoutInterval = 15.0;

    [[[NSURLSession sharedSession] dataTaskWithRequest:req completionHandler:^(NSData * _Nullable data, NSURLResponse * _Nullable response, NSError * _Nullable error) {
        NSHTTPURLResponse *http = (NSHTTPURLResponse *)response;
        if (error || !data || http.statusCode != 200) {
            // Fallback to web expanded_assets HTML when GitHub API fails or rate-limits
            [self fetchViaExpandedHTMLForSlug:repoSlug completion:completion];
            return;
        }

        NSDictionary *json = [NSJSONSerialization JSONObjectWithData:data options:0 error:nil];
        NSArray *rawAssets = [json isKindOfClass:[NSDictionary class]] ? json[@"assets"] : nil;
        if (![rawAssets isKindOfClass:[NSArray class]] || rawAssets.count == 0) {
            [self fetchViaExpandedHTMLForSlug:repoSlug completion:completion];
            return;
        }

        NSMutableArray<NSDictionary<NSString *, NSString *> *> *assets = [NSMutableArray arrayWithCapacity:rawAssets.count];
        for (NSDictionary *a in rawAssets) {
            if (![a isKindOfClass:[NSDictionary class]]) continue;
            NSString *name = a[@"name"];
            NSString *url = a[@"browser_download_url"];
            if (name.length && url.length) {
                [assets addObject:@{ @"name": name, @"url": url }];
            }
        }
        NSString *tag = [json[@"tag_name"] isKindOfClass:[NSString class]] ? json[@"tag_name"] : @"latest";
        NSDictionary *grouped = [self groupAssets:assets];
        dispatch_async(dispatch_get_main_queue(), ^{
            completion(grouped, tag, nil);
        });
    }] resume];
}

@end
