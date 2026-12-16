#import "ZipExtractor.h"
#import <zlib.h>

static uint16_t ReadU16LE(const uint8_t *p) {
    return (uint16_t)p[0] | ((uint16_t)p[1] << 8);
}

static uint32_t ReadU32LE(const uint8_t *p) {
    return (uint32_t)p[0] | ((uint32_t)p[1] << 8) | ((uint32_t)p[2] << 16) | ((uint32_t)p[3] << 24);
}

static NSError *MakeZipError(NSInteger code, NSString *msg) {
    return [NSError errorWithDomain:@"MLSkinManager.ZipExtractor"
                               code:code
                           userInfo:@{ NSLocalizedDescriptionKey: msg ?: @"ZIP error" }];
}

@implementation ZipExtractionResult
@end

@implementation ZipExtractor

+ (nullable NSString *)sanitizedRelativePath:(NSString *)rawName stripAssetsPrefix:(BOOL)stripAssets {
    if (rawName.length == 0) return nil;
    NSString *norm = [rawName stringByReplacingOccurrencesOfString:@"\\" withString:@"/"];
    if ([norm hasPrefix:@"/"] || [norm hasSuffix:@"/"]) return nil;
    if ([norm hasPrefix:@"__MACOSX/"] || [norm isEqualToString:@"__MACOSX"]) return nil;

    while ([norm hasPrefix:@"./"]) {
        norm = [norm substringFromIndex:2];
    }

    if (stripAssets) {
        NSArray<NSString *> *prefixes = @[
            @"Documents/dragon2017/assets/",
            @"dragon2017/assets/",
            @"assets/"
        ];
        for (NSString *prefix in prefixes) {
            if ([[norm lowercaseString] hasPrefix:[prefix lowercaseString]]) {
                norm = [norm substringFromIndex:prefix.length];
                break;
            }
        }
    }

    if (norm.length == 0) return nil;
    NSArray<NSString *> *parts = [norm pathComponents];
    NSMutableArray<NSString *> *cleanParts = [NSMutableArray arrayWithCapacity:parts.count];
    for (NSString *part in parts) {
        if (part.length == 0 || [part isEqualToString:@"."] || [part isEqualToString:@"/"] || [part isEqualToString:@".."] || [part isEqualToString:@"~"]) {
            if ([part isEqualToString:@".."] || [part isEqualToString:@"~"]) {
                return nil;
            }
            continue;
        }
        [cleanParts addObject:part];
    }
    if (cleanParts.count == 0) return nil;
    return [NSString pathWithComponents:cleanParts];
}

+ (nullable NSData *)inflateRawDeflate:(const uint8_t *)src
                        compressedSize:(uint32_t)compSize
                      uncompressedSize:(uint32_t)uncompSize
                                 error:(NSError **)error {
    z_stream strm;
    memset(&strm, 0, sizeof(strm));
    strm.next_in = (Bytef *)src;
    strm.avail_in = compSize;

    if (inflateInit2(&strm, -MAX_WBITS) != Z_OK) {
        if (error) *error = MakeZipError(10, @"zlib inflateInit2 failed");
        return nil;
    }

    NSMutableData *output = [NSMutableData dataWithCapacity:(uncompSize > 0 && uncompSize < 64 * 1024 * 1024) ? uncompSize : 4096];
    uint8_t buffer[65536];
    int status = Z_OK;

    do {
        strm.next_out = buffer;
        strm.avail_out = sizeof(buffer);
        status = inflate(&strm, Z_NO_FLUSH);
        if (status != Z_OK && status != Z_STREAM_END) {
            inflateEnd(&strm);
            if (error) *error = MakeZipError(11, [NSString stringWithFormat:@"zlib inflate failed (%d)", status]);
            return nil;
        }
        size_t produced = sizeof(buffer) - strm.avail_out;
        if (produced > 0) {
            [output appendBytes:buffer length:produced];
        }
    } while (status != Z_STREAM_END);

    inflateEnd(&strm);
    return output;
}

