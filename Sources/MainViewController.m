#import "MainViewController.h"
#import "FolderBridge.h"
#import "PackCatalogService.h"
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>

typedef NS_ENUM(NSInteger, PickerKind) {
    PickerKindTargetFolder = 1,
    PickerKindLocalZip = 2,
    PickerKindLocalSkinsFolder = 3,
    PickerKindExportFiles = 4
};

@interface MainViewController () <UITableViewDataSource, UITableViewDelegate, UITextFieldDelegate, UIDocumentPickerDelegate, NSURLSessionDownloadDelegate>

@property (nonatomic, strong) UILabel *titleLabel;
@property (nonatomic, strong) UILabel *folderStatusLabel;
@property (nonatomic, strong) UIButton *pickFolderButton;
@property (nonatomic, strong) UIButton *localZipButton;
@property (nonatomic, strong) UIButton *refreshButton;
@property (nonatomic, strong) UIButton *cacheButton;

@property (nonatomic, strong) UIScrollView *categoryScroll;
@property (nonatomic, strong) NSArray<UIButton *> *categoryButtons;
@property (nonatomic, strong) UITextField *searchField;
@property (nonatomic, strong) UITableView *tableView;

@property (nonatomic, strong) UIView *bottomDock;
@property (nonatomic, strong) UIImageView *selectedPreviewView;
@property (nonatomic, strong) UILabel *selectedTitleLabel;
@property (nonatomic, strong) UILabel *statusLabel;
@property (nonatomic, strong) UIProgressView *progressView;
@property (nonatomic, strong) UIButton *applyButton;
@property (nonatomic, strong) UIButton *restoreButton;

@property (nonatomic, copy) NSDictionary<NSString *, NSArray<SkinPackItem *> *> *groupedPacks;
@property (nonatomic, copy) NSArray<SkinPackItem *> *visiblePacks;
@property (nonatomic, copy) NSArray<NSDictionary<NSString *, id> *> *visibleHistory;
@property (nonatomic, assign) NSInteger selectedCategoryIndex;
@property (nonatomic, strong, nullable) SkinPackItem *selectedPack;
@property (nonatomic, copy, nullable) NSDictionary<NSString *, id> *selectedHistoryEntry;

@property (nonatomic, strong) NSCache<NSString *, UIImage *> *imageCache;
@property (nonatomic, assign) PickerKind activePickerKind;
@property (nonatomic, assign) BOOL isBusy;

@property (nonatomic, strong, nullable) NSURLSession *downloadSession;
@property (nonatomic, strong, nullable) SkinPackItem *downloadingPack;
@property (nonatomic, assign) BOOL pendingExportOnly;
@property (nonatomic, strong, nullable) NSDictionary<NSString *, NSArray<NSURL *> *> *lastExportGroups;
@property (nonatomic, copy, nullable) NSString *lastExportDisplayName;
@property (nonatomic, copy, nullable) NSString *lastExportSelectedDir;
@property (nonatomic, strong) NSMutableSet<NSString *> *exportedGroupDirs;

@end

@implementation MainViewController

- (UIStatusBarStyle)preferredStatusBarStyle {
    return UIStatusBarStyleLightContent;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.view.backgroundColor = [UIColor colorWithRed:0.06 green:0.07 blue:0.10 alpha:1.0];
    self.imageCache = [[NSCache alloc] init];
    self.imageCache.countLimit = 150;
    self.groupedPacks = @{};
    self.visiblePacks = @[];
    self.visibleHistory = @[];
    self.selectedCategoryIndex = 0;

    NSURLSessionConfiguration *cfg = [NSURLSessionConfiguration defaultSessionConfiguration];
    cfg.timeoutIntervalForRequest = 30.0;
    self.downloadSession = [NSURLSession sessionWithConfiguration:cfg delegate:self delegateQueue:[NSOperationQueue mainQueue]];

    [self buildUI];
    [self refreshFolderBadge];
    [self fetchCatalog];
}

#pragma mark - UI Construction

- (UIButton *)makePillButtonWithTitle:(NSString *)title bg:(UIColor *)bg {
    UIButton *btn = [UIButton buttonWithType:UIButtonTypeSystem];
    btn.translatesAutoresizingMaskIntoConstraints = NO;
    btn.backgroundColor = bg;
    [btn setTitle:title forState:UIControlStateNormal];
    [btn setTitleColor:[UIColor whiteColor] forState:UIControlStateNormal];
    btn.titleLabel.font = [UIFont systemFontOfSize:13 weight:UIFontWeightSemibold];
    btn.layer.cornerRadius = 10.0;
    btn.contentEdgeInsets = UIEdgeInsetsMake(7, 11, 7, 11);
    return btn;
}

