#import "Settings.h"
#import "Link.h"
#import "Player.h"
#import "Theme.h"
#import <PhotosUI/PhotosUI.h>

@interface IDSettingsController () <PHPickerViewControllerDelegate>
@end

// Deretan pratinjau tema: wallpaper sungguhan dalam ukuran kecil.
@interface IDThemeStrip : UIScrollView
- (void)rebuild;
@end
@implementation IDThemeStrip
- (void)rebuild {
    for (UIView *v in [self.subviews copy]) [v removeFromSuperview];
    IDTheme *t = IDTheme.shared;
    self.showsHorizontalScrollIndicator = NO;
    CGFloat x = 16;
    for (NSInteger i = 0; i < (NSInteger)t.names.count; i++) {
        BOOL sel = i == t.index && !t.photo;
        UIControl *c = [[UIControl alloc] initWithFrame:CGRectMake(x, 12, 78, 136)];
        IDWallpaperView *w = [[IDWallpaperView alloc] initWithFrame:CGRectMake(3, 3, 72, 104)];
        w.previewIndex = i;
        w.layer.cornerRadius = 14;
        w.layer.cornerCurve = kCACornerCurveContinuous;
        w.clipsToBounds = YES;
        if (sel) {
            CALayer *ring = [CALayer layer];
            ring.frame = CGRectMake(0, 0, 78, 110);
            ring.cornerRadius = 17;
            ring.cornerCurve = kCACornerCurveContinuous;
            ring.borderWidth = 2.5;
            ring.borderColor = [t.accent resolvedColorWithTraitCollection:self.traitCollection].CGColor;
            [c.layer addSublayer:ring];
        }
        [c addSubview:w];
        UILabel *l = [[UILabel alloc] initWithFrame:CGRectMake(-4, 114, 86, 18)];
        l.text = t.names[i];
        l.font = [UIFont systemFontOfSize:12 weight:sel ? UIFontWeightBold : UIFontWeightRegular];
        l.textAlignment = NSTextAlignmentCenter;
        [c addSubview:l];
        c.isAccessibilityElement = YES;
        c.accessibilityLabel = [@"Tema " stringByAppendingString:t.names[i]];
        c.accessibilityTraits = UIAccessibilityTraitButton | (sel ? UIAccessibilityTraitSelected : 0);
        [c addAction:[UIAction actionWithHandler:^(UIAction *_) {
            if (t.photo) t.photo = nil;
            t.index = i;
            [[UISelectionFeedbackGenerator new] selectionChanged];
        }] forControlEvents:UIControlEventTouchUpInside];
        [self addSubview:c];
        x += 90;
    }
    self.contentSize = CGSizeMake(x + 4, 152);
}
@end

@implementation IDSettingsController {
    IDThemeStrip *_strip;
    BOOL _remoteBusy;
}

- (instancetype)init { return [super initWithStyle:UITableViewStyleInsetGrouped]; }

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"Tema & setelan";
    self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithTitle:@"Selesai" style:UIBarButtonItemStyleDone target:self action:@selector(done)];
    _strip = [IDThemeStrip new];
    [_strip rebuild];
    [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(themeChanged) name:IDThemeChanged object:nil];
}
- (void)done { [self dismissViewControllerAnimated:YES completion:nil]; }
- (void)themeChanged { [_strip rebuild]; [self.tableView reloadData]; }
- (void)traitCollectionDidChange:(UITraitCollection *)t { [super traitCollectionDidChange:t]; [_strip rebuild]; }