+ (nullable ZipExtractionResult *)extractZipAtPath:(NSString *)zipPath
                                       toDirectory:(NSString *)targetDir
                                   backupDirectory:(NSString *)backupDir
                                             error:(NSError * _Nullable * _Nullable)error {
    NSData *zipData = [NSData dataWithContentsOfFile:zipPath options:NSDataReadingMappedIfSafe error:error];
    if (!zipData || zipData.length < 22) {
        if (error && !*error) *error = MakeZipError(1, @"Invalid or empty ZIP archive.");
        return nil;
    }

    const uint8_t *bytes = (const uint8_t *)zipData.bytes;
    NSUInteger len = zipData.length;

    // Locate End of Central Directory signature 0x06054b50
    NSUInteger minSearch = (len > 65557) ? (len - 65557) : 0;
    NSInteger eocdOffset = -1;
    for (NSInteger i = (NSInteger)(len - 22); i >= (NSInteger)minSearch; i--) {
        if (bytes[i] == 0x50 && bytes[i + 1] == 0x4b && bytes[i + 2] == 0x05 && bytes[i + 3] == 0x06) {
            uint16_t commentLen = ReadU16LE(bytes + i + 20);
            if ((NSUInteger)i + 22 + commentLen == len) {
                eocdOffset = i;
                break;
            }
        }
    }

    if (eocdOffset < 0) {
        if (error) *error = MakeZipError(2, @"ZIP End of Central Directory not found.");
        return nil;
    }

    uint16_t totalEntries = ReadU16LE(bytes + eocdOffset + 10);
    uint32_t cdSize = ReadU32LE(bytes + eocdOffset + 12);
    uint32_t cdOffset = ReadU32LE(bytes + eocdOffset + 16);

    if ((uint64_t)cdOffset + (uint64_t)cdSize > len) {
        if (error) *error = MakeZipError(3, @"Corrupted ZIP central directory bounds.");
        return nil;
    }

    NSFileManager *fm = [NSFileManager defaultManager];
    NSString *stdTargetRoot = [targetDir stringByStandardizingPath];
    NSString *lastComp = [[stdTargetRoot lastPathComponent] lowercaseString];
    BOOL stripAssets = [lastComp isEqualToString:@"assets"];

    if (![fm createDirectoryAtPath:stdTargetRoot withIntermediateDirectories:YES attributes:nil error:error]) {
        return nil;
    }
    if (![fm createDirectoryAtPath:backupDir withIntermediateDirectories:YES attributes:nil error:error]) {
        return nil;
    }

    NSMutableArray<NSString *> *backedUp = [NSMutableArray array];
    NSMutableArray<NSString *> *added = [NSMutableArray array];
    NSUInteger extractedCount = 0;

    NSUInteger cursor = cdOffset;
    NSUInteger cdEnd = (NSUInteger)cdOffset + (NSUInteger)cdSize;

    for (uint16_t idx = 0; idx < totalEntries; idx++) {
        if (cursor + 46 > cdEnd || ReadU32LE(bytes + cursor) != 0x02014b50) {
            if (error) *error = MakeZipError(4, @"Invalid ZIP central directory entry.");
            return nil;
        }

        uint16_t method = ReadU16LE(bytes + cursor + 10);
        uint32_t compSize = ReadU32LE(bytes + cursor + 20);
        uint32_t uncompSize = ReadU32LE(bytes + cursor + 24);
        uint16_t nameLen = ReadU16LE(bytes + cursor + 28);
        uint16_t extraLen = ReadU16LE(bytes + cursor + 30);
        uint16_t commentLen = ReadU16LE(bytes + cursor + 32);
        uint32_t extAttr = ReadU32LE(bytes + cursor + 38);
        uint32_t localHeaderOffset = ReadU32LE(bytes + cursor + 42);

        if (cursor + 46 + nameLen + extraLen + commentLen > cdEnd) {
            if (error) *error = MakeZipError(5, @"Truncated ZIP central directory header.");
            return nil;
        }

        NSString *rawName = [[NSString alloc] initWithBytes:bytes + cursor + 46
                                                     length:nameLen
                                                   encoding:NSUTF8StringEncoding];
        if (!rawName) {
            rawName = [[NSString alloc] initWithBytes:bytes + cursor + 46
                                               length:nameLen
                                             encoding:NSISOLatin1StringEncoding];
        }

        cursor += 46 + nameLen + extraLen + commentLen;

        // Skip symlinks (POSIX S_IFLNK = 0120000)
        uint32_t unixMode = (extAttr >> 16) & 0170000;
        if (unixMode == 0120000) {
            continue;
        }

        NSString *relPath = [self sanitizedRelativePath:rawName stripAssetsPrefix:stripAssets];
        if (!relPath) {
            continue;
        }

        if ((uint64_t)localHeaderOffset + 30 > len || ReadU32LE(bytes + localHeaderOffset) != 0x04034b50) {
            if (error) *error = MakeZipError(6, @"Invalid ZIP local file header.");
            return nil;
        }

        uint16_t lfhNameLen = ReadU16LE(bytes + localHeaderOffset + 26);
        uint16_t lfhExtraLen = ReadU16LE(bytes + localHeaderOffset + 28);
        uint64_t payloadOffset = (uint64_t)localHeaderOffset + 30 + lfhNameLen + lfhExtraLen;
        if (payloadOffset + compSize > len) {
            if (error) *error = MakeZipError(7, @"ZIP entry payload exceeds file length.");
            return nil;
        }

        NSData *entryData = nil;
        if (method == 0) {
            entryData = [NSData dataWithBytesNoCopy:(void *)(bytes + payloadOffset) length:compSize freeWhenDone:NO];
        } else if (method == 8) {
            entryData = [self inflateRawDeflate:bytes + payloadOffset
                                 compressedSize:compSize
                               uncompressedSize:uncompSize
                                          error:error];
            if (!entryData) return nil;
        } else {
            if (error) *error = MakeZipError(8, [NSString stringWithFormat:@"Unsupported ZIP compression method: %u", method]);
            return nil;
        }

        NSString *destPath = [[stdTargetRoot stringByAppendingPathComponent:relPath] stringByStandardizingPath];
        NSString *prefixCheck = [stdTargetRoot hasSuffix:@"/"] ? stdTargetRoot : [stdTargetRoot stringByAppendingString:@"/"];
        if (![destPath hasPrefix:prefixCheck]) {
            continue;
        }

        NSString *destParent = [destPath stringByDeletingLastPathComponent];
        if (![fm createDirectoryAtPath:destParent withIntermediateDirectories:YES attributes:nil error:error]) {
            return nil;
        }

        if ([fm fileExistsAtPath:destPath]) {
            NSString *backupFile = [backupDir stringByAppendingPathComponent:relPath];
            NSString *backupParent = [backupFile stringByDeletingLastPathComponent];
            if (![fm createDirectoryAtPath:backupParent withIntermediateDirectories:YES attributes:nil error:error]) {
                return nil;
            }
            if (![fm fileExistsAtPath:backupFile]) {
                if (![fm copyItemAtPath:destPath toPath:backupFile error:error]) {
                    return nil;
                }
            }
            [backedUp addObject:relPath];
        } else {
            [added addObject:relPath];
        }

        if (![entryData writeToFile:destPath options:0 error:error]) {
            return nil;
        }
        extractedCount++;
    }

    if (extractedCount == 0) {
        if (error) *error = MakeZipError(9, @"No valid files found inside ZIP archive.");
        return nil;
    }

    ZipExtractionResult *res = [[ZipExtractionResult alloc] init];
    res.backedUpRelativePaths = [backedUp copy];
    res.addedRelativePaths = [added copy];
    res.extractedFileCount = extractedCount;
    return res;
}

@end