- (void)buildUI {
    UILayoutGuide *safe = self.view.safeAreaLayoutGuide;

    self.titleLabel = [[UILabel alloc] init];
    self.titleLabel.translatesAutoresizingMaskIntoConstraints = NO;
    self.titleLabel.text = @"ML SKIN MANAGER";
    self.titleLabel.font = [UIFont systemFontOfSize:20 weight:UIFontWeightHeavy];
    self.titleLabel.textColor = [UIColor whiteColor];
    [self.view addSubview:self.titleLabel];

    self.refreshButton = [self makePillButtonWithTitle:@"↻" bg:[UIColor colorWithWhite:1.0 alpha:0.10]];
    [self.refreshButton addTarget:self action:@selector(onRefreshTapped) forControlEvents:UIControlEventTouchUpInside];
    [self.view addSubview:self.refreshButton];

    self.cacheButton = [self makePillButtonWithTitle:@"Tools" bg:[UIColor colorWithWhite:1.0 alpha:0.10]];
    [self.cacheButton addTarget:self action:@selector(onToolsTapped) forControlEvents:UIControlEventTouchUpInside];
    [self.view addSubview:self.cacheButton];

    self.folderStatusLabel = [[UILabel alloc] init];
    self.folderStatusLabel.translatesAutoresizingMaskIntoConstraints = NO;
    self.folderStatusLabel.font = [UIFont systemFontOfSize:12 weight:UIFontWeightMedium];
    self.folderStatusLabel.textColor = [UIColor colorWithWhite:0.75 alpha:1.0];
    self.folderStatusLabel.numberOfLines = 1;
    self.folderStatusLabel.lineBreakMode = NSLineBreakByTruncatingMiddle;
    [self.view addSubview:self.folderStatusLabel];

    self.pickFolderButton = [self makePillButtonWithTitle:@"Pick Folder" bg:[UIColor colorWithRed:0.18 green:0.46 blue:0.96 alpha:1.0]];
    [self.pickFolderButton addTarget:self action:@selector(onPickFolderTapped) forControlEvents:UIControlEventTouchUpInside];
    [self.view addSubview:self.pickFolderButton];

    self.localZipButton = [self makePillButtonWithTitle:@"Local ZIP" bg:[UIColor colorWithRed:0.35 green:0.27 blue:0.78 alpha:1.0]];
    [self.localZipButton addTarget:self action:@selector(onLocalZipTapped) forControlEvents:UIControlEventTouchUpInside];
    [self.view addSubview:self.localZipButton];

    self.categoryScroll = [[UIScrollView alloc] init];
    self.categoryScroll.translatesAutoresizingMaskIntoConstraints = NO;
    self.categoryScroll.showsHorizontalScrollIndicator = NO;
    [self.view addSubview:self.categoryScroll];

    UIStackView *catStack = [[UIStackView alloc] init];
    catStack.translatesAutoresizingMaskIntoConstraints = NO;
    catStack.axis = UILayoutConstraintAxisHorizontal;
    catStack.spacing = 8.0;
    [self.categoryScroll addSubview:catStack];

    NSMutableArray<UIButton *> *catBtns = [NSMutableArray array];
    NSArray<NSString *> *cats = [PackCatalogService categories];
    for (NSUInteger i = 0; i < cats.count; i++) {
        UIButton *cb = [self makePillButtonWithTitle:cats[i] bg:[UIColor colorWithWhite:1.0 alpha:0.08]];
        cb.tag = (NSInteger)i;
        [cb addTarget:self action:@selector(onCategoryTapped:) forControlEvents:UIControlEventTouchUpInside];
        [catStack addArrangedSubview:cb];
        [catBtns addObject:cb];
    }
    self.categoryButtons = [catBtns copy];

    self.searchField = [[UITextField alloc] init];
    self.searchField.translatesAutoresizingMaskIntoConstraints = NO;
    self.searchField.backgroundColor = [UIColor colorWithWhite:1.0 alpha:0.08];
    self.searchField.textColor = [UIColor whiteColor];
    self.searchField.tintColor = [UIColor colorWithRed:0.35 green:0.75 blue:1.0 alpha:1.0];
    self.searchField.font = [UIFont systemFontOfSize:14 weight:UIFontWeightRegular];
    self.searchField.layer.cornerRadius = 10.0;
    self.searchField.attributedPlaceholder = [[NSAttributedString alloc] initWithString:@"Search hero or skin..."
                                                                             attributes:@{ NSForegroundColorAttributeName: [UIColor colorWithWhite:0.55 alpha:1.0] }];
    self.searchField.clearButtonMode = UITextFieldViewModeWhileEditing;
    self.searchField.returnKeyType = UIReturnKeyDone;
    self.searchField.delegate = self;
    UIView *leftPad = [[UIView alloc] initWithFrame:CGRectMake(0, 0, 12, 36)];
    self.searchField.leftView = leftPad;
    self.searchField.leftViewMode = UITextFieldViewModeAlways;
    [self.searchField addTarget:self action:@selector(onSearchChanged) forControlEvents:UIControlEventEditingChanged];
    [self.view addSubview:self.searchField];

    self.tableView = [[UITableView alloc] initWithFrame:CGRectZero style:UITableViewStylePlain];
    self.tableView.translatesAutoresizingMaskIntoConstraints = NO;
    self.tableView.backgroundColor = [UIColor colorWithWhite:1.0 alpha:0.04];
    self.tableView.layer.cornerRadius = 14.0;
    self.tableView.separatorColor = [UIColor colorWithWhite:1.0 alpha:0.08];
    self.tableView.dataSource = self;
    self.tableView.delegate = self;
    self.tableView.keyboardDismissMode = UIScrollViewKeyboardDismissModeOnDrag;
    [self.view addSubview:self.tableView];

    self.bottomDock = [[UIView alloc] init];
    self.bottomDock.translatesAutoresizingMaskIntoConstraints = NO;
    self.bottomDock.backgroundColor = [UIColor colorWithRed:0.10 green:0.12 blue:0.17 alpha:1.0];
    self.bottomDock.layer.cornerRadius = 16.0;
    self.bottomDock.layer.borderWidth = 1.0;
    self.bottomDock.layer.borderColor = [UIColor colorWithWhite:1.0 alpha:0.12].CGColor;
    [self.view addSubview:self.bottomDock];

    self.selectedPreviewView = [[UIImageView alloc] init];
    self.selectedPreviewView.translatesAutoresizingMaskIntoConstraints = NO;
    self.selectedPreviewView.contentMode = UIViewContentModeScaleAspectFill;
    self.selectedPreviewView.clipsToBounds = YES;
    self.selectedPreviewView.layer.cornerRadius = 10.0;
    self.selectedPreviewView.backgroundColor = [UIColor colorWithWhite:1.0 alpha:0.08];
    [self.bottomDock addSubview:self.selectedPreviewView];

    self.selectedTitleLabel = [[UILabel alloc] init];
    self.selectedTitleLabel.translatesAutoresizingMaskIntoConstraints = NO;
    self.selectedTitleLabel.text = @"Select a pack above";
    self.selectedTitleLabel.font = [UIFont systemFontOfSize:14 weight:UIFontWeightBold];
    self.selectedTitleLabel.textColor = [UIColor whiteColor];
    [self.bottomDock addSubview:self.selectedTitleLabel];

    self.statusLabel = [[UILabel alloc] init];
    self.statusLabel.translatesAutoresizingMaskIntoConstraints = NO;
    self.statusLabel.text = @"Ready";
    self.statusLabel.font = [UIFont systemFontOfSize:12 weight:UIFontWeightMedium];
    self.statusLabel.textColor = [UIColor colorWithRed:0.58 green:0.84 blue:1.0 alpha:1.0];
    [self.bottomDock addSubview:self.statusLabel];

    self.progressView = [[UIProgressView alloc] initWithProgressViewStyle:UIProgressViewStyleDefault];
    self.progressView.translatesAutoresizingMaskIntoConstraints = NO;
    self.progressView.progressTintColor = [UIColor colorWithRed:0.20 green:0.78 blue:0.55 alpha:1.0];
    self.progressView.trackTintColor = [UIColor colorWithWhite:1.0 alpha:0.12];
    self.progressView.progress = 0.0f;
    [self.bottomDock addSubview:self.progressView];

    self.applyButton = [self makePillButtonWithTitle:@"Apply" bg:[UIColor colorWithRed:0.13 green:0.70 blue:0.45 alpha:1.0]];
    self.applyButton.titleLabel.font = [UIFont systemFontOfSize:14 weight:UIFontWeightBold];
    [self.applyButton addTarget:self action:@selector(onApplyTapped) forControlEvents:UIControlEventTouchUpInside];
    [self.bottomDock addSubview:self.applyButton];

    self.restoreButton = [self makePillButtonWithTitle:@"Restore" bg:[UIColor colorWithRed:0.78 green:0.25 blue:0.30 alpha:1.0]];
    self.restoreButton.titleLabel.font = [UIFont systemFontOfSize:14 weight:UIFontWeightBold];
    [self.restoreButton addTarget:self action:@selector(onRestoreTapped) forControlEvents:UIControlEventTouchUpInside];
    [self.bottomDock addSubview:self.restoreButton];

    NSMutableArray<NSLayoutConstraint *> *constraints = [@[
        [self.titleLabel.topAnchor constraintEqualToAnchor:safe.topAnchor constant:8],
        [self.titleLabel.leadingAnchor constraintEqualToAnchor:safe.leadingAnchor constant:14],

        [self.refreshButton.centerYAnchor constraintEqualToAnchor:self.titleLabel.centerYAnchor],
        [self.refreshButton.trailingAnchor constraintEqualToAnchor:self.cacheButton.leadingAnchor constant:-6],
        [self.cacheButton.centerYAnchor constraintEqualToAnchor:self.titleLabel.centerYAnchor],
        [self.cacheButton.trailingAnchor constraintEqualToAnchor:safe.trailingAnchor constant:-14],

        [self.pickFolderButton.topAnchor constraintEqualToAnchor:self.titleLabel.bottomAnchor constant:8],
        [self.pickFolderButton.leadingAnchor constraintEqualToAnchor:safe.leadingAnchor constant:14],
        [self.localZipButton.centerYAnchor constraintEqualToAnchor:self.pickFolderButton.centerYAnchor],
        [self.localZipButton.leadingAnchor constraintEqualToAnchor:self.pickFolderButton.trailingAnchor constant:8],

        [self.folderStatusLabel.centerYAnchor constraintEqualToAnchor:self.pickFolderButton.centerYAnchor],
        [self.folderStatusLabel.leadingAnchor constraintEqualToAnchor:self.localZipButton.trailingAnchor constant:8],
        [self.folderStatusLabel.trailingAnchor constraintEqualToAnchor:safe.trailingAnchor constant:-14],

        [self.categoryScroll.topAnchor constraintEqualToAnchor:self.pickFolderButton.bottomAnchor constant:8],
        [self.categoryScroll.leadingAnchor constraintEqualToAnchor:safe.leadingAnchor constant:14],
        [self.categoryScroll.trailingAnchor constraintEqualToAnchor:safe.trailingAnchor constant:-14],
        [self.categoryScroll.heightAnchor constraintEqualToConstant:32],

        [catStack.topAnchor constraintEqualToAnchor:self.categoryScroll.topAnchor],
        [catStack.bottomAnchor constraintEqualToAnchor:self.categoryScroll.bottomAnchor],
        [catStack.leadingAnchor constraintEqualToAnchor:self.categoryScroll.leadingAnchor],
        [catStack.trailingAnchor constraintEqualToAnchor:self.categoryScroll.trailingAnchor],
        [catStack.heightAnchor constraintEqualToAnchor:self.categoryScroll.heightAnchor],

        [self.searchField.topAnchor constraintEqualToAnchor:self.categoryScroll.bottomAnchor constant:8],
        [self.searchField.leadingAnchor constraintEqualToAnchor:safe.leadingAnchor constant:14],
        [self.searchField.trailingAnchor constraintEqualToAnchor:safe.trailingAnchor constant:-14],
        [self.searchField.heightAnchor constraintEqualToConstant:34],

        [self.tableView.topAnchor constraintEqualToAnchor:self.searchField.bottomAnchor constant:8],
        [self.tableView.leadingAnchor constraintEqualToAnchor:safe.leadingAnchor constant:14],
        [self.tableView.trailingAnchor constraintEqualToAnchor:safe.trailingAnchor constant:-14],
        [self.tableView.bottomAnchor constraintEqualToAnchor:self.bottomDock.topAnchor constant:-8],

        [self.bottomDock.leadingAnchor constraintEqualToAnchor:safe.leadingAnchor constant:14],
        [self.bottomDock.trailingAnchor constraintEqualToAnchor:safe.trailingAnchor constant:-14],
        [self.bottomDock.bottomAnchor constraintEqualToAnchor:safe.bottomAnchor constant:-8],

        [self.selectedPreviewView.topAnchor constraintEqualToAnchor:self.bottomDock.topAnchor constant:10],
        [self.selectedPreviewView.leadingAnchor constraintEqualToAnchor:self.bottomDock.leadingAnchor constant:10],
        [self.selectedPreviewView.widthAnchor constraintEqualToConstant:46],
        [self.selectedPreviewView.heightAnchor constraintEqualToConstant:46],

        [self.selectedTitleLabel.topAnchor constraintEqualToAnchor:self.selectedPreviewView.topAnchor constant:1],
        [self.selectedTitleLabel.leadingAnchor constraintEqualToAnchor:self.selectedPreviewView.trailingAnchor constant:10],
        [self.selectedTitleLabel.trailingAnchor constraintEqualToAnchor:self.bottomDock.trailingAnchor constant:-10],

        [self.statusLabel.topAnchor constraintEqualToAnchor:self.selectedTitleLabel.bottomAnchor constant:3],
        [self.statusLabel.leadingAnchor constraintEqualToAnchor:self.selectedTitleLabel.leadingAnchor],
        [self.statusLabel.trailingAnchor constraintEqualToAnchor:self.selectedTitleLabel.trailingAnchor],

        [self.progressView.topAnchor constraintEqualToAnchor:self.statusLabel.bottomAnchor constant:5],
        [self.progressView.leadingAnchor constraintEqualToAnchor:self.selectedTitleLabel.leadingAnchor],
        [self.progressView.trailingAnchor constraintEqualToAnchor:self.selectedTitleLabel.trailingAnchor],

        [self.applyButton.topAnchor constraintEqualToAnchor:self.selectedPreviewView.bottomAnchor constant:10],
        [self.applyButton.leadingAnchor constraintEqualToAnchor:self.bottomDock.leadingAnchor constant:10],
        [self.applyButton.bottomAnchor constraintEqualToAnchor:self.bottomDock.bottomAnchor constant:-10],
        [self.applyButton.heightAnchor constraintEqualToConstant:36],

        [self.restoreButton.topAnchor constraintEqualToAnchor:self.applyButton.topAnchor],
        [self.restoreButton.leadingAnchor constraintEqualToAnchor:self.applyButton.trailingAnchor constant:10],
        [self.restoreButton.trailingAnchor constraintEqualToAnchor:self.bottomDock.trailingAnchor constant:-10],
        [self.restoreButton.bottomAnchor constraintEqualToAnchor:self.applyButton.bottomAnchor],
        [self.restoreButton.widthAnchor constraintEqualToAnchor:self.applyButton.widthAnchor]
    ] mutableCopy];

    [NSLayoutConstraint activateConstraints:constraints];

    [self updateCategoryStyles];
}

