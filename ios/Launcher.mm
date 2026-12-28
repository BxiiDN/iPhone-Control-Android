#import "Launcher.h"
#import "Link.h"
#import "Theme.h"
#import "Player.h"
#import "Pairing.h"
#import "Settings.h"

// ---------------------------------------------------------------- Sel aplikasi

@interface IDAppCell : UICollectionViewCell
- (void)show:(IDApp *)app size:(CGFloat)size label:(BOOL)label;
@property (nonatomic, readonly) UIImageView *icon;
@end

@implementation IDAppCell {
    UILabel *_label;
    CGFloat _size;
}
- (instancetype)initWithFrame:(CGRect)f {
    self = [super initWithFrame:f];
    _icon = [UIImageView new];
    _icon.layer.shadowColor = UIColor.blackColor.CGColor;
    _icon.layer.shadowOpacity = 0.18;
    _icon.layer.shadowRadius = 5;
    _icon.layer.shadowOffset = CGSizeMake(0, 3);
    _label = [UILabel new];
    _label.textAlignment = NSTextAlignmentCenter;
    _label.font = [UIFont systemFontOfSize:12 weight:UIFontWeightMedium];
    _label.lineBreakMode = NSLineBreakByTruncatingTail;
    [self.contentView addSubview:_icon];
    [self.contentView addSubview:_label];
    self.isAccessibilityElement = YES;
    self.accessibilityTraits = UIAccessibilityTraitButton;
    return self;
}
- (void)show:(IDApp *)app size:(CGFloat)size label:(BOOL)label {
    _size = size;
    _icon.image = [app iconOfSize:size];
    _label.text = app.name;
    _label.hidden = !label;
    _label.textColor = IDTheme.shared.ink;
    // Di atas foto, teks butuh bayangan; di atas gambar tema sudah cukup kontras.
    _label.layer.shadowOpacity = IDTheme.shared.photo ? 0.6 : 0;
    _label.layer.shadowRadius = 2;
    _label.layer.shadowOffset = CGSizeMake(0, 1);
    self.accessibilityLabel = app.name;
    [self setNeedsLayout];
}
- (void)layoutSubviews {
    [super layoutSubviews];
    CGFloat w = self.contentView.bounds.size.width;
    CGAffineTransform t = _icon.transform;
    _icon.transform = CGAffineTransformIdentity;
    _icon.frame = CGRectMake((w - _size) / 2, 0, _size, _size);
    _icon.layer.shadowPath = [IDTheme.shared iconPathIn:_icon.bounds].CGPath;
    _icon.transform = t;
    _label.frame = CGRectMake(0, _size + 5, w, 16);
}
- (void)setHighlighted:(BOOL)h {
    [super setHighlighted:h];
    [UIView animateWithDuration:0.15 animations:^{ self->_icon.transform = h ? CGAffineTransformMakeScale(0.9, 0.9) : CGAffineTransformIdentity; }];
}
@end

// ---------------------------------------------------------------- Gambar device kecil

@interface IDPhoneGlyph : UIView
@property (nonatomic) BOOL on, online;
@end
@implementation IDPhoneGlyph
- (instancetype)initWithFrame:(CGRect)f { self = [super initWithFrame:f]; self.opaque = NO; self.contentMode = UIViewContentModeRedraw; return self; }
- (void)drawRect:(CGRect)r {
    // Bodi gelap, layar menyala memakai warna tema, layar mati hampir hitam.
    CGRect b = CGRectInset(r, 1, 1), s = CGRectInset(b, 3, 3);
    [[UIColor colorWithWhite:0.10 alpha:_online ? 1 : 0.55] setFill];
    [[UIBezierPath bezierPathWithRoundedRect:b cornerRadius:9] fill];
    UIBezierPath *p = [UIBezierPath bezierPathWithRoundedRect:s cornerRadius:6];
    CGContextRef c = UIGraphicsGetCurrentContext();
    CGContextSaveGState(c);
    [p addClip];
    if (_on && _online) {
        NSArray<UIColor *> *k = [IDTheme.shared seedsAt:IDTheme.shared.index];
        [k[1] setFill];
        UIRectFill(s);
        [k[2] setFill];
        [[UIBezierPath bezierPathWithOvalInRect:CGRectMake(CGRectGetMidX(s) - 2, s.origin.y + s.size.height * 0.24, 15, 15)] fill];
        [k[0] setFill];
        [[UIBezierPath bezierPathWithOvalInRect:CGRectMake(s.origin.x - 14, s.origin.y + s.size.height * 0.60, s.size.width + 20, 60)] fill];
    } else {
        [[UIColor colorWithWhite:0.17 alpha:1] setFill];
        UIRectFill(s);
    }
    CGContextRestoreGState(c);
    [[UIColor colorWithWhite:0.04 alpha:1] setFill];
    [[UIBezierPath bezierPathWithOvalInRect:CGRectMake(CGRectGetMidX(s) - 2, s.origin.y + 3, 4, 4)] fill];
}
@end

