#import "Theme.h"

NSNotificationName const IDThemeChanged = @"IDThemeChanged";

static UIColor *rgb(uint32_t v) {
    return [UIColor colorWithRed:((v >> 16) & 255) / 255. green:((v >> 8) & 255) / 255. blue:(v & 255) / 255. alpha:1];
}

// Ambil rona dari `c`, tentukan sendiri kejenuhan dan kecerahannya. Benih abu-abu tetap abu-abu.
static UIColor *tone(UIColor *c, CGFloat sat, CGFloat bri) {
    CGFloat h = 0, s = 0, b = 0, a = 0;
    [c getHue:&h saturation:&s brightness:&b alpha:&a];
    return [UIColor colorWithHue:h saturation:s < 0.12 ? s * sat : sat brightness:bri alpha:1];
}

static UIColor *dynamic(UIColor *light, UIColor *dark) {
    return [UIColor colorWithDynamicProvider:^UIColor *(UITraitCollection *t) {
        return t.userInterfaceStyle == UIUserInterfaceStyleDark ? dark : light;
    }];
}

@implementation IDTheme {
    UIImage *_photo;
    BOOL _photoLoaded;
}

+ (instancetype)shared {
    static IDTheme *t;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ t = [IDTheme new]; });
    return t;
}

- (instancetype)init {
    self = [super init];
    [NSUserDefaults.standardUserDefaults registerDefaults:@{@"columns": @4, @"labels": @YES}];
    return self;
}

- (NSArray<NSString *> *)names { return @[@"Ikut Android", @"Samudra", @"Senja", @"Hutan", @"Sakura", @"Mangga", @"Grafit"]; }

- (NSArray<UIColor *> *)seedsAt:(NSInteger)i {
    static const uint32_t presets[][3] = {
        {0x0B5C8A, 0x0FA3B1, 0xF7A072}, {0xA63D40, 0xE07A3F, 0xF2C14E}, {0x2D6A4F, 0x74A57F, 0xE9C46A},
        {0xC9476B, 0xE58FA3, 0x6FA287}, {0xD9651B, 0xF2B632, 0x1F9E8F}, {0x3A3F47, 0x6B7280, 0xA9B4C0},
    };
    if (i <= 0 || i > 6) {
        NSArray *a = self.androidColors;
        if (a.count < 3) i = 1;
        else return @[rgb([a[0] unsignedIntValue]), rgb([a[1] unsignedIntValue]), rgb([a[2] unsignedIntValue])];
    }
    return @[rgb(presets[i - 1][0]), rgb(presets[i - 1][1]), rgb(presets[i - 1][2])];
}

static void save(NSString *k, id v) {
    [NSUserDefaults.standardUserDefaults setObject:v forKey:k];
    [NSNotificationCenter.defaultCenter postNotificationName:IDThemeChanged object:nil];
}
static NSInteger load(NSString *k) { return [NSUserDefaults.standardUserDefaults integerForKey:k]; }

- (NSInteger)index { return load(@"theme"); }
- (void)setIndex:(NSInteger)v { save(@"theme", @(v)); }
- (NSInteger)appearance { return load(@"appearance"); }
- (void)setAppearance:(NSInteger)v { save(@"appearance", @(v)); }
- (IDIconShape)iconShape { return (IDIconShape)load(@"shape"); }
- (void)setIconShape:(IDIconShape)v { save(@"shape", @(v)); }
- (NSInteger)columns { return MAX(3, MIN(6, load(@"columns"))); }
- (void)setColumns:(NSInteger)v { save(@"columns", @(v)); }
- (BOOL)showLabels { return load(@"labels") != 0; }
- (void)setShowLabels:(BOOL)v { save(@"labels", @(v)); }
- (BOOL)hideSystemApps { return load(@"hideSystem") != 0; }
- (void)setHideSystemApps:(BOOL)v { save(@"hideSystem", @(v)); }
- (NSArray<NSNumber *> *)androidColors { return [NSUserDefaults.standardUserDefaults arrayForKey:@"androidColors"]; }
- (void)setAndroidColors:(NSArray<NSNumber *> *)v {
    if (v.count == 3 && ![v isEqual:self.androidColors]) save(@"androidColors", v);
}