#pragma mark - State & Filtering

- (void)refreshFolderBadge {
    FolderBridge *bridge = [FolderBridge shared];
    if ([bridge hasTargetFolderAccess]) {
        NSString *resolved = [bridge resolvedTargetAssetsPath];
        NSString *tail = [[resolved stringByDeletingLastPathComponent] lastPathComponent];
        NSString *leaf = [resolved lastPathComponent];
        self.folderStatusLabel.text = [NSString stringWithFormat:@"Linked: %@/%@", tail, leaf];
        self.folderStatusLabel.textColor = [UIColor colorWithRed:0.35 green:0.92 blue:0.62 alpha:1.0];
    } else {
        self.folderStatusLabel.text = @"No folder linked";
        self.folderStatusLabel.textColor = [UIColor colorWithRed:1.0 green:0.62 blue:0.35 alpha:1.0];
    }
}

- (void)updateCategoryStyles {
    for (NSUInteger i = 0; i < self.categoryButtons.count; i++) {
        UIButton *b = self.categoryButtons[i];
        BOOL active = ((NSInteger)i == self.selectedCategoryIndex);
        b.backgroundColor = active
            ? [UIColor colorWithRed:0.18 green:0.46 blue:0.96 alpha:1.0]
            : [UIColor colorWithWhite:1.0 alpha:0.08];
    }
}