// ---------------------------------------------------------------- Kepala launcher: device, aksi, pencarian

@interface IDTile : UIControl
- (instancetype)initWithSymbol:(NSString *)s title:(NSString *)t;
@property (nonatomic, readonly) UIImageView *image;
@property (nonatomic, readonly) UILabel *title;
@end
@implementation IDTile
- (instancetype)initWithSymbol:(NSString *)s title:(NSString *)t {
    self = [super init];
    _image = [[UIImageView alloc] initWithImage:[UIImage systemImageNamed:s withConfiguration:
        [UIImageSymbolConfiguration configurationWithPointSize:19 weight:UIImageSymbolWeightSemibold]]];
    _image.contentMode = UIViewContentModeCenter;
    _title = [UILabel new];
    _title.text = t;
    _title.font = [UIFont systemFontOfSize:12 weight:UIFontWeightMedium];
    _title.textAlignment = NSTextAlignmentCenter;
    _title.adjustsFontSizeToFitWidth = YES;
    _title.minimumScaleFactor = 0.8;
    _title.textColor = UIColor.labelColor;
    [self addSubview:_image];
    [self addSubview:_title];
    self.layer.cornerRadius = 14;
    self.layer.cornerCurve = kCACornerCurveContinuous;
    self.backgroundColor = [UIColor.labelColor colorWithAlphaComponent:0.07];
    self.isAccessibilityElement = YES;
    self.accessibilityLabel = t;
    self.accessibilityTraits = UIAccessibilityTraitButton;
    return self;
}
- (void)layoutSubviews {
    [super layoutSubviews];
    CGSize z = self.bounds.size;
    _image.frame = CGRectMake(0, 9, z.width, 26);
    _title.frame = CGRectMake(4, 39, z.width - 8, 16);
}
- (void)setHighlighted:(BOOL)h { [super setHighlighted:h]; self.alpha = h ? 0.5 : 1; }
- (void)setEnabled:(BOOL)e { [super setEnabled:e]; self.alpha = e ? 1 : 0.4; }
@end

@interface IDHeader : UIView
@property (nonatomic, readonly) UIVisualEffectView *card;
@property (nonatomic, readonly) IDPhoneGlyph *glyph;
@property (nonatomic, readonly) UIButton *name, *settings;
@property (nonatomic, readonly) UILabel *status;
@property (nonatomic, readonly) UIView *dot;
@property (nonatomic, readonly) UIActivityIndicatorView *spin;
@property (nonatomic, readonly) NSArray<IDTile *> *tiles;
@property (nonatomic, readonly) UISearchTextField *search;
@end
@implementation IDHeader
- (instancetype)initWithFrame:(CGRect)f {
    self = [super initWithFrame:f];
    _card = [[UIVisualEffectView alloc] initWithEffect:IDTheme.shared.glass];
    _card.layer.cornerRadius = 26;
    _card.layer.cornerCurve = kCACornerCurveContinuous;
    _card.clipsToBounds = YES;
    [self addSubview:_card];
    UIView *c = _card.contentView;
    _glyph = [IDPhoneGlyph new];
    [c addSubview:_glyph];
    _name = [UIButton buttonWithType:UIButtonTypeSystem];
    _name.titleLabel.font = [UIFont systemFontOfSize:22 weight:UIFontWeightBold];
    _name.titleLabel.lineBreakMode = NSLineBreakByTruncatingTail;
    _name.tintColor = UIColor.labelColor;
    _name.contentHorizontalAlignment = UIControlContentHorizontalAlignmentLeading;
    _name.showsMenuAsPrimaryAction = YES;
    [c addSubview:_name];
    _dot = [UIView new];
    _dot.layer.cornerRadius = 4;
    [c addSubview:_dot];
    _spin = [[UIActivityIndicatorView alloc] initWithActivityIndicatorStyle:UIActivityIndicatorViewStyleMedium];
    _spin.transform = CGAffineTransformMakeScale(0.7, 0.7);
    [c addSubview:_spin];
    _status = [UILabel new];
    _status.font = [UIFont systemFontOfSize:14];
    _status.textColor = UIColor.secondaryLabelColor;
    _status.numberOfLines = 2;
    [c addSubview:_status];
    _settings = [UIButton buttonWithType:UIButtonTypeSystem];
    [_settings setImage:[UIImage systemImageNamed:@"paintpalette.fill" withConfiguration:
        [UIImageSymbolConfiguration configurationWithPointSize:19 weight:UIImageSymbolWeightMedium]] forState:UIControlStateNormal];
    _settings.accessibilityLabel = @"Tema dan setelan";
    [c addSubview:_settings];
    _tiles = @[
        [[IDTile alloc] initWithSymbol:@"rectangle.on.rectangle" title:@"Cermin layar"],
        [[IDTile alloc] initWithSymbol:@"plus.rectangle.on.rectangle" title:@"Layar baru"],
        [[IDTile alloc] initWithSymbol:@"lock.open.fill" title:@"Buka kunci"],
        [[IDTile alloc] initWithSymbol:@"moon.fill" title:@"Tidurkan"],
    ];
    for (IDTile *t in _tiles) [c addSubview:t];
    _search = [UISearchTextField new];
    _search.placeholder = @"Cari aplikasi Android";
    _search.returnKeyType = UIReturnKeyGo;
    _search.autocorrectionType = UITextAutocorrectionTypeNo;
    _search.clearButtonMode = UITextFieldViewModeAlways;
    [self addSubview:_search];
    return self;
}
+ (CGFloat)height { return 232; }
- (void)layoutSubviews {
    [super layoutSubviews];
    CGFloat w = self.bounds.size.width, in = 16;
    _card.frame = CGRectMake(0, 0, w, 168);
    _glyph.frame = CGRectMake(in, in, 38, 66);
    CGFloat x = in + 38 + 14, tw = w - x - 60;
    _name.frame = CGRectMake(x, 17, tw, 32);
    _dot.frame = CGRectMake(x, 60, 8, 8);
    _spin.center = CGPointMake(x + 4, 64);
    _status.frame = CGRectMake(x + 16, 48, w - x - 16 - in, 34);
    _settings.frame = CGRectMake(w - 58, 10, 48, 44);
    CGFloat g = 8, k = (w - in * 2 - g * 3) / 4;
    for (NSUInteger i = 0; i < 4; i++) _tiles[i].frame = CGRectMake(in + i * (k + g), 92, k, 62);
    _search.frame = CGRectMake(0, 180, w, 42);
}
@end