- (NSInteger)numberOfSectionsInTableView:(UITableView *)t { return IDStore.shared.current ? 4 : 3; }
- (NSInteger)tableView:(UITableView *)t numberOfRowsInSection:(NSInteger)s { return (const NSInteger[]){3, 4, 6, 1}[s]; }
- (NSString *)tableView:(UITableView *)t titleForHeaderInSection:(NSInteger)s {
    return @[@"Tema", @"Ikon", @"Layar Android", @"Akses jarak jauh"][s];
}
- (NSString *)tableView:(UITableView *)t titleForFooterInSection:(NSInteger)s {
    if (s == 0) return @"\"Ikut Android\" memakai warna wallpaper Android yang sedang terhubung.";
    if (s == 2) return @"Perubahan berlaku saat layar Android dibuka lagi. Suara butuh Android 11 atau lebih baru.";
    if (s == 3) return @"Membuka port 5555 di Android supaya bisa dihubungi lewat Tailscale dari mana saja. Hanya iPhone yang sudah dipasangkan yang bisa masuk, "
                       @"tetapi lalu lintas di Wi-Fi lokal tidak dienkripsi, jadi pakai di jaringan yang kamu percaya. Berlaku sampai Android dimulai ulang; "
                       @"iDeDroid menyalakannya lagi saat tersambung di Wi-Fi rumah.";
    return nil;
}
- (CGFloat)tableView:(UITableView *)t heightForRowAtIndexPath:(NSIndexPath *)p {
    return p.section == 0 && p.row == 0 ? 156 : UITableViewAutomaticDimension;
}

- (UITableViewCell *)cell:(NSString *)title accessory:(UIView *)v {
    UITableViewCell *c = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:nil];
    c.textLabel.text = title;
    c.textLabel.numberOfLines = 0;
    c.accessoryView = v;
    c.selectionStyle = UITableViewCellSelectionStyleNone;
    v.accessibilityLabel = title;
    return c;
}
- (UITableViewCell *)toggle:(NSString *)title on:(BOOL)on change:(void (^)(BOOL))f {
    UISwitch *s = [UISwitch new];
    s.on = on;
    s.onTintColor = IDTheme.shared.accent;
    __weak UISwitch *w = s;
    [s addAction:[UIAction actionWithHandler:^(UIAction *_) { f(w.on); }] forControlEvents:UIControlEventValueChanged];
    return [self cell:title accessory:s];
}
- (UITableViewCell *)choice:(NSString *)title items:(NSArray *)items index:(NSInteger)i change:(void (^)(NSInteger))f {
    UISegmentedControl *s = [[UISegmentedControl alloc] initWithItems:items];
    s.selectedSegmentIndex = i;
    __weak UISegmentedControl *w = s;
    [s addAction:[UIAction actionWithHandler:^(UIAction *_) { f(w.selectedSegmentIndex); }] forControlEvents:UIControlEventValueChanged];
    [s sizeToFit];
    return [self cell:title accessory:s];
}

- (UITableViewCell *)tableView:(UITableView *)tv cellForRowAtIndexPath:(NSIndexPath *)p {
    IDTheme *t = IDTheme.shared;
    switch (p.section * 10 + p.row) {
        case 0: {
            UITableViewCell *c = [self cell:nil accessory:nil];
            _strip.frame = c.contentView.bounds;
            _strip.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
            [c.contentView addSubview:_strip];
            return c;
        }
        case 1: return [self choice:@"Tampilan" items:@[@"Otomatis", @"Terang", @"Gelap"] index:t.appearance change:^(NSInteger i) { t.appearance = i; }];
        case 2: {
            UITableViewCell *c = [self cell:t.photo ? @"Hapus foto wallpaper" : @"Pakai foto sendiri" accessory:nil];
            c.selectionStyle = UITableViewCellSelectionStyleDefault;
            c.textLabel.textColor = t.photo ? UIColor.systemRedColor : t.accent;
            return c;
        }
        case 10: return [self choice:@"Bentuk" items:@[[self shape:0], [self shape:1], [self shape:2], [self shape:3]] index:t.iconShape
                              change:^(NSInteger i) { t.iconShape = (IDIconShape)i; }];
        case 11: return [self choice:@"Kolom" items:@[@"3", @"4", @"5", @"6"] index:t.columns - 3 change:^(NSInteger i) { t.columns = i + 3; }];
        case 12: return [self toggle:@"Nama aplikasi" on:t.showLabels change:^(BOOL on) { t.showLabels = on; }];
        case 13: return [self toggle:@"Sembunyikan aplikasi bawaan" on:t.hideSystemApps change:^(BOOL on) { t.hideSystemApps = on; }];
        case 20: return [self toggle:@"Buka aplikasi di layar baru" on:IDSession.appsOnNewDisplay change:^(BOOL on) { IDSession.appsOnNewDisplay = on; }];
        case 21: return [self choice:@"Kualitas" items:@[@"Hemat", @"Seimbang", @"Tajam"] index:IDSession.quality change:^(NSInteger i) { IDSession.quality = i; }];
        case 22: return [self choice:@"Gambar per detik" items:@[@"30", @"60"] index:IDSession.fps >= 60 change:^(NSInteger i) { IDSession.fps = i ? 60 : 30; }];
        case 23: return [self toggle:@"Suara Android di iPhone" on:IDSession.audio change:^(BOOL on) { IDSession.audio = on; }];
        case 24: return [self toggle:@"Padamkan layar Android saat dicerminkan" on:IDSession.screenOff change:^(BOOL on) { IDSession.screenOff = on; }];
        case 25: return [self toggle:@"Kunci Android setelah selesai" on:IDSession.lockOnClose change:^(BOOL on) { IDSession.lockOnClose = on; }];
        default: {
            UITableViewCell *c = [self toggle:@"Izinkan lewat Tailscale" on:IDStore.shared.current.remote change:^(BOOL on) { [self setRemote:on]; }];
            ((UISwitch *)c.accessoryView).enabled = !_remoteBusy;
            return c;
        }
    }
}