- (void)reloadFilteredList {
    NSString *cat = [PackCatalogService categories][self.selectedCategoryIndex];
    NSString *query = [[self.searchField.text ?: @"" stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]] lowercaseString];

    if ([cat isEqualToString:@"History"]) {
        NSArray<NSDictionary<NSString *, id> *> *allHist = [[FolderBridge shared] appliedHistory];
        if (query.length == 0) {
            self.visibleHistory = allHist;
        } else {
            NSMutableArray *filtered = [NSMutableArray array];
            for (NSDictionary *entry in allHist) {
                NSString *name = [entry[@"name"] ?: @"" lowercaseString];
                if ([name containsString:query]) [filtered addObject:entry];
            }
            self.visibleHistory = filtered;
        }
        self.visiblePacks = @[];
    } else {
        NSArray<SkinPackItem *> *base = self.groupedPacks[cat] ?: @[];
        if (query.length == 0) {
            self.visiblePacks = base;
        } else {
            NSMutableArray<SkinPackItem *> *filtered = [NSMutableArray array];
            for (SkinPackItem *item in base) {
                if ([[item.displayName lowercaseString] containsString:query] ||
                    [[item.packID lowercaseString] containsString:query]) {
                    [filtered addObject:item];
                }
            }
            self.visiblePacks = filtered;
        }
        self.visibleHistory = @[];
    }

    [self.tableView reloadData];
}

- (void)setStatus:(NSString *)text progress:(float)progress {
    self.statusLabel.text = text;
    self.progressView.progress = progress;
}

#pragma mark - Catalog Fetch

- (NSArray<NSString *> *)localCatalogDirectories {
    NSMutableArray<NSString *> *dirs = [NSMutableArray array];
    NSString *docs = NSSearchPathForDirectoriesInDomains(NSDocumentDirectory, NSUserDomainMask, YES).firstObject;
    if (docs.length > 0) [dirs addObject:docs];
    NSString *extra = [[FolderBridge shared] localSkinsFolderPath];
    if (extra.length > 0) [dirs addObject:extra];
    return dirs;
}

- (NSUInteger)loadLocalCatalogSynchronously {
    NSDictionary<NSString *, NSArray<SkinPackItem *> *> *localGrouped = [PackCatalogService loadLocalCatalogFromDirectories:[self localCatalogDirectories]];
    NSUInteger count = localGrouped[@"All"].count;
    if (count > 0) {
        self.groupedPacks = localGrouped;
        [self reloadFilteredList];
    }
    return count;
}

- (void)fetchCatalog {
    NSUInteger localCount = [self loadLocalCatalogSynchronously];
    if (localCount > 0) {
        [self setStatus:[NSString stringWithFormat:@"Loaded %lu local packs (checking GitHub...)", (unsigned long)localCount] progress:0.3f];
    } else {
        [self setStatus:@"Syncing packs from GitHub..." progress:0.2f];
    }

    __weak typeof(self) weakSelf = self;
    [PackCatalogService fetchCatalogWithCompletion:^(NSDictionary<NSString *,NSArray<SkinPackItem *> *> *grouped, NSString *tag, NSError *error) {
        __strong typeof(weakSelf) self = weakSelf;
        if (!self) return;
        NSUInteger remoteTotal = grouped[@"All"].count;
        if (error || !grouped || remoteTotal == 0) {
            NSUInteger fallbackLocal = [self loadLocalCatalogSynchronously];
            if (fallbackLocal > 0) {
                [self setStatus:[NSString stringWithFormat:@"Loaded %lu local packs (ZIP + PNG previews)", (unsigned long)fallbackLocal] progress:1.0f];
            } else {
                NSString *errMsg = error.localizedDescription ?: @"No release packs found";
                [self setStatus:[NSString stringWithFormat:@"Catalog: %@ (use Local ZIP or Tools)", errMsg] progress:0.0f];
            }
            return;
        }
        self.groupedPacks = grouped;
        [self setStatus:[NSString stringWithFormat:@"Synced %lu packs (release %@)", (unsigned long)remoteTotal, tag ?: @"latest"] progress:1.0f];
        [self reloadFilteredList];
    }];
}