// ---------------------------------------------------------------- Launcher

@interface IDLauncherController () <UICollectionViewDataSource, UICollectionViewDelegateFlowLayout, UITextFieldDelegate>
@end

@implementation IDLauncherController {
    IDWallpaperView *_wall;
    UICollectionView *_grid;
    IDHeader *_head;
    UIVisualEffectView *_dock;
    NSArray<IDApp *> *_shown, *_docked;
    NSMutableArray<IDAppCell *> *_dockCells;
    UIView *_welcome;
    UILabel *_empty;
    CGFloat _iconSize;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    _wall = [[IDWallpaperView alloc] initWithFrame:self.view.bounds];
    _wall.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    [self.view addSubview:_wall];

    UICollectionViewFlowLayout *l = [UICollectionViewFlowLayout new];
    _grid = [[UICollectionView alloc] initWithFrame:self.view.bounds collectionViewLayout:l];
    _grid.autoresizingMask = _wall.autoresizingMask;
    _grid.backgroundColor = UIColor.clearColor;
    _grid.alwaysBounceVertical = YES;
    _grid.showsVerticalScrollIndicator = NO;
    _grid.keyboardDismissMode = UIScrollViewKeyboardDismissModeOnDrag;
    _grid.dataSource = self;
    _grid.delegate = self;
    [_grid registerClass:IDAppCell.class forCellWithReuseIdentifier:@"app"];
    _grid.refreshControl = [UIRefreshControl new];
    [_grid.refreshControl addTarget:self action:@selector(pulled) forControlEvents:UIControlEventValueChanged];
    [self.view addSubview:_grid];

    _head = [IDHeader new];
    [_head.settings addTarget:self action:@selector(openSettings) forControlEvents:UIControlEventTouchUpInside];
    [_head.tiles[0] addTarget:self action:@selector(mirror) forControlEvents:UIControlEventTouchUpInside];
    [_head.tiles[1] addTarget:self action:@selector(newScreen) forControlEvents:UIControlEventTouchUpInside];
    [_head.tiles[2] addTarget:self action:@selector(unlock) forControlEvents:UIControlEventTouchUpInside];
    [_head.tiles[3] addTarget:self action:@selector(sleepScreen) forControlEvents:UIControlEventTouchUpInside];
    [_head.search addTarget:self action:@selector(filter) forControlEvents:UIControlEventEditingChanged];
    _head.search.delegate = self;
    [_grid addSubview:_head];

    _empty = IDLabel(@"", UIFontTextStyleBody, UIFontWeightMedium);
    _empty.translatesAutoresizingMaskIntoConstraints = YES;
    _empty.textAlignment = NSTextAlignmentCenter;
    [_grid addSubview:_empty];

    _dock = [[UIVisualEffectView alloc] initWithEffect:IDTheme.shared.glass];
    _dock.layer.cornerRadius = 30;
    _dock.layer.cornerCurve = kCACornerCurveContinuous;
    _dock.clipsToBounds = YES;
    [self.view addSubview:_dock];
    _dockCells = [NSMutableArray new];

    [self buildWelcome];
    NSNotificationCenter *nc = NSNotificationCenter.defaultCenter;
    [nc addObserver:self selector:@selector(reload) name:IDLinkChanged object:nil];
    [nc addObserver:self selector:@selector(reload) name:IDDevicesChanged object:nil];
    [nc addObserver:self selector:@selector(themeChanged) name:IDThemeChanged object:nil];
    [nc addObserver:self selector:@selector(keyboard:) name:UIKeyboardWillChangeFrameNotification object:nil];
    [self reload];
}