- (NSString *)photoPath {
    return [NSSearchPathForDirectoriesInDomains(NSApplicationSupportDirectory, NSUserDomainMask, YES).firstObject
        stringByAppendingPathComponent:@"wallpaper.jpg"];
}
- (UIImage *)photo {
    if (!_photoLoaded) { _photo = [UIImage imageWithContentsOfFile:self.photoPath]; _photoLoaded = YES; }
    return _photo;
}
- (void)setPhoto:(UIImage *)img {
    if (img) {
        // Perkecil: foto 48 MP tidak perlu dimuat utuh hanya untuk latar.
        CGFloat k = MIN(1, 2400 / MAX(img.size.width, img.size.height));
        CGSize s = CGSizeMake(round(img.size.width * k), round(img.size.height * k));
        UIGraphicsImageRendererFormat *f = [UIGraphicsImageRendererFormat new];
        f.scale = 1;
        f.opaque = YES;
        img = [[[UIGraphicsImageRenderer alloc] initWithSize:s format:f] imageWithActions:^(UIGraphicsImageRendererContext *c) {
            [img drawInRect:CGRectMake(0, 0, s.width, s.height)];
        }];
        [UIImageJPEGRepresentation(img, 0.88) writeToFile:self.photoPath atomically:YES];
    } else {
        [NSFileManager.defaultManager removeItemAtPath:self.photoPath error:nil];
    }
    _photo = img;
    _photoLoaded = YES;
    [NSNotificationCenter.defaultCenter postNotificationName:IDThemeChanged object:nil];
}

- (UIColor *)accent {
    UIColor *t = [self seedsAt:self.index][2];
    return dynamic(tone(t, 0.85, 0.56), tone(t, 0.50, 0.96));
}
- (UIColor *)onAccent { return dynamic(UIColor.whiteColor, [UIColor colorWithWhite:0.07 alpha:1]); }
- (UIColor *)ink {
    if (self.photo) return UIColor.whiteColor;
    return dynamic(tone([self seedsAt:self.index][0], 0.70, 0.17), UIColor.whiteColor);
}
- (UIColor *)inkSoft { return [self.ink colorWithAlphaComponent:0.72]; }
- (UIBlurEffect *)glass { return [UIBlurEffect effectWithStyle:UIBlurEffectStyleSystemThinMaterial]; }

- (void)applyTo:(UIWindow *)w {
    w.tintColor = self.accent;
    w.overrideUserInterfaceStyle = (UIUserInterfaceStyle)self.appearance;
}

- (UIBezierPath *)iconPathIn:(CGRect)r { return [self path:self.iconShape in:r]; }
- (UIBezierPath *)path:(IDIconShape)shape in:(CGRect)r {
    CGFloat n = r.size.width;
    switch (shape) {
        case IDIconCircle: return [UIBezierPath bezierPathWithOvalInRect:r];
        case IDIconSharp: return [UIBezierPath bezierPathWithRoundedRect:r cornerRadius:n * 0.10];
        case IDIconTeardrop: {
            // Tiga sudut bulat penuh, satu sudut kecil di kanan bawah.
            CGFloat R = n / 2, q = n * 0.12, x = CGRectGetMinX(r), y = CGRectGetMinY(r);
            UIBezierPath *p = [UIBezierPath bezierPath];
            [p addArcWithCenter:CGPointMake(x + R, y + R) radius:R startAngle:M_PI_2 endAngle:2 * M_PI clockwise:YES];
            [p addLineToPoint:CGPointMake(x + n, y + n - q)];
            [p addArcWithCenter:CGPointMake(x + n - q, y + n - q) radius:q startAngle:0 endAngle:M_PI_2 clockwise:YES];
            [p closePath];
            return p;
        }
        default: return [UIBezierPath bezierPathWithRoundedRect:r cornerRadius:n * 0.235];
    }
}
@end

@implementation IDWallpaperView

- (instancetype)initWithFrame:(CGRect)f {
    self = [super initWithFrame:f];
    _previewIndex = -1;
    self.contentMode = UIViewContentModeRedraw;
    self.userInteractionEnabled = NO;
    [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(setNeedsDisplay) name:IDThemeChanged object:nil];
    return self;
}

- (void)traitCollectionDidChange:(UITraitCollection *)t {
    [super traitCollectionDidChange:t];
    [self setNeedsDisplay];
}