#pragma mark - Actions

- (void)onRefreshTapped {
    if (!self.isBusy) [self fetchCatalog];
}

- (void)onCategoryTapped:(UIButton *)sender {
    self.selectedCategoryIndex = sender.tag;
    [self updateCategoryStyles];
    [self reloadFilteredList];
}

- (void)onSearchChanged {
    [self reloadFilteredList];
}

- (BOOL)textFieldShouldReturn:(UITextField *)textField {
    [textField resignFirstResponder];
    return YES;
}

- (void)onPickFolderTapped {
    self.activePickerKind = PickerKindTargetFolder;
    UIDocumentPickerViewController *picker = [[UIDocumentPickerViewController alloc] initForOpeningContentTypes:@[UTTypeFolder] asCopy:NO];
    picker.delegate = self;
    picker.allowsMultipleSelection = NO;
    [self presentViewController:picker animated:YES completion:nil];
}

- (void)onLocalZipTapped {
    if (self.isBusy) return;
    self.activePickerKind = PickerKindLocalZip;
    UIDocumentPickerViewController *picker = [[UIDocumentPickerViewController alloc] initForOpeningContentTypes:@[UTTypeZIP] asCopy:YES];
    picker.delegate = self;
    picker.allowsMultipleSelection = NO;
    [self presentViewController:picker animated:YES completion:nil];
}

- (void)onToolsTapped {
    FolderBridge *bridge = [FolderBridge shared];
    NSString *cacheText = [bridge cacheSizeFormatted];
    NSString *pathInfo = [bridge resolvedTargetAssetsPath] ?: @"Not linked";

    NSString *localPacksInfo = [bridge localSkinsFolderPath] ?: @"App Documents only";

    UIAlertController *sheet = [UIAlertController alertControllerWithTitle:@"Folder & Cache"
                                                                   message:[NSString stringWithFormat:@"Target: %@\nLocal packs: %@\nRepo: %@\nTemp cache: %@", pathInfo, localPacksInfo, [PackCatalogService currentRepoSlug], cacheText]
                                                            preferredStyle:UIAlertControllerStyleActionSheet];
    [sheet addAction:[UIAlertAction actionWithTitle:@"Link Local Skins Folder (ZIP + PNG)" style:UIAlertActionStyleDefault handler:^(UIAlertAction * _Nonnull action) {
        self.activePickerKind = PickerKindLocalSkinsFolder;
        UIDocumentPickerViewController *picker = [[UIDocumentPickerViewController alloc] initForOpeningContentTypes:@[UTTypeFolder] asCopy:NO];
        picker.delegate = self;
        picker.allowsMultipleSelection = NO;
        [self presentViewController:picker animated:YES completion:nil];
    }]];
    [sheet addAction:[UIAlertAction actionWithTitle:@"Change Catalog Repo" style:UIAlertActionStyleDefault handler:^(UIAlertAction * _Nonnull action) {
        [self promptCatalogRepoChange];
    }]];
    [sheet addAction:[UIAlertAction actionWithTitle:@"Clear Temp ZIP Cache" style:UIAlertActionStyleDefault handler:^(UIAlertAction * _Nonnull action) {
        [bridge clearStagingCache];
        [self setStatus:@"Temp cache cleared." progress:0.0f];
    }]];
    [sheet addAction:[UIAlertAction actionWithTitle:@"Unlink Target Folder" style:UIAlertActionStyleDestructive handler:^(UIAlertAction * _Nonnull action) {
        [bridge clearSavedFolder];
        [self refreshFolderBadge];
        [self setStatus:@"Target folder unlinked." progress:0.0f];
    }]];
    [sheet addAction:[UIAlertAction actionWithTitle:@"Cancel" style:UIAlertActionStyleCancel handler:nil]];
    sheet.popoverPresentationController.sourceView = self.cacheButton;
    sheet.popoverPresentationController.sourceRect = self.cacheButton.bounds;
    [self presentViewController:sheet animated:YES completion:nil];
}

- (void)onApplyTapped {
    if (self.isBusy) return;
    if (!self.selectedPack) {
        [self showAlertTitle:@"Select a Pack" message:@"Choose a skin pack from the list or use 'Local ZIP'."];
        return;
    }
    if (![[FolderBridge shared] hasTargetFolderAccess]) {
        UIAlertController *ac = [UIAlertController alertControllerWithTitle:@"Target Folder Not Linked"
                                                                    message:@"You can still unpack this skin to ReadyToApply and export its files per subfolder into Mobile Legends/Documents/dragon2017/assets."
                                                             preferredStyle:UIAlertControllerStyleAlert];
        [ac addAction:[UIAlertAction actionWithTitle:@"Prepare & Export" style:UIAlertActionStyleDefault handler:^(UIAlertAction * _Nonnull action) {
            [self startPackFlowExportOnly:YES];
        }]];
        [ac addAction:[UIAlertAction actionWithTitle:@"Pick Folder" style:UIAlertActionStyleDefault handler:^(UIAlertAction * _Nonnull action) {
            [self onPickFolderTapped];
        }]];
        [ac addAction:[UIAlertAction actionWithTitle:@"Cancel" style:UIAlertActionStyleCancel handler:nil]];
        [self presentViewController:ac animated:YES completion:nil];
        return;
    }
    [self startPackFlowExportOnly:NO];
}

- (void)startPackFlowExportOnly:(BOOL)exportOnly {
    NSURL *url = [NSURL URLWithString:self.selectedPack.zipURL];
    if (!url) return;

    if (url.isFileURL) {
        if (exportOnly) {
            [self exportLocalZipAtPath:url.path packID:self.selectedPack.packID displayName:self.selectedPack.displayName];
        } else {
            [self applyLocalZipAtPath:url.path packID:self.selectedPack.packID displayName:self.selectedPack.displayName];
        }
        return;
    }

    NSString *cachedZip = [[[FolderBridge shared] stagingDirectoryPath] stringByAppendingPathComponent:[NSString stringWithFormat:@"%@.zip", self.selectedPack.packID]];
    if ([[NSFileManager defaultManager] fileExistsAtPath:cachedZip]) {
        if (exportOnly) {
            [self exportLocalZipAtPath:cachedZip packID:self.selectedPack.packID displayName:self.selectedPack.displayName];
        } else {
            [self applyLocalZipAtPath:cachedZip packID:self.selectedPack.packID displayName:self.selectedPack.displayName];
        }
        return;
    }

    self.isBusy = YES;
    self.pendingExportOnly = exportOnly;
    self.downloadingPack = self.selectedPack;
    [self setStatus:[NSString stringWithFormat:@"Downloading %@...", self.selectedPack.displayName] progress:0.05f];
    NSURLSessionDownloadTask *task = [self.downloadSession downloadTaskWithURL:url];
    [task resume];
}