- (UIStatusBarStyle)preferredStatusBarStyle {
    if (IDTheme.shared.photo) return UIStatusBarStyleLightContent;
    return self.traitCollection.userInterfaceStyle == UIUserInterfaceStyleDark ? UIStatusBarStyleLightContent : UIStatusBarStyleDarkContent;
}
- (void)traitCollectionDidChange:(UITraitCollection *)t { [super traitCollectionDidChange:t]; [self setNeedsStatusBarAppearanceUpdate]; }

// ---- Sambutan (belum ada device)

- (void)buildWelcome {
    UILabel *t = IDLabel(@"Android-mu, di dalam iPhone", UIFontTextStyleLargeTitle, UIFontWeightBold);
    UILabel *b = IDLabel(@"Hubungkan sekali, lalu buka aplikasinya dari sini. Tidak ada yang perlu dipasang di Android.", UIFontTextStyleBody, UIFontWeightRegular);
    t.textColor = IDTheme.shared.ink;
    b.textColor = IDTheme.shared.inkSoft;
    t.tag = 1;
    b.tag = 2;
    UIButton *go = IDFilledButton(@"Hubungkan Android", @"link");
    go.tag = 3;
    [go addTarget:self action:@selector(addDevice) forControlEvents:UIControlEventTouchUpInside];
    UIStackView *s = [[UIStackView alloc] initWithArrangedSubviews:@[t, b, go]];
    s.axis = UILayoutConstraintAxisVertical;
    s.spacing = 14;
    [s setCustomSpacing:28 afterView:b];
    s.translatesAutoresizingMaskIntoConstraints = NO;
    _welcome = s;
    [self.view addSubview:s];
    UILayoutGuide *g = self.view.safeAreaLayoutGuide;
    NSLayoutConstraint *wide = [s.widthAnchor constraintEqualToAnchor:g.widthAnchor constant:-48];
    wide.priority = UILayoutPriorityDefaultHigh;
    [NSLayoutConstraint activateConstraints:@[
        wide, [s.widthAnchor constraintLessThanOrEqualToConstant:440],
        [s.centerXAnchor constraintEqualToAnchor:g.centerXAnchor],
        [s.topAnchor constraintEqualToAnchor:g.topAnchor constant:56],
    ]];
}

// ---- Tata letak

- (NSInteger)columns {
    NSInteger n = IDTheme.shared.columns;
    CGFloat w = _grid.bounds.size.width;
    return w > 600 ? MAX(n, (NSInteger)(w / (390. / n))) : n;
}

- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];
    CGSize z = self.view.bounds.size;
    UIEdgeInsets s = self.view.safeAreaInsets;
    CGFloat side = 16 + MAX(s.left, s.right), headW = MIN(z.width - side * 2, 560), H = [IDHeader height];
    NSInteger n = [self columns];
    _iconSize = MIN(68, floor((z.width - side * 2) / n * 0.72));
    CGFloat dockIcon = 56, dockH = dockIcon + 24, dockW = MIN(z.width - side * 2, MAX(_docked.count, 1) * (dockIcon + 26) + 10);
    _dock.frame = CGRectMake((z.width - dockW) / 2, z.height - MAX(s.bottom, 12) - dockH + (s.bottom ? 6 : 0), dockW, dockH);
    CGFloat step = (dockW - 10) / MAX(_docked.count, 1);
    for (NSUInteger i = 0; i < _dockCells.count; i++)
        _dockCells[i].frame = CGRectMake(5 + i * step, 12, step, dockIcon);
    // Header ikut menggulir: letakkan di dalam contentInset atas.
    _grid.contentInset = UIEdgeInsetsMake(H + 20, 0, (_dock.hidden ? 0 : dockH) + 24, 0);
    _head.frame = CGRectMake((z.width - headW) / 2, -(H + 12), headW, H);
    _empty.frame = CGRectMake(side + 16, 24, z.width - side * 2 - 32, 140);
    [_grid.collectionViewLayout invalidateLayout];
}