- (UIImage *)shape:(NSInteger)i {
    IDTheme *t = IDTheme.shared;
    UIGraphicsImageRenderer *r = [[UIGraphicsImageRenderer alloc] initWithSize:CGSizeMake(20, 20)];
    UIImage *img = [r imageWithActions:^(UIGraphicsImageRendererContext *c) {
        [[t path:(IDIconShape)i in:CGRectMake(0, 0, 20, 20)] fill];
    }];
    img = [img imageWithRenderingMode:UIImageRenderingModeAlwaysTemplate];
    img.accessibilityLabel = @[@"Kotak lembut", @"Lingkaran", @"Tetes", @"Kotak"][i];
    return img;
}

- (void)setRemote:(BOOL)on {
    _remoteBusy = YES;
    [self.tableView reloadData];
    [IDLink.shared setRemote:on done:^(NSString *err) {
        self->_remoteBusy = NO;
        [self.tableView reloadData];
        NSString *ts = nil;
        for (NSString *h in IDStore.shared.current.hosts) if (idd::isTailscaleIp(h.UTF8String)) ts = h;
        NSString *title = err ? @"Belum berhasil" : on ? @"Akses jarak jauh aktif" : nil;
        NSString *msg = err ? err : ts ? [NSString stringWithFormat:@"Alamat Tailscale Android (%@) sudah dicatat. Di luar rumah, cukup nyalakan Tailscale di iPhone.", ts]
            : @"Belum ada alamat Tailscale di Android ini. Pasang Tailscale di Android, atau pakai \"subnet router\" Tailscale di PC/router rumah supaya Android tidak perlu memasang apa pun.";
        if (!title) return;
        UIAlertController *a = [UIAlertController alertControllerWithTitle:title message:msg preferredStyle:UIAlertControllerStyleAlert];
        [a addAction:[UIAlertAction actionWithTitle:@"Oke" style:UIAlertActionStyleDefault handler:nil]];
        [self presentViewController:a animated:YES completion:nil];
    }];
}

- (void)tableView:(UITableView *)tv didSelectRowAtIndexPath:(NSIndexPath *)p {
    [tv deselectRowAtIndexPath:p animated:YES];
    if (p.section != 0 || p.row != 2) return;
    if (IDTheme.shared.photo) { IDTheme.shared.photo = nil; return; }
    // PHPicker berjalan di luar proses: tidak perlu izin akses galeri.
    PHPickerConfiguration *c = [PHPickerConfiguration new];
    c.filter = PHPickerFilter.imagesFilter;
    PHPickerViewController *v = [[PHPickerViewController alloc] initWithConfiguration:c];
    v.delegate = self;
    [self presentViewController:v animated:YES completion:nil];
}
- (void)picker:(PHPickerViewController *)v didFinishPicking:(NSArray<PHPickerResult *> *)r {
    [v dismissViewControllerAnimated:YES completion:nil];
    NSItemProvider *i = r.firstObject.itemProvider;
    if (![i canLoadObjectOfClass:UIImage.class]) return;
    [i loadObjectOfClass:UIImage.class completionHandler:^(id img, NSError *e) {
        if (img) dispatch_async(dispatch_get_main_queue(), ^{ IDTheme.shared.photo = img; });
    }];
}
@end