- (void)onRestoreTapped {
    if (self.isBusy) return;
    NSString *packID = self.selectedPack.packID ?: self.selectedHistoryEntry[@"id"];
    NSString *displayName = self.selectedPack.displayName ?: self.selectedHistoryEntry[@"name"];
    if (packID.length == 0) {
        [self showAlertTitle:@"Select a Pack" message:@"Select a previously applied pack to restore."];
        return;
    }

    self.isBusy = YES;
    [self setStatus:[NSString stringWithFormat:@"Restoring %@...", displayName ?: packID] progress:0.5f];

    dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0), ^{
        NSError *err = nil;
        BOOL ok = [[FolderBridge shared] restorePackID:packID error:&err];
        dispatch_async(dispatch_get_main_queue(), ^{
            self.isBusy = NO;
            if (ok) {
                [self setStatus:[NSString stringWithFormat:@"Restored %@", displayName ?: packID] progress:1.0f];
                [self reloadFilteredList];
            } else {
                [self setStatus:[NSString stringWithFormat:@"Restore failed: %@", err.localizedDescription ?: @"unknown"] progress:0.0f];
            }
        });
    });
}

#pragma mark - Apply ZIP Helper

- (void)applyLocalZipAtPath:(NSString *)zipPath packID:(NSString *)packID displayName:(NSString *)displayName {
    self.isBusy = YES;
    [self setStatus:[NSString stringWithFormat:@"Extracting %@...", displayName] progress:0.8f];

    dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0), ^{
        NSError *err = nil;
        NSUInteger count = 0;
        BOOL ok = [[FolderBridge shared] applyZipFileAtPath:zipPath forPackID:packID filesApplied:&count error:&err];
        dispatch_async(dispatch_get_main_queue(), ^{
            self.isBusy = NO;
            if (ok) {
                NSDateFormatter *df = [[NSDateFormatter alloc] init];
                df.locale = [NSLocale localeWithLocaleIdentifier:@"en_US_POSIX"];
                df.dateFormat = @"yyyy-MM-dd HH:mm";
                [[FolderBridge shared] recordHistoryEntry:@{
                    @"id": packID,
                    @"name": displayName,
                    @"appliedAt": [df stringFromDate:[NSDate date]]
                }];
                [self setStatus:[NSString stringWithFormat:@"Applied %@ (%lu files)", displayName, (unsigned long)count] progress:1.0f];
                [self reloadFilteredList];
            } else {
                [self setStatus:[NSString stringWithFormat:@"Apply failed: %@", err.localizedDescription ?: @"unknown"] progress:0.0f];
            }
        });
    });
}

- (void)exportLocalZipAtPath:(NSString *)zipPath packID:(NSString *)packID displayName:(NSString *)displayName {
    self.isBusy = YES;
    [self setStatus:[NSString stringWithFormat:@"Preparing %@...", displayName] progress:0.6f];

    dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0), ^{
        NSError *err = nil;
        NSString *exportDir = nil;
        NSDictionary<NSString *, NSArray<NSURL *> *> *groups = [[FolderBridge shared] prepareExportGroupsForZipAtPath:zipPath packID:packID exportDir:&exportDir error:&err];
        dispatch_async(dispatch_get_main_queue(), ^{
            self.isBusy = NO;
            if (!groups || groups.count == 0) {
                [self setStatus:[NSString stringWithFormat:@"Prepare failed: %@", err.localizedDescription ?: @"empty"] progress:0.0f];
                return;
            }
            [self setStatus:[NSString stringWithFormat:@"Prepared ReadyToApply/%@/assets", packID] progress:1.0f];
            self.lastExportGroups = groups;
            self.lastExportDisplayName = displayName;
            self.exportedGroupDirs = [NSMutableSet set];
            [self presentExportGroups:groups displayName:displayName];
        });
    });
}

- (void)presentExportGroups:(NSDictionary<NSString *, NSArray<NSURL *> *> *)groups displayName:(NSString *)displayName {
    NSArray<NSString *> *sortedKeys = [groups.allKeys sortedArrayUsingSelector:@selector(localizedCaseInsensitiveCompare:)];
    UIAlertController *sheet = [UIAlertController alertControllerWithTitle:[NSString stringWithFormat:@"Export: %@", displayName]
                                                                   message:@"Saved under Files -> On My iPhone -> ML Skin Manager -> ReadyToApply. Tap a folder below to save its files directly into Mobile Legends/Documents/dragon2017/assets/<folder> without overwriting other heroes:"
                                                            preferredStyle:UIAlertControllerStyleActionSheet];
    for (NSString *relDir in sortedKeys) {
        NSArray<NSURL *> *urls = groups[relDir];
        BOOL done = [self.exportedGroupDirs containsObject:relDir];
        NSString *label = [NSString stringWithFormat:@"%@%@ (%lu files)", done ? @"✓ " : @"", relDir, (unsigned long)urls.count];
        [sheet addAction:[UIAlertAction actionWithTitle:label style:UIAlertActionStyleDefault handler:^(UIAlertAction * _Nonnull action) {
            self.activePickerKind = PickerKindExportFiles;
            self.lastExportSelectedDir = relDir;
            UIDocumentPickerViewController *exp = [[UIDocumentPickerViewController alloc] initForExportingURLs:urls asCopy:YES];
            exp.delegate = self;
            [self presentViewController:exp animated:YES completion:nil];
        }]];
    }
    [sheet addAction:[UIAlertAction actionWithTitle:@"Done" style:UIAlertActionStyleCancel handler:^(UIAlertAction * _Nonnull action) {
        self.lastExportGroups = nil;
        self.lastExportDisplayName = nil;
        self.lastExportSelectedDir = nil;
    }]];
    sheet.popoverPresentationController.sourceView = self.applyButton;
    sheet.popoverPresentationController.sourceRect = self.applyButton.bounds;
    [self presentViewController:sheet animated:YES completion:nil];
}