- (void)viewSafeAreaInsetsDidChange {
    [super viewSafeAreaInsetsDidChange];
    [self.view setNeedsLayout];
}

- (void)keyboard:(NSNotification *)n {
    CGRect f = [n.userInfo[UIKeyboardFrameEndUserInfoKey] CGRectValue];
    BOOL up = f.origin.y < UIScreen.mainScreen.bounds.size.height;
    [UIView animateWithDuration:0.2 animations:^{ self->_dock.alpha = up ? 0 : 1; }];
}

- (UIEdgeInsets)collectionView:(UICollectionView *)v layout:(UICollectionViewLayout *)l insetForSectionAtIndex:(NSInteger)s {
    CGFloat side = 12 + MAX(self.view.safeAreaInsets.left, self.view.safeAreaInsets.right);
    return UIEdgeInsetsMake(4, side, 0, side);
}
- (CGSize)collectionView:(UICollectionView *)v layout:(UICollectionViewLayout *)l sizeForItemAtIndexPath:(NSIndexPath *)p {
    UIEdgeInsets in = [self collectionView:v layout:l insetForSectionAtIndex:0];
    return CGSizeMake(floor((v.bounds.size.width - in.left - in.right) / [self columns]), _iconSize + (IDTheme.shared.showLabels ? 24 : 4));
}
- (CGFloat)collectionView:(UICollectionView *)v layout:(UICollectionViewLayout *)l minimumInteritemSpacingForSectionAtIndex:(NSInteger)s { return 0; }
- (CGFloat)collectionView:(UICollectionView *)v layout:(UICollectionViewLayout *)l minimumLineSpacingForSectionAtIndex:(NSInteger)s { return 18; }

// ---- Isi

- (void)themeChanged {
    [IDTheme.shared applyTo:self.view.window];
    ((UILabel *)[_welcome viewWithTag:1]).textColor = IDTheme.shared.ink;
    ((UILabel *)[_welcome viewWithTag:2]).textColor = IDTheme.shared.inkSoft;
    UIButton *go = (UIButton *)[_welcome viewWithTag:3];
    go.backgroundColor = IDTheme.shared.accent;
    go.tintColor = IDTheme.shared.onAccent;
    [self setNeedsStatusBarAppearanceUpdate];
    [self.view setNeedsLayout];
    [self reload];
}