- (void)drawRect:(CGRect)dirty {
    CGContextRef c = UIGraphicsGetCurrentContext();
    CGSize z = self.bounds.size;
    IDTheme *t = IDTheme.shared;
    if (_previewIndex < 0 && t.photo) {
        UIImage *p = t.photo;
        CGFloat k = MAX(z.width / p.size.width, z.height / p.size.height);
        CGSize s = CGSizeMake(p.size.width * k, p.size.height * k);
        [p drawInRect:CGRectMake((z.width - s.width) / 2, (z.height - s.height) / 2, s.width, s.height)];
        [[UIColor colorWithWhite:0 alpha:0.32] setFill];  // teks putih harus tetap terbaca di foto terang
        UIRectFillUsingBlendMode(self.bounds, kCGBlendModeNormal);
        return;
    }
    NSArray<UIColor *> *s = [t seedsAt:_previewIndex < 0 ? t.index : _previewIndex];
    BOOL dark = self.traitCollection.userInterfaceStyle == UIUserInterfaceStyleDark;
    auto grad = [&](UIColor *a, UIColor *b, CGPoint p, CGPoint q) {
        CGColorSpaceRef sp = CGColorSpaceCreateDeviceRGB();
        NSArray *cs = @[(id)a.CGColor, (id)b.CGColor];
        CGGradientRef g = CGGradientCreateWithColors(sp, (CFArrayRef)cs, NULL);
        CGContextDrawLinearGradient(c, g, p, q, kCGGradientDrawsBeforeStartLocation | kCGGradientDrawsAfterEndLocation);
        CGGradientRelease(g);
        CGColorSpaceRelease(sp);
    };
    CGFloat W = z.width, H = z.height;
    grad(dark ? tone(s[0], 0.72, 0.13) : tone(s[0], 0.16, 0.99), dark ? tone(s[1], 0.62, 0.36) : tone(s[1], 0.34, 0.97),
         CGPointMake(0, 0), CGPointMake(0, H * 0.8));

    CGFloat R = MIN(W, H) * 0.31;
    CGPoint o = CGPointMake(W * 0.80, H * 0.40);
    CGContextSaveGState(c);
    CGContextAddArc(c, o.x, o.y, R, 0, 2 * M_PI, 0);
    CGContextClip(c);
    grad(dark ? tone(s[2], 0.36, 0.98) : tone(s[2], 0.26, 1), dark ? tone(s[2], 0.66, 0.80) : tone(s[2], 0.48, 1),
         CGPointMake(o.x, o.y - R), CGPointMake(o.x, o.y + R));
    CGContextRestoreGState(c);

    struct { CGFloat y, a, b; int seed; CGFloat ds, db, ls, lb; } hills[] = {
        {0.52, -0.10, 0.08, 1, 0.62, 0.46, 0.34, 0.95},
        {0.66, 0.09, -0.08, 0, 0.72, 0.34, 0.37, 0.92},
        {0.82, -0.06, 0.07, 0, 0.78, 0.20, 0.44, 0.85},
    };
    for (auto &h : hills) {
        CGFloat y = H * h.y;
        CGContextSaveGState(c);
        CGContextMoveToPoint(c, 0, y);
        CGContextAddCurveToPoint(c, W * 0.33, y + H * h.a, W * 0.62, y + H * h.b, W, y - H * h.a * 0.4);
        CGContextAddLineToPoint(c, W, H);
        CGContextAddLineToPoint(c, 0, H);
        CGContextClosePath(c);
        CGContextClip(c);
        UIColor *top = dark ? tone(s[h.seed], h.ds, h.db) : tone(s[h.seed], h.ls, h.lb);
        UIColor *bot = dark ? tone(s[h.seed], h.ds, h.db * 0.62) : tone(s[h.seed], h.ls * 0.86, MIN(1, h.lb * 1.06));
        grad(top, bot, CGPointMake(0, y - H * 0.08), CGPointMake(0, H));
        CGContextRestoreGState(c);
    }
}
@end

UIButton *IDFilledButton(NSString *title, NSString *symbol) {
    UIButton *b = [UIButton buttonWithType:UIButtonTypeSystem];
    [b setTitle:title forState:UIControlStateNormal];
    b.titleLabel.font = [UIFont systemFontOfSize:17 weight:UIFontWeightSemibold];
    b.backgroundColor = IDTheme.shared.accent;
    b.tintColor = IDTheme.shared.onAccent;
    if (symbol) {
        [b setImage:[UIImage systemImageNamed:symbol] forState:UIControlStateNormal];
        b.imageEdgeInsets = UIEdgeInsetsMake(0, -8, 0, 8);
    }
    b.contentEdgeInsets = UIEdgeInsetsMake(0, 24, 0, 24);
    b.layer.cornerRadius = 16;
    b.layer.cornerCurve = kCACornerCurveContinuous;
    b.translatesAutoresizingMaskIntoConstraints = NO;
    [b.heightAnchor constraintGreaterThanOrEqualToConstant:52].active = YES;
    return b;
}

UILabel *IDLabel(NSString *text, UIFontTextStyle style, UIFontWeight weight) {
    UILabel *l = [UILabel new];
    l.text = text;
    // Ukuran dasar tanpa skala; UIFontMetrics yang menskalakan. Kalau tidak, teks besar (Aksesibilitas) diskalakan dua kali.
    UITraitCollection *base = [UITraitCollection traitCollectionWithPreferredContentSizeCategory:UIContentSizeCategoryLarge];
    CGFloat size = [UIFontDescriptor preferredFontDescriptorWithTextStyle:style compatibleWithTraitCollection:base].pointSize;
    l.font = [[UIFontMetrics metricsForTextStyle:style] scaledFontForFont:[UIFont systemFontOfSize:size weight:weight]];
    l.adjustsFontForContentSizeCategory = YES;
    l.numberOfLines = 0;
    l.translatesAutoresizingMaskIntoConstraints = NO;
    return l;
}