- (void)promptCatalogRepoChange {
    UIAlertController *ac = [UIAlertController alertControllerWithTitle:@"Catalog GitHub Repo"
                                                                message:@"Enter owner/repo with a GitHub Release containing .zip skin packs (or leave empty for default):"
                                                         preferredStyle:UIAlertControllerStyleAlert];
    [ac addTextFieldWithConfigurationHandler:^(UITextField * _Nonnull tf) {
        tf.text = [PackCatalogService currentRepoSlug];
        tf.placeholder = @"owner/repo";
        tf.autocapitalizationType = UITextAutocapitalizationTypeNone;
        tf.autocorrectionType = UITextAutocorrectionTypeNo;
    }];
    [ac addAction:[UIAlertAction actionWithTitle:@"Save & Sync" style:UIAlertActionStyleDefault handler:^(UIAlertAction * _Nonnull action) {
        NSString *val = ac.textFields.firstObject.text ?: @"";
        [PackCatalogService setCurrentRepoSlug:val];
        [self fetchCatalog];
    }]];
    [ac addAction:[UIAlertAction actionWithTitle:@"Cancel" style:UIAlertActionStyleCancel handler:nil]];
    [self presentViewController:ac animated:YES completion:nil];
}

#pragma mark - UIDocumentPickerDelegate

- (void)documentPickerWasCancelled:(UIDocumentPickerViewController *)controller {
    if (self.activePickerKind == PickerKindTargetFolder) {
        [self setStatus:@"Folder picker cancelled (open inside target folder, then tap Open)" progress:0.0f];
    } else if (self.activePickerKind == PickerKindExportFiles && self.lastExportGroups) {
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.45 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            if (self.lastExportGroups) {
                [self presentExportGroups:self.lastExportGroups displayName:self.lastExportDisplayName ?: @"Pack"];
            }
        });
    }
}

- (void)documentPicker:(UIDocumentPickerViewController *)controller didPickDocumentsAtURLs:(NSArray<NSURL *> *)urls {
    NSURL *picked = urls.firstObject;
    if (!picked) {
        [self setStatus:@"Picker returned no URL" progress:0.0f];
        return;
    }

    if (self.activePickerKind == PickerKindTargetFolder) {
        NSError *err = nil;
        BOOL saved = [[FolderBridge shared] savePickedFolderURL:picked error:&err];
        [self refreshFolderBadge];
        if (saved && [[FolderBridge shared] hasTargetFolderAccess]) {
            NSString *resolved = [[FolderBridge shared] resolvedTargetAssetsPath] ?: picked.path;
            NSString *note = [[FolderBridge shared] lastAccessNote];
            if (note.length > 0) {
                [self setStatus:[NSString stringWithFormat:@"Linked (%@): %@", note, resolved.lastPathComponent] progress:1.0f];
            } else {
                [self setStatus:[NSString stringWithFormat:@"Linked: %@", resolved] progress:1.0f];
            }
        } else {
            NSString *msg = err.localizedDescription ?: @"Could not access selected folder.";
            [self setStatus:[NSString stringWithFormat:@"Link failed: %@", msg] progress:0.0f];
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.45 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                [self showAlertTitle:@"Folder Access Error" message:msg];
            });
        }
    } else if (self.activePickerKind == PickerKindLocalZip) {
        NSString *fname = picked.lastPathComponent;
        NSString *packID = [fname stringByDeletingPathExtension];
        if ([[FolderBridge shared] hasTargetFolderAccess]) {
            [self applyLocalZipAtPath:picked.path packID:packID displayName:packID];
        } else {
            [self exportLocalZipAtPath:picked.path packID:packID displayName:packID];
        }
    } else if (self.activePickerKind == PickerKindLocalSkinsFolder) {
        NSError *err = nil;
        if ([[FolderBridge shared] saveLocalSkinsFolderURL:picked error:&err]) {
            NSUInteger count = [self loadLocalCatalogSynchronously];
            [self setStatus:[NSString stringWithFormat:@"Local folder linked: %lu packs loaded", (unsigned long)count] progress:1.0f];
        } else {
            NSString *msg = err.localizedDescription ?: @"Could not open local skins folder.";
            [self setStatus:[NSString stringWithFormat:@"Local folder failed: %@", msg] progress:0.0f];
        }
    } else if (self.activePickerKind == PickerKindExportFiles) {
        if (self.lastExportSelectedDir) {
            [self.exportedGroupDirs addObject:self.lastExportSelectedDir];
            [self setStatus:[NSString stringWithFormat:@"Exported %@", self.lastExportSelectedDir] progress:1.0f];
        } else {
            [self setStatus:@"Files exported to chosen destination" progress:1.0f];
        }
        if (self.lastExportGroups) {
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.45 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                if (self.lastExportGroups) {
                    [self presentExportGroups:self.lastExportGroups displayName:self.lastExportDisplayName ?: @"Pack"];
                }
            });
        }
    }
}

#pragma mark - NSURLSessionDownloadDelegate

- (void)URLSession:(NSURLSession *)session
      downloadTask:(NSURLSessionDownloadTask *)downloadTask
      didWriteData:(int64_t)bytesWritten
 totalBytesWritten:(int64_t)totalBytesWritten
totalBytesExpectedToWrite:(int64_t)totalBytesExpectedToWrite {
    if (totalBytesExpectedToWrite > 0) {
        float frac = (float)totalBytesWritten / (float)totalBytesExpectedToWrite;
        [self setStatus:[NSString stringWithFormat:@"Downloading %@... %.0f%%", self.downloadingPack.displayName ?: @"", frac * 100.0f]
               progress:0.05f + frac * 0.70f];
    }
}

- (void)URLSession:(NSURLSession *)session
      downloadTask:(NSURLSessionDownloadTask *)downloadTask