- (void)reload {
    IDLink *k = IDLink.shared;
    IDDevice *d = IDStore.shared.current;
    BOOL on = k.state == IDLinkOnline;
    _welcome.hidden = d != nil;
    _grid.hidden = d == nil;

    [_head.name setTitle:d.name forState:UIControlStateNormal];
    [_head.name setImage:[UIImage systemImageNamed:@"chevron.down" withConfiguration:
        [UIImageSymbolConfiguration configurationWithPointSize:13 weight:UIImageSymbolWeightBold]] forState:UIControlStateNormal];
    _head.name.semanticContentAttribute = UISemanticContentAttributeForceRightToLeft;  // panah di kanan nama
    _head.name.contentHorizontalAlignment = UIControlContentHorizontalAlignmentRight;
    _head.name.imageEdgeInsets = UIEdgeInsetsMake(0, 6, 0, -6);
    _head.name.contentEdgeInsets = UIEdgeInsetsMake(0, 0, 0, 6);
    _head.name.menu = [self deviceMenu];
    BOOL busy = k.state == IDLinkConnecting || k.state == IDLinkApproval;
    busy ? [_head.spin startAnimating] : [_head.spin stopAnimating];
    _head.dot.hidden = busy;
    _head.dot.backgroundColor = on ? UIColor.systemGreenColor : UIColor.systemOrangeColor;
    _head.status.text = [self statusText];
    _head.glyph.on = k.awake;
    _head.glyph.online = on;
    [_head.glyph setNeedsDisplay];
    for (IDTile *t in _head.tiles) { t.enabled = on; t.image.tintColor = IDTheme.shared.accent; }
    if (on && d.sdk && d.sdk < 29) _head.tiles[1].enabled = NO;  // layar virtual butuh Android 10
    BOOL open = k.awake && !k.locked;
    IDTile *lock = _head.tiles[2];
    lock.title.text = lock.accessibilityLabel = open ? @"Terbuka" : k.locked ? @"Buka kunci" : @"Bangunkan";
    lock.image.image = [UIImage systemImageNamed:open ? @"checkmark.circle.fill" : k.locked ? @"lock.open.fill" : @"sun.max.fill"
                               withConfiguration:lock.image.image.symbolConfiguration];
    _head.settings.tintColor = IDTheme.shared.accent;

    NSMutableDictionary<NSString *, IDApp *> *byPkg = [NSMutableDictionary new];
    for (IDApp *a in k.apps) byPkg[a.package] = a;
    NSMutableArray *dock = [NSMutableArray new];
    NSArray *pins = d.pinned ?: @[@"com.google.android.dialer", @"com.android.dialer", @"com.whatsapp", @"com.google.android.apps.messaging",
                                  @"com.android.messaging", @"com.android.chrome", @"com.google.android.youtube", @"com.android.camera", @"com.android.camera2",
                                  @"com.android.settings"];
    for (NSString *p in pins) if (byPkg[p] && dock.count < 4) [dock addObject:byPkg[p]];
    _docked = dock;
    _dock.hidden = !dock.count || !d;
    while (_dockCells.count > dock.count) { [_dockCells.lastObject removeFromSuperview]; [_dockCells removeLastObject]; }
    while (_dockCells.count < dock.count) {
        IDAppCell *c = [IDAppCell new];
        c.icon.userInteractionEnabled = NO;
        [c addGestureRecognizer:[[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(dockTapped:)]];
        [_dock.contentView addSubview:c];
        [_dockCells addObject:c];
    }
    for (NSUInteger i = 0; i < dock.count; i++) [_dockCells[i] show:dock[i] size:56 label:NO];
    [self.view setNeedsLayout];
    [self filter];
}

- (NSString *)statusText {
    IDLink *k = IDLink.shared;
    IDDevice *d = IDStore.shared.current;
    switch (k.state) {
        case IDLinkConnecting: return @"Menyambungkan…";
        case IDLinkApproval: return @"Tekan \"Izinkan\" di layar Android";
        case IDLinkOffline:
            if (k.needsPairing) return @"Perlu dipasangkan ulang";
            return k.error ?: @"Tidak terhubung";
        case IDLinkOnline: {
            NSMutableArray *a = [NSMutableArray arrayWithObject:k.route ?: @"Terhubung"];
            if (d.android.length) [a addObject:[@"Android " stringByAppendingString:d.android]];
            if (k.battery >= 0) [a addObject:[NSString stringWithFormat:k.charging ? @"%ld%% mengisi" : @"%ld%%", (long)k.battery]];
            return [a componentsJoinedByString:@" · "];
        }
    }
}

- (void)filter {
    NSString *q = [_head.search.text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
    BOOL hide = IDTheme.shared.hideSystemApps;
    IDLink *k = IDLink.shared;
    _shown = [k.apps filteredArrayUsingPredicate:[NSPredicate predicateWithBlock:^BOOL(IDApp *a, NSDictionary *b) {
        if (q.length) return [a.name localizedStandardContainsString:q];
        return !(hide && a.system);
    }]];
    [_grid reloadData];
    _empty.textColor = IDTheme.shared.ink;
    _empty.hidden = _shown.count > 0;
    if (q.length && k.apps.count) _empty.text = [NSString stringWithFormat:@"Tidak ada aplikasi bernama \"%@\"", q];
    else if (k.state == IDLinkOnline) _empty.text = k.loadingApps ? @"Memuat aplikasi dari Android…" : @"Tidak ada aplikasi untuk ditampilkan. Tarik ke bawah untuk memuat ulang.";
    else if (k.state == IDLinkOffline) _empty.text = k.needsPairing
        ? @"Android sudah melupakan iPhone ini. Ketuk nama device di atas, lalu pilih \"Tambah atau pasangkan ulang\"."
        : @"Pastikan Android menyala, tersambung ke Wi-Fi yang sama atau Tailscale, dan Wireless debugging aktif. Tarik ke bawah untuk mencoba lagi.";
    else _empty.text = @"";
}

- (NSInteger)collectionView:(UICollectionView *)v numberOfItemsInSection:(NSInteger)s { return _shown.count; }
- (UICollectionViewCell *)collectionView:(UICollectionView *)v cellForItemAtIndexPath:(NSIndexPath *)p {
    IDAppCell *c = [v dequeueReusableCellWithReuseIdentifier:@"app" forIndexPath:p];
    [c show:_shown[p.item] size:_iconSize label:IDTheme.shared.showLabels];
    return c;
}
- (void)collectionView:(UICollectionView *)v didSelectItemAtIndexPath:(NSIndexPath *)p {
    [v deselectItemAtIndexPath:p animated:NO];
    [self open:_shown[p.item] mirror:!IDSession.appsOnNewDisplay];
}
- (void)dockTapped:(UITapGestureRecognizer *)g {
    NSUInteger i = [_dockCells indexOfObject:(IDAppCell *)g.view];
    if (i < _docked.count) [self open:_docked[i] mirror:!IDSession.appsOnNewDisplay];
}
- (BOOL)textFieldShouldReturn:(UITextField *)f {
    if (_shown.count && f.text.length) [self open:_shown[0] mirror:!IDSession.appsOnNewDisplay];
    [f resignFirstResponder];
    return YES;
}

- (UIContextMenuConfiguration *)collectionView:(UICollectionView *)v contextMenuConfigurationForItemAtIndexPath:(NSIndexPath *)p point:(CGPoint)pt {
    IDApp *a = _shown[p.item];
    NSArray *dock = [_docked valueForKey:@"package"];
    __weak IDLauncherController *w = self;
    return [UIContextMenuConfiguration configurationWithIdentifier:nil previewProvider:nil actionProvider:^UIMenu *(NSArray *x) {
        BOOL pinned = [dock containsObject:a.package];
        UIAction *pin = [UIAction actionWithTitle:pinned ? @"Lepas dari dock" : @"Taruh di dock"
                                            image:[UIImage systemImageNamed:pinned ? @"pin.slash" : @"pin"] identifier:nil handler:^(UIAction *_) {
            NSMutableArray *n = [dock mutableCopy];
            if (pinned) [n removeObject:a.package];
            else { while (n.count >= 4) [n removeLastObject]; [n addObject:a.package]; }
            IDStore.shared.current.pinned = n;
            [IDStore.shared save];
        }];
        return [UIMenu menuWithTitle:a.name children:@[
            [UIAction actionWithTitle:@"Buka di layar baru" image:[UIImage systemImageNamed:@"plus.rectangle.on.rectangle"] identifier:nil
                              handler:^(UIAction *_) { [w open:a mirror:NO]; }],
            [UIAction actionWithTitle:@"Buka di layar Android" image:[UIImage systemImageNamed:@"rectangle.on.rectangle"] identifier:nil
                              handler:^(UIAction *_) { [w open:a mirror:YES]; }],
            pin]];
    }];
}

- (UIMenu *)deviceMenu {
    NSMutableArray *a = [NSMutableArray new];
    for (IDDevice *d in IDStore.shared.devices) {
        UIAction *x = [UIAction actionWithTitle:d.name image:nil identifier:nil handler:^(UIAction *_) {
            IDStore.shared.current = d;
            [IDLink.shared connect];
        }];
        x.state = d == IDStore.shared.current ? UIMenuElementStateOn : UIMenuElementStateOff;
        [a addObject:x];
    }
    __weak IDLauncherController *w = self;
    UIAction *add = [UIAction actionWithTitle:@"Tambah atau pasangkan ulang" image:[UIImage systemImageNamed:@"plus"] identifier:nil
                                      handler:^(UIAction *_) { [w addDevice]; }];
    UIAction *rename = [UIAction actionWithTitle:@"Ganti nama" image:[UIImage systemImageNamed:@"pencil"] identifier:nil
                                         handler:^(UIAction *_) { [w renameDevice]; }];
    UIAction *del = [UIAction actionWithTitle:@"Hapus device ini" image:[UIImage systemImageNamed:@"trash"] identifier:nil
                                      handler:^(UIAction *_) { [w removeDevice]; }];
    del.attributes = UIMenuElementAttributesDestructive;
    return [UIMenu menuWithTitle:@"" children:@[
        [UIMenu menuWithTitle:@"" image:nil identifier:nil options:UIMenuOptionsDisplayInline children:a], add, rename, del]];
}

// ---- Aksi

- (void)present:(UIViewController *)c { [self presentViewController:c animated:YES completion:nil]; }

- (void)say:(NSString *)title message:(NSString *)m {
    UIAlertController *a = [UIAlertController alertControllerWithTitle:title message:m preferredStyle:UIAlertControllerStyleAlert];
    [a addAction:[UIAlertAction actionWithTitle:@"Oke" style:UIAlertActionStyleDefault handler:nil]];
    [self present:a];
}

- (void)open:(IDApp *)a mirror:(BOOL)mirror {
    if (IDLink.shared.state != IDLinkOnline) return [self say:@"Android belum terhubung" message:[self statusText]];
    NSInteger sdk = IDStore.shared.current.sdk;
    if (sdk && sdk < 29) mirror = YES;
    [self.view endEditing:YES];
    [self present:[[IDPlayerController alloc] initWithNewDisplay:!mirror app:a.package title:a.name]];
}
- (void)mirror { [self present:[[IDPlayerController alloc] initWithNewDisplay:NO app:nil title:nil]]; }
- (void)newScreen { [self present:[[IDPlayerController alloc] initWithNewDisplay:YES app:nil title:@"layar baru"]]; }
- (void)sleepScreen { [IDLink.shared sleepScreen]; }

- (void)unlock {
    [IDLink.shared unlockWithPin:@"" done:^(BOOL ok, NSString *err) {
        if (err) return [self say:@"Gagal" message:err];
        if (!ok) [self askPin:@"PIN hanya dikirim ke Android dan tidak disimpan di iPhone."];
    }];
}
- (void)askPin:(NSString *)message {
    UIAlertController *a = [UIAlertController alertControllerWithTitle:@"Masukkan PIN Android" message:message preferredStyle:UIAlertControllerStyleAlert];
    [a addTextFieldWithConfigurationHandler:^(UITextField *f) {
        f.secureTextEntry = YES;
        f.keyboardType = UIKeyboardTypeNumbersAndPunctuation;
        f.placeholder = @"PIN atau kata sandi";
    }];
    [a addAction:[UIAlertAction actionWithTitle:@"Batal" style:UIAlertActionStyleCancel handler:nil]];
    __weak UIAlertController *wa = a;
    [a addAction:[UIAlertAction actionWithTitle:@"Buka" style:UIAlertActionStyleDefault handler:^(UIAlertAction *_) {
        NSString *pin = wa.textFields[0].text;
        if (!pin.length) return;
        [IDLink.shared unlockWithPin:pin done:^(BOOL ok, NSString *err) {
            if (err) [self say:@"Gagal" message:err];
            else if (!ok) [self askPin:@"PIN belum cocok. Coba lagi. Kunci pola hanya bisa dibuka lewat \"Cermin layar\"."];
        }];
    }]];
    [self present:a];
}

- (void)renameDevice {
    UIAlertController *a = [UIAlertController alertControllerWithTitle:@"Nama device" message:nil preferredStyle:UIAlertControllerStyleAlert];
    [a addTextFieldWithConfigurationHandler:^(UITextField *f) { f.text = IDStore.shared.current.name; }];
    [a addAction:[UIAlertAction actionWithTitle:@"Batal" style:UIAlertActionStyleCancel handler:nil]];
    __weak UIAlertController *wa = a;
    [a addAction:[UIAlertAction actionWithTitle:@"Simpan" style:UIAlertActionStyleDefault handler:^(UIAlertAction *_) {
        if (!wa.textFields[0].text.length) return;
        IDStore.shared.current.name = wa.textFields[0].text;
        [IDStore.shared save];
    }]];
    [self present:a];
}
- (void)removeDevice {
    IDDevice *d = IDStore.shared.current;
    UIAlertController *a = [UIAlertController alertControllerWithTitle:[NSString stringWithFormat:@"Hapus %@?", d.name]
        message:@"Izin di Android tetap ada sampai kamu menghapusnya di Opsi pengembang > Wireless debugging." preferredStyle:UIAlertControllerStyleAlert];
    [a addAction:[UIAlertAction actionWithTitle:@"Batal" style:UIAlertActionStyleCancel handler:nil]];
    [a addAction:[UIAlertAction actionWithTitle:@"Hapus" style:UIAlertActionStyleDestructive handler:^(UIAlertAction *_) {
        [IDLink.shared disconnect];
        [IDStore.shared remove:d];
        if (IDStore.shared.current) [IDLink.shared connect];
    }]];
    [self present:a];
}
- (void)addDevice { [self present:[[UINavigationController alloc] initWithRootViewController:[IDPairingController new]]]; }
- (void)openSettings {
    UINavigationController *n = [[UINavigationController alloc] initWithRootViewController:[IDSettingsController new]];
    if (@available(iOS 15.0, *)) {
        // Setengah layar: launcher di belakangnya langsung memperlihatkan tema yang dipilih.
        n.sheetPresentationController.detents = @[UISheetPresentationControllerDetent.mediumDetent, UISheetPresentationControllerDetent.largeDetent];
        n.sheetPresentationController.prefersGrabberVisible = YES;
        n.sheetPresentationController.largestUndimmedDetentIdentifier = UISheetPresentationControllerDetentIdentifierMedium;
    }
    [self present:n];
}
- (void)pulled {
    [_grid.refreshControl endRefreshing];
    if (IDLink.shared.state == IDLinkOnline) { [IDLink.shared refresh]; [IDLink.shared reloadApps]; }
    else [IDLink.shared connect];
}

- (void)viewDidAppear:(BOOL)a {
    [super viewDidAppear:a];
    [IDTheme.shared applyTo:self.view.window];
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        // Rute awal lewat argumen peluncuran (dipakai uji simulator di CI): -route theme|pair|mirror|app:<paket>
        NSString *r = [NSUserDefaults.standardUserDefaults stringForKey:@"route"];
        if ([r isEqual:@"theme"]) [self openSettings];
        else if ([r isEqual:@"pair"]) [self addDevice];
        else if ([r isEqual:@"mirror"]) [self mirror];
        else if ([r hasPrefix:@"app:"]) [self present:[[IDPlayerController alloc] initWithNewDisplay:YES app:[r substringFromIndex:4] title:nil]];
    });
}
@end