didFinishDownloadingToURL:(NSURL *)location {
    SkinPackItem *pack = self.downloadingPack;
    if (!pack) {
        self.isBusy = NO;
        return;
    }

    NSString *destZip = [[[FolderBridge shared] stagingDirectoryPath] stringByAppendingPathComponent:[NSString stringWithFormat:@"%@.zip", pack.packID]];
    NSFileManager *fm = [NSFileManager defaultManager];
    [fm removeItemAtPath:destZip error:nil];

    NSError *moveErr = nil;
    if (![fm moveItemAtURL:location toURL:[NSURL fileURLWithPath:destZip] error:&moveErr]) {
        self.isBusy = NO;
        self.downloadingPack = nil;
        [self setStatus:[NSString stringWithFormat:@"Save ZIP failed: %@", moveErr.localizedDescription] progress:0.0f];
        return;
    }

    self.downloadingPack = nil;
    if (self.pendingExportOnly) {
        self.pendingExportOnly = NO;
        [self exportLocalZipAtPath:destZip packID:pack.packID displayName:pack.displayName];
    } else {
        [self applyLocalZipAtPath:destZip packID:pack.packID displayName:pack.displayName];
    }
}

- (void)URLSession:(NSURLSession *)session task:(NSURLSessionTask *)task didCompleteWithError:(NSError *)error {
    if (error) {
        self.isBusy = NO;
        self.downloadingPack = nil;
        [self setStatus:[NSString stringWithFormat:@"Download failed: %@", error.localizedDescription] progress:0.0f];
    }
}

#pragma mark - UITableView

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    NSString *cat = [PackCatalogService categories][self.selectedCategoryIndex];
    return [cat isEqualToString:@"History"] ? self.visibleHistory.count : self.visiblePacks.count;
}

- (CGFloat)tableView:(UITableView *)tableView heightForRowAtIndexPath:(NSIndexPath *)indexPath {
    return 62.0;
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    static NSString *cellID = @"PackCell";
    UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:cellID];
    if (!cell) {
        cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:cellID];
        cell.backgroundColor = [UIColor clearColor];
        cell.textLabel.textColor = [UIColor whiteColor];
        cell.textLabel.font = [UIFont systemFontOfSize:14 weight:UIFontWeightSemibold];
        cell.detailTextLabel.textColor = [UIColor colorWithWhite:0.65 alpha:1.0];
        cell.detailTextLabel.font = [UIFont systemFontOfSize:12 weight:UIFontWeightRegular];
        cell.selectedBackgroundView = [[UIView alloc] init];
        cell.selectedBackgroundView.backgroundColor = [UIColor colorWithRed:0.18 green:0.46 blue:0.96 alpha:0.25];
    }

    NSString *cat = [PackCatalogService categories][self.selectedCategoryIndex];
    NSArray<NSString *> *applied = [[FolderBridge shared] appliedPackIDs];

    if ([cat isEqualToString:@"History"]) {
        NSDictionary *entry = self.visibleHistory[indexPath.row];
        NSString *pid = entry[@"id"] ?: @"";
        BOOL isActive = [applied containsObject:pid];
        cell.textLabel.text = entry[@"name"] ?: pid;
        cell.detailTextLabel.text = [NSString stringWithFormat:@"%@%@", entry[@"appliedAt"] ?: @"", isActive ? @"  •  ACTIVE" : @""];
        cell.imageView.image = nil;
    } else {
        SkinPackItem *item = self.visiblePacks[indexPath.row];
        BOOL isActive = [applied containsObject:item.packID];
        cell.textLabel.text = item.displayName;
        cell.detailTextLabel.text = isActive ? [NSString stringWithFormat:@"%@  •  ACTIVE", item.category] : item.category;
        cell.imageView.image = nil;

        if (item.previewURL.length > 0) {
            UIImage *cached = [self.imageCache objectForKey:item.previewURL];
            if (cached) {
                cell.imageView.image = cached;
            } else {
                NSString *targetURL = item.previewURL;
                [self loadPreviewURL:targetURL completion:^(UIImage *img) {
                    if (!img) return;
                    UITableViewCell *visible = [tableView cellForRowAtIndexPath:indexPath];
                    if (visible) {
                        visible.imageView.image = img;
                        [visible setNeedsLayout];
                    }
                }];
            }
        }
    }
    return cell;
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    NSString *cat = [PackCatalogService categories][self.selectedCategoryIndex];
    if ([cat isEqualToString:@"History"]) {
        NSDictionary *entry = self.visibleHistory[indexPath.row];
        self.selectedHistoryEntry = entry;
        self.selectedPack = nil;
        self.selectedTitleLabel.text = entry[@"name"] ?: entry[@"id"];
        self.selectedPreviewView.image = nil;
        [self setStatus:@"Tap Restore to revert this pack" progress:0.0f];
    } else {
        SkinPackItem *item = self.visiblePacks[indexPath.row];
        self.selectedPack = item;
        self.selectedHistoryEntry = nil;
        self.selectedTitleLabel.text = item.displayName;
        self.selectedPreviewView.image = item.previewURL ? [self.imageCache objectForKey:item.previewURL] : nil;
        if (item.previewURL && !self.selectedPreviewView.image) {
            [self loadPreviewURL:item.previewURL completion:^(UIImage *img) {
                if (self.selectedPack == item) {
                    self.selectedPreviewView.image = img;
                }
            }];
        }
        [self setStatus:[NSString stringWithFormat:@"Selected (%@)", item.category] progress:0.0f];
    }
}

#pragma mark - Image Loader & Alerts

- (void)loadPreviewURL:(NSString *)urlStr completion:(void (^)(UIImage * _Nullable))completion {
    UIImage *cached = [self.imageCache objectForKey:urlStr];
    if (cached) {
        completion(cached);
        return;
    }
    NSURL *url = [NSURL URLWithString:urlStr];
    if (!url) {
        completion(nil);
        return;
    }
    if (url.isFileURL) {
        dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0), ^{
            NSData *data = [NSData dataWithContentsOfURL:url];
            UIImage *img = data ? [UIImage imageWithData:data] : nil;
            if (img) [self.imageCache setObject:img forKey:urlStr];
            dispatch_async(dispatch_get_main_queue(), ^{
                completion(img);
            });
        });
        return;
    }
    [[[NSURLSession sharedSession] dataTaskWithURL:url completionHandler:^(NSData *data, NSURLResponse *resp, NSError *err) {
        UIImage *img = data ? [UIImage imageWithData:data] : nil;
        if (img) [self.imageCache setObject:img forKey:urlStr];
        dispatch_async(dispatch_get_main_queue(), ^{
            completion(img);
        });
    }] resume];
}

- (void)showAlertTitle:(NSString *)title message:(NSString *)message {
    UIAlertController *ac = [UIAlertController alertControllerWithTitle:title message:message preferredStyle:UIAlertControllerStyleAlert];
    [ac addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleDefault handler:nil]];
    [self presentViewController:ac animated:YES completion:nil];
}

@end
